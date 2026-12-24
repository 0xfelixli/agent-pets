#!/bin/sh
# 宠物栏本身：排队、即时更新、跳转、看过、回话、预览和遥控。
. "$(dirname "$0")/lib.sh"
start_server
WORKING=$(agent worker "state=working:app=demo")
BLOCKED=$(agent asker "state=blocked:kind=question:app=demo:msg=$(printf 'Deploy to prod?' | base64)")
DONE=$(agent finisher "state=done:app=demo")
IDLE=$(agent sleeper "state=idle:app=demo")
open_bar

wait_for "the bar never listed all four agents" shows "1 needs you · 1 to review · 1 working · 1 resting"
shows "( O.O )" || fail "the blocked cat is missing"
shows "/\\_/\\ ?" || fail "a question should show ? above the cat"
shows "Deploy to prod?" || fail "the last line should show the selected agent's message"
[ "$(pets '[.pets[].state] | join(" ")')" = "blocked done working idle" ] || fail "wrong order: $(pets '[.pets[].state] | join(" ")')"
[ "$(pets '.pets[0].id')" = "$BLOCKED" ] || fail "the first cat should be the blocked terminal"

# 状态变化靠事件，不用等下一次扫描（10 秒一次）
to_agent "$WORKING" "status:state=blocked:kind=permission:app=demo"
sleep 1.5
[ "$(state_of "$WORKING")" = blocked ] || fail "a status change did not show within 1.5 s"
shows "2 need you" || fail "the header should count two blocked agents"
# 等得久的排前面
[ "$(pets '.pets[1].id')" = "$WORKING" ] || fail "the agent blocked later should be second in the queue"
to_agent "$WORKING" "status:state=working:app=demo"
wait_for "the agent did not go back to working" is_state "$WORKING" working

# 空格在要处理的里面转：blocked -> done -> blocked
shows "1/4" || fail "the first cat should be selected at the start"
key space
wait_for "space did not select the next waiting agent" shows "2/4"
key space
wait_for "space did not wrap around the queue" shows "1/4"

# 回车、点击、go 方法都能跳过去
key l
wait_for "l did not select the next cat" shows "2/4"
key enter
wait_for "enter did not go to the done agent's tab" on_tab_of "$DONE"
# 跳过去就算看过了：它不再算待查看，排到后面
wait_for "going to a finished agent should mark it reviewed" shows "1 needs you · 1 working · 2 resting"
rex api call block.event "{\"session_id\":\"$SID\",\"block_id\":\"$BAR\",\"event\":{\"type\":\"mouse\",\"payload\":{\"action\":\"press\",\"button\":\"left\",\"x\":3,\"y\":3}}}" >/dev/null
wait_for "a click did not go to the blocked agent's tab" on_tab_of "$BLOCKED"
call go "{\"id\":\"$IDLE\"}" >/dev/null || fail "the go method failed"
wait_for "go did not go to the idle agent's tab" on_tab_of "$IDLE"

# 看过的记在盘上；s 取消；出了新结果又要看
wait_for "the reviewed mark was not saved" grep -q "$DONE" "$TMP/state.json"
[ "$(stat -f %Lp "$TMP/state.json")" = 600 ] || fail "the state file should be private"
call go "{\"id\":\"$DONE\"}" >/dev/null
call seen >/dev/null
wait_for "s should mark it not reviewed again" shows "1 to review"
call seen >/dev/null
wait_for "s should mark it reviewed" shows "2 resting"
to_agent "$DONE" "status:state=working:app=demo"
to_agent "$DONE" "status:state=done:app=demo"
wait_for "a new result should need review again" shows "1 to review"

# 回一句话。正在等你回答的不能这样回：它屏幕上是个选项框，要用遥控
call go "{\"id\":\"$IDLE\"}" >/dev/null
call reply '{"text":"next, fix the tests"}' >/dev/null || fail "the reply method failed"
wait_for "the reply did not reach the agent" grep -q -x "next, fix the tests" "$TMP/got.sleeper"
call go "{\"id\":\"$BLOCKED\"}" >/dev/null
[ "$(call reply '{"text":"yes, go ahead"}' | jq -r .ok)" = false ] || fail "a reply to an agent that shows a dialog should be refused"
shows "showing a dialog" || fail "the bar should say why the reply was refused"
sleep 0.5
grep -q "yes, go ahead" "$TMP/got.asker" 2>/dev/null && fail "a refused reply reached the agent"

# 预览跟着选中项；遥控时按键发给 agent
PEEK=$(call peek | jq -r .id)
[ -n "$PEEK" ] && [ "$PEEK" != null ] || fail "peek did not open a pane"
size "$PEEK" 80 20
wait_for "the preview should show the selected agent's output" shows_in "$PEEK" "asker is ready"
to_agent "$BLOCKED" "say:Proceed? 1 yes 2 no"
wait_for "the preview did not follow new output" shows_in "$PEEK" "Proceed? 1 yes 2 no"
call go "{\"id\":\"$IDLE\"}" >/dev/null
wait_for "the preview did not follow the selection" shows_in "$PEEK" "sleeper is ready"
call go "{\"id\":\"$BLOCKED\"}" >/dev/null
wait_for "the preview did not follow the selection back" shows_in "$PEEK" "asker is ready"
key_to "$PEEK" 2 enter
sleep 0.5
grep -q -x "2" "$TMP/got.asker" && fail "keys should not reach the agent before remote is on"
key_to "$PEEK" tab
wait_for "tab should turn remote on" shows_in "$PEEK" "REMOTE"
key_to "$PEEK" 2 enter
wait_for "remote keys did not reach the agent" grep -q -x "2" "$TMP/got.asker"
key_to "$PEEK" "ctrl+]"
remote_off() { ! shows_in "$PEEK" "REMOTE"; }
wait_for "ctrl+] should turn remote off" remote_off
key_to "$PEEK" 3 enter
sleep 0.5
grep -q -x "3" "$TMP/got.asker" && fail "keys should stop reaching the agent after remote is off"

# Claude Code 屏幕底部的输入框，预览时不显示，遥控时显示
CLAUDE=$(agent claude "state=blocked:kind=question:app=claude-code")
wait_for "the new agent never showed up" is_state "$CLAUDE" blocked
to_agent "$CLAUDE" "say:Which region?"
to_agent "$CLAUDE" "say:────────────────────"
to_agent "$CLAUDE" "say:❯ type here"
to_agent "$CLAUDE" "say:────────────────────"
call go "{\"id\":\"$CLAUDE\"}" >/dev/null
wait_for "the preview did not show the new agent" shows_in "$PEEK" "Which region?"
shows_in "$PEEK" "type here" && fail "the preview should hide Claude Code's input box"
key_to "$PEEK" tab
wait_for "remote should show the input box" shows_in "$PEEK" "type here"
key_to "$PEEK" "ctrl+]"
wait_for "ctrl+] should turn remote off again" remote_off

# 按键列表
key "shift+/"
wait_for "? should list the keys" shows "Next Waiting Agent"
key esc
wait_for "esc should close the key list" shows "need you"
screen
pass
