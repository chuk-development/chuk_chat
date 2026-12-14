#!/usr/bin/env bash
# Run only in a disposable X11 session. This moves the session's mouse.
set -euo pipefail
cd "$(dirname "$0")"
/usr/bin/python3 overlay.py &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
windows() { xdotool search --onlyvisible --pid "$pid" --name '^Chuk Overlay$'; }
for _ in {1..50}; do
  if id=$(windows); then break; fi
  sleep .1
done
eval "$(xdotool getwindowgeometry --shell "$id")"
read -r screen_width _ < <(xdotool getdisplaygeometry)
(( X == (screen_width - WIDTH) / 2 && Y >= 0 && Y < 120 ))
click_symbol() { xdotool mousemove "$((X+130))" "$((Y+38))" click "$1"; }
click_symbol 1
sleep .3
click_symbol 1
sleep .5
[[ $(windows | wc -l) == 2 ]]
pointer=$(windows | grep -vx "$id")
first=$(xdotool getwindowgeometry "$pointer")
sleep .4
[[ $(xdotool getwindowgeometry "$pointer") != "$first" ]]
# Stop and verify the cursor disappears immediately.
xdotool mousemove "$((X+200))" "$((Y+87))" click 1
sleep .3
[[ $(windows) == "$id" ]]
click_symbol 3
sleep .3
if kill -0 "$pid" 2>/dev/null; then exit 1; fi
wait "$pid"
echo "Passed on DISPLAY=$DISPLAY at $X,$Y"
