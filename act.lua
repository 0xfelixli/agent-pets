-- 对 agent 做事：跳过去、发按键和文字、读它最后的输出。还有窗格底部那行临时消息。

local model = require("agent_pets.model")
local U = require("agent_pets.ui")

local A = {}

local function text(err)
  return tostring(type(err) == "table" and err.message or err)
end
A.text = text

-- 窗格最后一行显示一条消息，几秒后消失。bad = 出错了，留久一点
function A.say(self, msg, bad)
  local c = self.cache
  c.msg, c.msg_bad = msg, bad
  self:redraw()
  local n = (c.msg_n or 0) + 1
  c.msg_n = n
  self:after(bad and 10 or 4, function()
    if c.msg_n == n then
      c.msg = nil
      self:redraw()
    end
  end)
end

-- 发一串输入，一次写入，中间不会插进别的输入。parts 的每一项是 { text = }、{ paste = } 或 { key = } 之一
function A.send(a, parts)
  local r, err = model.method(a, "input", { parts = parts })
  if not r then return nil, text(err) end
  return true
end

local SHELLS = { sh = true, bash = true, zsh = true, fish = true, dash = true, ksh = true, tcsh = true, csh = true,
  nu = true, elvish = true, xonsh = true, pwsh = true }

-- 前台是不是一个等着敲命令的 shell。跑脚本的 shell（sh agent.sh）不算：它的参数里有脚本名
local function at_prompt(fg)
  if not SHELLS[fg.name or ""] then return false end
  local r = rex.exec({ "/bin/ps", "-o", "args=", "-p", tostring(fg.pid) }, { timeout = 3 })
  if not r or not r.ok then return true end -- 查不出来就当它是，宁可不发
  local first = true
  for word in (r.stdout or ""):gmatch("%S+") do
    if not first and word:sub(1, 1) ~= "-" then return false end
    first = false
  end
  return true
end

A.DIALOG = "It is showing a dialog. Answer it with its own keys: v, then tab"

-- 现在能不能往这个 agent 里发一段话并回车。不能的时候返回 nil 和原因。两种情况不能：
--   它在等你回答：屏幕上是个选项框，文字打不进去，回车会选中高亮的那一项，不一定是你要的
--   报状态的那个程序已经不在前台了（退出了没清状态，终端回到了 shell）：发过去的话会被当成命令执行
function A.ready(a)
  if a.state == "blocked" then return nil, A.DIALOG end
  local p, err = model.method(a, "process")
  local fg = p and p.foreground
  if not fg then return nil, "Could not check what runs in that terminal" .. (err and ": " .. text(err) or "") end
  if a.pid and fg.pid ~= a.pid then return nil, "The program that reported this status no longer runs there" end
  if at_prompt(fg) then return nil, "That terminal is at a shell prompt, not in an agent" end
  return true
end

-- 发一段话并提交。粘贴后跟回车，程序开没开 bracketed paste 都会提交。先过 A.ready
function A.tell(a, message)
  local ok, why = A.ready(a)
  if not ok then return nil, why end
  return A.send(a, { { paste = message }, { key = "enter" } })
end

-- 给 agent 回一句话。message 没给就在 self 这个窗格里问。发出去就算这次的结果看过了
function A.reply(self, a, message)
  if not a then return { ok = false, error = "no agent selected" } end
  if a.state == "blocked" then
    A.say(self, A.DIALOG)
    return { ok = false, error = A.DIALOG }
  end
  local name = U.fit(U.name(a), 40)
  message = message or self:input { title = "Reply to " .. name }
  if not message or message == "" then return { ok = false, error = "cancelled" } end
  local ok, err = A.tell(a, message)
  if not ok then
    A.say(self, "Could not send it: " .. err, true)
    return { ok = false, error = err }
  end
  model.set_seen(a, true)
  A.say(self, "Sent to " .. name)
  return { ok = true }
end

-- 这个终端现在屏幕上的文字，折行已经接回去。便宜，可以每秒读
function A.screen(a)
  local r, err = model.method(a, "format", { trim = true, unwrap = true, area = { from = { tag = "active", x = 0, y = 0 } } })
  if not r then return nil, text(err) end
  return r.content or ""
end

-- 这个终端最后 bytes 字节的文字（含滚动区），折行已经接回去。
-- 每次都让 server 存一份整个滚动区再取尾巴，server 存这种东西的地方有限，所以只在要翻历史时读，不要定时读
function A.tail(a, bytes)
  local r, err = model.method(a, "format", { trim = true, unwrap = true, max_bytes = 1 })
  if not r then return nil, text(err) end
  if not r.id then return r.content or "" end
  local blob, blob_err = model.method(a, "blob_read", { id = r.id, offset = math.max(0, (r.total or 0) - bytes) })
  if not blob then return nil, text(blob_err) end
  local data = blob.data or ""
  -- 从中间切的，第一行多半不完整，还可能切在一个字的中间
  if (r.total or 0) > bytes then data = data:gsub("^[^\n]*\n", "", 1) end
  return data
end

-- 跳到 agent 的窗格：先让它在自己的会话里成为焦点，再让 from 这个窗格的 owner（正在给它定尺寸的那个 Rex app）
-- 切到那个会话和标签页。按键和鼠标事件里没有是哪个 app 发的，所以只能找 owner
function A.jump(from, a)
  local _, err = rex.call("session.focus_block", { session_id = a.session_id, block_id = a.id })
  if err then return nil, "Could not focus it: " .. text(err) end
  model.set_seen(a, true)
  local client = (model.homes[from.id] or {}).owner
  if client then
    _, err = rex.call("client.perform", {
      client_id = client, action = "session.select", timeout_ms = 3000,
      args = { session_id = a.session_id, window_id = a.window_id },
    })
    if err then return nil, "Focused it, but the app did not switch: " .. text(err) end
  end
  return true
end

return A
