# REVIEW: chuk-21-lab-report

Outputs: `marketing/out/21-lab-report.mp4` (1920x1080, X post) and
`marketing/out/21-lab-report-vertical.mp4` (1080x1920, Reel), 45.0 s each, 30 fps,
`--quality high --gpu -w 4`, rendered under `flock _shared/.render.lock`.

## Build

```
python3 _work/make_assets.py   # once: lab sheet + photo (gen/), real encryptBytes ciphertext -> cipher.json
python3 _work/episode.py       # both projects (this folder and ../chuk-21-lab-report-vertical)
```
Words: `_work/story.py`. Episode pieces (the paper sheet page, pen loops, "?"): `_work/pieces.py`.
Never edit `compositions/`.

## Decisions

- The lab sheet is clearly fictional: "Westbrook Example Laboratory", patient "Jordan Sample",
  "SAMPLE" stamp, footer "Fictional sample report ... Not a real patient." Values TSH 4.9 H
  (0.4-4.0), free T4 1.1, free T3 3.1. Drawn as HTML by `pieces.sheet_page()`, rendered twice:
  flat paper for s01 (`gen/lab-sheet.png`, the pen ink is drawn on top live, from measured
  boxes in `gen/ink.json`) and a phone photo on a desk with the same ink (`gen/lab-photo.jpg`,
  1440x1920 like ImageCompressionService). Pen loops and "?" are SVG paths, not glyphs.
- Sticky note "Doctor / 6 January / 9:30" carries the "appointment is weeks away" beat.
- App UI only from `chukvid.ui`: drop overlay, attachment card, composer, user_message with
  image, worked, answer, storage_list, envelope_viewer. s03 is episode 09's drop scene.
  No new app piece, so no fidelity sheet.
- Ciphertext: `cipher.encrypt_bytes` of the exact JPEG on screen = encryptBytes envelope
  v "1" (309,412 ciphertext chars, 302 KB object). The viewer shows the start and
  "+ N more characters". Neighbour objects: real ciphertext of random bytes. Ids masked.
- Claim (s06): "Your photos, scans and files are encrypted on your device before they are
  stored." (Files and images, may say). s05: "Your scan, as we store it." Nothing about the
  server or model not seeing the file, no "end-to-end", no "nobody".

## Checks

- `npx hyperframes@0.8.202 check --json`: ok, 0 errors, both formats. Fixed on the way:
  9:16 sticky note text wrapped and overlapped (content_overlap) -> smaller type, nowrap.
  Warnings left (same class as 09/17): app-scale text under 28 px, duplicate img discovery
  (the photo shows as tile, drag ghost and attachment card), read time on ciphertext.
- Snapshots looked at full size (`_work/snap1`, `snap2`, `snap3`, vertical `snap1`, `snap2`).
  Fixes: 16:9 sheet smaller so the push-in keeps its bottom edge in frame; sticky visible at
  frame 0 (thumbnail); 16:9 answer scroll -200 and window 570 so the last line stays inside
  the window; 9:16 answer push-in centred (window edge no longer touches the frame); 9:16
  s02 card at 100 px ("The appointment" was edge to edge).
- Decoded from the MP4s (`ffmpeg -hwaccel cuda`) at 0.5 3.9 6.0 12.9 19.8 27.9 30.5 36.8 42 s:
  `_work/final/21-lab-report/`, `_work/final/21-lab-report-vertical/` (+ `*-sheet.jpg`).
  9:16 text between y 220 and 1540. Nothing cut or overlapping.

## Left

- s03b 16:9: the window top and the top of the photo scroll out of frame (same as 09's
  answer scene). The last answer line sits about 30 px above the window's bottom edge.
- 9:16 s01: the sticky note lies over the sheet's footer corner (paper on paper, intended).
