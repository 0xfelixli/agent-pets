-- Agent Pets：Rex 的原生窗格（block plugin）。每个报告了状态（OSC 7501）的终端一只猫，最需要你的排最前。
-- 安装：~/.config/rex/agent_pets 是指向本目录的软链，~/.config/rex/init.lua 里写 rex.plugin{ name = "agent_pets", module = "agent_pets" }。
-- 打开：rex block new felix.pets.bar；改完代码后生效：rex api call server.plugin_restart '{"name":"agent_pets"}'
--
-- 文件：
--   model.lua      数据：有哪些 agent、各自什么状态、哪些结果看过了；存盘
--   act.lua        对 agent 做事：跳过去、发按键和文字、读最后的输出
--   ui.lua         画面上共用的：样式、量宽度、agent 叫什么
--   bar.lua        宠物栏窗格 felix.pets.bar
--   peek.lua       预览和遥控窗格 felix.pets.peek
--   tasks.lua      功能模块：猫和任务绑起来，新开 agent，读外面的派发记录和待办清单
--   relay.lua      功能模块：给几只猫同时发话、把结果交给别的 agent、「它做完就告诉它们」
--   conflicts.lua  功能模块：冲突雷达，标出同时在一个仓库或目录里干活的 agent
--
-- 功能模块是一张表，放进下面的 model.features，下面这些字段都可以不写：
--   methods   = { 名字 = { title, description, keys, args, run = function(bar, args) end } }  并进宠物栏的方法，带按键的必须有 title
--   name      = function(agent) return 文字 end              这只猫叫什么（第一个给出值的模块说了算）
--   badge     = function(agent, bar) return 文字, 样式 end   猫右边的小记号，最多 2 格
--   describe  = function(agent, bar) return 文字, 样式 end   选中这只猫时接在最后一行详情后面
--   header    = function() return 文字, 样式 end             接在第一行的统计后面
--   on_state  = function(agent, before) end                  一个 agent 的状态变了，before 是之前的状态
--   on_scan   = function(agents) end                         每次全量扫描之后。在定时器里，可以 rex.exec、rex.call
--   on_change = function() end                               数据有任何变化、要重画的时候
--
-- Rex 文档还没写 block plugin 怎么编写，接口是在 1.1.0-preview.4 上实测出来的；升级 Rex 后先跑 ./test.sh
-- （起隔离的 Rex server，不碰正在用的）。
-- 三个坑：窗格要等某个 app 给了尺寸才开始画；增删 methods 后，已经开着的窗格还是旧的方法表，要关掉重开；
-- 一次回调里纯计算超过 1 秒会被中止（rex.call、rex.exec、self:input 等待的时间不算）。

local model = require("agent_pets.model")
local bar = require("agent_pets.bar")

model.features = {
  require("agent_pets.tasks"), -- 排第一：猫叫什么，任务名说了算
  { on_change = bar.titles },
  require("agent_pets.relay"),
  require("agent_pets.conflicts"),
}

bar.register()
require("agent_pets.peek")
