-- 宠物栏窗格 felix.pets.bar：一格一只猫，最需要你的排最前。

local model = require("agent_pets.model")
local act = require("agent_pets.act")
local U = require("agent_pets.ui")
local S, width, fit, pad = U.S, U.width, U.fit, U.pad

local NAME = "Agent Pets"
local PEEK = "felix.pets.peek"

-- 每种样子两帧，每帧三行、每行 10 格。M 换成这只猫头顶的记号
local SPRITES = {
  working = {
    { [[  /\_/\   ]], [[ ( o.o )  ]], [[  /|  |\  ]] },
    { [[   /\_/\  ]], [[  ( o.o ) ]], [[   |\  /| ]] },
  },
  blocked = {
    { [[  /\_/\ M ]], [[ ( O.O )/ ]], [[  (")(")  ]] },
    { [[  /\_/\ M ]], [[ ( O.O )_ ]], [[  (")(")  ]] },
  },
  done = {
    { [[  /\_/\ ✓ ]], [[ ( ^.^ )  ]], [[  (")(")  ]] },
    { [[  /\_/\ ✓ ]], [[ ( ^o^ )  ]], [[  (")(")  ]] },
  },
  error = {
    { [[  /\_/\ x ]], [[ ( x.x )  ]], [[  (")(")  ]] },
    { [[  /\_/\ x ]], [[ ( x_x )  ]], [[  (")(")  ]] },
  },
  idle = {
    { [[  /\_/\   ]], [[ ( -.- )  ]], [[  (")(")  ]] },
    { [[  /\_/\ z ]], [[ ( -.- )  ]], [[  (")(")  ]] },
  },
  seen = {
    { [[  /\_/\   ]], [[ ( -.- )  ]], [[  (")(")  ]] },
    { [[  /\_/\ z ]], [[ ( -.- )  ]], [[  (")(")  ]] },
  },
}
local CW, CH = 18, 6 -- 一只猫占的格子：3 行猫 + 名字 + 在哪 + 1 行空

-- 让每只猫的动作错开，不整齐划一
local function phase(id)
  local n = 0
  for i = #id - 5, #id do n = n + (id:byte(i) or 0) end
  return n
end

-- ---------- 选中 ----------

