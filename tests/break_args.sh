#!/bin/sh
# Bad method arguments are rejected or harmless.
. "$(dirname "$0")/lib.sh"
SETTINGS='spawn = { "/usr/bin/true" }'
start_server
A=$(agent alpha "state=working:app=alpha")
open_bar
wait_for "agent not listed" shows "1 working"
for args in '{"id":""}' '{"id":"block:nope"}' '{"id":5}' '{"id":null}'; do
  call go "$args" 2>/dev/null | jq -e '.ok == true' >/dev/null 2>&1 && fail "go accepted $args"
done
for m in reply broadcast handoff chain task spawn; do
  for args in '{"text":5}' '{"task":[]}' '{"text":""}' '{"task":"  "}' 'null' '[]'; do
    case "$args" in
      '{"task":"  "}') [ $m = spawn ] || continue ;;
      '{"text":""}') [ $m = spawn ] && continue ;;
      '{"task":[]}') [ $m = spawn ] || continue ;;   # unknown to the others: they would open a prompt
      'null' | '[]') continue ;;   # would open an input prompt
    esac
    case "$m$args" in spawn'{"text":5}') continue ;; esac
    call $m "$args" >/dev/null 2>&1
  done
done
call nosuchmethod >/dev/null 2>&1 && fail "unknown method succeeded"
big=$(head -c 100000 /dev/zero | tr '\0' 'A')
call task "{\"text\":\"$big\",\"link\":\"$big\"}" >/dev/null || fail "100 kB task failed"
wait_for "bar broken after a 100 kB task" shows "1/1 AAAA"
call task '{"text":"a\nb\u001b]52;c;Zm9v\u0007c"}' >/dev/null || fail "control characters in a task failed"
sleep 1
rex capture -s "$SID" -b "$BAR" --format=vt | LC_ALL=C grep -q ']52;' && ! rex capture -s "$SID" -b "$BAR" | grep -q '�' && fail "OSC 52 from a task name reached the bar's screen"
[ "$(screen | grep -c .)" -le 8 ] || fail "a task name with a newline broke the layout"
[ -z "$(got alpha)" ] || fail "bad arguments sent input: $(got alpha | head -c 100)"
pass
