#!/bin/sh
# Hostile msg/title/screen text: layout holds, nothing is injected into our panes, no warnings.
. "$(dirname "$0")/lib.sh"
start_server
b64() { printf "$1" | base64 | tr -d '\n'; }
long=$(printf '\346\261\211%.0s' $(seq 1 600) | base64 | tr -d '\n')
over=$(head -c 10240 /dev/zero | tr '\0' L | base64 | tr -d '\n')
# emit NAME TITLE-ESCAPES MSG: an agent that sets a hostile terminal title, then reports
hostile() {
  cat >"$TMP/$1.sh" <<H
printf '$2'
printf '\\033]7501;state=working:app=demo\\033\\\\'   # stays if the next report is rejected
printf '\\033]7501;state=working:app=demo:msg=$3\\033\\\\'
printf 'screen \\033]52;c;aW5qZWN0\\007 \\033]8;;http://evil.example\\033\\\\link\\033]8;;\\033\\\\ bad\\377\\376\\200utf \\342\\200\\256rtl e\\314\\201\\314\\201 \\360\\237\\230\\200 \\346\\261\\211\\tTAB\\n'
sleep 600
H
  t=$(new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"command\":[\"/bin/sh\",\"$TMP/$1.sh\"]}}")
  size "$t" 80 24
  echo "$t"
}
h1=$(hostile h1 '\033]0;evil\001\002\033[31mred\007' "$(b64 'x\342\200\256gnp.exe')")
h2=$(hostile h2 '\033]2;bad\377\376utf\007' "$(b64 'bad\377utf')")
h3=$(hostile h3 '\033]2;\342\200\256rtl e\314\201\007' "$(b64 'esc\033[2J')")
h4=$(hostile h4 "\033]2;$(head -c 10240 /dev/zero | tr '\0' T)\007" "$over")
h5=$(hostile h5 '\033]2;\346\261\211\346\261\211\346\261\211\346\261\211\346\261\211\346\261\211\346\261\211\346\261\211\346\261\211\346\261\211\346\261\211\360\237\230\200\007' "$long")
h6=$(hostile h6 '\033]2;a\302\233b\007' "$(b64 'nl\nnl')")
open_bar
PEEK=""
all() { [ "$(pets '.pets|length')" = 6 ]; }
wait_for "not every agent listed" all
sleep 11   # one full scan, so every title is read
# every "where" line must have its cats on the 18-column grid, and no line may exceed the pane
grid() {
  screen "$1" | python3 -I -c '
import sys, unicodedata as u
def w(s): return sum(0 if u.combining(c) or u.category(c) in ("Cf","Mn") else 2 if u.east_asian_width(c) in "WF" else 1 for c in s)
for line in sys.stdin.read().split("\n"):
    if w(line) > 100: sys.exit("line wider than the pane: %r" % line)
    i = -1 if line[:1].isdigit() else line.find("work·")   # not the detail line
    while i >= 0:
        if w(line[:i]) % 18 != 1: sys.exit("misaligned column %d: %r" % (w(line[:i]), line))
        i = line.find("work·", i + 1)
'
}
grid "$BAR" || fail "layout broken"
call peek >/dev/null
for id in $(pets '.pets[].id'); do
  call go "{\"id\":\"$id\"}" >/dev/null
  [ -n "$PEEK" ] || { PEEK=$(rex api call session.list_blocks "{\"session_id\":\"$SID\"}" | jq -r '.blocks[]|select(.flavor=="felix.pets.peek").block_id'); size "$PEEK" 40 12; }
  sleep 0.5
  for p in "$BAR" "$PEEK"; do
    for fmt in vt html; do
      rex capture -s "$SID" -b "$p" --format=$fmt | LC_ALL=C grep -E -q ']52;|evil\.example"|\]8;[^;]*;http' && fail "injected sequence in $p ($fmt)"
    done
    screen "$p" | grep -q 'Drawing failed' && fail "drawing failed"
  done
done
shows_in "$PEEK" "screen" || fail "the preview lost the screen text"
pass
