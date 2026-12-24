#!/bin/sh
# Valid JSON with wrong element types in state.json must be ignored, not crash methods and every scan.
. "$(dirname "$0")/lib.sh"
start_server
A=$(agent alpha "state=working:app=alpha")
echo '{"chains":[1]}' >"$TMP/state.json"
rex api call server.plugin_restart '{"name":"agent_pets"}' >/dev/null
open_bar
wait_for "agent not listed" shows "1 working"
call chains >/dev/null 2>&1 || fail "the chains method crashes on state {\"chains\":[1]}"
pass
