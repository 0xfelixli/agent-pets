-- 把猫和任务绑起来。三个来源，前面的优先：
--   1. 你自己起的名字，或者用宠物栏新开 agent 时填的任务（存在 model.store.tasks，跟着终端走）
--   2. 外面的派发记录和待办清单（可选，只读）：settings.workers 说哪个终端在做哪件事，settings.board 说那件事是什么
--   3. 都没有就不管，名字退回终端标题
-- 设了 settings.agents 时，把「哪条待办的 agent 现在什么状态」写到那个文件，给待办清单那边读。

local model = require("agent_pets.model")
local act = require("agent_pets.act")
local bar = require("agent_pets.bar")
local U = require("agent_pets.ui")

local settings = rex.settings or {}
local own = model.store.tasks -- block id -> { text, link }
local outside = {}            -- block id -> { id, text, link, urgent }，每次扫描重算

local function task_of(a)
  return own[a.id] or outside[a.id]
end

-- ---------- 外面的文件 ----------

-- 读一个 JSON 文件。大小和修改时间都没变就用上次的；读不了只在它变成读不了的那一次记日志
local function loader(path)
  local seen, data
  return function()
    if not path then return nil end
    local st = rex.fs.exists(path) and rex.fs.stat(path)
    local sig = st and (st.size .. ":" .. st.mtime) or "missing"
    if sig == seen then return data end
    seen, data = sig, nil
    local file = st and io.open(path)
    local text = file and file:read("*a")
    if file then file:close() end
    local ok, decoded = pcall(rex.json.decode, text or "")
    if ok and type(decoded) == "table" then
      data = decoded
    else
      rex.log("warn", "agent_pets: cannot read " .. path .. (st and ": not JSON" or ": not found"))
    end
    return data
  end
end

local load_workers, load_board = loader(settings.workers), loader(settings.board)

-- 清单里的事按「频道:线程」找。条目的 id 不一定是这个形式，所以用 slack 那一段拼
local function board_items(board)
  local items = {}
  for _, section in ipairs { "todo", "listing", "skipped" } do
    for _, item in ipairs(board and board.sections and board.sections[section] or {}) do
      local s = item.slack
      if type(s) == "table" and s.channel and s.thread_ts then items[s.channel .. ":" .. s.thread_ts] = item end
    end
  end
  return items
end

-- 派发记录里记的终端可能是空的或者已经换了（worker 恢复后是新的终端），这时按标签页的名字认，只在派发用的那个会话里认
local function join(agents)
  outside = {}
  local workers = load_workers()
  if not workers then return end
  local items = board_items(load_board())
  local session = type(workers._meta) == "table" and workers._meta.rex_session
  local by_block, by_label = {}, {}
  for key, w in pairs(workers) do
    if key ~= "_meta" and type(w) == "table" then
      if w.block and model.by_id[w.block] then
        by_block[w.block] = key
      elseif w.name and w.name ~= "" then
        by_label[w.name:sub(1, 40)] = key
      end
    end
  end
  for _, a in ipairs(agents) do
    local key = by_block[a.id] or (a.session_id == session and by_label[a.window_label])
    if key then
      local item = items[key]
      outside[a.id] = item and { id = item.id, text = item.action, link = item.link, urgent = item.urgent }
        or { text = workers[key].name }
    end
  end
end

-- ---------- 给待办清单那边的报告 ----------

local reported, reporting

