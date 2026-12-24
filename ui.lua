-- 画面上共用的东西：样式、量宽度、agent 叫什么。

local model = require("agent_pets.model")

local U = {}

local function style(t) return rex.tui.style(t) end
U.S = {
  plain = style {},
  bold = style { bold = true },
  dim = style { dim = true },
  selected = style { reverse = true },
  warn = style { fg = "red", bold = true },
  working = style { fg = "green" },
  blocked = style { fg = "yellow", bold = true },
  done = style { fg = "cyan" },
  error = style { fg = "red", bold = true },
  idle = style { dim = true },
  seen = style { dim = true },
}

U.width = rex.text.width

function U.fit(text, w)
  if w <= 0 then return "" end
  return U.width(text) <= w and text or rex.text.truncate(text, w, "…")
end

function U.pad(text, w)
  text = U.fit(text, w)
  return text .. string.rep(" ", w - U.width(text))
end

-- 从第 1 列起画若干段 { 文字, 样式 }，补空格到整行；放不下的截掉
function U.line(f, y, parts)
  local w, used, spans = f.width, 0, {}
  for _, p in ipairs(parts) do
    local text = U.fit(p[1], w - used)
    used = used + U.width(text)
    spans[#spans + 1] = (p[2] or U.S.plain)(text)
  end
  spans[#spans + 1] = U.S.plain(string.rep(" ", w - used))
  f:print(1, y, unpack(spans))
end

function U.ago(t)
  if not t then return "" end
  local n = math.max(0, math.floor(rex.time.now() - t))
  if n < 60 then return n .. "s" end
  if n < 3600 then return math.floor(n / 60) .. "m" end
  if n < 86400 then return math.floor(n / 3600) .. "h" end
  return math.floor(n / 86400) .. "d"
end

-- 包住 draw：画的时候出错，就把错误写在第一行并记进日志，不留一个空白窗格让人猜
function U.safe(draw)
  return function(self, f)
    local ok, err = pcall(draw, self, f)
    if ok then return end
    if self.cache.draw_error ~= err then
      self.cache.draw_error = err
      rex.log("warn", "agent_pets: draw failed: " .. tostring(err))
    end
    pcall(function() f:print(1, 1, U.S.error(U.fit("Drawing failed: " .. tostring(err), f.width))) end)
  end
end

-- 这只猫现在画成哪种：看过的结果单独一种
function U.look(a)
  return a.seen and "seen" or a.state
end

local WORD = { blocked = "needs you", error = "failed", done = "done", working = "working", idle = "idle", seen = "reviewed" }
function U.word(a) return WORD[U.look(a)] end

-- 标题开头那个会转的符号：盲文点阵、花形符号、圆点。别的单个字符（比如 Pi 的 π）是名字的一部分，留着
local function spinner(char)
  local ok, code = pcall(utf8.codepoint, char)
  if not ok or utf8.len(char) ~= 1 then return false end
  return (code >= 0x2800 and code <= 0x28FF) or (code >= 0x2700 and code <= 0x27BF)
    or code == 0xB7 or code == 0x2A or code == 0x25CF or code == 0x25CB
end

-- 终端标题里有用的部分。Claude Code 的标题是「✳ 任务摘要」，开头的符号去掉；只写了程序名的不算
local function useful_title(a)
  local title = (a.title or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local first, rest = title:match("^(%S+)%s+(.+)$")
  if first and spinner(first) then title = rest end
  local plain = title:lower():gsub("[%s%-_]", "")
  if title == "" or plain == (a.app or ""):lower():gsub("[%s%-_]", "") then return nil end
  return title
end

-- 这只猫叫什么：功能模块给的任务名优先，其次终端标题，最后是程序名
function U.name(a)
  return model.first("name", a) or useful_title(a) or (a.app ~= "" and a.app or "agent")
end

-- 它在哪：会话·第几个标签页
function U.where(a)
  return a.session .. a.tab
end

return U
