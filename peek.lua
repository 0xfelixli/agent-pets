-- 预览窗格 felix.pets.peek：显示宠物栏选中的那个 agent 最后的输出，跟着选中项变。
-- 按 tab 进入遥控：之后的每个按键都发给那个 agent，你看着它的屏幕回答；ctrl+] 或者焦点离开就退出。
-- 不做「一键批准」：确认框里高亮的默认项不一定是同意，盲发回车会选错。

local model = require("agent_pets.model")
local act = require("agent_pets.act")
local bar = require("agent_pets.bar")
local U = require("agent_pets.ui")
local S = U.S

local TAIL = 24000 -- 往上翻时读多少字节的历史。够看最后几屏，折行也不慢
local LEAVE = "ctrl+]"

-- 跟着哪个宠物栏：开它的那个；那个关了就跟任意一个；一个都没有就自己挑队列里最前面的
local function owner(self)
  return model.bars[self.options.bar or ""] or select(2, next(model.bars))
end

-- 遥控开着时就钉在那一个 agent 上：选中项变了、列表重排了都不跟，免得按键落到别的 agent 里。
-- 没有宠物栏时自己挑一个也钉住，它不等你了也不自动换，按空格才换
local function target(self)
  local c = self.cache
  if c.remote then return model.by_id[c.remote] end
  local b = owner(self)
  if b then return bar.selected(b) end
  local a = model.by_id[self.state.id or ""] or model.queue()[1] or model.list[1]
  self.state.id = a and a.id
  return a
end

local set_remote

-- 平时每秒读它现在的屏幕。往上翻过了头就读一次历史，翻回最下面再回到实时
local function refresh(self)
  local c = self.cache
  if c.remote and not model.by_id[c.remote] then
    set_remote(self, false)
    act.say(self, "That agent is gone, so remote control stopped", true)
  end
  local a = target(self)
  if not a then
    c.agent, c.text, c.lines, c.history = nil, nil, nil, nil
    return self:redraw()
  end
  if c.agent ~= a.id then c.scroll, c.history = 0, nil end -- 换了一个，回到最下面
  if c.history and (c.scroll or 0) > 0 then
    c.agent = a.id
    return self:redraw()
  end
  local text, err
  if c.want_history then
    text, err = act.tail(a, TAIL)
    c.history, c.want_history = text ~= nil or nil, nil
  else
    text, err = act.screen(a)
    c.history = nil
  end
  c.err = not text and err or nil
  if text then
    text = text:gsub("[ \t]+\n", "\n"):gsub("%s+$", "")
    if c.agent ~= a.id or c.text ~= text then
      c.agent, c.text, c.lines = a.id, text, nil
    end
  end
  self:redraw()
end

local function is_rule(line)
  return line:find("^[%s─━]+$") ~= nil and line:find("[─━]") ~= nil
end

-- 预览时去掉屏幕底部的输入框和状态栏，不然窄窗格里只看得到它们，看不到回答。遥控时不去：那时就是要看输入框。
-- 每个程序的底部不一样，这里只认得 Claude Code 的：一条横线，下面一行以 ❯ 开头
local CHROME = {
  ["claude-code"] = function(rows)
    for i = #rows, 2, -1 do
      if rows[i]:find("^❯") and is_rule(rows[i - 1]) then return i - 2 end
    end
  end,
}

