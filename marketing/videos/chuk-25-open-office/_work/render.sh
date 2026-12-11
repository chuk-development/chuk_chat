#!/bin/bash
set -e
L=/home/user/git/chuk_chat/marketing/_shared/.render.lock
cd /home/user/git/chuk_chat/marketing/videos/chuk-25-open-office
flock $L memguard-allow 12G npx hyperframes@0.8.202 render --quality high --gpu -w 4 --output ../../out/25-open-office.mp4
cd ../chuk-25-open-office-vertical
flock $L memguard-allow 12G npx hyperframes@0.8.202 render --quality high --gpu -w 4 --output ../../out/25-open-office-vertical.mp4
