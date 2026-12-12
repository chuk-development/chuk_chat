# Private KI · German spots

| Film | File prefix | Length | Cut |
| --- | --- | --- | --- |
| Noch mal | draft | 22.76 s | She asks Chuk Chat to play her boss before a pay negotiation, then asks for a tougher rehearsal. |
| Laut | train | 20 s | A passenger glances up at the suggestion to read an AI chat aloud. The quiet is followed by how Chuk Chat protects saved history. |

The dialogue is fictional. It draws on the salary example on the German
homepage. The person speaks in Newsreader and the answer carries the
official mark. Neither spot shows a simulated interface. The storage claim
applies to the synced chat history. The API and model process the submitted
messages to answer. See [the claims guide](../../_shared/PRIVACY_CLAIMS.md)
and [the source list](SOURCES.md).

The original four English concepts are retired. Their source files remain
here for reference. Build only the two cuts below for this campaign.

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
films="draft train"
python3 picture.py $films
python3 sound.py $films
python3 finish.py $films
bash deliver.sh $films
BUILD
dst=marketing/out/privat
mkdir -p "$dst"
rsync -a 'dps:roomcuts/portable/draft-*.mp4' 'dps:roomcuts/portable/train-*.mp4' "$dst/"
python3 -B "$src/check.py" "$dst" draft train
(cd "$dst" && zip -0 ../Chuk-Chat-Privat-1080p.zip *.mp4 ohne-musik/*.mp4)
```

The shot lists give source seconds, horizontal subject centres on the
uncropped frame and optional landscape punch-ins. Each format comes from the
original UHD frames. Each cut uses the same soundtrack in both orientations.
The host keeps high-bitrate masters in `out/`. The smaller Full HD exports
go to `portable/`. The last step checks video, stereo sound and duration,
decodes the files and remuxes silent copies into `ohne-musik/`.
