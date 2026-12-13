# Unter uns · 52 seconds

A German Chuk Chat spot in 16:9 and 9:16. A salary negotiation, a bakery
and a first call after seven years build towards a two-word answer.
The voice and sound effects stay in the alternate mix for a platform song.
The optional SRT covers the three spoken lines. See [credits](SOURCES.md).

## Render

Run from the repository root. The host needs FFmpeg, curl, Python 3, OpenCV,
NumPy and Pillow. Allow 20 GB temporary space for frame caches and source
footage. Start in an empty render directory for a new edit. The conform
step reuses cached plates of the expected length. Remove the affected
plate from the render cache before changing a crop or source in-point.

The workstation needs CairoSVG, FFmpeg, Piper, SciPy, NumPy and SoundFile.
Piper may change inflection slightly between runs. Check each generation
against the picture and adjust the onset in the mix before delivery.

```bash
set -e
src=marketing/films/unter-uns
build=_scratch/refcut
mkdir -p "$build/art"
python3 -B marketing/films/room/finish.py art "$build/art"
cp marketing/videos/_lib/assets/fonts/LiberationMono-Regular.ttf "$build/art/"
ssh dps 'mkdir -p roomcuts/unter-uns'
rsync -a "$src/" dps:roomcuts/unter-uns/
rsync -a "$build/art" dps:roomcuts/
ssh dps 'cd roomcuts && bash -es' <<'BUILD'
for w in 1920 1080; do
  python3 unter-uns/cut.py "$w"
  python3 unter-uns/render.py "$w" --proof
  python3 unter-uns/render.py "$w"
done
BUILD
rsync -a 'dps:roomcuts/unter-uns/picture-*.mp4' "$build/"
src="$PWD/$src"
dst="$PWD/marketing/out/Unter-uns"
cd "$build"
bash "$src/speech.sh"
python3 -B "$src/mix.py"
python3 -B "$src/mix.py" --no-score
python3 -B "$src/deliver.py" "$dst"
```
