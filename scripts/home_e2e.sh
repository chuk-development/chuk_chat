#!/usr/bin/env bash
# End-to-end check of the HTML Home on Linux (docs/HOME_HTML.md, CHAT-362).
# Headless: its own Xvfb, never the owner's screen. Needs the harness build:
#   flutter build linux --profile --no-pub --target tool/home_e2e.dart
#
#   scripts/home_e2e.sh start [script]   start Xvfb + app (script=1: model
#                                        edit at 8 s, tab switch at 12 s)
#   scripts/home_e2e.sh shot NAME        PNG of the app window only
#   scripts/home_e2e.sh click X Y        a real click into the page
#   scripts/home_e2e.sh burst NAME N     N PNGs, 60 ms apart (flicker check)
#   scripts/home_e2e.sh state            the stored tracker state
#   scripts/home_e2e.sh stop             stop app (keeps the state)
#   scripts/home_e2e.sh clean            stop all and drop the state
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null && pwd)"
app="$root/build/linux/x64/profile/bundle/chuk_chat"
out="$root/_scratch/home-html"
run="$out/run"
display=":177"
mkdir -p "$out" "$run"

window() {
  local pid
  pid="$(cat "$run/app.pid")"
  [[ "$(readlink -f "/proc/$pid/exe")" == "$app" ]] || { echo "app not running" >&2; exit 1; }
  DISPLAY=$display xdotool search --onlyvisible --pid "$pid" | tail -1
}

case "${1:-}" in
  start)
    if ! pgrep -f "Xvfb $display " >/dev/null; then
      Xvfb "$display" -screen 0 1440x900x24 -nolisten tcp >/dev/null 2>&1 &
      sleep 1
    fi
    # Apart from the owner's app: a second instance with its own data folders.
    CHUK_MULTI_INSTANCE=1 XDG_DATA_HOME="$run/xdg/data" \
      XDG_CONFIG_HOME="$run/xdg/config" XDG_CACHE_HOME="$run/xdg/cache" \
      HOME_E2E_DIR="$run" HOME_E2E_SCRIPT="${2:-0}" DISPLAY=$display GDK_BACKEND=x11 \
      setsid "$app" >"$run/app.log" 2>&1 < /dev/null &
    echo $! > "$run/app.pid"
    for _ in $(seq 1 50); do
      w="$(DISPLAY=$display xdotool search --onlyvisible --pid "$(cat "$run/app.pid")" 2>/dev/null | tail -1 || true)"
      [[ -n "$w" ]] && break
      sleep 0.2
    done
    DISPLAY=$display xdotool windowsize "$w" "${HOME_E2E_W:-420}" "${HOME_E2E_H:-860}"
    DISPLAY=$display xdotool windowmove "$w" 0 0
    echo "started pid=$(cat "$run/app.pid") window=$w"
    ;;
  shot)
    w="$(window)"
    DISPLAY=$display import -window "$w" "$out/$2.png"
    echo "$out/$2.png"
    ;;
  click)
    w="$(window)"
    DISPLAY=$display xdotool mousemove --window "$w" "$2" "$3" click 1
    ;;
  burst)
    w="$(window)"
    for i in $(seq -w 1 "$3"); do
      DISPLAY=$display import -window "$w" "$run/$2_$i.png"
      sleep 0.06
    done
    ;;
  state)
    cat "$run/state.json"; echo
    ;;
  stop)
    pid="$(cat "$run/app.pid")"
    kill "$pid" 2>/dev/null || true
    sleep 1
    ;;
  clean)
    "$0" stop || true
    pkill -f "Xvfb $display " || true
    rm -rf "$run"
    ;;
  *) sed -n 2,14p "$0"; exit 2 ;;
esac