-- 按窗格宽度折行，结果留着，文字、宽度或者遥控开关变了才重算
local function lines(self, w)
  local c = self.cache
  local key = w .. (c.remote and "r" or "")
  if c.lines and c.lines_key == key then return c.lines end
  local rows = {}
  for raw in ((c.text or "") .. "\n"):gmatch("([^\n]*)\n") do rows[#rows + 1] = (raw:gsub("[\t\r]", " ")) end
  local a = model.by_id[c.agent or ""]
  local keep = not c.remote and a and CHROME[a.app] and CHROME[a.app](rows) or #rows
  while keep > 0 and rows[keep]:find("^%s*$") do keep = keep - 1 end
  local out = {}
  for i = 1, keep do
    -- 整行的横线比窗格宽，折成几行很难看，截到窗格宽
    local wrapped = is_rule(rows[i]) and { U.fit(rows[i], w) } or rex.text.wrap(rows[i], w)
    if #wrapped == 0 then out[#out + 1] = "" end
    for _, l in ipairs(wrapped) do out[#out + 1] = l end
  end
  c.lines, c.lines_key = out, key
  return out
end

local HINTS = {
  { key = "tab", label = "remote" }, { key = "i", label = "reply" }, { key = "space", label = "next" },
  { key = "enter", label = "go" }, { key = "s", label = "seen" }, { key = "q", label = "close" },
}

local function draw(self, f)
  local w, h = f.width, f.height
  local c = self.cache
  c.small = w < 20 or h < 3
  if c.small then
    -- 小到画不下：遥控开着的话至少要看得见；下一个按键不会发出去，见 key
    if c.remote and w >= 1 and h >= 1 then f:print(1, 1, S.selected(U.fit("REMOTE", w))) end
    return
  end
  local a = model.by_id[c.agent or ""]
  if not a then
    U.line(f, 1, { { "Preview", S.bold }, { "  no agent selected", S.dim } })
    return
  end
  local look = U.look(a)
  local age = look ~= "idle" and look ~= "seen" and " " .. U.ago(a.since) or ""
  local head = { { U.name(a), S.bold }, { " · " .. U.where(a) .. " · ", S.dim }, { U.word(a) .. age, S[look] } }
  if c.remote then table.insert(head, 1, { " REMOTE ", S.selected }) table.insert(head, 2, { " " }) end
  U.line(f, 1, head)

  local room = h - 2
  local all = lines(self, w)
  -- 屏幕上的翻到顶了还想往上：下一次读历史
  if (c.scroll or 0) > 0 and c.scroll > math.max(0, #all - room) and not c.history then c.want_history = true end
  c.scroll = math.max(0, math.min(c.scroll or 0, #all - room))
  c.page = math.max(1, room - 1)
  local last = #all - c.scroll
  local first = math.max(1, last - room + 1)
  for i = first, last do f:print(1, 2 + i - first, S.plain(all[i])) end

  if c.msg then
    U.line(f, h, { { c.msg, c.msg_bad and S.error or S.bold } })
  elseif c.err then
    U.line(f, h, { { "Could not read its screen: " .. c.err, S.error } })
  elseif c.remote then
    U.line(f, h, { { "Every key goes to this agent. ", S.blocked }, { LEAVE, S.bold }, { " or leaving this pane stops", S.dim } })
  else
    f:row(h):hints(HINTS)
  end
end

-- ---------- 遥控 ----------

-- 按键事件里的名字和终端 input 方法认的名字不全一样
local ALIAS = { esc = "escape", pagedown = "page_down", pageup = "page_up", pgdn = "page_down", pgup = "page_up", ["return"] = "enter", del = "delete" }

-- cache.remote 是被遥控的那个 agent 的 id，不只是一个开关
function set_remote(self, on)
  local c = self.cache
  c.remote = on and c.agent and model.by_id[c.agent] and c.agent or nil
  c.lines = nil
  self:redraw()
end

local function forward(self, a, ev)
  local name = ALIAS[ev.key] or ev.key
  local part
  if ev.text and ev.text ~= "" and U.width(name) <= 1 then
    part = { text = ev.text } -- 普通字符按原样打进去
  else
    part = { key = name }
  end
  local ok, err = act.send(a, { part })
  if not ok and part.key and ev.text and ev.text ~= "" then ok, err = act.send(a, { { text = ev.text } }) end
  if not ok then return act.say(self, "Could not send " .. tostring(ev.key) .. ": " .. err, true) end
  -- 它的屏幕多半马上会变
  self:after(0.15, function() refresh(self) end)
end

-- ---------- 按键 ----------

local function scroll(self, n)
  local c = self.cache
  local to = (c.scroll or 0) + n
  -- 往上翻就把历史读进来：屏幕上那点文字翻不了多远
  if n > 0 and not c.history then
    c.want_history = true
    c.scroll = to
    return refresh(self)
  end
  c.scroll = to
  self:redraw()
  if to <= 0 and c.history then refresh(self) end
end

local function next_agent(self)
  local b = owner(self)
  if b then
    bar.next(b)
  else
    local queue, at = model.queue(), 0
    if #queue == 0 then return act.say(self, "Nothing is waiting for you") end
    for i, a in ipairs(queue) do
      if a.id == self.cache.agent then at = i end
    end
    self.state.id = queue[at % #queue + 1].id
  end
  refresh(self)
end

local NORMAL = {
  tab = function(self) set_remote(self, true) end,
  i = function(self, a) act.reply(self, a) end,
  space = next_agent,
  enter = function(self, a)
    local ok, err = act.jump(self, a)
    if not ok then act.say(self, err, true) end
  end,
  s = function(self, a)
    if a.state ~= "done" and a.state ~= "error" then
      return act.say(self, "Only a finished or failed agent can be marked reviewed")
    end
    model.set_seen(a, not a.seen)
  end,
  q = function(self) self:close() end,
  k = function(self) scroll(self, 1) end, up = function(self) scroll(self, 1) end,
  j = function(self) scroll(self, -1) end, down = function(self) scroll(self, -1) end,
  pageup = function(self) scroll(self, self.cache.page or 10) end,
  pagedown = function(self) scroll(self, -(self.cache.page or 10)) end,
  home = function(self) scroll(self, 1e6) end,
  ["end"] = function(self) scroll(self, -1e6) end,
}
NORMAL.page_up, NORMAL.page_down = NORMAL.pageup, NORMAL.pagedown

local function key(self, ev)
  local c = self.cache
  local a = model.by_id[c.agent or ""]
  if c.remote then
    -- 只发给开遥控时的那个 agent，而且画面上显示的必须就是它；对不上就停，这个键不发
    -- 窗格小到看不见它的屏幕时也停：看不见就不该往里打字
    if ev.key == LEAVE or not a or a.id ~= c.remote or c.small then return set_remote(self, false) end
    return forward(self, a, ev)
  end
  local handler = NORMAL[ev.key]
  if not handler then return end
  if not a and ev.key ~= "q" and ev.key ~= "space" then return end
  handler(self, a)
end

rex.block_type {
  name = "felix.pets.peek",
  title = "Agent Preview",
  description = "Shows the latest output of the agent selected in the Agent Pets bar. Tab sends every key to that agent, so you can answer it in place.",
  options = { bar = "string?" },
  create = function(self)
    model.peeks[self.id] = self
    self.cache.follow = refresh
    self:set_title("Agent Preview")
    self:every(1, function() refresh(self) end)
    self:after(0, function()
      model.scan_soon()
      refresh(self)
    end)
  end,
  close = function(self) model.peeks[self.id] = nil end,
  draw = U.safe(draw),
  key = key,
  on = {
    mouse = function(self, ev)
      if ev.kind == "wheel" then scroll(self, (ev.dy or 0) > 0 and -3 or 3) end
    end,
    -- 遥控只在这个窗格有焦点时有效，离开就停，免得之后忘了还开着
    focus = function(self, ev)
      if not ev.focused and self.cache.remote then set_remote(self, false) end
    end,
  },
  methods = {
    remote = {
      description = "Turn remote control on or off. While on, every key pressed in this pane goes to the agent.",
      args = { on = "boolean" },
      run = function(self, args)
        set_remote(self, args.on)
        return { ok = true, remote = self.cache.remote ~= nil }
      end,
    },
    showing = {
      description = "Say which agent the pane shows and the text it shows",
      run = function(self)
        return { id = self.cache.agent, text = self.cache.text, remote = self.cache.remote ~= nil }
      end,
    },
  },
}
