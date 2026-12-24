#!/bin/sh
# A chain fires on its own, later. It must not paste text + Enter into an agent that is sitting at a permission prompt.
. "$(dirname "$0")/lib.sh"
start_server
SRC=$(agent src "state=working:app=src")
DST=$(agent dst "state=idle:app=dst")
open_bar
wait_for "agents not listed" shows "1 working · 1 resting"
call go "{\"id\":\"$DST\"}" >/dev/null; call mark >/dev/null
call go "{\"id\":\"$SRC\"}" >/dev/null
call chain '{"text":"continue"}' >/dev/null
to_agent "$DST" "status:state=blocked:kind=permission:app=dst"
wait_for "dst not blocked" is_state "$DST" blocked
: >"$TMP/got.dst"
to_agent "$SRC" "status:state=done:app=src"
sleep 2
[ -z "$(got dst)" ] || fail "an automatic chain submitted '$(got dst | head -1)' + Enter into a permission prompt"
pass
