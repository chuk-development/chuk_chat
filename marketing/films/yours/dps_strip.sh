#!/bin/bash
# For each "id start len" line: frames at start, middle, end of the shot, in one row.
cd /root/yours; rm -rf strip; mkdir -p strip; n=0
while read -r id t d; do
  for k in 0 1 2; do
    s=$(python3 -c "print($t+$d*$k/2-0.04*$k)")
    nice -n 19 ffmpeg -nostdin -loglevel error -y -ss $s -i px/$id.mp4 -frames:v 1 -vf "scale=320:240:force_original_aspect_ratio=decrease,pad=320:240,drawtext=text='$n $id $s':x=4:y=4:fontsize=12:fontcolor=yellow:box=1:boxcolor=black" strip/$(printf %02d $n)_$k.jpg
  done; n=$((n+1))
done < cand.txt
nice -n 19 ffmpeg -nostdin -loglevel error -y -pattern_type glob -i 'strip/*.jpg' -vf tile=6x9 strip/sheet_%d.jpg
echo STRIPDONE
