-- Agent 宠物栏：Rex 原生窗格（block plugin）。每个报告了状态（OSC 7501）的终端一只小猫：
-- 干活时原地跑，卡住等你时招手，做完了举着 ✓，出错了翻白眼，闲着睡觉。点一只（或选中后回车）跳到它的窗格。
-- ~/.config/rex/agent_pets.lua 是指向本文件的软链，声明写在 ~/.config/rex/init.lua。
-- 打开：rex block new felix.pets.bar；改完后生效：rex api call server.plugin_restart '{"name":"agent_pets"}'
-- Rex 文档还没写 block plugin 怎么编写，rex.block_type / rex.tui / self:* 是在 1.1.0-preview.4 上实测出来的；
-- 升级 Rex 后先跑同目录的 test.sh（起一个隔离的 Rex server，不碰正在用的）。
-- 两个坑：窗格要等某个 app 给了尺寸才开始画；增删 methods 后，已经开着的窗格还是旧的方法表，要关掉重开。

local TERMINAL = "com.superlogical.terminal"
local NAME = "Agent Pets"
local SCAN_EVERY = 2 -- 秒。只在有宠物栏开着时扫

local function style(t) return rex.tui.style(t) end
local S = {
  plain = style {},
  bold = style { bold = true },
  dim = style { dim = true },
  selected = style { reverse = true },
  working = style { fg = "green" },
  blocked = style { fg = "yellow", bold = true },
  done = style { fg = "cyan" },
  error = style { fg = "red", bold = true },
  idle = style { dim = true },
}

-- 越靠前越需要你
local ORDER = { blocked = 1, error = 2, done = 3, working = 4, idle = 5 }
local STATES = { "blocked", "error", "done", "working", "idle" }
local WORD = { blocked = "needs you", error = "failed", done = "done", working = "working", idle = "idle" }

-- 每个状态两帧，每帧三行、每行 10 格。{mark} 换成这只猫头顶的记号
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
}
local CW, CH = 14, 6 -- 一只猫占的格子：3 行猫 + 名字 + 状态 + 1 行空

-- 所有宠物栏共用一份数据；选中项各自记在 self.state，Rex 重启后还在
local pets, scan_error, scanned = {}, nil, false
local open_blocks = {}

-- ---------- 小工具 ----------

local width = rex.text.width

local function fit(text, w)
  if w <= 0 then return "" end
  return width(text) <= w and text or rex.text.truncate(text, w, "…")
end

local function pad(text, w)
  text = fit(text, w)
  return text .. string.rep(" ", w - width(text))
end

local function redraw_all()
  for _, b in pairs(open_blocks) do b:redraw() end
end

