# office_mockup (Flutter)

Flutter copy of the web mockup in `../web`. Contract: `../DESIGN.md`.
Standalone project (linux + web), not part of the chuk_chat app.

Widgets: `shadcn_ui` (ShadApp, ShadButton, ShadInput, ShadTextarea,
ShadSelect, ShadSwitch, ShadSlider, ShadDialog, ShadPopover, ShadTooltip,
ShadBadge) and its lucide icon font. Fonts: Geist and Geist Mono from
`shadcn_ui`.

## Run

```bash
flutter run -d linux --dart-define=APP=sheets --dart-define=OVERLAY=share --dart-define=THEME=dark
```

`APP` = docs | sheets | slides, `OVERLAY` = none | share | history,
`THEME` = light | dark. Release builds need `--no-tree-shake-icons`
(`Ico` draws the lucide weight fonts Lucide300/400/500 by code point).

## Screenshots and comparison

```bash
tool/shots.sh                 # 6 shots -> ../../../_scratch/office-mockup/flutter/
tool/shots.sh "" 2_sheets.png # only some shots
tool/diff.sh                  # 50/50 blends + diff images -> .../flutter/diff/
tool/crop.sh 1_docs.png 620x100+0+80 200   # web over flutter, scaled crop
python3 tool/runs.py 1_docs.png x=845 0 176 # ink runs along one column
```

`shots.sh` builds once per shot (defines are compile time) and runs the app
on a private Xvfb display (`:77` or the next free one), never on the user's.

## Notes

- Lucide strokes: the font has fixed strokes per weight (1.5, 2.0, 2.5).
  The web uses 1.6, 1.75 and 2.25; `Ico` draws the thinner weight on top of
  the thicker one at partial opacity.
- Chrome snaps boxes that a flex row centers at y.5 down to the next pixel.
  Bars with a 1px border and even-sized controls use `halfPixelDown` to match.
