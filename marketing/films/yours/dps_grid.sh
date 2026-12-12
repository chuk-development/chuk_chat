#!/bin/bash
# Fixed-interval contact sheets (every 6 s) for reels where scene detection finds little.
cd /root/yours; mkdir -p grid
RUN="nice -n 19 taskset -c 2,3"
for id in "$@"; do
  f=px/$id.mp4
  $RUN ffmpeg -nostdin -loglevel error -y -i "$f" -vf "fps=1/6,drawtext=text='%{eif\:t*1\:d}':x=4:y=4:fontsize=40:fontcolor=yellow:box=1:boxcolor=black,scale=320:240:force_original_aspect_ratio=decrease,pad=320:240,tile=6x6" grid/${id}_%02d.jpg
  echo "grid $id"
done
