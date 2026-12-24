-- 接力和广播：给几只猫同时发一句话，把一个 agent 的结果交给别的 agent，或者约好「它做完就告诉它们」。
-- 发出去的每条消息都来自你明确按的键，或者你自己设的接力规则；画面和扫描本身从不往 agent 里发东西。

local model = require("agent_pets.model")
local act = require("agent_pets.act")
local bar = require("agent_pets.bar")
local U = require("agent_pets.ui")

local TAIL_BYTES, TAIL_LINES = 6000, 80 -- 交接时带上源 agent 最后多少输出

local function plural(n, word)
  return n .. " " .. word .. (n == 1 and "" or "s")
end

-- ---------- 记号 ----------

-- 每个宠物栏各记各的：bar.cache.marked = { [block id] = true }
local function marks(self)
  self.cache.marked = self.cache.marked or {}
  return self.cache.marked
end

-- 记号还在的那些 agent，按画面上的顺序
local function marked(self)
  local out, m = {}, marks(self)
  for _, a in ipairs(model.list) do
    if m[a.id] then out[#out + 1] = a end
  end
  return out
end

-- 终端关了，它的记号也不留
local function prune_marks()
  for _, b in pairs(model.bars) do
    for id in pairs(b.cache.marked or {}) do
      if not model.by_id[id] then b.cache.marked[id] = nil end
    end
  end
end

local function clear_marks(self)
  self.cache.marked = {}
  self:redraw()
end

-- 交接和接力的对象：做了记号的，源自己不算
local function others(self, source)
  local out = {}
  for _, a in ipairs(marked(self)) do
    if a.id ~= source.id then out[#out + 1] = a end
  end
  return out
end

-- ---------- 发送 ----------

-- 给每个对象发同一条消息。返回发到了几个、没发到的名字
local function deliver(targets, message)
  local sent, failed = 0, {}
  for _, a in ipairs(targets) do
    if act.tell(a, message) then sent = sent + 1 else failed[#failed + 1] = U.name(a) end
  end
  return sent, failed
end

local function report(sent, failed)
  local msg = "Sent to " .. plural(sent, "agent")
  if #failed > 0 then msg = msg .. ", could not send to " .. table.concat(failed, ", ") end
  return msg
end

local function result(self, sent, failed)
  act.say(self, report(sent, failed), #failed > 0)
  return { ok = #failed == 0, sent = sent, failed = rex.json.array(failed) }
end

-- 源 agent 最后的输出：最多 TAIL_LINES 行
local function output(source)
  local text = act.tail(source, TAIL_BYTES) or ""
  text = text:gsub("[ \t]+\n", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
  local lines = {}
  for l in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
  return table.concat(lines, "\n", math.max(1, #lines - TAIL_LINES + 1))
end

-- 交给别人的那条消息：你的话，然后是源 agent 是谁、在哪、最后输出了什么
local function package(instruction, source)
  return instruction .. "\n\nOutput of " .. U.name(source) .. " (in " .. (source.cwd or "unknown directory") .. "):\n" .. output(source)
end

local MARK_FIRST = "Mark the agents to hand off to with m first"

-- 问一句要发什么。取消或者空的返回 nil
local function ask(self, given, prompt)
  local message = given or self:input(prompt)
  return message ~= "" and message or nil
end

-- ---------- 接力规则 ----------

-- model.store.chains 是一个列表：{ from = 源的 block id, to = { 对象的 block id }, text = 要说的话 }
local function chains_from(id)
  local out = {}
  for _, c in ipairs(model.store.chains) do
    if c.from == id then out[#out + 1] = c end
  end
  return out
end

-- 留下 keep(chain) 为真的规则。少了就存盘，返回少了几条
local function keep_chains(keep)
  local kept = {}
  for _, c in ipairs(model.store.chains) do
    if keep(c) then kept[#kept + 1] = c end
  end
  local removed = #model.store.chains - #kept
  if removed > 0 then
    model.store.chains = kept
    model.save()
  end
  return removed
end

-- 在所有宠物栏的最后一行说一句。这里可能是在事件里而不是某个窗格自己的回调里，所以用插件的定时器来收
local function announce(msg)
  for _, b in pairs(model.bars) do
    local c = b.cache
    local n = (c.msg_n or 0) + 1
    c.msg, c.msg_bad, c.msg_n = msg, nil, n
    b:redraw()
    rex.after(6, function()
      if c.msg_n == n then
        c.msg = nil
        b:redraw()
      end
    end)
  end
end

-- 源做完了：把它名下的规则各发一次。先删规则再发，发的过程中再来一次状态事件也不会重发
local function fire(source)
  local due = chains_from(source.id)
  if #due == 0 then return end
  keep_chains(function(c) return c.from ~= source.id end)
  local sent = 0
  for _, c in ipairs(due) do
    local targets = {}
    for _, id in ipairs(c.to) do targets[#targets + 1] = model.by_id[id] end
    sent = sent + deliver(targets, package(c.text, source))
  end
  announce(U.fit(U.name(source), 30) .. " finished: told " .. plural(sent, "agent"))
end

local function alive(c)
  if not model.by_id[c.from] then return false end
  for _, id in ipairs(c.to) do
    if model.by_id[id] then return true end
  end
  return false
end

-- ---------- 方法 ----------

local function no_agent()
  return { ok = false, error = "no agent selected" }
end

local function refuse(self, msg)
  act.say(self, msg)
  return { ok = false, error = msg }
end

local methods = {
  mark = {
    title = "Mark Agent", keys = "m",
    description = "Mark the selected agent, or remove its mark. Marked agents are the targets of broadcast, handoff and chain.",
    run = function(self)
      local a = bar.selected(self)
      if not a then return no_agent() end
      local m = marks(self)
      m[a.id] = not m[a.id] or nil
      self:redraw()
      return { ok = true, marked = m[a.id] or false, count = #marked(self) }
    end,
  },
  marked = {
    description = "List the agents marked in this bar",
    run = function(self)
      local ids = {}
      for i, a in ipairs(marked(self)) do ids[i] = a.id end
      return { ids = rex.json.array(ids) }
    end,
  },
  unmark = {
    title = "Clear Marks", keys = "M",
    description = "Remove the marks from all agents in this bar",
    run = function(self)
      clear_marks(self)
      return { ok = true }
    end,
  },
  broadcast = {
    title = "Send to Marked Agents", keys = "b", args = { text = "string?" },
    description = "Submit one message to every marked agent, or to the selected agent when none is marked. Without text, asks for it.",
    run = function(self, args)
      local targets = marked(self)
      if #targets == 0 then targets = { bar.selected(self) } end
      if #targets == 0 then return no_agent() end
      local message = ask(self, args.text, { title = "Send to " .. plural(#targets, "agent") })
      if not message then return { ok = false, error = "cancelled" } end
      return result(self, deliver(targets, message))
    end,
  },
  handoff = {
    title = "Hand Off to Marked Agents", keys = "p", args = { text = "string?" },
    description = "Send the marked agents an instruction followed by the selected agent's latest output. Without text, asks for the instruction.",
    run = function(self, args)
      local source = bar.selected(self)
      if not source then return no_agent() end
      local targets = others(self, source)
      if #targets == 0 then return refuse(self, MARK_FIRST) end
      local instruction = ask(self, args.text, { title = "Hand off to " .. plural(#targets, "agent") .. ": instruction", text = "Review this work:" })
      if not instruction then return { ok = false, error = "cancelled" } end
      return result(self, deliver(targets, package(instruction, source)))
    end,
  },
  chain = {
    title = "When Done, Tell Marked Agents", keys = "c", args = { text = "string?" },
    description = "When the selected agent finishes, send the marked agents a message followed by its latest output. It happens once. Without text, asks for the message.",
    run = function(self, args)
      local source = bar.selected(self)
      if not source then return no_agent() end
      if source.state == "done" then return refuse(self, "It has already finished. Hand off its work with p instead") end
      if source.state == "error" then return refuse(self, "It has failed, so it will not finish. Hand off its work with p instead") end
      local targets = others(self, source)
      if #targets == 0 then return refuse(self, MARK_FIRST) end
      local message = ask(self, args.text, { title = "When it finishes, tell " .. plural(#targets, "agent"), text = "The previous step is done. Continue with:" })
      if not message then return { ok = false, error = "cancelled" } end
      local to = {}
      for _, a in ipairs(targets) do to[#to + 1] = a.id end
      table.insert(model.store.chains, { from = source.id, to = to, text = message })
      model.save()
      clear_marks(self)
      act.say(self, "When it finishes, " .. plural(#to, "agent") .. " will be told")
      return { ok = true, targets = #to }
    end,
  },
  unchain = {
    title = "Cancel Chains", keys = "C",
    description = "Cancel every chain that starts at the selected agent",
    run = function(self)
      local a = bar.selected(self)
      if not a then return no_agent() end
      local removed = keep_chains(function(c) return c.from ~= a.id end)
      act.say(self, removed > 0 and "Cancelled " .. plural(removed, "chain") or "No chain starts at this agent")
      return { ok = true, removed = removed }
    end,
  },
  chains = {
    description = "List the chains that are waiting: which agent they start at, which agents they tell, and the message",
    run = function()
      local out = {}
      for i, c in ipairs(model.store.chains) do
        -- 从盘上读回来的列表可能已经带了标记，再标一次会报错，所以抄一份
        local to = {}
        for j, id in ipairs(c.to) do to[j] = id end
        out[i] = { from = c.from, to = rex.json.array(to), text = c.text }
      end
      return { chains = rex.json.array(out) }
    end,
  },
}

-- 一条规则最多告诉几个 agent：选中源的时候在最后一行说
local function told_by(id)
  local n = 0
  for _, c in ipairs(chains_from(id)) do n = n + #c.to end
  return n
end

return {
  methods = methods,
  badge = function(a, self)
    local text = ((self.cache.marked or {})[a.id] and "●" or "") .. (#chains_from(a.id) > 0 and "→" or "")
    if text ~= "" then return text, U.S.blocked end
  end,
  describe = function(a)
    local n = told_by(a.id)
    if n > 0 then return "then tells " .. plural(n, "agent") end
  end,
  on_state = function(a, before)
    if a.state == "done" and before ~= "done" then fire(a) end
  end,
  -- 源没了、或者对象全没了的规则不会再有用。重启期间做完的源，状态事件已经错过，在这里补发
  on_scan = function()
    keep_chains(alive)
    for _, a in ipairs(model.list) do
      if a.state == "done" then fire(a) end
    end
  end,
  on_change = prune_marks,
}
