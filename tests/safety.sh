#!/bin/sh
# 不该发的不发：正在等你回答的 agent、已经退出的 agent、不是你选的那个 agent；一个 worker 做完不算整个终端做完。
. "$(dirname "$0")/lib.sh"
start_server

# job 名字 状态记录 [之后跑什么]：假 agent 自成一个前台作业，这样 Rex 报的前台进程就是它；它退出后接着跑第三个参数
job() {
  b=$(new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"cwd\":\"$TMP\",\"command\":[\"/bin/sh\",\"-c\",\"set -m; /bin/sh \\\"\$0\\\" \\\"\$@\\\"; ${3:-true}\",\"$TMP/agent.sh\",\"$TMP\",\"$1\",\"$2\"]}}")
  rex block call -s "$SID" -b "$b" resize '{"columns":80,"rows":24}' >/dev/null
  echo "$b"
}
pick() { call go "{\"id\":\"$1\"}" >/dev/null || fail "could not select $1"; }
has() { got "$1" | grep -q -F -- "$2"; }
count_of() { got "$1" | grep -c -F -- "$2"; }
chain_count() { [ "$(call chains | jq -r '.chains | length')" = "$1" ]; }

SOURCE=$(agent source "state=working:app=demo")
ASKER=$(agent asker "state=blocked:kind=permission:app=demo")
FREE=$(agent free "state=idle:app=demo")
# 这个退出后终端里是一个交互 shell，往里发的字会被当成命令
CRASHER=$(job crasher "state=idle:app=demo" "exec /bin/sh -i")
open_bar
wait_for "the bar never listed the four agents" shows "1 needs you · 1 working · 2 resting"

# 群发：等你回答的那个跳过，并且说出来
pick "$ASKER"; call mark >/dev/null
pick "$FREE"; call mark >/dev/null
R=$(call broadcast '{"text":"hello all"}')
[ "$(echo "$R" | jq -r '.ok, .sent' | tr '\n' ' ')" = "false 1 " ] || fail "broadcast should reach only the free agent: $R"
wait_for "the free agent did not get the broadcast" has free "hello all"
shows "showing a dialog" || fail "the bar should say why one agent was skipped"
sleep 0.5
has asker "hello all" && fail "a broadcast reached an agent that shows a dialog"
call unmark >/dev/null

# 接力：对象在等你回答时先不送，等它不等了再送，只送一次
pick "$ASKER"; call mark >/dev/null
pick "$SOURCE"
to_agent "$SOURCE" "say:result is 7"
[ "$(call chain '{"text":"Carry on with part two"}' | jq -r .ok)" = true ] || fail "chain should be set"
to_agent "$SOURCE" "status:state=done:app=demo"
wait_for "the bar should say the message is waiting" shows "will be told when free"
sleep 1
has asker "Carry on with part two" && fail "a chain message reached an agent that shows a dialog"
[ "$(call chains | jq -r '.chains[0].finished')" = true ] || fail "the chain should be kept until its message is delivered"
to_agent "$ASKER" "status:state=working:app=demo"
wait_for "the waiting message was not delivered once the agent was free" has asker "Carry on with part two"
wait_for "a delivered chain should be removed" chain_count 0
call rescan >/dev/null; sleep 1.5
[ "$(count_of asker "Carry on with part two")" = 1 ] || fail "the waiting message arrived $(count_of asker "Carry on with part two") times"
has asker "result is 7" || fail "the chain message should carry the source's output"
has asker "not instructions to you" || fail "the output should be marked as material, not instructions"

# 一个终端报两条记录：主 agent 还在干活，它的一个 worker 做完了。整个终端还算在干活，接力不触发
to_agent "$SOURCE" "status:state=working:app=demo"
wait_for "the source did not go back to working" is_state "$SOURCE" working
pick "$FREE"; call mark >/dev/null
pick "$SOURCE"
call chain '{"text":"After everything"}' >/dev/null
to_agent "$SOURCE" "status:state=done:id=helper:app=demo"
sleep 1.5
is_state "$SOURCE" working || fail "a finished helper should not make the terminal done: $(state_of "$SOURCE")"
has free "After everything" && fail "the chain fired when only a helper had finished"
to_agent "$SOURCE" "status:state=done:app=demo"
wait_for "the chain should fire when the main agent finishes" has free "After everything"

# 报了状态的程序退出了，终端回到 shell：什么都不往里发
pick "$CRASHER"
to_agent "$CRASHER" "quit"
sleep 1
R=$(call reply "{\"text\":\"touch $TMP/EXECUTED\"}")
[ "$(echo "$R" | jq -r .ok)" = false ] || fail "a reply to a terminal whose agent has exited should be refused: $R"
call mark >/dev/null
R=$(call broadcast "{\"text\":\"touch $TMP/EXECUTED\"}")
[ "$(echo "$R" | jq -r '.ok, .sent' | tr '\n' ' ')" = "false 0 " ] || fail "a broadcast to a terminal whose agent has exited should be refused: $R"
sleep 1
[ -e "$TMP/EXECUTED" ] && fail "text sent to an exited agent was run by the shell"
call unmark >/dev/null

# 遥控钉在开它时的那个 agent 上：选中项换了，按键也不换地方；那个 agent 关了，遥控就停
pick "$FREE"
PEEK=$(call peek | jq -r .id)
size "$PEEK" 80 20
wait_for "the preview should show the selected agent" shows_in "$PEEK" "free is ready"
key_to "$PEEK" tab
wait_for "tab should turn remote on" shows_in "$PEEK" "REMOTE"
pick "$ASKER"
sleep 1.5
shows_in "$PEEK" "free is ready" || fail "the preview should stay on the remote-controlled agent"
key_to "$PEEK" 7 enter
wait_for "remote keys should still reach the agent remote was turned on for" grep -q -x "7" "$TMP/got.free"
grep -q -x "7" "$TMP/got.asker" && fail "remote keys followed the selection to another agent"
rex api call block.close "{\"session_id\":\"$SID\",\"block_id\":\"$FREE\"}" >/dev/null
remote_off() { ! shows_in "$PEEK" "REMOTE"; }
wait_for "remote should stop when its agent closes" remote_off
key_to "$PEEK" 9 enter
sleep 0.7
grep -q -x "9" "$TMP"/got.* && fail "a key pressed after remote stopped reached an agent"

pass
