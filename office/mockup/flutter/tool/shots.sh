#!/usr/bin/env bash
# Takes the 6 contract screenshots (office/mockup/DESIGN.md) of the Flutter
# mockup, headless, on a private Xvfb display. Never touches the user's display.
#
#   tool/shots.sh [outDir] [shot-name ...]
#
# Deep links are --dart-define values, so every shot is its own release build.
# Default outDir: <repo>/_scratch/office-mockup/flutter
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$root/../../.." && pwd)"
out="${1:-$repo/_scratch/office-mockup/flutter}"
shift || true
mkdir -p "$out"

# name | APP | OVERLAY | THEME
SHOTS=(
  "1_docs.png docs none light"
  "2_sheets.png sheets none light"
  "3_slides.png slides none light"
  "4_share.png docs share light"
  "5_history.png docs history light"
  "6_docs_dark.png docs none dark"
)

# Free display number from :77 upwards.
disp=77
while [ -e "/tmp/.X11-unix/X$disp" ] || [ -e "/tmp/.X$disp-lock" ]; do disp=$((disp + 1)); done

Xvfb ":$disp" -screen 0 1440x900x24 -nolisten tcp >/dev/null 2>&1 &
xvfb_pid=$!
app_pid=""
cleanup() {
  [ -n "$app_pid" ] && kill "$app_pid" 2>/dev/null || true
  kill "$xvfb_pid" 2>/dev/null || true
}
trap cleanup EXIT
sleep 1

cd "$root"
for spec in "${SHOTS[@]}"; do
  read -r name app overlay theme <<<"$spec"
  if [ "$#" -gt 0 ] && [[ " $* " != *" $name "* ]]; then continue; fi
  echo "== $name (APP=$app OVERLAY=$overlay THEME=$theme)"
  flutter build linux --release --no-tree-shake-icons \
    --dart-define=APP="$app" --dart-define=OVERLAY="$overlay" --dart-define=THEME="$theme" >/dev/null
  # Only this process sees the private display; no Wayland, no user session.
  env -u WAYLAND_DISPLAY DISPLAY=":$disp" GDK_BACKEND=x11 \
    "$root/build/linux/x64/release/bundle/office_mockup" >/dev/null 2>&1 &
  app_pid=$!
  sleep 6
  import -display ":$disp" -window root "$out/$name"
  kill "$app_pid" 2>/dev/null || true
  wait "$app_pid" 2>/dev/null || true
  app_pid=""
done
echo "saved to $out"
