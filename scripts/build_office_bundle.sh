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
#                                  [--with-heavy-wasm] [--modules-out DIR]
#
#   --out DIR      copy the bundle to DIR instead of assets/office/
#   --with-heavy-wasm
#                  keep pandoc (odt, ~60 MB) and the Typst compiler (PDF,
#                  ~28 MB) in the bundle. Default: they are left out and the
#                  page loads them once on demand from the asset base URL
#                  (docs/OFFICE.md, "Bundle size").
#   --app DIR      build this copy of office/app (with its ../packages)
#                  instead of the one in the tree, e.g. a snapshot while
#                  office/app is in the middle of a change.
#   --modules-out DIR
#                  where the left-out WASM files go (default
#                  build/office-modules/). Upload this folder's files to the
#                  asset base (https://office.chuk.chat/assets/).
#   --install      always run `npm ci` in office/app
#   --no-install   never run `npm ci` (use the node_modules that are there)
#                  Default: `npm ci` only when node_modules is missing or
#                  older than package-lock.json.
#
# Environment:
#   OFFICE_SYNC_URL  sync server for the bundle (default
#                    wss://office.chuk.chat). Use the same value as the
#                    --dart-define of the app.
#   OFFICE_INCLUDE_HEAVY_WASM=1  same as --with-heavy-wasm.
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
HEAVY="${OFFICE_INCLUDE_HEAVY_WASM:-0}"
MODULES_OUT="$ROOT/build/office-modules"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT="$(realpath -m "$2")"; shift 2 ;;
    --install) INSTALL="yes"; shift ;;
    --no-install) INSTALL="no"; shift ;;
    --with-heavy-wasm) HEAVY="1"; shift ;;
    --app) APP="$(realpath -m "$2")"; shift 2 ;;
    --modules-out) MODULES_OUT="$(realpath -m "$2")"; shift 2 ;;
    -h|--help) sed -n '2,45p' "$0"; exit 0 ;;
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
# Vite's own build manifest is not needed at run time (and sits in a folder
# the asset list does not cover).
rm -rf "$STAGE/.vite"

# Heavy WASM on demand: move pandoc and Typst out of the bundle and list
# them in office-modules.json (file, size, sha256). The page bridge
# (office/app/src/bridge/modules.ts) answers fetches of these paths from
# Cache Storage or the asset base URL and checks the SHA-256.
if [[ "$HEAVY" != "1" ]]; then
  mkdir -p "$MODULES_OUT"
  find "$MODULES_OUT" -mindepth 1 -maxdepth 1 -name '*.wasm' -delete
  shopt -s nullglob
  HEAVY_FILES=("$STAGE"/assets/pandoc-*.wasm "$STAGE"/assets/typst_ts_web_compiler_bg-*.wasm)
  shopt -u nullglob
  node - "$STAGE" "${HEAVY_FILES[@]}" > "$STAGE/office-modules.json" <<'NODE'
const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const [stage, ...files] = process.argv.slice(2)
const out = files.map((f) => {
  const bytes = fs.readFileSync(f)
  return { file: path.relative(stage, f).split(path.sep).join('/'), size: bytes.length, sha256: crypto.createHash('sha256').update(bytes).digest('hex') }
})
process.stdout.write(JSON.stringify({ version: 1, files: out }, null, 2) + '\n')
NODE
  for f in "${HEAVY_FILES[@]}"; do
    mv -f "$f" "$MODULES_OUT/"
  done
  echo "[office] left out ${#HEAVY_FILES[@]} heavy WASM file(s) -> $MODULES_OUT (load on demand)"
else
  echo "[office] heavy WASM kept in the bundle (--with-heavy-wasm)"
fi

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