-- 待办 id -> 它的 agent 现在怎样。一条待办有几个 agent 时取排在前面的（更需要你的）那个
local function report()
  local out, lines = {}, {}
  for _, a in ipairs(model.list) do
    local t = outside[a.id]
    if t and t.id and not out[t.id] then
      out[t.id] = { state = a.state, block = a.id, session_id = a.session_id, at = a.since }
      lines[#lines + 1] = t.id .. "|" .. a.state .. "|" .. a.id .. "|" .. tostring(a.since)
    end
  end
  table.sort(lines)
  return out, table.concat(lines, "\n")
end

-- 内容变了才写；半秒内的变化合成一次；先写临时文件再改名
local function write_report()
  local path = settings.agents
  if not path or reporting then return end
  local _, sig = report()
  if sig == reported then return end
  reporting = true
  rex.after(0.5, function()
    reporting = false
    local out, now = report()
    rex.fs.mkdir((path:gsub("/[^/]*$", "")))
    local tmp = path .. ".tmp"
    local file = io.open(tmp, "w")
    if not file then return rex.log("warn", "agent_pets: cannot write " .. tmp) end
    file:write(next(out) and rex.json.encode(out) or "{}")
    file:close()
    rex.exec({ "/bin/chmod", "600", tmp }, { timeout = 5 }) -- 里面有会话和终端的 id
    os.rename(tmp, path)
    reported = now
  end)
end

-- ---------- 操作 ----------

local function trim(text)
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function name_task(self, args)
  local a = bar.selected(self)
  if not a then return { ok = false, error = "no agent selected" } end
  local current = own[a.id]
  local text = args.text or self:input { title = "Task of " .. U.fit(U.where(a), 30), text = current and current.text or "" }
  if not text then return { ok = false, error = "cancelled" } end
  text = trim(text)
  if text == "" then
    own[a.id] = nil
    act.say(self, "Task name cleared")
  else
    own[a.id] = { text = text, link = args.link or current and current.link }
    act.say(self, "Named: " .. U.fit(text, 50))
  end
  model.save()
  model.changed()
  return { ok = true, task = own[a.id] and text or nil }
end

-- 新开一个 agent：命令是 settings.spawn（默认 claude），任务作为最后一个参数
local function spawn(self, args)
  local a = bar.selected(self)
  local task = args.task or self:input { title = "New agent: what should it do?" }
  task = task and trim(task) or ""
  if task == "" then return { ok = false, error = "cancelled" } end
  -- 目录不在了（比如选中的 agent 的 worktree 已经删掉）就不开：Rex 会悄悄改在家目录里跑，任务就做错地方了
  local dir = args.cwd or a and a.cwd or rex.fs.home_dir()
  local st = rex.fs.exists(dir) and rex.fs.stat(dir)
  if not st or (st.is_dir == false) then
    local msg = "The directory does not exist: " .. dir
    act.say(self, msg, true)
    return { ok = false, error = msg }
  end
  local argv = {}
  for _, word in ipairs(settings.spawn or { "claude" }) do argv[#argv + 1] = word end
  argv[#argv + 1] = task
  local session_id = rex.block(self.id).session_id
  local r, err = rex.call("session.new_window", {
    session_id = session_id, focus = false, window_label = U.fit(task, 40),
    layout = { block = { flavor = "com.superlogical.terminal.shell", options = {
      command = argv, cwd = dir,
    } } },
  })
  local id = r and r.block_ids and r.block_ids[1]
  if not id then
    act.say(self, "Could not start the agent: " .. act.text(err), true)
    return { ok = false, error = act.text(err) }
  end
  -- 新终端算在插件这条连接名下，放掉，否则别的 app 给它定不了尺寸，程序也就不会开始跑
  rex.call("session.disown_block", { session_id = session_id, block_ids = { id } })
  own[id] = { text = task }
  model.save()
  model.scan_soon()
  act.say(self, "Started an agent in a new tab: " .. U.fit(task, 50))
  return { ok = true, id = id }
end

local function open_link(self)
  local a = bar.selected(self)
  local t = a and task_of(a)
  local link = t and t.link
  if type(link) ~= "string" or not link:find("^https://") then
    act.say(self, "This agent's task has no link")
    return { ok = false, error = "no link" }
  end
  -- 放到定时器里跑，不挡按键。链接走参数传入，不拼进脚本；Rex server 自己的 PATH 里没有 rex，用登录 shell 的
  rex.after(0, function()
    local r, err = rex.exec({ "/bin/sh", "-c", 'rex open "$1" 2>/dev/null || open "$1"', "sh", link },
      { timeout = 15, env = { PATH = rex.exec.login_path() } })
    if not (r and r.ok) then act.say(self, "Could not open the link: " .. tostring(err or r.stderr), true) end
  end)
  act.say(self, "Opening the task link")
  return { ok = true }
end

return {
  name = function(a)
    local t = task_of(a)
    return t and t.text
  end,
  describe = function(a)
    local t = outside[a.id]
    if t and t.urgent then return "urgent", U.S.warn end
  end,
  on_scan = join,
  on_change = write_report,
  methods = {
    task = {
      title = "Name Task", keys = "t", args = { text = "string?", link = "string?" },
      description = "Name the task the selected agent works on. Without text, asks for it. Empty text clears the name. link is a URL that Open Task Link opens.",
      run = name_task,
    },
    spawn = {
      title = "New Agent", keys = "a", args = { task = "string?", cwd = "string?" },
      description = "Start a new agent on a task in a new tab of this session. Without task, asks for it. Without cwd, uses the selected agent's directory.",
      run = spawn,
    },
    link = {
      title = "Open Task Link", keys = "o",
      description = "Open the link of the selected agent's task in the browser",
      run = open_link,
    },
  },
}
