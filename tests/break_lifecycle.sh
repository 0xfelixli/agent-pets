#!/bin/sh
# Plugin restarts with a prompt open, remote on and a chain pending; two bars with their own selection and marks.
. "$(dirname "$0")/lib.sh"
start_server
ALPHA=$(agent alpha "state=working:app=alpha")
BETA=$(agent beta "state=idle:app=beta")
open_bar
wait_for "agents not listed" shows "1 working · 1 resting"
FIRST=$BAR
open_bar
SECOND=$BAR
call go "{\"id\":\"$BETA\"}" >/dev/null; call mark >/dev/null
BAR=$FIRST
call go "{\"id\":\"$ALPHA\"}" >/dev/null
[ "$(call marked | jq '.ids|length')" = 0 ] || fail "marks leaked between bars"
BAR=$SECOND
[ "$(call marked | jq '.ids|length')" = 1 ] || fail "second bar lost its mark"
call go "{\"id\":\"$ALPHA\"}" >/dev/null
call chain '{"text":"chained"}' >/dev/null
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
wait_for "no preview" shows_in "$PEEK" "alpha is ready"
key_to "$PEEK" tab
wait_for "remote did not turn on" shows_in "$PEEK" "REMOTE"
key i
wait_for "no prompt" shows "Reply to alpha"
sleep 1
rex api call server.plugin_restart '{"name":"agent_pets"}' >/dev/null
wait_for "plugin not back" pets .pets
size "$BAR"; size "$FIRST"; size "$PEEK" 80 20
wait_for "bar not redrawn" shows "1 working · 1 resting"
rex send -s "$SID" -b "$BAR" "stale prompt text"; key enter
key_to "$PEEK" x enter
sleep 1
[ -z "$(got alpha)$(got beta)" ] || fail "input arrived after a restart: alpha='$(got alpha)' beta='$(got beta)'"
[ "$(call chains | jq '.chains|length')" = 1 ] || fail "pending chain lost in restart"
to_agent "$ALPHA" "status:state=done:app=alpha"
wait_for "chain did not fire after restart" grep -q chained "$TMP/got.beta"
sleep 1
[ "$(got beta | grep -c chained)" = 1 ] || fail "chain fired $(got beta | grep -c chained) times"
pass
