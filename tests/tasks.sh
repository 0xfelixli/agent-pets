#!/bin/sh
# 任务绑定：起名、新开 agent、读派发记录和待办清单、给待办清单那边的报告。
. "$(dirname "$0")/lib.sh"

# 新开 agent 用的假命令：记下收到的任务和所在目录，然后当一个假 agent
cat >"$TMP/spawned.sh" <<'EOF'
#!/bin/sh
printf '%s\n' "$2" >"$1/spawned.task"
pwd -P >"$1/spawned.cwd"
exec /bin/sh "$1/agent.sh" "$1" spawned "state=working:app=demo"
EOF
# 两个文件一开始就在，内容之后再换：读不到文件插件会记一条警告，这里不测那个
echo '{"_meta":{}}' >"$TMP/workers.json"
echo '{"sections":{}}' >"$TMP/board.json"
REPORT="$TMP/report/agents.json"
SETTINGS="spawn = { \"/bin/sh\", \"$TMP/spawned.sh\", \"$TMP\" }, workers = \"$TMP/workers.json\", board = \"$TMP/board.json\", agents = \"$REPORT\""
start_server
mkdir "$TMP/proj"
# lib.sh 的 agent 经 login 启动，前台进程是 root 的 login，读不到所在目录。这一只不经 login，目录才读得到
ONE=$(new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"login\":false,\"cwd\":\"$TMP/proj\",\"command\":[\"/bin/sh\",\"$TMP/agent.sh\",\"$TMP\",\"one\",\"state=working:app=demo\"]}}")
size "$ONE" 80 24
TWO=$(agent two "state=working:app=demo")
THREE=$(agent three "state=working:app=demo")
FOUR=$(agent four "state=working:app=demo")
OTHER=$(rex new other --json | jq -r .session_id)
FIVE=$(agent five "state=working:app=demo" "$TMP" "$OTHER")
open_bar
wait_for "the bar never listed the five agents" shows "5 working"

name_of() { pets ".pets[] | select(.id == \"$1\") | .name"; }
named() { [ "$(name_of "$1")" = "$2" ]; }
pick() { call go "{\"id\":\"$1\"}" >/dev/null || fail "could not select $1"; }
type_in() { rex send -s "$SID" -b "$BAR" "$1"; key enter; }

# 起名：方法
pick "$ONE"
call task '{"text":"Fix the login flow"}' >/dev/null || fail "the task method failed"
named "$ONE" "Fix the login flow" || fail "the task name should become the cat's name, got: $(name_of "$ONE")"
wait_for "the last line should show the task name" shows "Fix the login flow"

# 起名：按 t 再打字。再按一次，输入框里是现在的名字，接着打就接在后面
pick "$TWO"
key t
type_in "Write the docs"
wait_for "typing after t did not name the task" named "$TWO" "Write the docs"
key t
type_in " today"
wait_for "the prompt should start with the current name" named "$TWO" "Write the docs today"

# 空名字就是清掉，名字退回程序名
pick "$ONE"
call task '{"text":""}' >/dev/null
named "$ONE" "demo" || fail "an empty name should clear the task, got: $(name_of "$ONE")"

# 存在盘上，插件重启后还在
saved() { grep -q "Write the docs today" "$TMP/state.json" && ! grep -q "Fix the login flow" "$TMP/state.json"; }
wait_for "the task names were not saved" saved
rex api call server.plugin_restart '{"name":"agent_pets"}' >/dev/null
wait_for "the task name did not survive a plugin restart" named "$TWO" "Write the docs today"

# 新开 agent：任务是命令的最后一个参数，目录跟选中的那只，标签页用任务当名字
label_of() { rex api call session.view "{\"session_id\":\"$SID\"}" | jq -r --arg w "$(tab_of "$1")" '.windows[] | select(.window_id == $w) | .label'; }
file_is() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
pick "$ONE"
NEW=$(call spawn '{"task":"Ship the release notes"}' | jq -r .id)
[ -n "$NEW" ] && [ "$NEW" != null ] || fail "spawn did not start an agent"
size "$NEW" 80 24
wait_for "the new agent did not get its task as the last argument" file_is "$TMP/spawned.task" "Ship the release notes"
file_is "$TMP/spawned.cwd" "$(cd "$TMP/proj" && pwd -P)" || fail "the new agent should start in the selected agent's directory, got: $(cat "$TMP/spawned.cwd")"
wait_for "the new agent's cat should be named after its task" named "$NEW" "Ship the release notes"
[ "$(state_of "$NEW")" = working ] || fail "the new agent should be working"
[ "$(label_of "$NEW")" = "Ship the release notes" ] || fail "the new tab should be labeled with the task, got: $(label_of "$NEW")"
NEXT=$(call spawn "{\"task\":\"Tidy up\",\"cwd\":\"$TMP\"}" | jq -r .id)
size "$NEXT" 80 24
wait_for "the second new agent did not start" file_is "$TMP/spawned.task" "Tidy up"
file_is "$TMP/spawned.cwd" "$(cd "$TMP" && pwd -P)" || fail "cwd should choose where the new agent starts, got: $(cat "$TMP/spawned.cwd")"
# 按 a 再打字也一样
block_labeled() { rex api call session.view "{\"session_id\":\"$SID\"}" | jq -r --arg l "$1" '.windows[] | select(.label == $l) | .layers[].blocks[].block_id' | head -1; }
key a
type_in "Check the logs"
has_tab() { [ -n "$(block_labeled "$1")" ]; }
wait_for "typing after a did not open a tab for the new agent" has_tab "Check the logs"
size "$(block_labeled "Check the logs")" 80 24
wait_for "the agent started with a did not get its task" file_is "$TMP/spawned.task" "Check the logs"

