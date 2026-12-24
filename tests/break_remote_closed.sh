#!/bin/sh
# Remote on, then the agent being driven is closed: later keys must not reach another agent.
. "$(dirname "$0")/lib.sh"
start_server
ALPHA=$(agent alpha "state=blocked:app=alpha")
BETA=$(agent beta "state=working:app=beta")
open_bar
wait_for "agents not listed" shows "1 needs you · 1 working"
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
wait_for "no preview" shows_in "$PEEK" "alpha is ready"
key_to "$PEEK" tab
wait_for "remote did not turn on" shows_in "$PEEK" "REMOTE"
rex api call block.close "{\"session_id\":\"$SID\",\"block_id\":\"$ALPHA\"}" >/dev/null
sleep 2
key_to "$PEEK" y enter
sleep 1
[ -z "$(got beta)" ] || { screen "$PEEK" | head -3; fail "keys meant for alpha reached beta: '$(got beta)' (remote stayed on across the target change)"; }
pass
