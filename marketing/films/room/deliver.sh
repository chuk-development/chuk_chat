#!/usr/bin/env bash
# Run in the render folder after finishing the high-bitrate masters.
set -euo pipefail
mkdir -p portable
for film in "$@"; do
  for size in 1920x1080 1080x1920; do
    file="$film-$size.mp4"
    rate=5400k
    if [[ "$film" == water ]]; then rate=7600k; fi
    ffmpeg -threads 2 -v error -y -i "out/$file" -c:a copy -c:v libx264 \
      -threads 4 -crf 19 -preset medium -maxrate "$rate" -bufsize 9M \
      -movflags +faststart "portable/$file"
  done
done
