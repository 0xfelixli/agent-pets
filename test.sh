#!/bin/sh
# plugin.lua 的端到端检查：起一个隔离的 Rex server（自己的 socket、配置、状态目录），
# 开几个报告不同状态的终端和一个宠物栏，核对画面、选中和跳转。不连正在用的 Rex。需要 jq。
# 用法：./test.sh        通过时最后一行是 PASS；失败时打印画面和 server 日志，返回 1
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d /tmp/agent-pets.XXXXXX)
SOCK="unix://$TMP/s.sock"
REX=$(command -v rex) || { echo "rex not found"; exit 1; }
rex() { env -i HOME="$HOME" PATH="/usr/bin:/bin" "$REX" -S "$SOCK" "$@"; }

mkdir -p "$TMP/config"
ln -s "$HERE/plugin.lua" "$TMP/config/agent_pets.lua"
echo 'rex.plugin{ name = "agent_pets", module = "agent_pets" }' >"$TMP/config/init.lua"
# 假 agent：报告一次状态然后不退出，否则 working / blocked 的记录会被清掉
printf '%s\n' '#!/bin/sh' 'printf "\033]7501;%s\033\\" "$1"' 'sleep 600' >"$TMP/agent.sh"
env -i HOME="$HOME" PATH="/usr/bin:/bin" "$REX" server run --listen "$SOCK" --state-dir "$TMP/state" \
  --config "$TMP/config/init.lua" >"$TMP/log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null; wait $SERVER 2>/dev/null; rm -rf "$TMP"' EXIT

SID="" BAR=""
screen() { rex capture -s "$SID" -b "$BAR" --trim; }
fail() {
  echo "FAIL: $1"
  [ -n "$BAR" ] && { echo "--- screen"; screen 2>&1; }
  echo "--- log"; tail -30 "$TMP/log"
  exit 1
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
shows() { screen | grep -q -F -- "$1"; }
registered() { rex block types | grep -q felix.pets.bar; }
new_tab() { rex api call -s "$SID" session.new_window "{\"layout\":{\"block\":$1}}" | jq -r '.. | strings | select(startswith("block:"))' | head -1; }
agent() { new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"command\":[\"/bin/sh\",\"$TMP/agent.sh\",\"$1\"]}}"; }
active_tab() { rex api call session.view "{\"session_id\":\"$SID\"}" | jq -r .active_window_id; }
tab_of() { rex api call session.list_blocks "{\"session_id\":\"$SID\"}" | jq -r --arg b "$1" '.blocks[] | select(.block_id == $b) | .window_id'; }
on_tab_of() { [ "$(active_tab)" = "$(tab_of "$1")" ]; }

wait_for "the plugin never registered its block type" registered
SID=$(rex new work --json | jq -r .session_id)
WORKING=$(agent "state=working:app=demo")
BLOCKED=$(agent "state=blocked:kind=question:app=demo:msg=$(printf 'Deploy to prod?' | base64)")
DONE=$(agent "state=done:app=demo")
IDLE=$(agent "state=idle:app=demo")
BAR=$(new_tab '{"flavor":"felix.pets.bar","options":{}}')
[ -n "$BAR" ] || fail "could not open the bar"
# 没有 app 连着时窗格没有尺寸，给了尺寸才开始画
rex block call -s "$SID" -b "$BAR" resize '{"columns":60,"rows":22}' >/dev/null || fail "could not size the bar"

wait_for "the bar never listed all four agents" shows "1 needs you · 1 done · 1 working · 1 idle"
shows "( O.O )" || fail "the blocked cat is missing"
shows "/\\_/\\ ?" || fail "a question should show ? above the cat"
shows "Deploy to prod?" || fail "the footer should show the selected agent's message"

# 最需要你的排最前
ORDER=$(rex block call -s "$SID" -b "$BAR" pets | jq -r '[.pets[].state] | join(" ")')
[ "$ORDER" = "blocked done working idle" ] || fail "wrong order: $ORDER"
[ "$(rex block call -s "$SID" -b "$BAR" pets | jq -r '.pets[0].id')" = "$BLOCKED" ] || fail "the first cat should be the blocked terminal"

# l 右移一格选中 done 那只，回车跳到它的标签页
rex send-key -s "$SID" -b "$BAR" l
wait_for "l did not select the next cat" shows "2/4"
rex send-key -s "$SID" -b "$BAR" enter
wait_for "enter did not go to the done agent's tab" on_tab_of "$DONE"

# 点第一只（blocked）跳过去
rex api call block.event "{\"session_id\":\"$SID\",\"block_id\":\"$BAR\",\"event\":{\"type\":\"mouse\",\"payload\":{\"action\":\"press\",\"button\":\"left\",\"x\":3,\"y\":3}}}" >/dev/null
wait_for "a click did not go to the blocked agent's tab" on_tab_of "$BLOCKED"

# go 方法和点击一样，给脚本用
rex block call -s "$SID" -b "$BAR" go "{\"id\":\"$IDLE\"}" >/dev/null || fail "the go method failed"
wait_for "go did not go to the idle agent's tab" on_tab_of "$IDLE"
shows "4/4" || fail "go should select the cat it goes to"

grep -i "agent_pets" "$TMP/log" | grep -i -E "error|panic|traceback" && fail "the plugin logged errors"
screen
echo PASS
