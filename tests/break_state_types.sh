#!/bin/sh
# Valid JSON with wrong element types in state.json must be ignored, not crash methods and every scan.
. "$(dirname "$0")/lib.sh"
start_server
A=$(agent alpha "state=working:app=alpha")
echo '{"chains":[1]}' >"$TMP/state.json"
rex api call server.plugin_restart '{"name":"agent_pets"}' >/dev/null
# 重启的那一下开不了窗格，等它回来。这期间被拒的请求 server 会各记一句警告，不是插件的问题
ALLOW="websocket control ended|control request complete"
can_open() { BAR=$(new_tab '{"flavor":"felix.pets.bar","options":{}}' 2>/dev/null); [ -n "$BAR" ]; }
wait_for "the plugin did not come back" can_open
size "$BAR"
wait_for "agent not listed" shows "1 working"
call chains >/dev/null 2>&1 || fail "the chains method crashes on state {\"chains\":[1]}"
pass
