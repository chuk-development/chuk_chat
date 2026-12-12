#!/bin/bash
# Runs on dps: download proxies, detect scenes, write labelled contact sheets. CPU capped.
set -u
W=/root/yours; mkdir -p $W/px $W/sheets; cd $W
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36'
RUN="nice -n 19 taskset -c 0,1"
while read -r id px; do
  f=px/$id.mp4
  [ -s "$f" ] || curl -sL -A "$UA" -o "$f" "https://archive.org/download/$id/$px"
  # scene starts
  $RUN ffmpeg -nostdin -loglevel info -i "$f" -vf "select='gt(scene,0.28)',showinfo" -f null - 2>&1 | grep -o 'pts_time:[0-9.]*' | cut -d: -f2 > px/$id.scenes
  # one frame 0.8 s after each scene start (skip very short ones), labelled
  rm -rf tmp_$id; mkdir tmp_$id; i=0; prev=0
  for t in 0 $(cat px/$id.scenes); do
    d=$(python3 -c "print(round($t-$prev,1))"); prev=$t
    s=$(python3 -c "print($t+0.8)")
    $RUN ffmpeg -nostdin -loglevel error -ss $s -i "$f" -frames:v 1 -vf "scale=320:-2,drawtext=text='$id $t':x=4:y=4:fontsize=13:fontcolor=yellow:box=1:boxcolor=black" tmp_$id/$(printf %04d $i).jpg
    i=$((i+1))
  done
  $RUN ffmpeg -nostdin -loglevel error -y -pattern_type glob -i "tmp_$id/*.jpg" -vf "scale=320:240:force_original_aspect_ratio=decrease,pad=320:240,tile=6x6" sheets/${id}_%02d.jpg
  rm -rf tmp_$id
  echo "done $id $(wc -l < px/$id.scenes) scenes"
done < list.txt
echo ALLDONE
