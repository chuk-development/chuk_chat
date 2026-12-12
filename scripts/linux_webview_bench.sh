#!/usr/bin/env bash
# Build tool/linux_webview_bench.dart first. This runner needs Python 3, Xvfb,
# xauth, dbus-run-session and the same desktop libraries as the Linux app.
# Usage: scripts/linux_webview_bench.sh [--wayland] [--click] [bundle-directory]
# --wayland uses a private headless Wayfire compositor with a GPU render node.
# --click activates the test page with xdotool (X11) or Wayfire's virtual seat.
set -euo pipefail
umask 077

click=0
wayland=0
while [[ ${1:-} == --* ]]; do
  case "$1" in
    --click) click=1 ;;
    --wayland) wayland=1 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
app=$(realpath "${1:-build/linux/x64/release/bundle}/chuk_chat")
if [[ ! -x "$app" ]] || ! grep -aFq CHUK_BENCH_RENDERER "$(dirname "$app")/lib/libapp.so"; then
  echo "Build tool/linux_webview_bench.dart before running this probe." >&2
  exit 2
fi
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
mkdir -m 700 "$root"/{home,run,tmp}
# None of the live desktop's display, D-Bus, session or application settings
# enter the benchmark. Only sockets under this private directory are used.
session=(env -i HOME="$root/home" XDG_RUNTIME_DIR="$root/run" TMPDIR="$root/tmp"
  PATH=/usr/bin:/bin LANG=C.UTF-8 CHUK_MULTI_INSTANCE=1)

if (( wayland )); then
  # Here we can time rAF callbacks, but do not assume every single frame
  # reached the monitor. The independent pixel sampler below is X11 only.
  "${session[@]}" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 \
    WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128 _WAYFIRE_SOCKET="$root/run/bench.socket" \
    dbus-run-session -- bash -s -- "$app" "$click" <<'WAYLAND'
set -euo pipefail
cat > "$HOME/wayfire.ini" <<'CONFIG'
[core]
plugins = ipc stipc
xwayland = false
[output:HEADLESS-1]
mode = 1600x1000@60000
CONFIG
wayfire -c "$HOME/wayfire.ini" >"$HOME/wayfire.log" 2>&1 &
wm=$!
cleanup() {
  if [[ -n ${probe:-} ]]; then kill "$probe" 2>/dev/null || true; fi
  kill "$wm" 2>/dev/null || true
  wait "$wm" 2>/dev/null || true
}
trap cleanup EXIT
for _ in {1..100}; do
  if [[ -S $_WAYFIRE_SOCKET ]]; then break; fi
  if ! kill -0 "$wm" 2>/dev/null; then break; fi
  sleep .05
done
WAYLAND_DISPLAY=$(find "$XDG_RUNTIME_DIR" -type s -name 'wayland-*' -printf '%f' -quit)
export WAYLAND_DISPLAY
if [[ ! -S $_WAYFIRE_SOCKET || ! -S $XDG_RUNTIME_DIR/$WAYLAND_DISPLAY ]]; then
  tail -n 10 "$HOME/wayfire.log" >&2
  exit 1
fi
timeout 60s "$1" &
probe=$!
if (( $2 )); then
  sleep 2.45
  python3 - "$_WAYFIRE_SOCKET" <<'GESTURE'
import json
import socket
import sys
import time

with socket.socket(socket.AF_UNIX) as seat:
    seat.settimeout(2)
    seat.connect(sys.argv[1])
    for action, args in [
        ("move_cursor", {"x": 720, "y": 365}),
        ("feed_button", {"combo": "BTN_LEFT", "mode": "full"}),
    ]:
        message = json.dumps({"method": "stipc/" + action, "data": args}).encode()
        seat.sendall(len(message).to_bytes(4, "little") + message)
        length = int.from_bytes(seat.recv(4, socket.MSG_WAITALL), "little")
        if json.loads(seat.recv(length, socket.MSG_WAITALL)).get("result") != "ok":
            sys.exit("Virtual pointer action failed")
        time.sleep(.07)
GESTURE
fi
wait "$probe"
probe=
WAYLAND
  exit 0
fi

"${session[@]}" \
  xvfb-run -a -s '-screen 0 1280x800x24 -nolisten tcp' \
  dbus-run-session -- python3 - "$app" "$click" <<'PY'
import ctypes as c
import json
import subprocess
import sys
import time

# Read a single pixel in the coloured strip in the centre of the web page.
# Each (green, blue) pair encodes one workload and its rolling frame ID.
x11 = c.CDLL("libX11.so.6")
pointer, word, integer = c.c_void_p, c.c_ulong, c.c_int


def function(name, result, *args):
    fn = getattr(x11, name)
    fn.restype = result
    fn.argtypes = args
    return fn


display = function("XOpenDisplay", pointer, c.c_char_p)(None)
if not display:
    sys.exit("Could not open the virtual display")
root = function("XDefaultRootWindow", word, pointer)(display)
read = function("XGetImage", pointer, pointer, word, integer, integer,
                c.c_uint, c.c_uint, word, integer)
pixel = function("XGetPixel", word, pointer, integer, integer)
destroy = function("XDestroyImage", integer, pointer)

samples = {66: [], 133: []}
with subprocess.Popen([sys.argv[1]]) as app:
    deadline = time.monotonic() + 60
    try:
        if sys.argv[2] == "1":
            # A real pointer gesture inside the opaque iframe may change
            # WebKit's animation cadence. Send it during the warm-up.
            time.sleep(2)
            subprocess.run(["xdotool", "mousemove", "680", "395", "click", "1"],
                           check=True)
        while app.poll() is None:
            if time.monotonic() > deadline:
                sys.exit("WebView benchmark timed out")
            image = read(display, root, 640, 350, 1, 1, -1, 2)  # AllPlanes, ZPixmap
            if image:
                value = pixel(image, 0, 0)
                destroy(image)
                sample = samples.get((value >> 8) & 255)
                if value >> 16 == 173 and sample is not None:
                    if not sample or sample[-1][1] != value:
                        sample.append((time.monotonic(), value))
            time.sleep(.003)
    finally:
        if app.poll() is None:
            app.kill()
    if app.returncode:
        sys.exit(app.returncode)

for workload, frames in zip(("simple", "canvas2d"), samples.values()):
    if len(frames) < 2:
        sys.exit(f"No painted frames recorded for {workload}")
    intervals = sorted(1000 * (b[0] - a[0]) for a, b in zip(frames, frames[1:]))
    duration = frames[-1][0] - frames[0][0]
    print("CHUK_BENCH_X11", workload, json.dumps({
        "frames": len(intervals), "ms": round(duration * 1000),
        "fps": round(len(intervals) / duration, 2),
        "p50": round(intervals[len(intervals) // 2], 1),
        "p95": round(intervals[int(len(intervals) * .95)], 1),
        "over25": sum(d > 25 for d in intervals),
        "over50": sum(d > 50 for d in intervals),
    }))
PY
