#!/usr/bin/env bash
# Run from the repository root with the staged footage and music directory.
set -euo pipefail
src=marketing/films/boss
build=${1:-_scratch/boss}
dest=marketing/out/Boss
mkdir -p "$dest"
python3 "$src/score.py" "$build"
python3 "$src/mix.py" "$build"
for view in vertical wide; do
    for mix in score-mix effects; do
        file="$dest/Chuk-Chat-$view-$mix.mp4"
        ffmpeg -y -v error -i "$build/$view.mp4" -i "$build/$mix.wav" \
            -map 0:v -map 1:a -c:v copy -c:a aac -b:a 256k -movflags +faststart "$file"
        ffmpeg -v error -xerror -i "$file" -f null -
        test "$(ffprobe -v error -select_streams v -show_entries stream=nb_frames -of csv=p=0 "$file")" = 600
        test "$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$file")" = 20.000000
    done
done
