# REVIEW: chuk-22-tax

Outputs: `marketing/out/22-tax.mp4` (1920x1080, X post) and `marketing/out/22-tax-vertical.mp4`
(1080x1920, Reel). 45.0 s each, 30 fps, H.264 + AAC, `--quality high --gpu -w 4`, rendered under
`flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real identity_memory ciphertext -> _work/cipher.json, icons -> _work/gen/
python3 _work/episode.py       # both projects (this folder and ../chuk-22-tax-vertical)
```
Words: `_work/story.py` (memory, prompt, answer; shared by both scripts, so the ciphertext
encrypts exactly the memory on screen). Episode pieces: `_work/pieces.py`. Never edit `compositions/`.

## Decisions

- Pattern s01-s07 of the series. s03 has three shots: the Memory line is saved (s03a), the
  prompt is typed in the workspace "Tax" (s03b), the answer uses the memory (s03c).
- New app piece: the selected workspace chip in the composer, rebuilt from
  `workspace_selection_dropdown.dart` (36 px, r18, displayColor fill, 2 px border at .8, icon 18,
  name 13 px, arrowDown01 16 at .7) and placed 8 px after the + button as in
  `chat_ui_desktop.dart` _buildSearchBar. "Tax" uses a user-set avatar: icon `work`
  (Icons.work_outline, Material glyph: no HugeIcon in icon_map.dart) and colour #14B8A6 (a
  kWorkspaceColors entry). No real screenshot of this state exists, so no fidelity sheet; the
  values come from the widget code. Memory page and row editor panel: copies of episode 12's
  ui12.py pieces (not imported).
- Ciphertext: `encrypt_bytes` of the full memory (67 B -> 184-char envelope, 92 ciphertext
  chars), random key thrown away. Shown whole in both formats. Neighbour rows are other users'
  real ciphertext of placeholder text. Ids masked.
- Claim lines: "Instructions and memory are encrypted on your device before they are stored."
  + "Your key never leaves your device." (Workspaces and memory + Key rows). The answer gives
  general examples only, no tax-law claim. Hook paper is generic, no store names.

## Checks

- `npx hyperframes@0.8.202 check --json`: ok, 0 errors in both formats. Infos only (receipts
  overlap by design in the box, push-in overflow, typed-text occlusion by the caret).
- Snapshots looked at full size: `_work/snap/` (16:9), `_work/snapv/` (9:16). Fixes after
  looking: inner receipts covered each other's prices (box made wider, receipts side by side);
  9:16 sticky covered a receipt (now stuck on the box front); 9:16 brown block moved down into
  the centre of the safe band.
- Decoded from the MP4s with `ffmpeg -hwaccel cuda` at 1, 3.5, 5, 10, 13.5, 20.5, 27, 33.5, 40 s:
  `_work/final/22-tax/`, `_work/final/22-tax-vertical/` (+ `*-sheet.jpg`). 9:16 text stays in
  y 220-1540. Nothing cut or overlapping.

## Fix after the first render

- 9:16 s06: the claim lines now reveal faster (vertical only: question out 1.2 s, lock 1.3, "You."
  1.4, claim lines from 1.75 s every 0.12 s; an assert in episode.py keeps >= 2.5 s). The last
  line is whole at 32.49 s, 2.57 s before the end card at 35.06. Only the vertical mp4 was
  re-rendered; 16:9 is unchanged. Decoded at 31.2 32.0 32.6 34.0 34.95 s:
  `_work/final/22-tax-vertical-s06/` (+ `-sheet.jpg`): all lines whole from 32.6 s on.

## Left open

- Nothing known.
