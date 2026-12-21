#!/usr/bin/env bash
# Package the rendered master and check the whole decode of every version.
set -euo pipefail
cd "$(dirname "$0")"
work=../../../_scratch/features
deliver() {
    local track=$1
    local out=$2
    local source=${3:-renders/picture.mp4}
    local temp=${out%.mp4}.part.mp4
    ffmpeg -y -v error -i "$source" -i "$track" \
      -map 0:v:0 -map 1:a:0 -c copy -movflags +faststart "$temp"
    ffmpeg -v error -xerror -i "$temp" -f null -
    test "$(ffprobe -v error -select_streams v -show_entries stream=nb_frames -of csv=p=0 "$temp")" = 1210
    test "$(ffprobe -v error -select_streams a -show_entries stream=channels -of csv=p=0 "$temp")" = 2
    mv -f "$temp" "$out"
}
deliver mix.m4a renders/Chuk-Chat.mp4
deliver "$work/effects.m4a" renders/Chuk-Chat-effects.mp4
if [[ ${1:-} == --reference ]]; then
    deliver "$work/alternate.m4a" renders/Chuk-Chat-reference-music.mp4
fi
if [[ -f renders/preview.mp4 ]]; then
    deliver mix.m4a renders/Chuk-Chat-Call-Preview.mp4 renders/preview.mp4
fi
