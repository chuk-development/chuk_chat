# REVIEW: chuk-20-business-idea

Outputs: `marketing/out/20-business-idea.mp4` (1920x1080, X post) and
`marketing/out/20-business-idea-vertical.mp4` (1080x1920, Reel). 45.0 s each, 30 fps, H.264 + AAC,
`--quality high --gpu -w 4`, rendered under `flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real ciphertext -> _work/cipher.json, icons + lock emoji -> _work/gen/
python3 _work/episode.py       # both projects (this folder and ../chuk-20-business-idea-vertical)
dart run _work/ws_hash.dart    # optional: displayColor/displayIcon index of "Side project"
```
Words: `_work/story.py` (workspace name, description, instructions, prompt, answer; shared by
both scripts, so the ciphertext seals exactly what is on screen). Napkin, sticky and the copied
app pieces: `_work/pieces.py`. Never edit `compositions/`.

## Decisions

- Claim (s06) is the "Workspaces and memory" may-say row, word for word: "Your instructions,
  file names, file text and memory are encrypted on your device before they are stored."
  No "nobody", no "end-to-end", no "everything is encrypted".
- Server view is the `projects` row like episode 12: plain columns `🔒` / NULL / NULL
  (sealedProjectColumns) and `encrypted_meta` = real AES-256-GCM `{"v":"1",...}` of
  `{"v":1,"tbl":"projects","row",name,description,custom_system_prompt}` (random key, thrown
  away). Neighbour rows: real ciphertext of two other workspaces. Line: "Placeholders and
  ciphertext." (12's line; it describes what the table shows).
- Workspace page and 9:16 row editor panel are episode 12's rebuilt pieces (fidelity sheets in
  `chuk-12-memory/_work/fidelity/`), copied into `pieces.py`, not imported. Only change: the
  workspace colour. `Workspace("Side project")` gives displayColor index 11 = #64748B (Slate),
  icon index 13 = rocket_launch_outlined (Dart `String.hashCode`, checked against 12's
  "Tax helper" = 1 / 13).
- Chat: composer, bubble, worked block, answer from `chukvid.ui` (as 16/17). The composer shows
  no workspace marker (the real one is a dropdown I did not rebuild); the workspace shot before
  it carries that context.
- Hook paper is generic and unbranded: a napkin (fold creases, dotted embossed edge) with an SVG
  ink sketch, and a sticky note. "Tom" is fictional. Frame 0 (thumbnail) already shows the
  napkin title, phone and pin; route, paw and arrow draw on.

## Checks

- `npx hyperframes@0.8.202 check --json`: ok, 0 errors in both (`_work/check.json`,
  `_work/check-v.json`). Warnings kept, same class as 12/16/17: app-scale text under the 28 px
  floor (tab badges, disclaimer, "Worked for"), read time on typed text, streamed answer and
  ciphertext.
- Snapshots looked at full size (`_work/snap2`, `_work/snapv2`). Fixes made after looking:
  napkin title ran past the napkin edge (57 px now), empty thumbnail (phone + pin now static),
  answer window centred and shortened, 9:16 answer zoom 2.1 (2.2 touched the frame edge).
- Decoded from the MP4s (`ffmpeg -hwaccel cuda`): 16:9 at 0 2.5 3.9 5.5 9.5 14 20.5 22.5 26.5 31
  33.8 40 s (`_work/final/16x9/`), 9:16 at 0.5 3.9 9.5 14 20.5 26.5 33.8 40 s
  (`_work/final/9x16/`, + `sheet.jpg`). 9:16 text stays between y 220 and 1540. Nothing cut or
  overlapping.

## Left open

- s02 card is 2.5 s (one short line; beat grid 4.145 -> 6.635), as in 16.
- s03a is 4.4 s: the instructions are typed and saved quickly. The answer finishes 1.3 s
  before the cut.
- The sticky note's paper in 9:16 ends at about y 1545 (its text ends at about 1440).
