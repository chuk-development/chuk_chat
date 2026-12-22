#!/usr/bin/env bash
# Diff images web vs flutter: a 50/50 blend and a `compare` highlight per shot.
#   tool/diff.sh   -> <repo>/_scratch/office-mockup/flutter/diff/
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$root/../../.." && pwd)"
web="$repo/_scratch/office-mockup/web"
fl="$repo/_scratch/office-mockup/flutter"
out="$fl/diff"
mkdir -p "$out"
for f in "$fl"/*.png; do
  n="$(basename "$f")"
  [ -f "$web/$n" ] || continue
  composite -blend 50 "$f" "$web/$n" "$out/blend_$n"
  compare -fuzz 8% -highlight-color red -lowlight-color white "$f" "$web/$n" "$out/diff_$n" 2>/dev/null || true
  echo "$n: $(compare -metric AE -fuzz 8% "$f" "$web/$n" null: 2>&1) px differ"
done
