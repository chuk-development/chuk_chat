#!/usr/bin/env bash
# Cold-start benchmark for the Linux app (Plane CHAT-227).
#
# Runs a bench build (STARTUP_TRACE=true) N times, each a new process, under
# its own Xvfb, and prints the median time of every start-up phase, measured
# from the moment the script starts the process.
#
#   scripts/bench_startup.sh build <label> [defines.json] [extra flutter args]
#       Release build with STARTUP_TRACE=true, copied to
#       _scratch/chat227/bundle-<label>/ so another agent's build cannot
#       replace it.
#   scripts/bench_startup.sh signin <label> <home>
#       Starts the bundle once with a fresh <home> and signs in through the
#       login page (xdotool on the private Xvfb) with E2E_EMAIL/E2E_PASSWORD
#       from the environment. The session and key stay in <home>.
#   scripts/bench_startup.sh run <label> <home> [runs]
#       N cold starts against <home>. Prints the per-phase medians and writes
#       the raw marks to _scratch/chat227/<label>.runs.tsv.
#   scripts/bench_startup.sh compare <golden-home> <runs> <label>...
#       A/B: the bundles take turns, each run from a fresh copy of
#       <golden-home>. Use this one to compare builds on a busy host
#       (check /proc/pressure/cpu: other agents' tests share the CPU quota
#       of claude.slice and can double every number).
#
# Floor: with CHUK_STARTUP_FLOOR=1 a bench build starts a trivial widget
# instead of the app (same binary, every plugin linked). A bundle dir with a
# two-line wrapper script that sets it and execs the real binary makes it one
# more <label> for `compare`. Its usable_raster is the lowest a Dart change
# can reach.
#
# Signed-in runs need an account. Use the local E2E stack
# (docs/E2E_STACK.md, test user e2e@example.test), never the owner's login.
#
# The app prints `CHUK_STARTUP <phase> <epoch us>` lines (lib/utils/
# startup_trace.dart) and leaves 300 ms after "usable_raster". The OS file
# cache is warm (no root to drop it): this is a process-cold start, the case a
# user sees when he opens the app again.
#
# Never on the owner's display: every run gets the private display :77.
set -euo pipefail
# Headless only: never let GTK reach the owner's Wayland session.
unset WAYLAND_DISPLAY
export GDK_BACKEND=x11

cd "$(dirname "$0")/.."
OUT="_scratch/chat227"
DISPLAY_NUM="${BENCH_DISPLAY:-:77}"
mkdir -p "$OUT"

die() { echo "bench_startup: $*" >&2; exit 1; }

xvfb_up() {
  if ! xdpyinfo -display "$DISPLAY_NUM" >/dev/null 2>&1; then
    Xvfb "$DISPLAY_NUM" -screen 0 1440x900x24 -nolisten tcp >/dev/null 2>&1 &
    echo $! > "$OUT/xvfb.pid"
    for _ in $(seq 1 50); do
      xdpyinfo -display "$DISPLAY_NUM" >/dev/null 2>&1 && return 0
      sleep 0.1
    done
    die "Xvfb $DISPLAY_NUM did not start"
  fi
}

app_env() {
  local home="$1"
  mkdir -p "$home/data" "$home/cache" "$home/state" "$home/config"
  env DISPLAY="$DISPLAY_NUM" GDK_BACKEND=x11 \
    CHUK_MULTI_INSTANCE=1 \
    XDG_DATA_HOME="$home/data" XDG_CACHE_HOME="$home/cache" \
    XDG_STATE_HOME="$home/state" XDG_CONFIG_HOME="$home/config" \
    LIBGL_ALWAYS_SOFTWARE=1 \
    "${@:2}"
}

