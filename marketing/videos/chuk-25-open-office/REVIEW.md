# REVIEW: chuk-25-open-office

Outputs: `marketing/out/25-open-office.mp4` (1920x1080, X post) and
`marketing/out/25-open-office-vertical.mp4` (1080x1920, Reel). Each is 45.0 s, H.264 + AAC,
rendered with `--quality high --gpu -w 4` under `flock _shared/.render.lock` (`_work/render.sh`).

## Build

```
python3 _work/make_assets.py   # once: real sealChatPayload ciphertext -> _work/cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-25-open-office-vertical)
_work/render.sh                # both renders, through the lock
```
Text lives in `_work/story.py` (prompt + answer, shared with the ciphertext). The office pieces
live in `_work/pieces.py`. Do not edit `compositions/` by hand.

## Decisions

- The generic chat window is not app UI. It is an episode piece in the canvas palette: a
  paper-white card, a blank title pill, tan bubbles, an input line and a square soft-brown send
  key with a drawn SVG arrow. It has no name, no logo and no product colours or layout (UWG
  section 6). No people are shown. The intern is only a name plate on an empty desk.
- No new app pieces. s05/s06 use `ui.composer`, `ui.user_message` and `ui.answer` as in 09.
  In 9:16 the prompt wraps to two lines in the composer, as the multi-line field does. s07 uses
  `ui.db_table` + `ui.envelope_viewer` (`encrypted_chats.encrypted_payload`, envelope "v":"2",
  real AES-256-GCM, the key is thrown away).
- The claim words come only from "may say": "Our server stores only ciphertext.",
  "Encrypted on your device. / Your key never leaves it." The film says nothing about other products.
- The pause: the s04 card holds over the music dip (18-19.8 s) with only a 1.008 push.

## Checks

- `npx hyperframes check`: ok in both projects, 0 errors. Warnings (craft only): text below the
  floor in the wide office shots (window text is 13-15 px; the close-up s02 makes it readable),
  the disclaimer, and read-time warnings on typed text and ciphertext.
- Snapshots were checked at full size in both formats during the build. In 9:16, all text is
  between y 220 and y 1540. Two problems were found and fixed: the 9:16 composer and answer were
  cut at the right edge on push-in (fixed with the push origin and a smaller zoom), and the
  monitor bezel was offset.
- Decoded from both MP4s (`_work/final/`, `sheet-h.jpg`, `sheet-v.jpg`) at 3, 9, 14.5, 18, 23,
  26.5, 31, 36.5 and 42 s: all OK.

## Open

- The wide office shots (s01, s03) have small window text, mainly in 9:16. This is on purpose
  (it is an establishing shot), but the owner may want larger desks.
- At 26.5 s the answer still streams. It is complete at 26.9 s, 0.6 s before the cut.