local function locate(self)
  local list, at = model.list, nil
  for i, a in ipairs(list) do
    if a.id == self.state.id then at = i end
  end
  at = at or math.max(1, math.min(self.state.index or 1, #list))
  self.state.index, self.state.id = at, list[at] and list[at].id
  return at
end

local function selected(self)
  return model.list[locate(self)]
end

local function follow(self)
  for _, peek in pairs(model.peeks) do
    if peek.cache.follow then peek.cache.follow(peek) end
  end
end

local function select(self, a)
  self.state.id = a.id
  locate(self)
  self:redraw()
  follow(self)
end

-- ---------- 画面 ----------

local function header()
  local n = { 0, 0, 0, 0, 0 }
  for _, a in ipairs(model.list) do n[a.rank] = n[a.rank] + 1 end
  local parts = { { NAME, S.bold }, { "  " } }
  local function add(count, word, st)
    if count == 0 then return end
    if #parts > 2 then parts[#parts + 1] = { " · ", S.dim } end
    parts[#parts + 1] = { count .. " " .. word, st }
  end
  add(n[1], n[1] == 1 and "needs you" or "need you", S.blocked)
  add(n[2], "failed", S.error)
  add(n[3], "to review", S.done)
  add(n[4], "working", S.working)
  add(n[5], "resting", S.idle)
  if #model.list == 0 then parts[#parts + 1] = { model.scanned and "no agents" or "looking…", S.dim } end
  for _, feature in ipairs(model.features) do
    if feature.header then
      local ok, text, st = pcall(feature.header)
      if ok and text then
        parts[#parts + 1] = { " · ", S.dim }
        parts[#parts + 1] = { text, st or S.dim }
      end
    end
  end
  return parts
end

-- 猫右边的小记号，各功能模块各给一个
local function badges(self, a)
  local spans = {}
  for _, feature in ipairs(model.features) do
    if feature.badge then
      local ok, text, st = pcall(feature.badge, a, self)
      if ok and text then spans[#spans + 1] = (st or S.plain)(text) end
    end
  end
  return spans
end

local function draw_pet(self, f, x, y, a, is_selected, tick)
  local look = U.look(a)
  local frames, st = SPRITES[look], S[look]
  -- 干活的每拍换一帧；其他的隔几拍动一下
  local beat = tick + phase(a.id)
  local frame = look == "working" and frames[beat % 2 + 1] or frames[(beat % 6 == 0) and 2 or 1]
  local mark = a.kind == "question" and "?" or "!"
  for i, row in ipairs(frame) do
    f:print(x, y + i - 1, st((row:gsub("M", mark))))
  end
  local b = badges(self, a)
  if #b > 0 then f:print(x + 11, y + 1, unpack(b)) end
  f:print(x, y + 3, (is_selected and S.selected or S.bold)(pad(" " .. U.name(a), CW - 1)))
  -- 会话名太长就截它，标签页序号和时间留着
  local age = look ~= "idle" and look ~= "seen" and " " .. U.ago(a.since) or ""
  local where = fit(a.session, CW - 2 - width(a.tab) - width(age)) .. a.tab
  f:print(x, y + 4, st(pad(" " .. where .. age, CW - 1)))
end

-- 最后一行：选中那只的详情
local function detail(self, a, at)
  local parts = { { at .. "/" .. #model.list .. " ", S.dim }, { U.name(a), S.bold },
    { " · " .. U.where(a) .. " · " .. a.app .. " · " .. U.word(a), S.dim } }
  if a.msg ~= "" then parts[#parts + 1] = { " · " .. a.msg, S.dim } end
  for _, feature in ipairs(model.features) do
    if feature.describe then
      local ok, text, st = pcall(feature.describe, a, self)
      if ok and text then
        parts[#parts + 1] = { " · ", S.dim }
        parts[#parts + 1] = { text, st or S.dim }
      end
    end
  end
  return parts
end

local HINTS = {
  { key = "space", label = "next" }, { key = "enter", label = "go" }, { key = "v", label = "peek" },
  { key = "i", label = "reply" }, { key = "s", label = "seen" }, { key = "?", label = "keys" }, { key = "q", label = "close" },
}

-- 按键列表：从所有带按键的方法里生成，所以功能模块加的也在里面
local function draw_help(self, f)
  local rows = { { "arrows / h j k l", "Move" }, { "q", "Close" } }
  for _, m in ipairs(self.cache.help or {}) do rows[#rows + 1] = m end
  U.line(f, 1, { { NAME .. " keys", S.bold }, { "   ? or esc closes this", S.dim } })
  local per = math.max(1, f.height - 2)
  local cols = math.ceil(#rows / per)
  local cw = math.max(20, math.floor(f.width / math.max(1, cols)))
  for i, row in ipairs(rows) do
    local col, y = math.floor((i - 1) / per), 3 + (i - 1) % per
    if y <= f.height and col * cw < f.width then
      f:print(1 + col * cw, y, S.bold(pad(" " .. row[1], 18)), S.plain(fit(row[2], cw - 19)))
    end
  end
end

local function draw(self, f)
  local w, h = f.width, f.height
  local c = self.cache
  c.grid = nil
  if w < 12 or h < 2 then return end
  if c.helping then return draw_help(self, f) end
  U.line(f, 1, header())
  if model.error then U.line(f, 2, { { model.error, S.error } }) end

  local list = model.list
  local cols = math.max(1, math.floor(w / CW))
  -- 第 1 行标题，最后两行是详情和提示；猫之间隔一行，最后一排不用
  local room = math.floor((h - 2) / CH)
  if #list > 0 and room >= 1 then
    local at = locate(self)
    local row = math.floor((at - 1) / cols)
    local top = math.max(0, math.min(c.top or 0, row), row - room + 1)
    -- list 记下画的是哪一份：点的时候按画出来的那份找，这中间重排了也不会点到别的猫
    c.top, c.grid = top, { cols = cols, y = 2, room = room, top = top, list = list }
    local tick = c.tick or 0
    for i = top * cols + 1, math.min(#list, (top + room) * cols) do
      local col, r = (i - 1) % cols, math.floor((i - 1) / cols) - top
      draw_pet(self, f, 1 + col * CW, 2 + r * CH, list[i], i == at, tick)
    end
    local parts = detail(self, list[at], at)
    local more = #list - (top + room) * cols
    if more > 0 then table.insert(parts, 1, { "+" .. more .. " below · ", S.dim }) end
    U.line(f, h - 1, parts)
  elseif #list > 0 and h >= 3 then
    -- 矮到画不下猫：至少说出选中的是谁，按键作用在谁身上要看得见
    local at = locate(self)
    U.line(f, h - 1, detail(self, list[at], at))
  end
  local last = f:row(h)
  c.hints = nil
  if c.msg then
    U.line(f, h, { { c.msg, c.msg_bad and S.error or S.bold } })
  else
    c.hints = last:hints(HINTS)
  end
end

-- ---------- 操作 ----------

local function move(self, dx, dy)
  local g, list = self.cache.grid, model.list
  if not g or #list == 0 then return end
  local at = locate(self)
  local to = at + dx + dy * g.cols
  if dx ~= 0 and math.floor((to - 1) / g.cols) ~= math.floor((at - 1) / g.cols) then return end -- 左右不换行
  if to < 1 or to > #list then
    if dy <= 0 then return end
    to = #list -- 最后一行没填满时，往下落到最后一只
    if math.floor((to - 1) / g.cols) == math.floor((at - 1) / g.cols) then return end
  end
  select(self, list[to])
end

local function by(dx, dy) return function(self) move(self, dx, dy) end end

local function go(self, a)
  if not a then return { ok = false, error = "no such agent" } end
  select(self, a)
  local ok, err = act.jump(self, a)
  if not ok then act.say(self, err, true) end
  return { ok = ok or false, error = err }
end

-- 队列里的下一个：从选中的往后找，到头了从最前面再来
local function next_in_queue(self)
  local queue = model.queue()
  if #queue == 0 then
    act.say(self, "Nothing is waiting for you")
    return { ok = false, error = "the queue is empty" }
  end
  local at = 0
  for i, a in ipairs(queue) do
    if a.id == self.state.id then at = i end
  end
  local a = queue[at % #queue + 1]
  select(self, a)
  return { ok = true, id = a.id }
end

local function reply(self, args)
  return act.reply(self, selected(self), args.text)
end

-- 预览窗格：没开就开一个，开了就关。宠物栏是一长条时开在右边，否则开在下面
local function peek(self)
  for id, p in pairs(model.peeks) do
    if p.options.bar == self.id then
      p:close()
      return { ok = true, open = false }
    end
  end
  local session_id = rex.block(self.id).session_id
  local c = self.cache
  local wide = (c.w or 80) >= 2.5 * (c.h or 24) and (c.w or 80) >= 120
  local r, err = rex.call("session.new_split", {
    session_id = session_id, anchor_id = self.id, side = "after", focus = false,
    direction = wide and "horizontal" or "vertical", ratio = 0.5,
    layout = { block = { flavor = PEEK, options = { bar = self.id } } },
  })
  if not r then
    act.say(self, "Could not open the preview: " .. act.text(err), true)
    return { ok = false, error = act.text(err) }
  end
  local id = r.block_ids and r.block_ids[1]
  -- 新窗格算在插件这条连接名下，放掉，否则别的 app 给它定不了尺寸
  if id then rex.call("session.disown_block", { session_id = session_id, block_ids = { id } }) end
  return { ok = true, open = true, id = id }
end

local function mouse(self, ev)
  local c = self.cache
  if c.helping then
    if ev.kind == "press" then c.helping = nil self:redraw() end
    return
  end
  if ev.kind == "press" and ev.button == "left" and c.hints and ev.y == c.h then
    local key = c.hints:at(ev.x, ev.y)
    local handler = key and c.by_key and c.by_key[key]
    if handler then return handler(self) end
  end
  local g = c.grid
  if not g then return end
  if ev.kind == "wheel" then return move(self, 0, (ev.dy or 0) > 0 and 1 or -1) end
  if ev.kind ~= "press" or ev.button ~= "left" then return end
  local col, row = math.floor((ev.x - 1) / CW), math.floor((ev.y - g.y) / CH)
  if ev.y < g.y or col >= g.cols or row >= g.room then return end
  local a = g.list[(g.top + row) * g.cols + col + 1]
  if a and model.by_id[a.id] == a then go(self, a) end
end

-- ---------- 窗格类型 ----------

local B = { selected = selected, select = select, go = go, next = next_in_queue }

-- 功能模块的 methods 和这里的合在一起。带按键的方法都要有 title，Rex 才收
function B.register()
  local methods = {
    pets = {
      description = "List the agents the bar shows, most urgent first",
      run = function()
        local out = {}
        for _, a in ipairs(model.list) do
          out[#out + 1] = {
            id = a.id, session_id = a.session_id, window_id = a.window_id, session = a.session, tab = a.tab,
            state = a.state, kind = a.kind, app = a.app, msg = a.msg, since = a.since, seen = a.seen or false,
            rank = a.rank, name = U.name(a), title = a.title, cwd = a.cwd,
          }
        end
        return { pets = out, error = model.error }
      end,
    },
    go = {
      title = "Go to Agent", keys = "enter", args = { id = "string?" },
      description = "Go to an agent's pane and mark its result reviewed. Without id, the selected agent.",
      run = function(self, args) return go(self, args.id and model.by_id[args.id] or not args.id and selected(self)) end,
    },
    next = {
      title = "Next Waiting Agent", keys = "space",
      description = "Select the next agent that needs you or has a result to review, longest wait first",
      run = function(self) return next_in_queue(self) end,
    },
    seen = {
      title = "Mark Reviewed", keys = "s",
      description = "Mark the selected agent's result reviewed, or not reviewed if it already is",
      run = function(self)
        local a = selected(self)
        if not a then return { ok = false, error = "no agent selected" } end
        if a.state ~= "done" and a.state ~= "error" then
          act.say(self, "Only a finished or failed agent can be marked reviewed")
          return { ok = false, error = "not finished" }
        end
        model.set_seen(a, not a.seen)
        return { ok = true, seen = a.seen }
      end,
    },
    reply = {
      title = "Reply to Agent", keys = "i", args = { text = "string?" },
      description = "Type a line and submit it to the selected agent. Without text, asks for it.",
      run = reply,
    },
    peek = {
      title = "Toggle Preview", keys = "v",
      description = "Open or close a pane that shows the selected agent's latest output",
      run = peek,
    },
    rescan = {
      title = "Rescan Agents", keys = "r",
      description = "Look for agents again now",
      run = function() model.scan_soon() return { ok = true } end,
    },
    help = {
      title = "Show Keys", keys = "?",
      description = "Show or hide the list of keys",
      run = function(self)
        self.cache.helping = not self.cache.helping or nil
        self:redraw()
        return { ok = true }
      end,
    },
  }
  for _, feature in ipairs(model.features) do
    for name, m in pairs(feature.methods or {}) do methods[name] = m end
  end

  -- 给按键列表和底部提示用
  local help, by_key = {}, {}
  local names = {}
  for name in pairs(methods) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local m = methods[name]
    local keys = type(m.keys) == "table" and m.keys or { m.keys }
    for _, k in ipairs(keys) do
      local key = type(k) == "table" and k.key or k
      local title, args = type(k) == "table" and k.title or m.title, type(k) == "table" and k.args or {}
      help[#help + 1] = { key, title }
      by_key[key] = function(self) return m.run(self, args) end
    end
  end
  by_key.q = function(self) self:close() end

  rex.block_type {
    name = "felix.pets.bar",
    title = NAME,
    description = "One cat per agent, the ones that need you first. It runs while the agent works, waves when it needs you, and sleeps when idle. Click one to go to its pane.",
    create = function(self)
      model.bars[self.id] = self
      self.cache.help, self.cache.by_key = help, by_key
      self:set_title(NAME)
      self:every(0.5, function()
        self.cache.tick = (self.cache.tick or 0) + 1
        self:redraw()
      end)
      model.scan_soon()
    end,
    close = function(self) model.bars[self.id] = nil end,
    draw = U.safe(function(self, f)
      self.cache.w, self.cache.h = f.width, f.height
      draw(self, f)
    end),
    on = { mouse = mouse },
    keys = {
      h = by(-1, 0), left = by(-1, 0), l = by(1, 0), right = by(1, 0),
      k = by(0, -1), up = by(0, -1), j = by(0, 1), down = by(0, 1),
      esc = function(self)
        self.cache.helping = nil
        self:redraw()
      end,
      q = function(self) self:close() end,
    },
    methods = methods,
  }
end

-- 窗格标题上显示有几个在等你
function B.titles()
  local waiting = 0
  for _, a in ipairs(model.list) do
    if a.rank <= 2 then waiting = waiting + 1 end
  end
  for _, bar in pairs(model.bars) do
    bar:set_title(NAME .. (waiting > 0 and " ● " .. waiting or ""))
  end
end

return B
