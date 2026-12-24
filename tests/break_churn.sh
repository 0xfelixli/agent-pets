#!/bin/sh
# 60 agents in 3 sessions flapping for 20 s, then closes of selected / peeked / remote / marked / chain ends, then a killed session.
. "$(dirname "$0")/lib.sh"
start_server
S2=$(rex new two --json | jq -r .session_id)
S3=$(rex new three --json | jq -r .session_id)
cat >"$TMP/flap.sh" <<'F'
stty -echo
printf '\033]7501;state=working:app=%s\033\\' "$2"
echo "$2 is ready"
( while [ ! -e "$1/flap" ]; do sleep 0.2; done
  while [ -e "$1/flap" ]; do
    for s in blocked done working idle error; do printf '\033]7501;state=%s:app=%s\033\\' $s "$2"; sleep 0.25; done
  done
  printf '\033]7501;state=working:app=%s\033\\' "$2" ) &
while IFS= read -r line; do printf '%s\n' "$line" >>"$1/got.$2"; done
sleep 600
F
n=0
for s in "$SID" "$S2" "$S3"; do
  i=0
  while [ $i -lt 20 ]; do
    i=$((i + 1)); n=$((n + 1))
    b=$(new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"command\":[\"/bin/sh\",\"$TMP/flap.sh\",\"$TMP\",\"f$n\"]}}" "$s")
    rex block call -s "$s" -b "$b" resize '{"columns":80,"rows":24}' >/dev/null
    eval "f$n=$b"
  done
done
open_bar 100 30
count() { [ "$(pets '.pets|length')" = "$1" ]; }
states() { [ "$(pets '[.pets[].state]|unique|join(",")')" = "$1" ]; }
wait_for "60 agents not listed" count 60
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
: >"$TMP/flap"
end=$(($(date +%s) + 20))
while [ "$(date +%s)" -lt $end ]; do key space l j; key_to "$PEEK" k j; done
rm "$TMP/flap"
sleep 4
wait_for "bar did not settle after flapping: $(pets '[.pets[].state]|group_by(.)|map([.[0],length])|tostring')" states working
[ -z "$(cat "$TMP"/got.* 2>/dev/null)" ] || fail "flapping sent input"

close() { rex api call block.close "{\"session_id\":\"${2:-$SID}\",\"block_id\":\"$1\"}" >/dev/null || fail "close failed"; }
call go "{\"id\":\"$f1\"}" >/dev/null; close "$f1"                         # selected and previewed
wait_for "f1 not dropped" count 59
call go "{\"id\":\"$f2\"}" >/dev/null; call mark >/dev/null
call go "{\"id\":\"$f3\"}" >/dev/null; call chain '{"text":"from-f3"}' >/dev/null
close "$f2"                                                                # marked, and the chain target
wait_for "f2 not dropped" count 58
call go "{\"id\":\"$f4\"}" >/dev/null; call mark >/dev/null
call go "{\"id\":\"$f5\"}" >/dev/null; call chain '{"text":"from-f5"}' >/dev/null
close "$f5"                                                                # chain source
wait_for "f5 not dropped" count 57
[ "$(call marked | jq '.ids|length')" = 0 ] || fail "marks left over"
call rescan >/dev/null
chains_gone() { [ "$(call chains | jq '.chains|length')" = 0 ]; }
wait_for "chains of closed agents remain: $(call chains)" chains_gone
call go "{\"id\":\"$f25\"}" >/dev/null
rex kill two >/dev/null || fail "could not kill a session"
call rescan >/dev/null
wait_for "killed session's agents remain ($(pets '.pets|length'))" count 37
size "$BAR" 100 30
wait_for "bar header wrong" shows "37 working"
[ -z "$(cat "$TMP"/got.* 2>/dev/null)" ] || fail "something was sent: $(cat "$TMP"/got.*)"
pass
