-- 冲突雷达：两个以上的 agent 同时在同一个 git 仓库（或同一个目录）里干活时标出来，它们可能互相覆盖改动。
-- 只看正在干活或等你回答的；闲着的、做完的、出错的不会再改东西，不算。

local model = require("agent_pets.model")
local act = require("agent_pets.act")
local bar = require("agent_pets.bar")
local U = require("agent_pets.ui")

local PER_SCAN = 4   -- 一次扫描最多查这么多个目录，剩下的下次再查，免得一次扫描拖太久
local RECHECK = 600  -- 查过的目录隔这么久（秒）再查一次：目录后来可能变成仓库，或者不再是
local ACTIVE = { working = true, blocked = true }
local HOME = rex.fs.home_dir()

-- 目录 -> 它所在的 git 工作区根目录；不在仓库里记 false；还没查过是 nil。checked 是各目录上次查的时间
local roots, checked = {}, {}
-- 有冲突的地方，和每个卷进去的 agent 属于哪一组
local groups, group_of = {}, {}

-- ---------- 在哪干活 ----------

-- 查一个目录的工作区根。同一个仓库的两个 worktree 根不同，所以天然算两个地方
-- 返回 false 表示超时了：这次扫描别再查别的，免得几个卡住的目录把插件拖住
local function resolve(dir)
  local r = rex.exec({ "git", "-C", dir, "rev-parse", "--show-toplevel" }, { timeout = 2 })
  if r and r.timed_out then return false end -- 没查出来，下次扫描再试
  checked[dir] = os.time()
  local root = r and r.ok and (r.stdout or ""):gsub("%s+$", "") or ""
  -- 不在仓库里，或者机器上没有 git：都按目录本身算
  roots[dir] = root ~= "" and root or false
end

-- 这个 agent 干活的地方。目录还没查过时不知道，先不算，免得标了又撤
local function place(a)
  local dir = a.cwd
  if not dir or roots[dir] == nil then return nil end
  if roots[dir] then return roots[dir] end
  -- 家目录和 / 下面什么都有，不是仓库根的话，两个 agent 都在那儿说明不了什么
  if dir == HOME or dir == "/" then return nil end
  return dir
end

local function regroup()
  local places = {}
  for _, a in ipairs(model.list) do
    local p = ACTIVE[a.state] and place(a)
    if p then
      places[p] = places[p] or {}
      table.insert(places[p], a)
    end
  end
  groups, group_of = {}, {}
  for p, agents in pairs(places) do
    if #agents >= 2 then
      local g = { place = p, agents = agents }
      groups[#groups + 1] = g
      for _, a in ipairs(agents) do group_of[a.id] = g end
    end
  end
  table.sort(groups, function(a, b) return a.place < b.place end)
end

-- 家目录缩成 ~；太长就从左边截，留下最能认出是哪儿的末尾
local function short(dir)
  if dir == HOME then
    dir = "~"
  elseif dir:sub(1, #HOME + 1) == HOME .. "/" then
    dir = "~" .. dir:sub(#HOME + 1)
  end
  return U.width(dir) <= 32 and dir or rex.text.truncate_left(dir, 32, "…")
end

-- ---------- 功能模块 ----------

return {
  on_scan = function(agents)
    local looked, now, used = 0, os.time(), {}
    for _, a in ipairs(agents) do
      local dir = a.cwd
      if dir then
        used[dir] = true
        if looked < PER_SCAN and (roots[dir] == nil or now - (checked[dir] or 0) > RECHECK) then
          looked = looked + 1
          if resolve(dir) == false then looked = PER_SCAN end
        end
      end
    end
    -- 没有 agent 在用的目录不用记着
    for dir in pairs(roots) do
      if not used[dir] then roots[dir], checked[dir] = nil, nil end
    end
  end,

  -- 状态事件一到就重新分组，不用等下一次扫描；这里只用查好的根，不跑命令
  on_change = regroup,

  badge = function(a)
    if group_of[a.id] then return "⚠", U.S.warn end
  end,

  header = function()
    local n = 0
    for _, g in ipairs(groups) do n = n + #g.agents end
    if n > 0 then return "⚠ " .. n .. " share a directory", U.S.warn end
  end,

  describe = function(a)
    local g = group_of[a.id]
    if not g then return end
    local others = {}
    for _, other in ipairs(g.agents) do
      if other.id ~= a.id then others[#others + 1] = U.name(other) end
    end
    return "shares " .. short(g.place) .. " with " .. table.concat(others, ", "), U.S.warn
  end,

  methods = {
    conflicts = {
      description = "List the places where two or more agents are working at the same time",
      run = function()
        local out = {}
        for _, g in ipairs(groups) do
          local ids = {}
          for _, a in ipairs(g.agents) do ids[#ids + 1] = a.id end
          out[#out + 1] = { place = g.place, agents = ids }
        end
        return { groups = rex.json.array(out) }
      end,
    },
    rival = {
      title = "Next Agent in Same Directory", keys = "w",
      description = "Select the next other agent that is working in the same directory as the selected one",
      run = function(self)
        local a = bar.selected(self)
        local g = a and group_of[a.id]
        if not g then
          act.say(self, "No other agent is working in this directory")
          return { ok = false, error = "no conflict" }
        end
        local at = 1
        for i, other in ipairs(g.agents) do
          if other.id == a.id then at = i end
        end
        local to = g.agents[at % #g.agents + 1]
        bar.select(self, to)
        return { ok = true, id = to.id }
      end,
    },
  },
}
