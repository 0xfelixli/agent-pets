#!/bin/sh
# Remote on in a peek narrower than 20 columns (or lower than 3 rows): nothing is drawn, keys are still forwarded.
. "$(dirname "$0")/lib.sh"
start_server
ALPHA=$(agent alpha "state=working:app=alpha")
open_bar
wait_for "agent not listed" shows "1 working"
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
wait_for "no preview" shows_in "$PEEK" "alpha is ready"
key_to "$PEEK" tab
wait_for "remote did not turn on" shows_in "$PEEK" "REMOTE"
size "$PEEK" 19 10
sleep 1.5
key_to "$PEEK" q enter
sleep 1
shown=$(screen "$PEEK" | tr -d ' \n')
if [ -z "$shown" ] && [ -n "$(got alpha)" ]; then
  fail "peek at 19x10 is blank (no REMOTE mark) yet forwarded '$(got alpha)' to the agent"
fi
pass
