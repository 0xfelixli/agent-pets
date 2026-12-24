-- 数据：所有会话里报告了状态（OSC 7501）的终端，一份，所有窗格共用。
-- 状态变化靠事件即时更新；会话、标签页、标题、所在目录靠每 10 秒一次的全量扫描。
-- 没有窗格开着、也没有待触发的接力规则时，什么都不做。

local TERMINAL = "com.superlogical.terminal"
local SCAN_EVERY = 10

local M = {
  list = {},     -- 排好序的 agent，最需要你的在前
  by_id = {},    -- 终端 block id -> agent
  homes = {},    -- 我们自己的窗格 block id -> { session_id, owner }
  bars = {},     -- 开着的宠物栏 block id -> self
  peeks = {},    -- 开着的预览窗格 block id -> self
  features = {}, -- 功能模块，见 init.lua
  scanned = false,
  error = nil,
}

-- agent 的字段：
--   id, session_id, window_id   终端 block、它的会话、它的标签页
--   session, tab                会话名、"·3" 这样的标签页序号
--   window_label                标签页的名字
--   state, kind, app, msg       最需要你的那条状态记录
--   stamp                       那条记录的 updated_at 原文，用来判断「看过的是不是这一次的结果」
--   since                       进入当前状态的时间（秒）
--   title, cwd                  终端标题、前台进程所在目录
--   pid                         报这个状态的程序的进程号（见 read_process）
--   seen, rank                  排序时算出来的：这次结果看过没有、排第几档

-- ---------- 存盘 ----------

-- seen：block id -> 看过的那条记录的 stamp；tasks、chains 归各自的功能模块用
M.store = { seen = {}, tasks = {}, chains = {} }
local settings = rex.settings or {}
local path = settings.state or (rex.fs.home_dir() .. "/.local/state/agent-pets/state.json")

