# REVIEW: chuk-15-hold-the-key (2026-12-11)

Outputs: `marketing/out/15-hold-the-key.mp4` (1920x1080) and `marketing/out/15-hold-the-key-vertical.mp4`
(1080x1920). Both h264 + aac, 30 fps, 45.000 s. Rendered under the lock with
`--quality high --gpu -w 4` (logs `_work/render.log`, `_work/render-vertical.log`).

Checked:
- `hyperframes check --json` in both projects: ok, 0 errors, 0 warnings (info only: the slow
  push-ins and the caret over the last typed letter).
- Snapshots at full size (`_work/snap`, `_work/snap2`, `_work/snap3`): select-all frame 7.1 s,
  every question fully inside the field ("can I leave my marriage and keep the house" fits in
  9:16 too, field 450 app px at 2.1), cursor moves off the text while typing, windows inside the
  frame during the 9:16 push-ins (push 1.03 there), answer window fits its text (30.1 s).
- 9:16: all text in the safe band y 220-1540 (labels ~300, composer ~560-860, answer ~520-1250,
  envelope 330-1010, serif lines below; end card centred).
- Decoded frames from both mp4s (`ffmpeg -hwaccel cuda`) at 2.5 7.1 14.5 20.2 24.0 29.8 34.6
  37.8 43.5 s, sheets `_work/final/sheet-*.jpg`: nothing cut, nothing overlapping, look of 08.
- Claims: only the Chats and Key "may say" lines. No "nobody", "end-to-end", "not even we".
- Ciphertext: real `seal_chat` envelope of the sent chat (question + answer), key thrown away.
- UI: library pieces only (composer, disclaimer, bubble, worked, answer, db_table,
  envelope_viewer). `_work/pieces.py` only splits the composer's typed span into runs, so no
  new look and no new fidelity sheet was needed. Selection colour = M3 default (primary 40 %).

Left open:
- The answer is generic health guidance written for the film, not a captured model reply.
- The four labels ("Your health." ...) come from PLAN.md's hero text. The series row does not
  name them, so the coordinator can drop them if the composer should stand alone.
