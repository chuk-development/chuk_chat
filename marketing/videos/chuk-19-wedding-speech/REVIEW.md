# REVIEW: chuk-19-wedding-speech

Outputs: `marketing/out/19-wedding-speech.mp4` (1920x1080) and
`marketing/out/19-wedding-speech-vertical.mp4` (1080x1920). Each is 45.0 s, H.264 + AAC,
rendered with `--quality high --gpu -w 4` under `flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real sealChatPayload ciphertext -> _work/cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-19-wedding-speech-vertical)
```
The words (prompt, answer) live in `_work/story.py`. Both scripts use it, so the
ciphertext always seals the chat that the film shows. Edit `_work/episode.py`, `_work/pieces.py`
and `_work/story.py`. Do not edit `compositions/`.

## Decisions

- Pattern s01-s07 as in SERIES-PRIVACY.md, Wave 2. s03 is one continuous app window: the prompt
  is typed and sent, then the turn appears above the composer and the speech streams. This is
  how the real chat page behaves, so the film does not cut to a second chat view.
- Composer: the field wraps and grows upward (`#s03-comp .a-field { white-space: normal }`).
  This matches the real TextField (`chat_ui_desktop.dart`: minLines 1, maxLines null). It is the
  only override of a library piece. There are no new app widgets, so no new fidelity sheet.
- Auto-scroll (16:9): when the answer is taller than the message area, the column scrolls so that
  the user bubble leaves completely. No half-cut bubble line stays on screen at rest. 9:16 fits
  without scrolling.
- Server view: 16:9 uses the table editor of 08/12 for `encrypted_chats` (id, user_id,
  encrypted_payload, updated_at; ids masked) at 30 px. 9:16 uses the row editor panel of 12, at
  34 px. The panel is copied into `_work/pieces.py`, so this episode imports no code from
  another episode.
- Ciphertext: real AES-256-GCM in the v"2" chat envelope (`chukvid.cipher.seal_chat`). The key
  is random and thrown away. The three neighbour rows are real ciphertext of plausible chats.
- The paper in s01 is generic: ruled index cards and one sticky note. It has no brand. The
  names are fictional ("Daniel"), and the screen shows no personal data.
- Claim line (brown block): "Your chats are encrypted on your device before we store them. /
  Your key never leaves your device." Both lines are in the "may say" column (Chats, Key).
  The film does not say "nobody can read it" or "end-to-end".
- The brown block runs to 36.35 s so that the claim can be read. The end card holds the
  remaining 8.65 s while the track rings out.

## Checks

- `npx hyperframes@0.8.202 check`: 0 errors in both formats. These warnings stay:
  - The disclaimer is below the 28 px floor. This is the app's own size at 2.0x / 2.2x zoom.
  - Some lines are flagged as too short to read: the typed prompt, the streamed answer, and
    the ciphertext table cells. They are shown on purpose and do not need to be read.
  - Info-level occlusions are on the stacked index cards. That overlap is intended; the
    wrapper is marked `data-layout-allow-overlap`.
- I looked at full-size snapshots for each scene in both formats. In 9:16, all text is between
  y 220 and y 1540. Nothing is cut, and nothing overlaps.
- MP4 frames decoded with `ffmpeg -hwaccel cuda` at 2.5, 6, 12, 18, 20.5, 26, 28.5, 34 and
  40 s: `_work/final/sheet.jpg` and `../chuk-19-wedding-speech-vertical/_work/final/sheet.jpg`.
  All frames are correct.

## Cuts

0 | 4.08 s1 hook | 7.14 s2 card | 21.52 s3 app | 24.07 s4 card | 29.68 s5 server |
36.35 s6 brown | 45.0 s7 end card.

## Open

Nothing.
