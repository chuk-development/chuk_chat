#!/usr/bin/env bash
# Local iOS Simulator for Agents / chuk_chat. macOS + Xcode only.
#
# The iPhone Simulator is the iOS counterpart of scripts/emulator.sh: an
# agent can boot it, install a build, and take a screenshot without a
# physical phone. Linux cannot run this; use a Mac.
#
# Usage:
#   scripts/ios_simulator.sh start          # boot an iPhone simulator, wait
#   scripts/ios_simulator.sh wait           # block until the simulator is Booted
#   scripts/ios_simulator.sh status         # UDID, name, state
#   scripts/ios_simulator.sh shot [out.png]
#   scripts/ios_simulator.sh stop           # shut the booted simulator down
#
# IOS_SIMULATOR_NAME picks a device by name (default: first available iPhone).
# IOS_SIMULATOR_UDID pins a specific simulator.
set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
  echo "iOS Simulator needs macOS and Xcode. This host is $(uname -s)." >&2
  exit 1
fi

if ! command -v xcrun >/dev/null 2>&1; then
  echo "xcrun not found. Install Xcode and the iOS Simulator runtime." >&2
  exit 1
fi

booted_udid() {
  xcrun simctl list devices booted | awk -F '[()]' '/Booted/ {print $2; exit}'
}

available_iphone() {
  if [ -n "${IOS_SIMULATOR_UDID:-}" ]; then
    printf '%s\n' "$IOS_SIMULATOR_UDID"
    return 0
  fi

  local line=""
  local name=""
  local udid=""
  local first_iphone=""
  local named=""

  while IFS= read -r line; do
    case "$line" in
      *'('*')'*)
        name="${line%% (*}"
        name="${name#"${name%%[![:space:]]*}"}"
        udid="${line#*(}"
        udid="${udid%%)*}"
        if [ -n "${IOS_SIMULATOR_NAME:-}" ] && [ "$name" = "$IOS_SIMULATOR_NAME" ]; then
          named="$udid"
          break
        fi
        if [ -z "$first_iphone" ] && [[ "$name" == iPhone* ]]; then
          first_iphone="$udid"
        fi
        ;;
    esac
  done < <(xcrun simctl list devices available)

  if [ -n "$named" ]; then
    printf '%s\n' "$named"
  elif [ -n "$first_iphone" ]; then
    printf '%s\n' "$first_iphone"
  else
    return 1
  fi
}

wait_boot() {
  local udid="$1"
  local deadline=$(( $(date +%s) + ${2:-180} ))
  xcrun simctl bootstatus "$udid" -b >/dev/null
  while [ "$(date +%s)" -lt "$deadline" ]; do
    if xcrun simctl list devices | grep -F "$udid" | grep -q Booted; then
      echo "booted: $udid" >&2
      return 0
    fi
    sleep 2
  done
  echo "iOS Simulator did not boot in time: $udid" >&2
  return 1
}

start() {
  local udid=""
  udid="$(booted_udid || true)"
  if [ -n "$udid" ]; then
    echo "already booted: $udid" >&2
    printf '%s\n' "$udid"
    return 0
  fi

  if ! udid="$(available_iphone)"; then
    echo "No available iPhone simulator. Install an iOS runtime in Xcode." >&2
    echo "List devices with: xcrun simctl list devices available" >&2
    exit 1
  fi

  echo "==> booting iOS Simulator $udid" >&2
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  if command -v open >/dev/null 2>&1; then
    open -a Simulator >/dev/null 2>&1 || true
  fi
  wait_boot "$udid"
  printf '%s\n' "$udid"
}

status() {
  local udid=""
  udid="$(booted_udid || true)"
  echo "udid:  ${udid:-none}"
  if [ -n "$udid" ]; then
    xcrun simctl list devices | grep -F "$udid" || true
  else
    echo "state: shutdown"
  fi
}

shot() {
  local udid=""
  udid="$(booted_udid || true)"
  [ -n "$udid" ] || { echo "no iOS Simulator running" >&2; exit 1; }
  local out="${1:-/tmp/chuk-ios-simulator.png}"
  xcrun simctl io "$udid" screenshot "$out"
  echo "$out"
}

stop() {
  local udid=""
  udid="$(booted_udid || true)"
  [ -n "$udid" ] || { echo "not running"; return 0; }
  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  echo "stopped $udid"
}

case "${1:-start}" in
  start) start ;;
  wait)
    udid="$(booted_udid || true)"
    [ -n "$udid" ] || { echo "no iOS Simulator running" >&2; exit 1; }
    wait_boot "$udid" "${2:-180}"
    ;;
  status) status ;;
  shot) shift; shot "${1:-}" ;;
  stop) stop ;;
  *) echo "usage: $0 {start|wait|status|shot [out.png]|stop}" >&2; exit 2 ;;
esac
