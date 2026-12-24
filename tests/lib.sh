# 测试共用：起一个隔离的 Rex server（自己的 socket、配置、状态目录），开假 agent 和宠物栏。不连正在用的 Rex。需要 jq。
# 用法：在 tests/xxx.sh 开头 `. "$(dirname "$0")/lib.sh"`，然后 start_server、agent、open_bar……最后 `pass`。
# 要给插件加设置，在 start_server 之前设 SETTINGS，例如 SETTINGS='board = "/path/board.json"'。
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d /tmp/agent-pets.XXXXXX)
SOCK="unix://$TMP/s.sock"
REX=$(command -v rex) || { echo "rex not found"; exit 1; }
SID="" BAR="" SERVER=""
SETTINGS=${SETTINGS:-}

rex() { env -i HOME="$HOME" PATH="/usr/bin:/bin" "$REX" -S "$SOCK" "$@"; }
trap '[ -n "$SERVER" ] && kill $SERVER 2>/dev/null; wait 2>/dev/null; rm -rf "$TMP"' EXIT

screen() { rex capture -s "$SID" -b "${1:-$BAR}" --trim; }
fail() {
  echo "FAIL: $1"
  [ -n "$BAR" ] && { echo "--- bar"; screen 2>&1; }
  echo "--- plugin log"; grep -v -E "INFO +(control|request)" "$TMP/log" | tail -15
  exit 1
}
pass() {
  # 只认日志级别。重启插件时 server 会记一行 INFO，里面带着 error="context canceled"，那不算问题
  # 故意弄坏东西的检查用 ALLOW（一个 grep -E 的式子）放过它预期会有的那几句警告
  grep -E "agent_pets|lua" "$TMP/log" | grep -E "level=(WARN|ERROR)| (WARN|ERROR) |panic|traceback" |
    grep -v -E "${ALLOW:-^\$never\$}" && fail "the plugin logged problems"
  echo "PASS $(basename "$0")"
}
# wait_for 说明 命令...：8 秒内命令成功就继续
wait_for() {
  what=$1; shift
  n=0
  until "$@" >/dev/null 2>&1; do
    n=$((n + 1)); [ $n -gt 80 ] && fail "$what"
    sleep 0.1
  done
}
shows() { screen | grep -q -F -- "$1"; }          # 宠物栏的画面里有这段文字
shows_in() { screen "$1" | grep -q -F -- "$2"; }  # 某个窗格的画面里有这段文字

start_server() {
  mkdir -p "$TMP/config"
  # spawn 默认换成一个什么都不做的命令：哪个检查忘了设，也不会真的起一个 agent。SETTINGS 里再写 spawn 会盖掉它
  ln -s "$ROOT" "$TMP/config/agent_pets"
  echo "rex.plugin{ name = \"agent_pets\", module = \"agent_pets\", settings = { state = \"$TMP/state.json\", spawn = { \"/usr/bin/true\" }, $SETTINGS } }" >"$TMP/config/init.lua"
  # 假 agent：报告一次状态，然后把收到的每一行记到 got.<名字>。
  # 收到 status:<记录> 就改报那个状态，收到 say:<文字> 就把文字打到屏幕上，收到 quit 就退出（状态不清，像崩了一样）
  cat >"$TMP/agent.sh" <<'AGENT'
#!/bin/sh
stty -echo # 屏幕上只留它自己打的字，不留打给它的字
printf '\033]7501;%s\033\\' "$3"
echo "$2 is ready"
while IFS= read -r line; do
  printf '%s\n' "$line" >>"$1/got.$2"
  case "$line" in
    status:*) printf '\033]7501;%s\033\\' "${line#status:}" ;;
    say:*) echo "${line#say:}" ;;
    quit) exit 0 ;;
  esac
done
sleep 600
AGENT
  env -i HOME="$HOME" PATH="/usr/bin:/bin" "$REX" server run --listen "$SOCK" --state-dir "$TMP/state" \
    --config "$TMP/config/init.lua" >"$TMP/log" 2>&1 &
  SERVER=$!
  wait_for "the plugin never registered its block type" registered
  SID=$(rex new work --json | jq -r .session_id)
}
registered() { rex block types | grep -q felix.pets.bar; }

block_of() { jq -r '.. | strings | select(startswith("block:"))' | head -1; }
new_tab() { rex api call -s "${2:-$SID}" session.new_window "{\"focus\":false,\"layout\":{\"block\":$1}}" | block_of; }
# agent 名字 状态记录 [目录] [会话]：开一个假 agent，输出它的 block id
agent() {
  b=$(new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"cwd\":\"${3:-$TMP}\",\"command\":[\"/bin/sh\",\"$TMP/agent.sh\",\"$TMP\",\"$1\",\"$2\"]}}" "${4:-$SID}")
  rex block call -s "${4:-$SID}" -b "$b" resize '{"columns":80,"rows":24}' >/dev/null
  echo "$b"
}
# 没有 app 连着时窗格没有尺寸，给了尺寸才开始画
size() { rex block call -s "$SID" -b "$1" resize "{\"columns\":${2:-100},\"rows\":${3:-24}}" >/dev/null || fail "could not size $1"; }
open_bar() {
  BAR=$(new_tab '{"flavor":"felix.pets.bar","options":{}}')
  [ -n "$BAR" ] || fail "could not open the bar"
  size "$BAR" "${1:-100}" "${2:-24}"
}
call() { rex block call -s "$SID" -b "$BAR" "$@"; }         # 调宠物栏的方法
key() { rex send-key -s "$SID" -b "$BAR" "$@"; }            # 给宠物栏按键
key_to() { b=$1; shift; rex send-key -s "$SID" -b "$b" "$@"; } # 给别的窗格按键：key_to 窗格 键...
pets() { call pets | jq -r "$1"; }                          # 用 jq 取宠物栏的数据
# to_agent block 一行文字：往假 agent 里打一行
to_agent() { rex api call block.method "{\"session_id\":\"${3:-$SID}\",\"block_id\":\"$1\",\"method\":\"input\",\"args\":{\"parts\":[{\"paste\":\"$2\"},{\"key\":\"enter\"}]}}" >/dev/null; }
got() { cat "$TMP/got.$1" 2>/dev/null; }                    # 假 agent 收到过的行
active_tab() { rex api call session.view "{\"session_id\":\"${1:-$SID}\"}" | jq -r .active_window_id; }
tab_of() { rex api call session.list_blocks "{\"session_id\":\"${2:-$SID}\"}" | jq -r --arg b "$1" '.blocks[] | select(.block_id == $b) | .window_id'; }
on_tab_of() { [ "$(active_tab)" = "$(tab_of "$1")" ]; }
state_of() { pets ".pets[] | select(.id == \"$1\") | .state"; }
# 给 wait_for 用。注意 wait_for 的参数只展开一次，所以条件要写成函数，不能写成 [ "$(...)" = x ]
is_state() { [ "$(state_of "$1")" = "$2" ]; }
