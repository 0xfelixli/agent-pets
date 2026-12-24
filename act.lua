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

-- 发一段话并提交。粘贴后跟回车，程序开没开 bracketed paste 都会提交
function A.tell(a, message)
  return A.send(a, { { paste = message }, { key = "enter" } })
end

-- 给 agent 回一句话。message 没给就在 self 这个窗格里问。发出去就算这次的结果看过了
function A.reply(self, a, message)
  if not a then return { ok = false, error = "no agent selected" } end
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
