#!/bin/sh
# Pure viewing sends nothing; after the list reorders, reply / broadcast / hand-off still hit the selected agent only.
. "$(dirname "$0")/lib.sh"
start_server
A=$(agent a "state=working:app=a"); B=$(agent b "state=idle:app=b"); C=$(agent c "state=done:app=c")
open_bar
wait_for "agents not listed" shows "1 to review · 1 working · 1 resting"
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
wait_for "no preview" shows_in "$PEEK" "c is ready"
key l l h j k space space r "shift+/" esc w "shift+m"
key_to "$PEEK" k k j up down pageup pagedown home end y 1 enter space
for x in 1 2; do rex api call block.event "{\"session_id\":\"$SID\",\"block_id\":\"$PEEK\",\"event\":{\"type\":\"mouse\",\"payload\":{\"action\":\"press\",\"button\":\"wheel_up\",\"x\":3,\"y\":3}}}" >/dev/null 2>&1; done
call pets >/dev/null; call marked >/dev/null; call chains >/dev/null; call conflicts >/dev/null
sleep 2
[ -z "$(got a)$(got b)$(got c)" ] || fail "viewing sent input: a='$(got a)' b='$(got b)' c='$(got c)'"

call go "{\"id\":\"$B\"}" >/dev/null
to_agent "$A" "status:state=blocked:app=a"      # a moves to the front, b changes index
wait_for "a not blocked" is_state "$A" blocked
: >"$TMP/got.a"
call reply '{"text":"r-to-b"}' >/dev/null
call broadcast '{"text":"bc-to-b"}' >/dev/null
call mark >/dev/null
call go "{\"id\":\"$C\"}" >/dev/null
to_agent "$A" "status:state=working:app=a"
wait_for "a not working" is_state "$A" working
: >"$TMP/got.a"
call handoff '{"text":"ho-to-b"}' >/dev/null
sleep 1
for m in r-to-b bc-to-b ho-to-b; do got b | grep -q -- "$m" || fail "b did not get $m"; done
[ -z "$(got a)$(got c)" ] || fail "wrong target: a='$(got a)' c='$(got c)'"
# reorder while the reply prompt is open
call go "{\"id\":\"$B\"}" >/dev/null
key i
wait_for "no prompt" shows "Reply to b"
to_agent "$C" "status:state=blocked:app=c"
wait_for "c not blocked" shows "1 needs you"   # no method calls: they queue behind the open prompt
: >"$TMP/got.c"
rex send -s "$SID" -b "$BAR" "typed-to-b"; key enter
wait_for "b did not get the typed reply" grep -q typed-to-b "$TMP/got.b"
[ -z "$(got a)$(got c)" ] || fail "typed reply went elsewhere"
pass
