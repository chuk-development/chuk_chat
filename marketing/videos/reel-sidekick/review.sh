#!/usr/bin/env bash
# Private frame-by-frame review. The right-hand side supplies the mix.
set -euo pipefail
cd "$(dirname "$0")"
source_file=../../../_scratch/reel/reference.mp4
cut=renders/Chuk-Sidekick.mp4
for file in "$source_file" "$cut"; do
  ffprobe -v error -show_entries stream=codec_name,width,height,nb_frames,duration -of csv "$file"
done
test "$(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of csv=p=0 "$cut")" = 1207
ffmpeg -v error -xerror -y -i "$source_file" -i "$cut" \
  -filter_complex '[0:v:0]scale=1280:720:flags=lanczos,setsar=1[l];[1:v:0]scale=1280:720:flags=lanczos,setsar=1[r];[l][r]hstack=inputs=2[v]' \
  -map '[v]' -map 1:a -c:v libx264 -preset veryfast -crf 17 -threads 5 -c:a copy \
  -movflags +faststart renders/Original-vs-Chuk.mp4
ffmpeg -v error -xerror -i renders/Original-vs-Chuk.mp4 -f null -
