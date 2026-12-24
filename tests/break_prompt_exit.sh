#!/bin/sh
# The agent exits to a shell while the reply prompt is open: the text must not be run by that shell.
. "$(dirname "$0")/lib.sh"
start_server
cat >"$TMP/quitter.sh" <<'Q'
printf '\033]7501;state=working:app=demo\033\\'
stty -echo
echo "quitter is ready"
IFS= read -r line               # "quit": the agent leaves and a shell takes over the terminal
printf '\033]7501;state=clear\033\\'
stty echo
exec /bin/sh -i
Q
A=$(new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"command\":[\"/bin/sh\",\"$TMP/quitter.sh\"]}}")
size "$A" 80 24
open_bar
wait_for "agent not listed" shows "1 working"
key i
wait_for "no reply prompt" shows "Reply to demo"
to_agent "$A" "quit"
# no method calls here: they queue behind the open prompt
wait_for "the cat did not go away" shows "no agents"
rex send -s "$SID" -b "$BAR" "touch $TMP/executed"
key enter
sleep 1.5
[ ! -e "$TMP/executed" ] || { screen "$A"; fail "the reply was typed into the shell left behind by the agent, and ran"; }
pass
