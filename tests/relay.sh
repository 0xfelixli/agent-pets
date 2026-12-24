#!/bin/sh
# 接力和广播：记号、同时发话、交接、「它做完就告诉它们」。
. "$(dirname "$0")/lib.sh"
start_server
ALPHA=$(agent alpha "state=working:app=demo")
BETA=$(agent beta "state=idle:app=demo")
GAMMA=$(agent gamma "state=idle:app=demo")
DELTA=$(agent delta "state=done:app=demo")
open_bar
wait_for "the bar never listed all four agents" shows "1 to review · 1 working · 2 resting"

pick() { call go "{\"id\":\"$1\"}" >/dev/null || fail "could not select $1"; } # 选中一只（顺带跳过去，这里不碍事）
has() { got "$1" | grep -q -F -- "$2"; }                                       # 假 agent 收到过这段文字
count_of() { got "$1" | grep -c -F -- "$2"; }
chains() { call chains | jq -r "$1"; }
chain_count() { [ "$(chains '.chains | length')" = "$1" ]; }
mark_count() { [ "$(call marked | jq -r '.ids | length')" = "$1" ]; }
restart_plugin() {
  rex api call server.plugin_restart '{"name":"agent_pets"}' >/dev/null || fail "could not restart the plugin"
  wait_for "the bar did not come back after the restart" chains '.chains | length'
  size "$BAR"
}

# 记号：m 打上、再按去掉，M 全清；带记号的猫旁边有 ●
pick "$BETA"
[ "$(call mark | jq -r '.marked, .count' | tr '\n' ' ')" = "true 1 " ] || fail "mark should mark the selected agent"
wait_for "a marked cat should show ●" shows "●"
pick "$GAMMA"
key m
wait_for "m should mark a second agent" mark_count 2
[ "$(call marked | jq -r '.ids | sort | join(" ")')" = "$(printf '%s\n%s\n' "$BETA" "$GAMMA" | sort | tr '\n' ' ' | sed 's/ $//')" ] || fail "marked should list the two marked agents"

# 广播给做了记号的两个，别的收不到
[ "$(call broadcast '{"text":"hello both"}' | jq -r '.ok, .sent' | tr '\n' ' ')" = "true 2 " ] || fail "broadcast should reach two agents"
wait_for "beta did not get the broadcast" has beta "hello both"
wait_for "gamma did not get the broadcast" has gamma "hello both"
has alpha "hello both" && fail "an unmarked agent got the broadcast"
shows "Sent to 2 agents" || fail "the bar should say how many agents it sent to"

key "shift+m"
wait_for "M should clear the marks" mark_count 0
shows "●" && fail "no cat should show ● after the marks are cleared"

# 没有记号时发给选中的那只；这次走按键：b，打字，回车
pick "$ALPHA"
key b
wait_for "b should ask what to send, and name who gets it" shows "Send to demo"
rex send -s "$SID" -b "$BAR" "ping one"
key enter
wait_for "the typed broadcast did not reach the selected agent" has alpha "ping one"
has beta "ping one" && fail "the typed broadcast should go to the selected agent only"

# 交接：没记号时不发；有记号时对象收到你的话、是谁的输出、输出本身
[ "$(call handoff '{"text":"Review this work:"}' | jq -r .ok)" = false ] || fail "handoff without marks should be refused"
shows "Mark the agents to hand off to with m first" || fail "the bar should say to mark agents first"
to_agent "$ALPHA" "say:the answer is 42"
pick "$BETA"; call mark >/dev/null
pick "$ALPHA"
[ "$(call handoff '{"text":"Review this work:"}' | jq -r '.ok, .sent' | tr '\n' ' ')" = "true 1 " ] || fail "handoff should reach the marked agent"
wait_for "the hand-off instruction did not arrive" has beta "Review this work:"
wait_for "the hand-off should say whose output it is" has beta "output of another agent (demo, in "
wait_for "the hand-off should carry the source's output" has beta "the answer is 42"
has gamma "Review this work:" && fail "an unmarked agent got the hand-off"

