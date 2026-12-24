#!/bin/sh
# Two bars with different selections; the peek's own bar closes: remote must not move to the other bar's agent.
. "$(dirname "$0")/lib.sh"
start_server
ALPHA=$(agent alpha "state=working:app=alpha")
BETA=$(agent beta "state=working:app=beta")
open_bar
wait_for "agents not listed" shows "2 working"
FIRST=$BAR
open_bar
call go "{\"id\":\"$ALPHA\"}" >/dev/null   # second bar selects alpha
SECOND=$BAR BAR=$FIRST
call go "{\"id\":\"$BETA\"}" >/dev/null    # first bar selects beta and owns the peek
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
wait_for "no preview" shows_in "$PEEK" "beta is ready"
key_to "$PEEK" tab
wait_for "remote did not turn on" shows_in "$PEEK" "REMOTE"
rex api call block.close "{\"session_id\":\"$SID\",\"block_id\":\"$FIRST\"}" >/dev/null
BAR=$SECOND
sleep 2
key_to "$PEEK" z enter
sleep 1
[ -z "$(got alpha)" ] || fail "keys meant for beta reached alpha: '$(got alpha)'"
pass
