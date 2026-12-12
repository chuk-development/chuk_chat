#!/bin/bash
# One frame per source with a 10 % grid, to measure the picture area of each scan.
cd /root/yours; rm -rf g1; mkdir g1
for id in 202900_Gerace_Collection_005030 201267_Home_Movie_004087 203147_Home_Movie_005066 203657_Home_Movie_000876 203979_Hirota_Collection_071161 203772_Home_Movie_000875 098287 HMFamilyHolidayand97317; do
  t=$(head -c 0 /dev/null; case $id in 202900*) echo 469;; 201267*) echo 23;; 203147*) echo 791;; 203657*) echo 418;; 203979*) echo 161;; 203772*) echo 62;; 098287) echo 52;; *) echo 214;; esac)
  g=""; for k in 1 2 3 4 5 6 7 8 9; do g="$g,drawbox=x=iw*0.$k:y=0:w=1:h=ih:color=red,drawbox=x=0:y=ih*0.$k:w=iw:h=1:color=red"; done
  nice -n 19 ffmpeg -nostdin -loglevel error -y -ss $t -i px/$id.mp4 -frames:v 1 -vf "scale=640:480${g},drawtext=text='$id':x=200:y=4:fontsize=16:fontcolor=yellow:box=1:boxcolor=black" g1/$id.jpg
done
nice -n 19 ffmpeg -nostdin -loglevel error -y -pattern_type glob -i 'g1/*.jpg' -vf tile=2x4 g1/sheet.jpg
