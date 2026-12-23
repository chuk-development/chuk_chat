#!/usr/bin/env bash
# scripts/build_office_bundle.sh
#
# Builds the Chuk Office web app (office/app) and copies it into
# assets/office/, where the Flutter app serves it to its WebView
# (docs/OFFICE.md). Run it before `flutter build` / `flutter run` of any
# build with --dart-define=FEATURE_OFFICE=true. CI and release jobs that
# turn the flag on must run it first.
#
# Usage:
#   scripts/build_office_bundle.sh [--out DIR] [--install|--no-install]
#
#   --out DIR      copy the bundle to DIR instead of assets/office/
#   --install      always run `npm ci` in office/app
#   --no-install   never run `npm ci` (use the node_modules that are there)
#                  Default: `npm ci` only when node_modules is missing or
#                  older than package-lock.json.
#
# Environment:
#   OFFICE_SYNC_URL  sync server for the bundle (default
#                    wss://office.chuk.chat). Use the same value as the
#                    --dart-define of the app.
#
# Notes:
#  * The base is "/", not "./": the app uses a browser router whose
#    basename comes from the base. "./" gives basename "." and no route
#    matches (blank page). The app serves the bundle at the origin root.
#  * Only `vite build` runs here, not `tsc -b`: type checks belong to the
#    office/app checks (`npm run build`, `npm test`).

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/office/app"
OUT="$ROOT/assets/office"
INSTALL="auto"
SYNC_URL="${OFFICE_SYNC_URL:-wss://office.chuk.chat}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT="$(realpath -m "$2")"; shift 2 ;;
    --install) INSTALL="yes"; shift ;;
    --no-install) INSTALL="no"; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

[[ -f "$APP/package.json" ]] || { echo "office/app not found at $APP" >&2; exit 1; }
command -v npm >/dev/null || { echo "npm is required (Node 22)" >&2; exit 1; }

cd "$APP"
if [[ "$INSTALL" == "yes" ]] ||
   { [[ "$INSTALL" == "auto" ]] &&
     { [[ ! -f node_modules/.package-lock.json ]] ||
       [[ package-lock.json -nt node_modules/.package-lock.json ]]; }; }; then
  echo "[office] npm ci"
  npm ci --no-audit --no-fund
fi

# Build into a fresh temp folder next to the output, then swap it in, so a
# failed build never leaves a half bundle in the app's assets.
mkdir -p "$(dirname "$OUT")"
STAGE="$(mktemp -d "$(dirname "$OUT")/.office-build.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

echo "[office] vite build (sync: $SYNC_URL)"
VITE_OFFICE_SERVER="$SYNC_URL" npx --no-install vite build \
  --base / --outDir "$STAGE" --emptyOutDir --logLevel warn

[[ -f "$STAGE/index.html" ]] || { echo "build produced no index.html" >&2; exit 1; }

# Flutter asset folders are not recursive: pubspec.yaml lists assets/office/
# and assets/office/assets/. Refuse a build that puts files deeper.
DEEP="$(cd "$STAGE" && find . -mindepth 3 -type f | head -n 5)"
if [[ -n "$DEEP" ]]; then
  echo "bundle has files below assets/<dir>/; add their folders to pubspec.yaml:" >&2
  echo "$DEEP" >&2
  exit 1
fi
OTHER="$(cd "$STAGE" && find . -mindepth 2 -type f ! -path './assets/*' | head -n 5)"
if [[ -n "$OTHER" ]]; then
  echo "bundle has folders other than assets/; add them to pubspec.yaml:" >&2
  echo "$OTHER" >&2
  exit 1
fi

# Keep the tracked README files, replace everything else.
mkdir -p "$OUT/assets"
find "$OUT" -mindepth 1 \
  ! -path "$OUT/README.md" ! -path "$OUT/assets" ! -path "$OUT/assets/README.md" \
  -delete
cp -R "$STAGE"/. "$OUT"/

COUNT="$(find "$OUT" -type f ! -name README.md | wc -l)"
SIZE="$(du -sh "$OUT" | cut -f1)"
echo "[office] bundle ready: $OUT ($COUNT files, $SIZE)"
