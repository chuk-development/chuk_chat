#!/usr/bin/env bash
# Everything, in order. "plates" first runs the real app (about 6 min).
#   ./build.sh [plates]
set -euo pipefail
cd "$(dirname "$0")/../../.."
here=marketing/videos/reel-time work=_scratch/time/work out=_scratch/time/ansehen
mkdir -p "$work" "$out"
if [[ "${1:-}" == plates ]]; then
  python3 $here/brand.py; python3 $here/fetch.py; python3 $here/halftone.py
  for w in 900 360; do for s in idle hover press; do
    WAYLAND_DISPLAY='' GDK_BACKEND=x11 GDK_SCALE=9 xvfb-run -a -s "-screen 0 8400x2400x24" \
      /usr/bin/python3 $here/header.py $w $work/bar_${w}_$s.png $s
  done; done
  for f in wide tall; do FORMAT=$f $here/ft.sh app_plates.dart > $work/app_$f.log 2>&1; done
  grep -a "FAILED\|All tests" $work/app_*.log
fi
declare -A name=([wide]=1_close-this-app_quer [tall]=2_close-this-app_hochformat)
for f in wide tall; do
  python3 $here/film.py $f
  python3 $here/sound.py $f
  ffmpeg -v error -y -i $work/$f.mp4 -i $work/$f.wav -map 0:v -map 1:a -c:v copy \
    -c:a aac -b:a 256k -movflags +faststart "$out/${name[$f]}.mp4"
  rm -f $work/$f.mp4 $work/$f.wav
done
$here/sheet.sh
