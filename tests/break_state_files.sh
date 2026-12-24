#!/bin/sh
# Corrupt, empty, non-object, 60 MB and unwritable state files: the bar must still work.
. "$(dirname "$0")/lib.sh"
mkdir "$TMP/st"
ALLOW="does not hold a saved state|could not save"
start_server
A=$(agent alpha "state=done:app=alpha")
open_bar
wait_for "agent not listed" shows "1 to review"
restart() {
  rex api call server.plugin_restart '{"name":"agent_pets"}' >/dev/null || fail "restart failed"
  wait_for "plugin not back" pets .pets
  size "$BAR"
}
for content in 'garbage{{{' '' 'null' '[]' '"x"' '{"chains":5,"tasks":"x","seen":null}'; do
  printf '%s' "$content" >"$TMP/state.json"
  restart
  wait_for "bar broken after state '$content'" shows "1 to review"
  call task '{"text":"t1"}' >/dev/null || fail "task failed after state '$content'"
  wait_for "state not rewritten after '$content'" grep -q t1 "$TMP/state.json"
  call task '{"text":""}' >/dev/null
  sleep 1
done
python3 -I -c 'import json;print(json.dumps({"seen":{"block:%d"%i:"x"*40 for i in range(1000000)}}))' >"$TMP/state.json"
restart
wait_for "bar broken with a huge state file" shows "1 to review"
small() { [ "$(wc -c <"$TMP/state.json")" -lt 1000 ]; }
wait_for "stale entries of a huge state file were not pruned" small
rm -f "$TMP/state.json"; mkdir "$TMP/state.json"   # cannot be replaced
call task '{"text":"t2"}' >/dev/null || fail "task failed with an unwritable state path"
sleep 1.5
wait_for "bar broken with an unwritable state path" shows "t2"
pass
