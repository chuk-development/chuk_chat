# REVIEW: chuk-16-salary

Outputs: `marketing/out/16-salary.mp4` (1920x1080, X post) and
`marketing/out/16-salary-vertical.mp4` (1080x1920, Reel). 45.0 s each, 30 fps, H.264 + AAC,
rendered with `--quality high --gpu -w 4` under `flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real sealChatPayload ciphertext of the film's chat -> _work/cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-16-salary-vertical)
```
Words live in `_work/story.py` (shared by both scripts, so the ciphertext seals exactly the
on-screen chat). Paper pieces of the hook: `_work/pieces.py`. Edit those, never `compositions/`.

## Decisions

- App UI only from `chukvid.ui` (composer, disclaimer, user_message, worked, answer, db_table,
  envelope_viewer). No new app piece, so no fidelity sheet was needed. The hook paper is
  generic and unbranded (not app UI).
- Composer is the centred new-chat width 608 (= `_kMaxChatContentWidth` 760 * 0.8,
  chat_ui_desktop.dart). The prompt wraps: the field is multi-line (white-space normal) and
  the composer grows upwards like the `maxLines: null` TextField. The send-button target is
  read from the page after the full text is laid out.
- Ciphertext: real AES-256-GCM `{"v":"2",...}` envelope of the v3 payload (prompt + answer),
  random key thrown away. The viewer shows the whole ciphertext (320 chars): the whole chat is
  this one envelope. Neighbour rows are real seals of other, harmless chats. Ids are masked.
- Claim lines come from the "may say" rows Chats + Key: "Chats are encrypted on your device
  before we store them." "Your key never leaves your device." Plus "We store only ciphertext."
  (Chats row). No "nobody", no "end-to-end".
- Brown block used once (s06). Lock icon = HugeIcons h-lock, SVG.

## Checks

- `npx hyperframes@0.8.202 check --json`: ok, 0 errors in both formats. Warnings kept (same
  class as 09/12): app-scale UI text under the 28 px craft floor (disclaimer, "Worked for",
  table type tags), 3.08:1 contrast on the grey table type tags (Supabase's own colour),
  read-time warnings on ciphertext cells and on the last answer paragraph.
- Snapshots looked at full size during layout. Fixes made: slip moved off the notepad text,
  sticky no longer covers the first line in 9:16, answer zoom 2.15 with the push-in centred
  (at 2.3 the window edge was cut), 9:16 table centred in the safe band, pad visible at
  frame 0 (thumbnail).
- Decoded from the MP4s (`ffmpeg -hwaccel cuda`) at 1, 3.9, 10, 12.6, 18, 24, 27.5, 33.5, 40 s:
  `_work/final/16-salary/`, `_work/final/16-salary-vertical/` (+ `*-sheet.jpg`). 9:16 text stays
  between y 220 and 1540. Nothing is cut or overlapping.

## Left open

- s02 card is 2.5 s (one short line; the beat grid gives 4.145 -> 6.635).
- The last answer paragraph finishes streaming about 0.7 s before the cut to s04, so it is
  readable in full only briefly. A shorter answer would fix it, if wanted.
