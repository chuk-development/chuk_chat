#!/usr/bin/env bash
# Build the Linux app from the current working tree and install it as
# "Chuk Chat (Dev)": a release bundle in ~/.local/opt/chuk-chat-dev plus a
# desktop entry. Stops a running copy first and starts the new one after.
#
#   scripts/install_dev.sh            # build + install + start
#   scripts/install_dev.sh --no-build # install the last build only
#   scripts/install_dev.sh --no-start
set -euo pipefail

cd "$(dirname "$0")/.."
DEST="$HOME/.local/opt/chuk-chat-dev"
ENTRY="$HOME/.local/share/applications/chuk-chat-dev.desktop"
BUNDLE="build/linux/x64/release/bundle"

build=1
start=1
for arg in "$@"; do
  case "$arg" in
    --no-build) build=0 ;;
    --no-start) start=0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

if [[ $build == 1 ]]; then
  # run.sh prints the same defines it would run with (Supabase from .env,
  # feature flags), so the installed app matches ./run.sh linux.
  # The owner's dev build is the FULL app (owner instruction 2026-11-11):
  # Agents and Voice call on, which run.sh leaves off. Override per run,
  # e.g. FEATURE_AGENTS=false scripts/install_dev.sh. Workspaces are a user
  # setting (off by default), not a build flag.
  export FEATURE_AGENTS="${FEATURE_AGENTS:-true}"
  export FEATURE_VOICE_CALL="${FEATURE_VOICE_CALL:-true}"
  # shellcheck disable=SC2046
  flutter build linux --release $(PRINT_DEFINES=1 ./run.sh linux)
fi
[[ -x "$BUNDLE/chuk_chat" ]] || { echo "no build at $BUNDLE" >&2; exit 1; }

pkill -f "^$DEST/chuk_chat" 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -f "^$DEST/chuk_chat" >/dev/null || break
  sleep 0.5
done

mkdir -p "$DEST"
rsync -a --delete "$BUNDLE/" "$DEST/"

rev="$(git rev-parse --short HEAD)"
# No launch environment on purpose: GTK picks Wayland or X11 by itself and
# glvnd picks the GPU's own EGL driver. Never force an EGL vendor here: the
# old Mesa override (for the NVIDIA "frame in the lower left quarter" bug,
# fixed in Flutter 3.50.1, flutter/flutter#195885) made Mesa fall back to
# llvmpipe on NVIDIA, so every frame was drawn on the CPU (~600 % CPU). The
# runner sets __NV_DISABLE_EXPLICIT_SYNC=1 itself on NVIDIA (linux/runner/
# main.cc). See docs/LINUX_BUILDS.md, "GPU rendering".

# The app icon (scripts/generate_icons.py). Without it the desktop entry's
# Icon=chuk-chat fell back to whatever file had that name (once Flutter's).
for px in 192 512; do
  install -Dm644 "web/icons/Icon-$px.png" \
    "$HOME/.local/share/icons/hicolor/${px}x${px}/apps/chuk-chat.png"
done
install -Dm644 assets/app_icon/app_icon.svg \
  "$HOME/.local/share/icons/hicolor/scalable/apps/chuk-chat.svg"
install -Dm644 web/icons/Icon-512.png "$HOME/.local/share/icons/chuk-chat.png"
gtk-update-icon-cache -q "$HOME/.local/share/icons/hicolor" 2>/dev/null || true

dirty=""
git diff --quiet HEAD || dirty=" + lokale Änderungen"
mkdir -p "$(dirname "$ENTRY")"
cat > "$ENTRY" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Chuk Chat (Dev)
Comment=Build aus dem aktuellen Code ($rev$dirty)
Exec=$DEST/chuk_chat
Icon=chuk-chat
Terminal=false
Categories=Network;Chat;
DESKTOP
update-desktop-database "$(dirname "$ENTRY")" 2>/dev/null || true
echo "installed $rev$dirty to $DEST"

if [[ $start == 1 ]]; then
  # A window that must outlive this shell: start it outside claude.slice.
  if command -v user-app >/dev/null; then
    user-app "$DEST/chuk_chat"
  else
    (setsid "$DEST/chuk_chat" >/dev/null 2>&1 </dev/null &)
  fi
  echo "started"
fi
