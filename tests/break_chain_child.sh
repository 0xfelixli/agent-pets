#!/bin/sh
# A chain says "when it finishes". A finished sub-record (id=...) while the agent itself still works must not fire it.
. "$(dirname "$0")/lib.sh"
start_server
LEAD=$(agent lead "state=working:app=lead")
NEXT=$(agent next "state=idle:app=next")
open_bar
wait_for "agents not listed" shows "1 working · 1 resting"
call go "{\"id\":\"$NEXT\"}" >/dev/null; call mark >/dev/null
call go "{\"id\":\"$LEAD\"}" >/dev/null
call chain '{"text":"lead is finished, continue"}' >/dev/null
to_agent "$LEAD" "status:state=done:id=subtask:app=lead"   # one worker done, root record still working
sleep 2
[ -z "$(got next)" ] || fail "chain fired although the root record is still working (bar shows state '$(state_of "$LEAD")'): $(got next | head -1)"
pass
