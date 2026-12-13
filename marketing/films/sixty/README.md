# Sixty and There

Two English Chuk Chat films. Both use a fictional conversation, the original
mark and wordmark, and the campaign line “Private. Secure. Always.”
See [sources and licensing](SOURCES.md) before publishing.

**Sixty** runs 41.20 seconds. A private question about leaving a job
becomes a coffee shop plan. The calculation uses fictional assumptions.
Sixty cups × $3 profit × 25 days gives $4,500 per month.

**There** runs 19.84 seconds. A first draft of an apology disappears.
Chuk Chat asks one question. The second draft names the missed moment.

Each film has 1920 × 1080 and 1080 × 1920 H.264 exports at 25 fps with
48 kHz stereo AAC. The alternate mixes retain the voice and effects for
a platform soundtrack. The English SRT files cover spoken dialogue.

## Rebuild

Start in the repository root with FFmpeg, curl, CairoSVG, Pillow, Requests,
OpenCV, NumPy, SoundFile and SciPy installed. Use a fresh directory when
changing a crop, shot or in-point. The conform step caches frame files
by shot number and length. Allow at least 20 GB on the render machine.

The speech script uses ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID from
the local process environment. Each missing MP3 costs credits. Reuse
the approved takes for an exact match. Check any new reading against
the captions and edit points before delivery.

```bash
set -e
src="$PWD/marketing/films/sixty"
build="$PWD/_scratch/english"
dest="$PWD/marketing/out"
mkdir -p "$build"
python3 "$src/artwork.py" "$build/art"
(cd "$build" && python3 "$src/speech.py")
ssh dps 'mkdir -p roomcuts/sixty/short'
rsync -a "$src/" "$build/art" dps:roomcuts/sixty/
rsync -a "$build"/{secret,sixty}.mp3 dps:roomcuts/sixty/
rsync -a "$build"/{question,there}.mp3 dps:roomcuts/sixty/short/
ssh dps 'cd roomcuts && bash -es' <<'BUILD'
for film in Sixty There; do
    flags=()
    folder=sixty
    if [[ $film == There ]]; then
        flags=(--there)
        folder=sixty/short
    fi
    for width in 1920 1080; do
        python3 sixty/cut.py "$width" "${flags[@]}"
        python3 sixty/render.py "$width" "${flags[@]}" --proof
        python3 sixty/render.py "$width" "${flags[@]}"
    done
    src="$PWD/sixty"
    (
        cd "$folder"
        python3 "$src/mix.py" "${flags[@]}"
        python3 "$src/mix.py" "${flags[@]}" --no-score
        python3 "$src/deliver.py" "out/$film" "${flags[@]}"
    )
done
BUILD
mkdir -p "$dest"
rsync -a dps:roomcuts/sixty/out/Sixty dps:roomcuts/sixty/short/out/There "$dest/"
(cd "$dest" && zip -0 -r Chuk-Chat-English-Full-HD.zip Sixty There)
```

The delivery script checks the codecs, dimensions, frame count, duration,
audio format and full decode of every export. Inspect the two proof sheets
for each film and listen through the finished cuts before release.
