#!/bin/sh
# spawn with a directory that does not exist must not start the agent somewhere else and report ok.
. "$(dirname "$0")/lib.sh"
printf 'pwd -P >"%s/spawned.cwd"\nsleep 600\n' "$TMP" >"$TMP/spawned.sh"
SETTINGS="spawn = { \"/bin/sh\", \"$TMP/spawned.sh\" }"
start_server
open_bar
r=$(call spawn "{\"task\":\"delete the build output\",\"cwd\":\"$TMP/removed-worktree\"}") || fail "the spawn call itself failed"
id=$(echo "$r" | jq -r '.id // empty')
[ -z "$id" ] && pass && exit 0
size "$id" 80 24
wait_for "spawned command did not run" test -s "$TMP/spawned.cwd"
fail "cwd does not exist, yet spawn returned $(echo "$r" | jq -c .ok) and ran the agent in $(cat "$TMP/spawned.cwd")"