-- 只收形状对的内容：文件可能是手改过的或者别的程序写的，一个形状不对的条目不该让每次扫描都出错
local function strings(list)
  local out = {}
  for _, v in ipairs(type(list) == "table" and list or {}) do
    if type(v) == "string" then out[#out + 1] = v end
  end
  return out
end

local function load(saved)
  for id, stamp in pairs(type(saved.seen) == "table" and saved.seen or {}) do
    if type(id) == "string" and type(stamp) == "string" then M.store.seen[id] = stamp end
  end
  for id, t in pairs(type(saved.tasks) == "table" and saved.tasks or {}) do
    if type(id) == "string" and type(t) == "table" and type(t.text) == "string" then
      M.store.tasks[id] = { text = t.text, link = type(t.link) == "string" and t.link or nil }
    end
  end
  for _, c in ipairs(type(saved.chains) == "table" and saved.chains or {}) do
    local to = type(c) == "table" and strings(c.to) or {}
    if #to > 0 and type(c.from) == "string" and type(c.text) == "string" then
      M.store.chains[#M.store.chains + 1] = {
        from = c.from, to = to, text = c.text, pid = tonumber(c.pid), tries = tonumber(c.tries),
        ready = type(c.ready) == "string" and c.ready or nil, at = tonumber(c.at),
      }
    end
  end
end

do
  local text = rex.fs.exists(path) and rex.fs.read(path)
  local ok, saved = pcall(rex.json.decode, text or "")
  if ok and type(saved) == "table" then
    load(saved)
  elseif text and text ~= "" then
    -- 读不懂的文件不直接盖掉，留一份好让人看是怎么坏的
    os.rename(path, path .. ".unreadable")
    rex.log("warn", "agent_pets: " .. path .. " does not hold a saved state; moved it to " .. path .. ".unreadable and started empty")
  end
end

local saving, save_failed
-- 改了 M.store 之后调用。半秒内的多次改动合成一次写盘；先写临时文件再改名，读的人不会读到半个文件
function M.save()
  if saving then return end
  saving = true
  rex.after(0.5, function()
    saving = false
    rex.fs.mkdir((path:gsub("/[^/]*$", "")))
    local tmp = path .. ".tmp"
    local file = io.open(tmp, "w")
    if not file then return rex.log("warn", "agent_pets: cannot write " .. tmp) end
    local wrote = file:write(rex.json.encode(M.store))
    local closed = file:close()
    -- 没写全（比如盘满了）就不改名，原来那份好的留着
    if not wrote or not closed then return rex.log("warn", "agent_pets: could not finish writing " .. tmp) end
    rex.exec({ "/bin/chmod", "600", tmp }, { timeout = 5 }) -- 里面有任务的文字
    local renamed, why = os.rename(tmp, path)
    -- 存不了的话任务名和接力规则重启后就没了，要让人知道；只在开始失败的那一次说，免得刷屏
    if not renamed and not save_failed then rex.log("warn", "agent_pets: could not save " .. path .. ": " .. tostring(why)) end
    save_failed = not renamed
  end)
end

-- ---------- 功能模块的钩子 ----------

-- 依次调用每个功能模块的同名函数，一个出错不影响别的
function M.emit(hook, ...)
  for _, feature in ipairs(M.features) do
    if feature[hook] then
      local ok, err = pcall(feature[hook], ...)
      if not ok then rex.log("warn", "agent_pets: " .. hook .. ": " .. tostring(err)) end
    end
  end
end

-- 第一个给出值的功能模块说了算
function M.first(hook, ...)
  for _, feature in ipairs(M.features) do
    if feature[hook] then
      local ok, value, extra = pcall(feature[hook], ...)
      if ok and value ~= nil then return value, extra end
    end
  end
end

-- ---------- 排序 ----------

local STATE_RANK = { blocked = 1, error = 2, done = 3, working = 4, idle = 5 }

-- 1 等你回答，2 出错没看，3 做完没看，4 在干活，5 闲着或者已经看过
local function rank(a)
  if a.state == "blocked" then return 1 end
  if (a.state == "error" or a.state == "done") and not a.seen then return STATE_RANK[a.state] end
  return a.state == "working" and 4 or 5
end

local function tab_number(a) return tonumber((a.tab or ""):match("%d+")) or 0 end

function M.sort()
  local list = {}
  for _, a in pairs(M.by_id) do
    a.seen = (a.state == "done" or a.state == "error") and M.store.seen[a.id] == a.stamp
    a.rank = rank(a)
    list[#list + 1] = a
  end
  table.sort(list, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    -- 要你处理的：等得最久的在前。其余按位置排，不乱跳
    if a.rank <= 3 and (a.since or 0) ~= (b.since or 0) then return (a.since or 0) < (b.since or 0) end
    if a.session ~= b.session then return a.session < b.session end
    if tab_number(a) ~= tab_number(b) then return tab_number(a) < tab_number(b) end
    return a.id < b.id
  end)
  M.list = list
end

-- 要你处理的那几个，等得最久的在前
function M.queue()
  local out = {}
  for _, a in ipairs(M.list) do
    if a.rank <= 3 then out[#out + 1] = a end
  end
  return out
end

function M.changed()
  M.sort()
  for _, bar in pairs(M.bars) do bar:redraw() end
  for _, peek in pairs(M.peeks) do peek:redraw() end
  M.emit("on_change")
end

-- 把这次的结果记成看过（或者取消）。等你回答的不能标：它还在等
function M.set_seen(a, seen)
  if a.state ~= "done" and a.state ~= "error" then return end
  M.store.seen[a.id] = seen and a.stamp or nil
  M.save()
  M.changed()
end

-- ---------- 读状态 ----------

local function method(a, name, args)
  return rex.call("block.method", { session_id = a.session_id, block_id = a.id, method = name, args = args })
end
M.method = method

-- 一个终端可以报多条记录（一个 agent 带几个 worker），合成一个状态：有在等你的算等你，有出错的算出错，
-- 还有在干活的就算在干活。「做完」排在「干活」后面：一个 worker 先做完不等于这个终端做完了，接力规则也靠这个不提前触发
local MERGE_RANK = { blocked = 1, error = 2, working = 3, done = 4, idle = 5 }
local function worst(records)
  local best
  for _, r in ipairs(records or {}) do
    if MERGE_RANK[r.state] and (not best or MERGE_RANK[r.state] < MERGE_RANK[best.state]) then best = r end
  end
  return best
end

-- 把记录写进 agent。状态变了就返回之前的状态（第一次见到返回 ""）
local function apply(a, r)
  local before = a.state
  a.kind, a.app, a.msg = r.kind, r.effective_app or r.app or "", r.msg or ""
  a.stamp = r.updated_at or ""
  if before ~= r.state then
    a.state = r.state
    -- 干活时记录会不停更新，所以「进入这个状态多久了」只在状态变化时记
    a.since = r.updated_at and rex.time.parse(r.updated_at) or os.time()
    return before or ""
  end
end

local function forget(id)
  M.by_id[id] = nil
end

-- 状态变化之后：告诉功能模块（接力规则靠它触发），再重画
local function transitioned(a, before)
  M.sort()
  if before ~= "" then M.emit("on_state", a, before) end
end

-- 读前台进程：它在哪个目录，以及它是谁。
-- pid 只在状态记录更新过之后才重新记：刚报过状态的程序一定还活着，所以这时的前台进程就是那个 agent。
-- 之后如果 agent 退出了却没清掉状态，前台换成了 shell，pid 对不上，act.ready 就不会往里发东西
local function read_process(a)
  local p = method(a, "process")
  local fg = p and p.foreground
  if not fg then return end
  a.cwd = fg.cwd or a.cwd
  if a.pid_stamp ~= a.stamp or not a.pid then a.pid, a.pid_stamp = fg.pid, a.stamp end
end

local function read_details(a)
  local t = method(a, "title")
  a.title = t and t.title or ""
  read_process(a)
end

-- ---------- 全量扫描 ----------

function M.active()
  return next(M.bars) ~= nil or next(M.peeks) ~= nil or #M.store.chains > 0
end

function M.scan()
  if not M.active() then return end
  local all, err = rex.call("session.list", {})
  if not all then
    M.error = "Could not list sessions: " .. tostring(err)
    return M.changed()
  end
  local found, changes = {}, {}
  local alive, complete = {}, true -- 还在的终端；有会话没列出来就不算数
  -- 扫描中途会让出去，这期间新记下的东西（比如刚开的 agent 的任务名）不在这次的终端清单里，不能当成「终端没了」清掉
  local known = {}
  for _, key in ipairs { "seen", "tasks" } do
    for id in pairs(M.store[key]) do known[id] = true end
  end
  for _, s in ipairs(all.sessions or {}) do
    local view = rex.call("session.view", { session_id = s.session_id })
    local tabs, labels = {}, {}
    for i, win in ipairs(view and view.windows or {}) do
      tabs[win.window_id], labels[win.window_id] = i, win.label
    end
    local blocks = rex.call("session.list_blocks", { session_id = s.session_id })
    complete = complete and blocks ~= nil
    for _, b in ipairs(blocks and blocks.blocks or {}) do
      alive[b.block_id] = true
      if M.bars[b.block_id] or M.peeks[b.block_id] then
        M.homes[b.block_id] = { session_id = s.session_id, owner = b.owner }
      end
      if b.creator_name == TERMINAL and b.window_id then
        local a = M.by_id[b.block_id] or { id = b.block_id }
        a.session_id, a.window_id = s.session_id, b.window_id
        a.session, a.tab = s.label or "?", tabs[b.window_id] and "·" .. tabs[b.window_id] or ""
        a.window_label = labels[b.window_id] or ""
        local status = method(a, "program_status")
        local r = worst(status and status.records)
        if r then
          local before = apply(a, r)
          if before then changes[#changes + 1] = { a, before } end
          read_details(a)
          found[a.id] = a
        elseif not status and M.by_id[a.id] then
          found[a.id] = a -- 这一次没读到不等于它没了，留着上次的
        end
      end
    end
  end
  M.by_id, M.error, M.scanned = found, nil, true
  M.terminals = complete and alive or M.terminals -- 所有还开着的窗格，给功能模块判断「终端还在不在」
  -- 终端关了，它的记号也不用留。只看终端在不在，不看它有没有状态：刚开的 agent 还没报状态，任务名要留着
  for _, key in ipairs { "seen", "tasks" } do
    for id in pairs(M.store[key]) do
      if complete and known[id] and not alive[id] then M.store[key][id] = nil M.save() end
    end
  end
  M.sort()
  for _, c in ipairs(changes) do transitioned(c[1], c[2]) end
  M.emit("on_scan", M.list)
  M.changed()
end

local pending
-- 很快扫一次；一阵事件只扫一次
function M.scan_soon()
  if pending then return end
  pending = true
  rex.after(0.3, function()
    pending = false
    M.scan()
  end)
end

rex.every(SCAN_EVERY, M.scan)

-- ---------- 事件 ----------

-- 一个终端的状态变了：只重读它。没见过的终端要知道它在哪个会话哪个标签页，所以扫一次
local function refresh(session_id, block_id)
  if not M.active() or not block_id then return end
  local a = M.by_id[block_id]
  if not a then return M.scan_soon() end
  a.session_id = session_id or a.session_id
  local status = method(a, "program_status")
  local r = worst(status and status.records)
  if not r then
    forget(block_id)
    return M.changed()
  end
  local before = apply(a, r)
  if before then
    read_process(a)
    transitioned(a, before)
  end
  M.changed()
end

rex.on("terminal.program_status_changed", function(ctx, ev) refresh(ev.session_id or ctx.session_id, ev.block_id or ctx.block_id) end)
rex.on("terminal.program_status_removed", function(ctx, ev) refresh(ev.session_id or ctx.session_id, ev.block_id or ctx.block_id) end)
-- 标题开头那个会转的符号不算标题变了：干活的 agent 一秒转好几次，每次都重排重画不值得
local function steady(title)
  local first, rest = (title or ""):match("^%s*(%S+)%s+(.*)$")
  return first and #first <= 4 and not first:find("%w") and rest or title or ""
end

rex.on("terminal.title_changed", function(ctx, ev)
  local a = M.by_id[ev.block_id or ctx.block_id]
  if a and M.active() then
    local before = a.title
    a.title = ev.title or ""
    if steady(before) ~= steady(a.title) then M.changed() end
  end
end)
rex.on("block_closed", function(ctx, ev)
  local id = ev.block_id or ctx.block_id
  if M.by_id[id] then
    forget(id)
    M.changed()
  end
end)

return M
