# REVIEW: chuk-17-resignation

Outputs: `marketing/out/17-resignation.mp4` (1920x1080) and
`marketing/out/17-resignation-vertical.mp4` (1080x1920), 45.0 s each, 30 fps, H.264 + AAC,
`--quality high --gpu -w 4`, rendered under `flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real seal_chat ciphertext of the film's chat -> _work/cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-17-resignation-vertical)
```
Words: `_work/story.py` (prompt + answer, shared by both scripts, so the ciphertext seals
exactly the chat on screen). Episode pieces: `_work/pieces.py`. Never edit `compositions/`.

## Decisions

- Ciphertext: `chukvid.cipher.seal_chat` of [user prompt, assistant letter] = sealChatPayload
  (v3 JSON, deflate frame, AES-256-GCM, envelope v "2"). Random key, thrown away. The envelope
  is shown whole (360 ciphertext chars, nothing cut). Neighbour rows: real ciphertext of
  other short chats, text never shown.
- Hook paper is generic and unbranded, drawn in CSS (jagged outline, crease gradients,
  neutral black drop shadow). "Mark" and "Sam" are fictional.
- No new app piece. Composer, bubble, worked block and answer come from `chukvid.ui`. The
  composer field wraps (`white-space: normal`) because the real TextField has
  `maxLines: null` (chat_ui_desktop.dart:3259). 16:9 fits one line, 9:16 wraps to two and
  the composer grows upwards. The 9:16 row editor panel is episode 12's `record_panel`
  (copied into pieces.py, not imported).
- Frame 0 is the thumbnail: the first draft is already on screen at t=0.
- Claim lines (s06): "Encrypted on your device before we store it." / "Your key never leaves
  your device." Nothing about inference, no "end-to-end", no "nobody can read it".

## Checks

- `npx hyperframes check`: ok in both, 0 errors. Craft warnings left, same class as 09-12:
  app-scale text under the 28 px floor (disclaimer, worked step), read time on the typed
  prompt, the streamed letter and the ciphertext.
- Snapshots looked at full size (`_work/snap1`, `snap2`, vertical `snap3`): drafts, card,
  typing + send (cursor lands on send in both formats), letter, table/row panel, envelope +
  line, brown block, end card. 9:16 text sits between y 220 and y 1540. Fixes made after
  looking: 16:9 draft 3 line was cut at the sheet edge (wider sheets, 43 px); s06 block
  re-centred in both formats; send target per format (1 vs 2 lines).
- Decoded from the 16:9 MP4 (`_work/final/`, sheet `_work/review.jpg`): 0.0 3.9 6.0 12.9
  19.5 27.9 30.5 37.5. Vertical: `../chuk-17-resignation-vertical/_work/final/`.

## Left

- Nothing known. End card lockup is the shared `scenes.end_card` (same as 09-14).
