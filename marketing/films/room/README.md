# Four films about privacy

| Film | Length | Cut |
| --- | --- | --- |
| Or Don’t | 15 s | The photo, the wave and the kick accelerate into a rush of commands. The soundtrack drops out underwater. |
| Nobody’s Watching | 26.04 s | A dancer shrugs off a jacket. His projection keeps moving after he stops. |
| The Vows | 23 s | The photographer gets the wedding portrait. The couple keeps the punchline. |
| Under | 24.24 s | Six seconds on a wave, then a long take below the waterline. |

All four end on the original Chuk Chat mark and wordmark. There is no
spoken dialogue. The titles are in English. See [the source list](SOURCES.md)
for performers, footage, music and sound effects.

## Rebuild

Use a separate render folder on the render host. Keep the 4K footage there.
The local artwork step needs Python 3, CairoSVG and the repository assets.
The render host needs Python 3, Pillow, NumPy, SciPy, curl and FFmpeg with
libx264. Run from the repository root with a writable SSH destination.

```sh
src=marketing/films/room
python3 -B "$src/finish.py" art _scratch/roomcuts/art
ssh dps 'mkdir -p roomcuts'
rsync -a "$src/" _scratch/roomcuts/art dps:roomcuts/
ssh dps 'cd roomcuts && nice -n 19 taskset -c 0-3 bash -es' <<'BUILD'
films="choice dance vows water"
python3 picture.py $films
python3 sound.py $films
python3 finish.py $films
bash deliver.sh $films
BUILD
mkdir -p marketing/out/room
rsync -a dps:roomcuts/portable/ marketing/out/room/
python3 -B "$src/check.py" marketing/out/room choice dance vows water
```

The shot lists give source seconds, horizontal subject centres on the
uncropped frame and optional landscape punch-ins. Each format comes from the
original UHD frames. Each cut uses the same soundtrack in both orientations.
The host keeps high-bitrate masters in `out/`. The smaller Full HD exports
go to `portable/`. The last step checks video, stereo sound and duration,
decodes the files and remuxes silent copies into `ohne-musik/`.