# 接力规则：源已经做完的不收；设好之后记号清掉，源旁边有 →，规则在盘上，重启插件后还在
pick "$DELTA"
[ "$(call chain '{"text":"too late"}' | jq -r .ok)" = false ] || fail "a chain from a finished agent should be refused"
shows "already finished" || fail "the bar should say why the chain was refused"
pick "$ALPHA"
[ "$(call chain '{"text":"Continue with step two"}' | jq -r '.ok, .targets' | tr '\n' ' ')" = "true 1 " ] || fail "chain should be set"
mark_count 0 || fail "the marks should be cleared after setting a chain"
shows "→" || fail "the source of a chain should show →"
shows "then tells 1 agent" || fail "the last line should describe the chain"
[ "$(chains '.chains[0].from')" = "$ALPHA" ] && [ "$(chains '.chains[0].to[0]')" = "$BETA" ] || fail "chains should list the new chain"
wait_for "the chain was not saved" grep -q "Continue with step two" "$TMP/state.json"
restart_plugin
chain_count 1 || fail "the chain should survive a plugin restart"

# 出错不触发，规则留着；做完才触发，只发一次，发完规则就没了
to_agent "$ALPHA" "status:state=error:app=demo"
sleep 1.5
chain_count 1 || fail "a failed source should keep its chain"
has beta "Continue with step two" && fail "a chain should not fire when the source fails"
to_agent "$ALPHA" "status:state=working:app=demo"
to_agent "$ALPHA" "status:state=done:app=demo"
wait_for "the chain did not fire when the source finished" has beta "Continue with step two"
wait_for "a fired chain should be removed" chain_count 0
call rescan >/dev/null
sleep 1.5
[ "$(count_of beta "Continue with step two")" = 1 ] || fail "the chain fired $(count_of beta "Continue with step two") times"
has beta "the answer is 42" || fail "the chain message should carry the source's output"

# C 取消选中那只名下的规则
pick "$BETA"; call mark >/dev/null
pick "$GAMMA"
call chain '{"text":"later"}' >/dev/null
chain_count 1 || fail "a second chain should be set"
key "shift+c"
wait_for "C should cancel the chain" chain_count 0
shows "Cancelled 1 chain" || fail "the bar should say how many chains it cancelled"

# 源的终端关了，规则跟着没
pick "$BETA"; call mark >/dev/null
pick "$GAMMA"
call chain '{"text":"never"}' >/dev/null
rex api call block.close "{\"session_id\":\"$SID\",\"block_id\":\"$GAMMA\"}" >/dev/null
call rescan >/dev/null
wait_for "a chain whose source is gone should be dropped" chain_count 0
has beta "never" && fail "a dropped chain should not fire"

# 源在插件重启期间做完：重启时可能错过状态事件，重启后的扫描补发，还是只发一次
is_state() { [ "$(state_of "$1")" = "$2" ]; }
to_agent "$BETA" "status:state=working:app=demo"
wait_for "beta did not go back to working" is_state "$BETA" working
pick "$DELTA"; call mark >/dev/null
pick "$BETA"
call chain '{"text":"after the restart"}' >/dev/null
wait_for "the chain was not saved before the restart" grep -q "after the restart" "$TMP/state.json"
rex api call server.plugin_restart '{"name":"agent_pets"}' >/dev/null
to_agent "$BETA" "status:state=done:app=demo"
wait_for "a source that finished during the restart should still fire its chain" has delta "after the restart"
size "$BAR"
wait_for "the bar did not come back after the restart" chain_count 0
call rescan >/dev/null
sleep 1.5
[ "$(count_of delta "after the restart")" = 1 ] || fail "the chain fired $(count_of delta "after the restart") times after the restart"
screen
pass
