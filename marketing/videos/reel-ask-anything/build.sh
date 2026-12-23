#!/usr/bin/env bash
# Both films from the finished app pictures. CHANNEL=chrome, WORKERS=n: render.py.
set -euo pipefail
cd "$(dirname "$0")/../../.."
here=marketing/videos/reel-ask-anything work=_scratch/ask/work out=_scratch/ask/ansehen
mkdir -p "$work" "$out"
python3 $here/sound.py
declare -A name=([wide]=1_ask-me-anything_quer [tall]=2_ask-me-anything_hochformat)
for f in wide tall; do
  [[ -n "${MUX_ONLY:-}" ]] || python3 $here/render.py $f
  ffmpeg -v error -y -i $work/$f.mp4 -i $work/sound.wav -map 0:v -map 1:a -c:v copy \
    -c:a aac -b:a 256k -movflags +faststart "$out/${name[$f]}.mp4"
done
