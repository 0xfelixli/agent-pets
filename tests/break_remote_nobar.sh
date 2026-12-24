#!/bin/sh
# The bar of a peek is closed while remote is on: the peek must not retarget and keep typing.
. "$(dirname "$0")/lib.sh"
start_server
ALPHA=$(agent alpha "state=working:app=alpha")
BETA=$(agent beta "state=working:app=beta")
open_bar
wait_for "agents not listed" shows "2 working"
call go "{\"id\":\"$BETA\"}" >/dev/null
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
wait_for "no preview" shows_in "$PEEK" "beta is ready"
key_to "$PEEK" tab
wait_for "remote did not turn on" shows_in "$PEEK" "REMOTE"
rex api call block.close "{\"session_id\":\"$SID\",\"block_id\":\"$BAR\"}" >/dev/null
BAR=""
sleep 2
key_to "$PEEK" z enter
sleep 1
[ -z "$(got alpha)" ] || { screen "$PEEK" | head -3; fail "keys meant for beta reached alpha: '$(got alpha)' (bar closed, peek picked another agent with remote still on)"; }
pass