# 派发记录 + 待办清单。THREE 按终端认；FOUR 的记录里终端是空的，按标签页名字认；
# FIVE 在别的会话里有同名标签页，不认；ONE 的事不在清单里，用 worker 的名字；TWO 自己起过名字，自己的优先
for pair in "$FOUR $SID" "$FIVE $OTHER"; do
  set -- $pair
  rex api call session.set_window_label "{\"session_id\":\"$2\",\"window_id\":\"$(tab_of "$1" "$2")\",\"label\":\"worker-beta-000200\"}" >/dev/null || fail "could not label a tab"
done
cat >"$TMP/workers.json" <<EOF
{"_meta": {"rex_session": "$SID", "coordinator_block": ""},
 "C1:100.5": {"name": "worker-alpha-000100", "block": "$THREE", "dir": "/work", "created": 1},
 "C1:200.5": {"name": "worker-beta-000200", "block": "", "dir": "/work", "assigned": 1},
 "C2:300.5": {"name": "worker-gamma-000300", "block": "$ONE", "dir": "/work", "created": 1},
 "C1:400.5": {"name": "worker-delta-000400", "block": "$TWO", "dir": "/work", "created": 1}}
EOF
cat >"$TMP/board.json" <<'EOF'
{"at": 1, "sources": {}, "sections": {
  "todo": [
    {"id": "slack:C1:100.5", "action": "Reply to the alpha thread", "link": "https://example.com/alpha", "urgent": true,
     "slack": {"channel": "C1", "label": "alpha", "ts": "100.5", "thread_ts": "100.5"}},
    {"id": "slack:C1:400.5", "action": "Answer the delta thread", "link": "https://example.com/delta", "urgent": false,
     "slack": {"channel": "C1", "label": "delta", "ts": "400.5", "thread_ts": "400.5"}}],
  "listing": [
    {"id": "listing:beta", "action": "Check the beta listing", "link": "https://example.com/beta", "urgent": false,
     "slack": {"channel": "C1", "label": "beta", "ts": "200.5", "thread_ts": "200.5"}}],
  "skipped": []}}
EOF
call rescan >/dev/null
wait_for "an agent the workers file names by block should take the todo's text" named "$THREE" "Reply to the alpha thread"
wait_for "an agent should be matched by its tab label when the workers file has no block" named "$FOUR" "Check the beta listing"
named "$FIVE" "demo" || fail "a tab label in another session should not match, got: $(name_of "$FIVE")"
named "$ONE" "worker-gamma-000300" || fail "without a todo the worker's name should be used, got: $(name_of "$ONE")"
named "$TWO" "Write the docs today" || fail "a name you gave should win over the todo's text, got: $(name_of "$TWO")"
pick "$THREE"
wait_for "an urgent todo should say so on the last line" shows "urgent"

# 报告：每条有 agent 的待办一项，私有文件，状态变了跟着变
report_is() { [ "$(jq -r "$1" "$REPORT" 2>/dev/null)" = "$2" ]; }
wait_for "the report was not written" report_is '."slack:C1:100.5".state' working
report_is '."slack:C1:100.5".block' "$THREE" || fail "the report should name the agent's block"
report_is '."slack:C1:100.5".session_id' "$SID" || fail "the report should name the agent's session"
report_is '."listing:beta".block' "$FOUR" || fail "the report should include the agent matched by tab label"
report_is 'keys | sort | join(" ")' "listing:beta slack:C1:100.5 slack:C1:400.5" || fail "the report should have exactly the three todos with agents: $(jq -c keys "$REPORT")"
[ "$(stat -f %Lp "$REPORT")" = 600 ] || fail "the report should be private"
to_agent "$THREE" "status:state=done:app=demo"
wait_for "the report did not follow a status change" report_is '."slack:C1:100.5".state' done

# 没有链接的任务打不开
pick "$ONE"
[ "$(call link | jq -r .ok)" = false ] || fail "link should fail for a task with no link"
wait_for "link should say there is no link" shows "This agent's task has no link"
screen
pass
