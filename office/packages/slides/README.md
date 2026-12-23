# @office/slides

Slides editor of Chuk Office: a real presentation editor on Yjs. Contract:
`office/ARCHITECTURE.md`. Look: `office/mockup/DESIGN.md` (rail, stage,
handles and notes as in the web mockup).

It exports one React component and the editor API:

```tsx
import { SlidesEditor } from '@office/slides'
<SlidesEditor doc={ydoc} awareness={awareness} user={user} onReady={(api) => …} />
```

`api.run(command, args)`, `api.getState()`, `api.subscribe()`,
`api.importFile(buf, 'pptx')`, `api.exportFile('pptx' | 'pdf' | 'png' | 'png:3' | 'json')`,
`api.ai` (OfficeToolset), `api.getStatus()` (`{ slide, slides, text: 'Folie 2 von 6' }`).
The app shell draws the ribbon; this package draws rail, stage, notes,
sorter, find bar and present mode. Import `src/styles.css` comes with the component
(plain CSS, no Tailwind; it reads the shadcn tokens `--background`,
`--border`, `--canvas`, `--type` … with fallbacks).

## Commands

```bash
npm install                  # own node_modules (no workspaces)
npm run dev                  # demo on http://127.0.0.1:5183 (two editors, Anna and Jonas)
npm test                     # Vitest (Node): model, concurrency, toolset, checks, import/export, LibreOffice
npm run e2e                  # Playwright, headless system Chrome (channel chrome)
npm run typecheck
npm run fixtures             # rebuild fixtures/*.pptx (python-pptx via uv, LibreOffice headless)
```

Demo URL options: `?seed=empty` (one empty title slide), `?single=1` (one
editor). The demo exposes `window.__slides = { a, b, docA, docB }` for tests.
Screenshots of the tests go to `_scratch/office/slides/`.

## Command names (`api.run`)

| Group | Commands (args) |
|---|---|
| Slides | `slide.add {layout}`, `slide.duplicate {ids?}`, `slide.delete {ids?}`, `slide.hide {ids?, hidden?}`, `slide.move {ids, to}`, `slide.layout {layout}`, `slide.background {color?, image?, reset?, all?}`, `slide.transition {type: none\|fade\|push, duration?, all?}`, `slide.next`, `slide.prev`, `slide.goto {index \| id}` |
| Insert | `insert.text {text}`, `insert.shape {shape}`, `insert.image {src, width, height}` (no src: file picker), `insert.table {rows, cols, cells?}`, `insert.chart {kind, chart?}`, `insert.icon {name}`; all take `x, y, props` |
| Edit | `edit.select {ids, mode?}`, `edit.undo`, `edit.redo`, `edit.copy`, `edit.cut`, `edit.paste`, `edit.duplicate`, `edit.delete`, `edit.selectAll`, `edit.deselect`, `edit.nudge {dx, dy}`, `edit.text {id, text?}` (no text: start editing) |
| Element | `element.set {ids?, props}`, `element.animation {type: none\|appear\|fade}`, `element.link {url}` |
| Arrange | `arrange.forward`, `arrange.backward`, `arrange.front`, `arrange.back`, `arrange.group`, `arrange.ungroup`, `align.left\|center\|right\|top\|middle\|bottom`, `distribute.h\|v` |
| Text | `text.bold`, `text.italic`, `text.underline`, `text.strike`, `text.size {size}`, `text.grow`, `text.shrink`, `text.color {color}`, `text.font {font}`, `text.align {align}`, `text.list {list: bullet\|ordered}` (toggle), `text.autofit {mode: none\|shrink\|resize}`, `text.valign {valign}` |
| Shape | `shape.fill {color \| 'none'}`, `shape.stroke {color, width}` |
| Deck | `theme.apply {id: hell\|dunkel\|papier\|blau}`, `deck.ratio {ratio: 16:9\|4:3}` |
| View | `view.zoom {value \| 'fit'}`, `view.zoomIn`, `view.zoomOut`, `view.sorter`, `view.normal`, `view.notes {open?}` |
| Present | `present.start {from: n \| 'current', presenter?}`, `present.stop`, `present.next`, `present.prev`, `present.goto {index}`, `present.presenter`, `present.laser`, `present.popout` |
| Find | `find.open {replace?}`, `find.close`, `find.set {query?, replace?, matchCase?}`, `find.next`, `find.prev`, `find.replace`, `find.replaceAll {find?, replace?}` |

Unknown names throw. Text commands act on the selection inside the box
while editing (Quill), else on the whole text of the selected boxes.

