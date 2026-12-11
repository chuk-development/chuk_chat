# REVIEW: chuk-18-debts

Outputs: `marketing/out/18-debts.mp4` (1920x1080) and `marketing/out/18-debts-vertical.mp4`
(1080x1920), 45.0 s, 30 fps, H.264 + AAC, `--quality high --gpu -w 4`, both rendered under
`flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real ciphertext of the on-screen chat -> _work/cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-18-debts-vertical)
```
Text that is both shown and sealed lives in `_work/story.py`; the bills and the stamp in
`_work/pieces.py`. Edit those, never `compositions/`.

## Decisions

- App pieces are all from `chukvid.ui` (composer, disclaimer, user bubble, answer, Supabase
  table editor, envelope viewer). No new app piece, so no fidelity sheet was needed.
- The answer has no "Worked for" block: a plain answer without tool calls, as in 08.
- 9:16: the prompt wraps to two lines in the composer (`.a-field` white-space normal), the
  composer grows upwards like the multi-line TextField. The table shows only id +
  encrypted_payload (the other columns are scrolled out of view).
- The bills are generic paper (no logo, no brand, masked fictional account numbers). The
  stamp sits on the phone bill's ruled lines so all three amounts stay readable.
- Ciphertext: real AES-256-GCM v"2" envelope (sealChatPayload layers) of exactly the prompt
  and the answer on screen; the key was random and is gone. Neighbour rows: real ciphertext
  of other plausible chats, never shown in plain text.
- Claim lines only from "may say" (Chats + Key). Hook/bridge lines: "Three debts. No plan
  yet.", "So who has all this now?", "Your chat, as we store it.", "Who holds the key?" "You."

## Checks

- `npx hyperframes@0.8.202 check --json`: ok in both, 0 errors (lint, runtime, layout,
  contrast). Warnings kept, as in 12: app-scale text under the 28 px craft floor (composer
  pills, disclaimer, table headers), read-time warnings on ciphertext cells and the typed
  prompt. Info: the stamp overlaps the bill on purpose (`data-layout-allow-overlap`).
- Snapshots (both formats) at 1.0 2.6 5.5 12.4 17.5 20.2 21.8 24.6 26.5 28.4 31.0 33.5 34.9
  40.0 s, looked at full size: nothing cut, nothing overlapping; 9:16 text stays inside
  y 220-1540.
- Decoded from the MP4s (`ffmpeg -hwaccel cuda`): 2.6 5.5 12.4 19.5 22.0 24.6 27.0 33.5
  40.0 s, in `_work/final/` and `../chuk-18-debts-vertical/_work/final/` (+ `sheet.jpg`).

## Left open

- Nothing blocking. The empty chat window above the composer in s03 is the same as 09.
