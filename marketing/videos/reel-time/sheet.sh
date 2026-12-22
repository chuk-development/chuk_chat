#!/usr/bin/env bash
# Contact sheets of a finished film, 6 pictures a second, with timecode.
set -euo pipefail
cd "$(dirname "$0")/../../.."
mkdir -p _scratch/time/review
s() { # file name columns width
  ffmpeg -v error -y -i "$1" -vf "drawtext=fontfile=assets/fonts/JetBrainsMono-wght.ttf:text='%{pts\:hms}  f%{n}':fontsize=h/24:fontcolor=yellow:box=1:boxcolor=black:x=6:y=6,select='not(mod(n\,5))',scale=$4:-1,tile=$3" -fps_mode vfr "_scratch/time/review/$2_%d.jpg"
}
s _scratch/time/ansehen/1_close-this-app_quer.mp4 1_quer 8x15 400
s _scratch/time/ansehen/2_close-this-app_hochformat.mp4 2_hochformat 15x8 220
