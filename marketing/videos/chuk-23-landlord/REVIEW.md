# REVIEW: chuk-23-landlord

Outputs: `marketing/out/23-landlord.mp4` (1920x1080, X post) and
`marketing/out/23-landlord-vertical.mp4` (1080x1920, Reel). 45.0 s each, 30 fps, H.264 + AAC,
rendered with `--quality high --gpu -w 4` under `flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: real sealChatPayload ciphertext of the whole chat -> _work/cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-23-landlord-vertical)
```
Words: `_work/story.py` (October turn, new prompt, drafted reply; shared by both scripts).
Paper pieces: `_work/pieces.py`. Sidebar: `_work/sidebar.py`. Never edit `compositions/`.

## Decisions

- Sidebar: a copy of episode 11's `sidebar.py`, which was checked there against the real
  SidebarDesktop / SidebarMobile widgets (`chuk-11-local-search/_work/fidelity/`). Only the
  fictional chat list and the day (2026-12-11) changed; markup and CSS unchanged, so no new
  fidelity sheet. Titles put "deposit" early so the ellipsis does not cut it on desktop.
  Per-key list states follow the app rule (case-insensitive contains).
- Search typing 5.5 keys/s (as 11), prompt typing 18 chars/s. The search line "Searching your
  chats happens on your device." sits next to (16:9) / under (9:16) the sidebar search, so it
  is scoped to that filter. No request counter (not in the row's story).
- s03b continues the found chat: October turn (bubble + answer) above the composer, then the
  new prompt in the same chat. The ciphertext seals that whole chat (4 messages, 440 ciphertext
  chars, shown whole). Neighbour rows are real seals of other harmless chats, ids masked.
- Claims (may say only): "Searching your chats happens on your device.", "We store only
  ciphertext.", "Chats are encrypted on your device before we store them.", "There is no
  server search." No "nobody", no "end-to-end", nothing about the local cache.
- Names fictional (M. Hale, Alex, 12 Elm Road). Paper generic, no brand. Brown block once.

## Checks

- `npx hyperframes@0.8.202 check --json`: ok, 0 errors in both formats. Warnings kept, same
  class as 11/16: app-scale text under the 28 px floor (sidebar dates, disclaimer, worked
  step), 3.28:1 contrast of the coral user bubble (the app's own colours).
- Snapshots looked at full size (`_work/snap*`, vertical `_work/snapv*`). Fixed after looking:
  16:9 second letter was hidden under the first (moved right), underline offset, search line
  size (was near the right edge), click target off the title text, typing cursor moved off
  the composer; 9:16 second letter text was covered (letters re-stacked).
- Decoded from both MP4s (`ffmpeg -hwaccel cuda`) at 1, 3.9, 10.5, 12.6, 17.5, 24.8, 26.5,
  31.5, 36.8, 41 s: `_work/final/16x9/`, `_work/final/9x16/`, sheets `_work/final/*-sheet.jpg`.
  9:16 text stays between y 220 and 1540; nothing cut or overlapping.

## Left open

- s02 and s04 cards are short (2.6 s and 2.05 s), from the beat grid.
- 9:16 hook: the envelope's lower edge (paper, no text) reaches about y 1555.
