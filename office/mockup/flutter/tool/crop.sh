#!/usr/bin/env bash
# Side-by-side crop (web on top, flutter below), scaled.
#   tool/crop.sh <shot.png> <W>x<H>+<X>+<Y> [scale%] -> diff/crop_<shot>_<X>_<Y>.png
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$root/../../.." && pwd)"
n="$1"; g="$2"; sc="${3:-200}"
out="$repo/_scratch/office-mockup/flutter/diff"
mkdir -p "$out"
tag="$(echo "$g" | tr 'x+' '__')"
convert \( "$repo/_scratch/office-mockup/web/$n" -crop "$g" +repage -scale "$sc%" \) \
        \( "$repo/_scratch/office-mockup/flutter/$n" -crop "$g" +repage -scale "$sc%" \) \
        -background red -splice 0x2 -append "$out/crop_${n%.png}_$tag.png"
echo "$out/crop_${n%.png}_$tag.png"