Keys: arrows nudge (Shift = 10 pt), Entf deletes, Strg+C/X/V/D, Strg+Z/Y,
Strg+G / Strg+Umschalt+G, Strg+] / Strg+[ (Umschalt = ganz), Strg+A,
Strg+B/I/U, Strg+M neue Folie, Strg+F / Strg+H, Enter/F2 Text bearbeiten,
Esc, Tab, F5 / Umschalt+F5 präsentieren. Present: Pfeile, Leertaste, Bild,
N/P, Pos1/Ende, Zahl + Enter, B/W schwarz/weiß, L Laser, R Referentenansicht, Esc.
Drag with Alt: no snapping. Shift while moving: one axis; while
resizing: keep ratio (images and icons keep it by default).

## Data model (Yjs)

One Y.Doc per deck. Units are pt: 16:9 = 960 x 540, 4:3 = 720 x 540
(PowerPoint sizes, so pptx needs no scaling).

```
getMap('deck')     v: 1, size: {w, h, ratio}, theme: Theme (a full copy)
getArray('order')  slide ids in order. Concurrent moves can duplicate an id:
                   on read the first one wins; slides missing from the
                   array are appended (nothing is ever lost).
getMap('slides')   id -> Y.Map {
                     id, layout, hidden, background {color?, image?},
                     transition {type: none|fade|push, duration},
                     notes: Y.Text,
                     elements: Y.Map<id, Y.Map>
                   }
element Y.Map      id, type (text|shape|image|table|chart|icon), x, y, w, h,
                   rot, z (fractional index), group, link, anim {type, order},
                   placeholder, hint, style keys flat: fill, stroke,
                   strokeWidth, dash, opacity, flipH, flipV, fontFamily,
                   fontSize, bold, color, valign, padding, autofit,
                   lineHeight; per type: text: Y.Text, shape, src, fit,
                   rows, cols, cells: Y.Map<"r:c", string>, colW, headerRow,
                   headerFill, chart {kind, labels, series}, icon
```

- Rich text is one Y.Text in Quill delta form: marks on characters
  (bold, italic, underline, strike, color, size "24px", font, link),
  paragraph attributes on the closing "\n" (align, list, indent). The
  in-place editor is Quill 2 bound with y-quill, so typing merges
  character by character.
- Every key is last-writer-wins on its own: one user moves an element while
  another recolours it, both changes stay.
- Z-order: fractional index (`fractional-indexing`), ties by id. Bring to
  front by two users at once never conflicts.
- Groups: elements share a `group` id; selecting one selects the group.
- Colours `$text`, `$muted`, `$accent`, `$accent2`, `$accent3`,
  `$background` and fonts `$heading`, `$body` refer to the theme, so a theme
  switch restyles the deck.
- Layouts (master): `titel`, `titel-inhalt`, `zwei-spalten`, `nur-titel`,
  `leer`, `abschnitt`, `bild-beschriftung` (`src/model/layouts.ts`). A new
  slide gets one placeholder element per role with a hint text.
- Undo is per user: `Y.UndoManager` tracks this editor's origin and
  `AiOrigin` (the AI acting for this user); remote changes are never undone.
- Presence (awareness): `user {id, name, color}` and `slides {slide, sel,
  editing}`. Other users show as a coloured outline with a name label on
  their selection, and as avatars on the thumbnail of their slide.
- Only the creating client seeds an empty doc (`model.init()`); the editor
  does this itself when it gets an empty doc.

## AI toolset

`api.ai` (or `createSlidesToolset(model, { render, measure })`). Slides are
numbered from 1 for the model; elements keep stable ids. `readView()` is one
line per element: `e8k2 text x=64 y=40 w=832 h=76 placeholder=title "Roadmap 2027"`.

| Tool | Does |
|---|---|
| `slide_list` | number, id, layout, title, element count |
| `slide_read {slide}` | all elements with geometry and text, notes |
| `slide_add {layout, index?, title?, subtitle?, body?, body2?}` | new slide with filled placeholders |
| `slide_delete {slide}` | delete (never the last slide) |
| `slide_move {slide, to}` | reorder |
| `slide_set_element {id, text?, cells?, chart?, props?}` | change text, table, chart, style, geometry |
| `slide_add_element {slide, type, x?, y?, w?, h?, text?, shape?, src?, icon?, cells?, chart?, props?}` | add any element |
| `slide_delete_element {id}` | delete |
| `slide_set_notes {slide, notes}` | speaker notes |
| `slide_apply_theme {theme? , background?, text?, accent?, muted?, headingFont?, bodyFont?}` | built-in or custom design |
| `slide_render {slide}` | PNG data URL in `image` (browser) |
| `slide_check {slide?}` | overflowing text, overlaps, outside the slide, low contrast (< 3:1), empty placeholders |

Text for the model: `\n` = new paragraph, `- ` = bullet, `1. ` = numbered.
Each changing call is one transaction with origin `AiOrigin { kind: 'ai',
toolCall }`; one undo removes one AI step. Errors come back as
`{ ok: false, result: 'Fehler: …' }`, never as exceptions. In the browser
`slide_check` measures text in the DOM; in Node it estimates.

## Format fidelity

| Feature | pptx import | pptx export | Round trip (ours to pptx to ours) |
|---|---|---|---|
| Text runs: bold, italic, underline, strike, colour, size, font, link | yes | yes | yes |
| Paragraphs: align, bullets, numbering, indent level | yes | yes | yes |
| Autofit (shrink / resize) | shrink, resize | yes (`normAutofit`/`spAutoFit`) | yes |
| Line spacing | no (paragraph spacing dropped) | multiple | partly |
| Shapes: rect, rounded rect, ellipse, triangle, line, arrow, star, callout | yes; other presets become rectangles (warning) | yes | yes |
| Fill, outline colour/width/dash, rotation, flip | solid; gradient = first stop | yes | yes |
| Images | yes (crop ignored) | yes, fit cover/contain | yes |
| Tables | cell text, column widths, header fill; merges and cell styles lost | yes, header row style | text and size |
| Charts | bar, line, pie (others warning) | native pptx charts | data and kind |
| Icons (lucide) | n/a (arrive as images) | PNG picture (SVG in Node) | as image |
| Groups, SmartArt | flattened, members share a group id | flattened | group lost |
| Speaker notes | yes | yes | yes |
| Slide background colour / image | yes | yes | yes |
| Hidden slides | no (pptxtojson does not report it) | yes (`show="0"`) | no |
| Transitions | fade, push; others become fade | fade, push (XML added) | yes |
| Click animations appear / fade in | yes (read from `p:timing`) | yes (`p:timing` added) | yes |
| Theme | accent colours, major/minor fonts | heading/body fonts | fonts |
| Master / layouts | master graphics copied onto each slide; placeholders become text boxes | slides on a blank layout | placeholders lost |
| Video, audio, equations | no; equations as fallback picture | no | no |
| Slide size | 16:9 / 4:3, other sizes scaled | yes | yes |
| PDF | n/a | one JPEG page per slide (1920 px), text not selectable | n/a |
| PNG per slide | n/a | 1920 x 1080 (scale 2) | n/a |

Round trip checked by tests: our pptx opens in LibreOffice 24 headless,
converts to PDF with one page per slide, and the rendered pages match our
own PDF export (fonts aside: LibreOffice substitutes Geist when it is not
installed). Look at `_scratch/office/slides/e2e-io/lo_sheet.png` and
`ours_sheet.png` after `npm run e2e`.

Fixtures (`fixtures/`, rebuild with `npm run fixtures`): `basic.pptx` and
`images_tables.pptx` from python-pptx (title, bullets with formatting, 7
shapes, line, notes, picture, table, bar and pie chart, full-bleed picture),
`libreoffice.pptx` converted by LibreOffice from a generated flat ODP.

## Dependencies

| Package | License | Use |
|---|---|---|
| yjs, y-protocols, lib0 | MIT | data model, awareness |
| quill | BSD-3-Clause | in-place rich text editor |
| y-quill | MIT | Quill to Y.Text binding |
| quill-cursors | MIT | peer dependency of y-quill (not used) |
| pptxtojson | MIT | pptx import |
| pptxgenjs | MIT | pptx export |
| jszip | MIT (dual MIT/GPLv3, used under MIT) | transitions/animations XML, import of timing |
| fractional-indexing | CC0-1.0 | z-order keys |
| lucide-react | ISC | UI icons and slide icons |
| @fontsource-variable/geist | OFL-1.1 | Geist font for UI and PNG/PDF export |
| react, react-dom | MIT | UI |
| dev: vite, @vitejs/plugin-react, vitest, typescript, jsdom | MIT / Apache-2.0 | build and tests |
| dev: @playwright/test | Apache-2.0 | e2e (system Chrome, no browser download) |
| fixtures: python-pptx (MIT), Pillow (MIT-CMU), LibreOffice (MPL-2.0, CLI only) | | test files |

## Limits

- PDF export is raster (one image per page). Typst export is not built.
- Resize snapping is not built (move snaps to edges, centres and equal
  spacing).
- Tables: no merged cells, no per-cell styles, no rows/columns insert UI
  (the AI and `element.set`/`slide_set_element {cells}` can change them);
  cells are edited through the AI or by replacing `cells`.
- Charts are edited through data (`chart`), there is no chart data grid UI.
- Remote text carets inside a text box are not shown (the outline label
  says "bearbeitet").
- Hidden slides do not survive a pptx import; master slides are flattened.
- The presenter window needs pop-ups allowed; otherwise use the split
  presenter view (R).
- Concurrent edits of one table cell are last-writer-wins (cells are
  strings, not Y.Text).
- Images are stored inline as data URLs in the Y.Doc.