cmd="${1:-}"
case "$cmd" in
  build)
    label="${2:?label}"
    defines="${3:-$OUT/defines.json}"
    shift 3 || shift $#
    [ -f "$defines" ] || die "no defines file $defines"
    flutter build linux --release --dart-define-from-file="$defines" \
      --dart-define=STARTUP_TRACE=true "$@"
    rm -rf "$OUT/bundle-$label"
    cp -a build/linux/x64/release/bundle "$OUT/bundle-$label"
    echo "bundle: $OUT/bundle-$label"
    ;;
  signin)
    label="${2:?label}"; home="${3:?home}"
    : "${E2E_EMAIL:?}" "${E2E_PASSWORD:?}"
    xvfb_up
    rm -rf "$home"
    app_env "$home" "$OUT/bundle-$label/chuk_chat" > "$OUT/signin.log" 2>&1 &
    pid=$!
    for _ in $(seq 1 300); do
      grep -q 'CHUK_STARTUP login_mounted' "$OUT/signin.log" && break
      sleep 0.1
    done
    sleep 2
    # The window sits at 0,0 on the private display (1280x720 default size):
    # email field, password field, "Sign in". xdotool loses keys when it
    # types fast into a Flutter field, hence the delays.
    x() { DISPLAY=$DISPLAY_NUM xdotool "$@"; }
    x mousemove 640 252 click 1; sleep 0.5
    x type --delay 80 "$E2E_EMAIL"; sleep 1
    x mousemove 600 316 click 1; sleep 0.5
    x type --delay 80 "$E2E_PASSWORD"; sleep 1
    x mousemove 640 424 click 1
    for _ in $(seq 1 300); do
      grep -q 'CHUK_STARTUP shell_mounted' "$OUT/signin.log" && break
      sleep 0.1
    done
    # Let the first sync and the key setup finish.
    sleep "${SIGNIN_SETTLE:-8}"
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    grep -q 'CHUK_STARTUP shell_mounted' "$OUT/signin.log" \
      && echo "signed in: $home" || die "sign-in did not reach the shell"
    ;;
  run|compare)
    # run <label> <home> [runs]: N starts of one bundle against <home>.
    # compare <golden-home> <runs> <label>...: the bundles take turns, run by
    # run, each from a fresh copy of <golden-home>, so load on the host hits
    # all of them alike.
    if [ "$cmd" = run ]; then
      labels=("${2:?label}"); golden=""; home="${3:?home}"; runs="${4:-10}"
    else
      golden="${2:?golden home}"; runs="${3:?runs}"; shift 3; labels=("$@")
      [ "${#labels[@]}" -gt 0 ] || die "no labels"
    fi
    xvfb_up
    for label in "${labels[@]}"; do
      [ -x "$OUT/bundle-$label/chuk_chat" ] || die "no bundle $label"
      : > "$OUT/$label.runs.tsv"
      : > "$OUT/$label.stalls.tsv"
    done
    for i in $(seq 1 "$runs"); do
      for label in "${labels[@]}"; do
        if [ -n "$golden" ]; then
          home="$OUT/home-run-$label"
          rm -rf "$home"; cp -a "$golden" "$home"
        fi
        log="$OUT/$label.run$i.log"
        t0="$(date +%s%6N)"
        app_env "$home" env CHUK_STARTUP_EXIT=300 timeout 40 \
          "$OUT/bundle-$label/chuk_chat" > "$log" 2>&1 || true
        t_end="$(date +%s%6N)"
        grep '^CHUK_STALL ' "$log" | while read -r _ t len after; do
          printf '%s\t%s\t%s\t%s\n' "$i" "$(( t - t0 ))" "$len" "$after"
        done >> "$OUT/$label.stalls.tsv" || true
        grep '^CHUK_STARTUP ' "$log" | while read -r _ phase t; do
          printf '%s\t%s\t%s\n' "$i" "$phase" "$(( (t - t0) ))"
        done >> "$OUT/$label.runs.tsv" || true
        printf '%s\t%s\t%s\n' "$i" "process_exit" "$(( t_end - t0 ))" \
          >> "$OUT/$label.runs.tsv"
        sleep "${BENCH_GAP:-1}"
      done
    done
    for label in "${labels[@]}"; do
      echo "== $label"
      python3 - "$OUT/$label.runs.tsv" <<'PY'
import sys, statistics, collections
rows = [l.rstrip('\n').split('\t') for l in open(sys.argv[1]) if l.strip()]
by = collections.OrderedDict()
for run, phase, us in rows:
    by.setdefault(phase, []).append(int(us) / 1000.0)
runs = len({r[0] for r in rows})
print(f"runs: {runs}  (ms from process start, median / min / max)")
for p in sorted(by, key=lambda p: statistics.median(by[p])):
    v = by[p]
    print(f"{p:24s} {statistics.median(v):9.1f} {min(v):9.1f} {max(v):9.1f}  n={len(v)}")
PY
    done
    ;;
  *)
    sed -n '2,25p' "$0"
    exit 2
    ;;
esac
