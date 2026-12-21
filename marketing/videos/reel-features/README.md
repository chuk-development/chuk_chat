# Chuk Chat · Your move

A 40.35 second product film about a private decision to go freelance.
The question becomes a voice message, moves from phone to laptop and
gives three Sidekicks work to do. The messages, agent names and example
projects are fictional. The animation uses no live account data.

## Cuts

| Time | Picture and sound |
| --- | --- |
| 0–3.13 | A public dare gives way to one private question. |
| 3.13–6.50 | A raised CC emblem on a graphite lock. The latch lands on frame 142. |
| 6.50–11.30 | A ring of model marks opens into a selector. |
| 11.30–15.83 | Voice input and a typed transcript. |
| 15.83–21.33 | The same conversation arrives on the second device. |
| 21.33–25.07 | Three actual Flutter avatars arrive with their props. |
| 25.07–31.37 | Scout searches, Pip plans and Dot drafts an introduction. |
| 31.37–40.35 | The app's cheer pose, the decision and the original lockup. |

The master illustrates microphone input. The optional call preview shows
the owner build with live call controls. The encryption claim is about
chat storage in the cloud. The app encrypts the saved conversation before
upload. Inference still needs readable input. The selector illustrates
open-weight model families in the catalogue. It makes no promise that an
arbitrary local model can be imported.

## Rebuild

Use the repository Flutter SDK, Blender 4.5 with OptiX, Python with
Playwright Chromium, NumPy, SciPy, Pillow and CairoSVG, and FFmpeg.
From the repository root run the following.

```sh
set -eu
src=marketing/videos/reel-features
flutter test --no-pub "$src/avatars.dart"
blender -b --factory-startup --python-exit-code 1 -P "$src/lock.py"
cd "$src"
python3 stage.py sync
python3 music.py
python3 mix.py
python3 render.py
./deliver.sh
```

The staging script exports transparent device frames. Pass
`python3 stage.py sync resume` to finish an interrupted export.
`python3 render.py 142 395 570 675 963` writes single frame previews.
The rendering script seeks each HyperFrames scene after its images have
decoded. `python3 render.py --call` followed by `./deliver.sh` includes
the internal call preview. The final script validates complete playback
of each file and checks the frame count and stereo channels.

## Assets and distribution

The primary score is an original synthesis in `music.py`. The app's
two-note call signal informed the bell sound in `mix.py`. All effects
are synthesized. The main and effects-only files use no reference audio.
The lock geometry, device models and motion are built for the film.
The brand vectors, provider marks, fonts and controls come from the app
and the existing marketing library. The Sidekick exporter invokes
`paintRoundAvatar` with the app's work and cheer poses.

The optional reference-music comparison needs the private separated track
from the earlier edit in `_scratch/reel/clean.m4a`. Run
`python3 mix.py --reference` and `./deliver.sh --reference` for that
variant. Keep it local until the music rights have been cleared.
