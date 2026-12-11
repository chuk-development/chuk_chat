# REVIEW: chuk-24-letter

Outputs: `marketing/out/24-letter.mp4` (1920x1080, X post) and
`marketing/out/24-letter-vertical.mp4` (1080x1920, Reel), 45.0 s each, 30 fps, H.264 + AAC,
`--quality high --gpu -w 4`, rendered under `flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real seal_chat ciphertext of the film's chat -> _work/cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-24-letter-vertical)
```
Words: `_work/story.py` (prompt + answer, shared by both scripts, so the ciphertext seals
exactly the chat on screen). Episode pieces: `_work/pieces.py`. Never edit `compositions/`.

## Decisions

- Pattern and scene code follow episode 17 (s03, s03b, s05, s06 are the same shape); s01 is new.
- Hook: an open greeting card, generic and unbranded, drawn in CSS (two panels, fold shading,
  neutral black drop shadow) with a blank envelope behind it. "Dad," is crossed out, then
  "Dear Dad," is written and crossed out (SVG strokes, as in 16). Strike widths come from the
  Newsreader font metrics (PIL). Frame 0 (thumbnail) already shows the card, the envelope and "Dad,".
- Answer is kept short (25 words), so it finishes streaming about 3 s before the cut to s04.
- Ciphertext: `chukvid.cipher.seal_chat` of [prompt, answer] (v3 JSON, deflate, AES-256-GCM,
  envelope v "2"), random key thrown away. The whole envelope is shown (288 ciphertext chars).
  Neighbour rows are real seals of harmless chats. "Sam" is fictional.
- No new app piece: composer, bubble, worked block, answer, db_table, envelope_viewer come from
  `chukvid.ui`. The 9:16 row panel is the `record_panel` copied from 17 (from 12).
- Claim lines (s06): "Encrypted on your device before we store it." / "Your key never leaves
  your device." No "end-to-end", no "nobody can read it".
- The music's beat grid ends at 34.72, so the end card runs 34.72-45.0 (same as 16).

## Checks

- `npx hyperframes check`: ok in both, 0 errors (`_work/check.json`, `check-vertical.json`).
  Remaining warnings are the same class as 16/17: app-scale text under the 28 px floor
  (disclaimer, "Worked for"), read time on the typed prompt and the ciphertext cells. The s01
  overflow info at 2.5 s is the write-on reveal mid-animation.
- Snapshots looked at full size (`_work/snap1` 16:9, `_work/snap2` 9:16). Fixes made after
  looking: the second try "Dear Dad, I know" ran past the card edge, now "Dear Dad,"; the
  envelope is on screen at frame 0; the s05 serif line appears earlier (more read time); s05
  clicks moved earlier to fit the 5.5 s shot. 9:16 text stays between y 220 and y 1540.
- Decoded from both MP4s (`ffmpeg -hwaccel cuda`) at 0.5 3.9 6.5 12.6 18.8 21.5 27.0 33.0
  40.0 s: `_work/final/<name>/` and `_work/final/*-sheet.jpg`. Nothing cut or overlapping.

## Left

- Nothing known.