-- "2026-12-24T13:55:00.62+08:00" -> 秒。server 用本机时区写，所以按本地时间算
local function when(iso)
  local y, mo, d, h, mi, s = tostring(iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  return y and os.time { year = y, month = mo, day = d, hour = h, min = mi, sec = s } or nil
end

local function ago(t)
  if not t then return "" end
  local n = math.max(0, os.time() - t)
  if n < 60 then return n .. "s" end
  if n < 3600 then return math.floor(n / 60) .. "m" end
  if n < 86400 then return math.floor(n / 3600) .. "h" end
  return math.floor(n / 86400) .. "d"
end

-- 让每只猫的动作错开，不整齐划一
local function phase(id)
  local n = 0
  for i = #id - 5, #id do n = n + (id:byte(i) or 0) end
  return n
end

-- ---------- 数据 ----------

-- 一个终端可以报多条记录（一个 agent 带几个 worker），取最需要你的那条
local function worst(records)
  local best
  for _, r in ipairs(records or {}) do
    if ORDER[r.state] and (not best or ORDER[r.state] < ORDER[best.state]) then best = r end
  end
  return best
end

local function scan()
  if not next(open_blocks) then return end
  local all, err = rex.call("session.list", {})
  if not all then
    scan_error = "Could not list sessions: " .. tostring(err)
    return redraw_all()
  end
  local found, homes = {}, {}
  for _, s in ipairs(all.sessions or {}) do
    local view = rex.call("session.view", { session_id = s.session_id })
    local tabs = {}
    for i, win in ipairs(view and view.windows or {}) do tabs[win.window_id] = i end
    local list = rex.call("session.list_blocks", { session_id = s.session_id })
    for _, b in ipairs(list and list.blocks or {}) do
      if open_blocks[b.block_id] then homes[b.block_id] = { session_id = s.session_id, owner = b.owner } end
      if b.creator_name == TERMINAL and b.window_id then
        local st = rex.call("block.method", { session_id = s.session_id, block_id = b.block_id, method = "program_status" })
        local r = worst(st and st.records)
        if r then
          found[#found + 1] = {
            id = b.block_id, session_id = s.session_id, window_id = b.window_id,
            session = s.label or "?", tab = tabs[b.window_id] and "·" .. tabs[b.window_id] or "",
            state = r.state, kind = r.kind, app = r.effective_app or r.app or "", msg = r.msg or "",
            since = when(r.updated_at), phase = phase(b.block_id),
          }
        end
      end
    end
  end
  table.sort(found, function(a, b)
    if ORDER[a.state] ~= ORDER[b.state] then return ORDER[a.state] < ORDER[b.state] end
    if a.session ~= b.session then return a.session < b.session end
    if a.tab ~= b.tab then return a.tab < b.tab end
    return a.id < b.id
  end)
  pets, scan_error, scanned = found, nil, true
  local waiting = 0
  for _, p in ipairs(pets) do
    if p.state == "blocked" or p.state == "error" then waiting = waiting + 1 end
  end
  for id, b in pairs(open_blocks) do
    b.cache.home = homes[id] or b.cache.home
    b:set_title(NAME .. (waiting > 0 and " ● " .. waiting or ""))
  end
  redraw_all()
end

rex.every(SCAN_EVERY, scan)

-- ---------- 画面 ----------

local function locate(self)
  local at
  for i, p in ipairs(pets) do
    if p.id == self.state.id then at = i end
  end
  at = at or math.max(1, math.min(self.state.index or 1, #pets))
  self.state.index, self.state.id = at, pets[at] and pets[at].id
  return at
end

local function line(f, y, w, parts)
  local used, spans = 0, {}
  for _, p in ipairs(parts) do
    local text = fit(p[1], w - used)
    used = used + width(text)
    spans[#spans + 1] = (p[2] or S.plain)(text)
  end
  spans[#spans + 1] = S.plain(string.rep(" ", w - used))
  f:print(1, y, unpack(spans))
end

local function counts()
  local n, parts = {}, {}
  for _, p in ipairs(pets) do n[p.state] = (n[p.state] or 0) + 1 end
  for _, state in ipairs(STATES) do
    if n[state] then
      if #parts > 0 then parts[#parts + 1] = { " · ", S.dim } end
      parts[#parts + 1] = { n[state] .. " " .. WORD[state], S[state] }
    end
  end
  return parts
end

local function mark(p)
  return p.kind == "question" and "?" or "!"
end

local function draw_pet(f, x, y, p, selected, tick)
  local frames = SPRITES[p.state]
  -- 干活的每拍换一帧；其他的隔几拍动一下
  local beat = tick + p.phase
  local frame = p.state == "working" and frames[beat % 2 + 1] or frames[(beat % 6 == 0) and 2 or 1]
  local st = S[p.state]
  for i, row in ipairs(frame) do
    f:print(x, y + i - 1, st((row:gsub("M", mark(p)))))
  end
  local age = ago(p.since)
  local status = WORD[p.state] .. (age ~= "" and p.state ~= "idle" and " " .. age or "")
  -- 名字是「会话·第几个标签页」，会话名太长就截它，标签页序号留着
  local name = fit(p.session, CW - 2 - width(p.tab)) .. p.tab
  f:print(x, y + 3, (selected and S.selected or S.bold)(pad(" " .. name, CW - 1)))
  f:print(x, y + 4, st(pad(" " .. status, CW - 1)))
end

local function draw(self, f)
  local w, h = f.width, f.height
  local c = self.cache
  c.grid = nil
  if w < 12 or h < 2 then return end
  local tick = c.tick or 0

  local head = counts()
  if #head == 0 then head = { { scanned and "no agents" or "looking…", S.dim } } end
  local parts = { { NAME, S.bold }, { "  " } }
  for _, p in ipairs(head) do parts[#parts + 1] = p end
  line(f, 1, w, parts)
  if scan_error then line(f, 2, w, { { scan_error, S.error } }) end

  local cols = math.max(1, math.floor(w / CW))
  local room = math.floor((h - 2) / CH) -- 第 1 行标题、第 2 行空；最后一排猫下面的空行让给提示
  if #pets == 0 or room < 1 then return end
  local at = locate(self)
  local row = math.floor((at - 1) / cols)
  local top = math.max(0, math.min(c.top or 0, row), row - room + 1)
  c.top, c.grid = top, { cols = cols, y = 3, room = room }
  for i = top * cols + 1, math.min(#pets, (top + room) * cols) do
    local col, r = (i - 1) % cols, math.floor((i - 1) / cols) - top
    draw_pet(f, 1 + col * CW, 3 + r * CH, pets[i], i == at, tick)
  end

  local p = pets[at]
  local more = math.max(0, #pets - (top + room) * cols)
  local foot
  if c.msg then
    foot = { { c.msg, S.error } }
  else
    foot = { { at .. "/" .. #pets .. " ", S.dim }, { p.session .. p.tab, S.bold }, { " " .. p.app .. " · " .. WORD[p.state], S.dim } }
    if p.msg ~= "" then foot[#foot + 1] = { " · " .. p.msg, S.dim } end
    if more > 0 then table.insert(foot, 1, { "+" .. more .. " below · ", S.dim }) end
  end
  line(f, h, w, foot)
end

-- ---------- 操作 ----------

local function say(self, msg)
  self.cache.msg = msg
  self:redraw()
  local n = (self.cache.msg_n or 0) + 1
  self.cache.msg_n = n
  self:after(6, function()
    if self.cache.msg_n == n then self.cache.msg = nil self:redraw() end
  end)
end

local function text(err)
  return tostring(type(err) == "table" and err.message or err)
end

-- 跳到这只猫的窗格：先让它在自己的会话里成为焦点，再让点它的那个 Rex app 切到那个会话和标签页
local function jump(self)
  local p = pets[locate(self)]
  if not p then return end
  local _, err = rex.call("session.focus_block", { session_id = p.session_id, block_id = p.id })
  if err then return say(self, "Could not focus it: " .. text(err)) end
  -- 按键和鼠标事件里没有是哪个 app 发的，所以让宠物栏的 owner（正在给它定尺寸的那个 app）去切
  local client = (self.cache.home or {}).owner
  if client then
    _, err = rex.call("client.perform", {
      client_id = client, action = "session.select", timeout_ms = 3000,
      args = { session_id = p.session_id, window_id = p.window_id },
    })
    if err then say(self, "Focused it, but the app did not switch: " .. text(err)) end
  end
end

local function move(self, dx, dy)
  local g = self.cache.grid
  if not g or #pets == 0 then return end
  local at = locate(self)
  local to = at + dx + dy * g.cols
  if dx ~= 0 and math.floor((to - 1) / g.cols) ~= math.floor((at - 1) / g.cols) then return end -- 左右不换行
  if to < 1 or to > #pets then
    if dy <= 0 then return end
    to = #pets -- 最后一行没填满时，往下落到最后一只
    if math.floor((to - 1) / g.cols) == math.floor((at - 1) / g.cols) then return end
  end
  self.state.index, self.state.id = to, pets[to].id
  self:redraw()
end

local function by(dx, dy) return function(self) move(self, dx, dy) end end

local function mouse(self, ev)
  local g = self.cache.grid
  if not g then return end
  if ev.kind == "wheel" then
    return move(self, 0, (ev.dy or 0) > 0 and 1 or -1)
  end
  if ev.kind ~= "press" or ev.button ~= "left" then return end
  local col, row = math.floor((ev.x - 1) / CW), math.floor((ev.y - g.y) / CH)
  if ev.y < g.y or col >= g.cols or row >= g.room then return end
  local i = (self.cache.top + row) * g.cols + col + 1
  if not pets[i] then return end
  self.state.index, self.state.id = i, pets[i].id
  self:redraw()
  jump(self)
end

rex.block_type {
  name = "felix.pets.bar",
  title = NAME,
  description = "One cat per agent: it runs while the agent works, waves when it needs you, and sleeps when idle. Click one to go to its pane.",
  create = function(self)
    open_blocks[self.id] = self
    self:set_title(NAME)
    self:every(0.5, function()
      self.cache.tick = (self.cache.tick or 0) + 1
      self:redraw()
    end)
    rex.after(0, scan)
  end,
  close = function(self) open_blocks[self.id] = nil end,
  draw = draw,
  on = { mouse = mouse },
  keys = {
    enter = jump,
    h = by(-1, 0), left = by(-1, 0), l = by(1, 0), right = by(1, 0),
    k = by(0, -1), up = by(0, -1), j = by(0, 1), down = by(0, 1),
    r = function() rex.after(0, scan) end,
    q = function(self) self:close() end,
  },
  methods = {
    pets = {
      description = "List the agents the bar shows, most urgent first",
      run = function() return { pets = pets, error = scan_error } end,
    },
    go = {
      description = "Select the cat of a terminal and go to its pane, as a click does",
      args = { id = "string" },
      run = function(self, args)
        for i, p in ipairs(pets) do
          if p.id == args.id then
            self.state.index, self.state.id = i, p.id
            self:redraw()
            jump(self)
            return { ok = true }
          end
        end
        return { ok = false, error = "no cat for that block" }
      end,
    },
  },
}
