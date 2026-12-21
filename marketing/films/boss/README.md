# To your boss

A fictional job hunt in 20 seconds. The opening dares viewers to send their
AI conversations to their employer. The Sidekick searches job listings.
The employee decides when to give notice. Salaries are illustrative.

The storage line describes encryption on the device before cloud storage.
It makes no claim about model inference or local caches. See
[the product claims](../../_shared/PRIVACY_CLAIMS.md) and
[the Sidekick executor](../../../docs/agents/SIDEKICK_EVAL.md).

## Sources

The five Pexels clips and their licenses are documented in
[Sixty, clock, press and city](../sixty/SOURCES.md#clock-press-and-city).
The input files are 2450251 (office), 11730362 (printing press),
856199 (clock), 7437432 (traffic) and 7618555 (sunrise). The other frames
are original typesetting with the app artwork, Inter, Newsreader and
Liberation Mono. The paper and marks are generated in the renderer.

The 120 BPM instrumental is original. The mix adds synthesized impacts and
brushes, [Mixkit keyboard 1391](https://mixkit.co/free-sound-effects/typing/)
and [Mixkit shutters 1133 and 1433](https://mixkit.co/free-sound-effects/camera/).
See the [Mixkit sound effects license](https://mixkit.co/license/).
No voice or Instagram audio is used.

## Rebuild

Run from the repo root with Python, Pillow, CairoSVG, OpenCV, SciPy,
NumPy, SoundFile, FFmpeg and rsync. The render host already holds the
five clips in roomcuts/tick and three sounds in roomcuts/audio. The
Sixty artwork script crops the real SVG mark and wordmark separately.

```sh
set -eu
build=_scratch/boss
src=marketing/films/boss
python3 marketing/films/sixty/artwork.py "$build/art"
ssh dps 'mkdir -p roomcuts/boss'
rsync -a "$src/film.py" "$build/art" dps:roomcuts/boss/
ssh dps 'cd roomcuts/boss && python3 film.py proof && python3 film.py vertical proof'
rsync -a 'dps:roomcuts/boss/*.jpg' "$build/"
ssh dps 'cd roomcuts/boss && python3 film.py && python3 film.py vertical'
rsync -a 'dps:roomcuts/boss/*.mp4' "$build/"
for id in 1133 1391 1433; do
    rsync -a "dps:roomcuts/audio/$id.wav" "$build/"
done
"$src/deliver.sh" "$build"
```

Check the proof sheets for both crops after any change. Outputs go to
`marketing/out/Boss`. Each format has a full score and an effects-only
mix for adding platform music. The delivery script decodes all four files
and checks 600 frames and 20 seconds per export.
