#!/usr/bin/env bash
# The voice model and source takes stay in the local mix directory.
set -euo pipefail
base=https://huggingface.co/rhasspy/piper-voices/resolve/main/de/de_DE/thorsten/high/de_DE-thorsten-high
for suffix in onnx onnx.json; do
  if [[ ! -s thorsten.$suffix ]]; then
    curl -fsSL --retry 3 "$base.$suffix" -o "thorsten.$suffix"
  fi
done
line() {
  printf '%s\n' "$3" | piper -m thorsten.onnx --length-scale "$2" --noise-scale .55 \
      --sentence-silence .26 -f "$1.wav"
}
line frage 1.06 'Du? Kann ich dich mal was fragen?'
line hallo 1.04 'Hallo Papa.'
line vermisst 1.12 'Ich hab dich vermisst.'
