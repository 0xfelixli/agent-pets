#!/bin/sh
# Tiny and huge panes, help, peek, and resizing while states change.
. "$(dirname "$0")/lib.sh"
start_server
A=$(agent alpha "state=working:app=alpha")
B=$(agent beta "state=blocked:app=beta:msg=$(printf '汉字 😀' | base64)")
for i in 1 2 3 4 5 6 7 8 9; do agent d$i "state=idle:app=d$i" >/dev/null; done
open_bar
wait_for "agents not listed" shows "1 needs you · 1 working · 9 resting"
PEEK=$(call peek | jq -r .id); size "$PEEK" 80 20
wait_for "no preview" shows_in "$PEEK" "beta is ready"
for s in "1 1" "5 2" "12 2" "12 8" "20 3" "21 4" "300 100" "1 100" "300 1"; do
  size "$BAR" $s; size "$PEEK" $s; sleep 0.7
  key "shift+/"; sleep 0.3; screen | grep -q 'Drawing failed' && fail "help fails at $s"; key esc j l k
  screen | grep -q 'Drawing failed' && fail "bar fails at $s"
  screen "$PEEK" | grep -q 'Drawing failed' && fail "peek fails at $s"
done
i=0
while [ $i -lt 40 ]; do
  i=$((i + 1))
  size "$BAR" $((i * 7 % 150 + 1)) $((i * 5 % 40 + 1)); size "$PEEK" $((i * 11 % 90 + 1)) $((i % 13 + 1))
  key space; key_to "$PEEK" k
  [ $((i % 4)) = 0 ] && to_agent "$A" "status:state=blocked:app=alpha"
  [ $((i % 4)) = 2 ] && to_agent "$A" "status:state=working:app=alpha"
done
size "$BAR"; size "$PEEK" 80 20
to_agent "$A" "status:state=working:app=alpha"
wait_for "bar not restored" shows "1 needs you · 1 working · 9 resting"
[ -z "$(got beta)$(got d1)" ] || fail "resizing sent input"
pass
