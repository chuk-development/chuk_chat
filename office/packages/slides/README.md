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
`api.importFile(buf, 'pptx')`, `api.exportFile('pptx' | 'pdf' | 'pdf:vector' | 'pdf:raster' | 'png' | 'png:3' | 'json')`,
`api.ai` (OfficeToolset), `api.getStatus()` (`{ slide, slides, text: 'Folie 2 von 6' }`),
`api.comments` (comment threads, the app's `CommentsApi` shape).
Optional prop `blobs` (the encrypted blob store of `@office/sync`, see
"Pictures and the blob store").
The app shell draws the ribbon; this package draws rail, stage, notes,
sorter, find bar, present mode, the side panels (comments, animation pane,
design ideas), the context bars (table, picture, chart) and its dialogs. Import `src/styles.css` comes with the component
(plain CSS, no Tailwind; it reads the shadcn tokens `--background`,
`--border`, `--canvas`, `--type` … with fallbacks).

## Commands

```bash
npm install                  # own node_modules (no workspaces)
npm run dev                  # demo on http://127.0.0.1:5183 (two editors, Anna and Jonas)
npm test                     # Vitest (Node): model, concurrency (round 1 + 2), commands, tables, toolset, checks, import/export, LibreOffice
npm run e2e                  # Playwright, headless system Chrome (channel chrome)
npm run typecheck
npm run fixtures             # rebuild fixtures/*.pptx (python-pptx via uv, LibreOffice headless)
```

Demo URL options: `?seed=empty` (one empty title slide), `?single=1` (one
editor), `?blobs=1` (an in-memory stand-in for the blob store, shared by
both editors). The demo exposes `window.__slides = { a, b, docA, docB, blobs }`
for tests. It has two toolbar rows: round 1 and round 2 commands.
Screenshots of the tests go to `_scratch/office/slides/` (round 2:
`_scratch/office/slides/round2/`).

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

## Round 2 commands

Same `api.run` as above; unknown names throw, every write is one undo step.
Commands that need input open the package's own dialog when they get no
arguments (e.g. `design.slideSize`, `insert.footer`, `chart.edit`).

| Group | Commands (args) |
|---|---|
| Transitions | `transition.set {value: none\|fade\|push\|wipe\|zoom\|cover\|morph, dir?, duration?, all?}`, `transition.dir {value}`, `transition.duration {value s \| ms}`, `transition.onClick {on?}`, `transition.after {value s \| null}`, `transition.applyAll`, `transition.preview`, `preview.stop` |
| Effects | `animation.set {value: none\|appear\|fade\|flyIn\|zoom\|wipe\|pulse\|spin\|fadeOut\|flyOut\|zoomOut\|disappear, dir?}`, `animation.start {value: onClick\|withPrevious\|afterPrevious}`, `animation.duration {value s}`, `animation.delay {value s}`, `animation.dir {value}`, `animation.move {id, to \| by}`, `animation.up`, `animation.down`, `animation.remove`, `animation.pane {open?}`, `animation.preview` |
| Design | `design.theme {value}`, `design.variant {index?}`, `design.themeEditor`, `theme.set {background?, text?, muted?, accent?, accent2?, accent3?, headingFont?, bodyFont?, name?}`, `design.slideSize {value: 16:9\|4:3\|16:10\|a4} \| {w, h, mode: fit\|max}`, `deck.size {w, h, mode?}`, `design.background {color?, image?, reset?, all?}`, `design.ideas {open?}`, `design.apply {id \| index}` |
| Master | `view.master`, `master.close`, `master.addLayout {name?, copyOf?}`, `master.renameLayout {id, name?}`, `master.deleteLayout {id}`, `master.addPlaceholder {role: title\|subtitle\|body\|image\|date\|footer\|number}` |
| Sections | `slide.section {name?}`, `section.add {name, start?}`, `section.rename {id, name?}`, `section.delete {id, withSlides?}`, `section.move {id, dir: -1\|1}`, `section.collapse {id, collapsed?}` |
| Footer | `insert.footer {number?, text?, date?: none\|auto\|fixed, dateText?, skipTitle?}`, `footer.set {…same}`, `insert.slideNumber {on?}`, `insert.date {on?}` |
| Insert | `insert.icon {name?}`, `insert.symbol {char?}`, `insert.video {src?, width?, height?, poster?}`, `insert.comment {text?, elementId?}` |
| Format | `format.painter {apply?: ids, sticky?}`, `format.clear`, `arrange.quickStyle {style?: akzent\|dunkel\|hell\|akzent-kontur\|kontur\|subtil\|gestrichelt\|grau}`, `review.spelling {on?}`, `slide.reset` (app) |
| Comments (Docs names) | `addComment {text, elementId?, slideId?}`, `replyComment {id, text}`, `editComment {id, text}`, `resolveComment {id}`, `reopenComment {id}`, `deleteComment {id}`, `setActiveComment {id}`, `review.nextComment`, `review.prevComment`, `view.comments {open?}`, `comment.cancel`, `comments.migrate` |
| Tables | `table.selectCells {id?, r0, c0, r1?, c1?}`, `table.editCell {id?, r, c}`, `table.stopEdit`, `table.setCell {id?, r, c, text}`, `table.insertRow {where: above\|below, at?, count?}`, `table.insertCol {where: left\|right, at?}`, `table.deleteRow`, `table.deleteCol`, `table.merge`, `table.unmerge`, `table.cellStyle {fill?, color?, bold?, italic?, align?, valign?, reset?}`, `table.style {style?, headerRow?, bandRows?, firstCol?, lastRow?}`, `table.colWidths {widths}` |
| Charts | `chart.edit {id?}` (data grid dialog), `chart.data {id?, chart}`, `chart.type {kind: bar\|barH\|stacked\|line\|area\|pie\|doughnut\|scatter}` |
| Pictures | `image.crop {on?} \| {crop: {l,t,r,b}}`, `image.replace {src?, width?, height?}`, `image.reset`, `image.filter {preset: none\|grayscale\|sepia\|bright\|dark\|contrast\|washout} \| {grayscale?, brightness?, contrast?, saturate?, sepia?}` |
| View | `view.ruler {on?}`, `view.gridlines {on?}` (also snaps to the 20 pt grid), `view.snapToGrid {on?}` |
| Show | `show.setup {loop?, noAnimations?, useTimings?, from?, to?, penColor?}`, `show.set {…}`, `show.rehearse`, `show.saveTimings {times?}`, `show.discardTimings`, `present.pen {tool: pen\|highlighter\|eraser\|none, color?}`, `present.clearInk`, `present.black`, `present.white`, `present.thumbs {on?}`, `present.pause`, `present.repeat` |
| Dialogs | `dialog.open {kind, args?}`, `dialog.close` |

New `getState()` keys: `transitionDuration` (s), `transitionDir`,
`advanceOnClick`, `advanceAfter` (s), `animationStart`, `animationDuration`,
`animationDelay`, `animationDir`, `animationPane`, `commentsPane`,
`designerOpen`, `panel`, `dialog`, `gridlines`, `ruler`, `snapToGrid`,
`spellcheck`, `painter`, `cropping`, `tableSel`, `cellEditing`, `masterView`,
`sections`, `section`, `footer`, `show`, `layouts`, `presenterView`,
`rehearsing`, `ink`, `comments`, `activeComment`.

### App command id -> package command

The app (`office/app/src/integration/slides.tsx`) marked these "Folgt".
Each is now a package command; the left column is the app id, the right the
call the adapter should make (same name where possible).

| App id | Package command |
|---|---|
| `format.painter` | `format.painter` |
| `format.clear` | `format.clear` |
| `insert.symbol` | `insert.symbol` (dialog) |
| `review.spelling` | `review.spelling` |
| `slide.section` | `slide.section` (dialog) |
| `arrange.quickStyle` | `arrange.quickStyle` (dialog) |
| `insert.footer` | `insert.footer` (dialog) |
| `insert.slideNumber` | `insert.slideNumber` |
| `insert.video` | `insert.video` (file picker) |
| `insert.icon` | `insert.icon` (dialog) |
| `design.variant` | `design.variant` (dialog) |
| `design.theme` | `design.theme {value}` |
| `design.slideSize` | `design.slideSize` (dialog: presets, custom cm, fit/max) |
| `design.background` | `design.background` (dialog) |
| `transition.set {value}` | `transition.set {value}` (all seven types) |
| `transition.preview` | `transition.preview` |
| `transition.duration {value}` | `transition.duration {value}` |
| `transition.onClick` | `transition.onClick` |
| `transition.applyAll` | `transition.applyAll` |
| `animation.set {value}` | `animation.set {value}` (`flyIn`, `zoom` and the rest) |
| `animation.preview` | `animation.preview` |
| `animation.pane` | `animation.pane` |
| `animation.start {value}` | `animation.start {value}` |
| `animation.duration` | `animation.duration {value s}` |
| `animation.delay` | `animation.delay {value s}` |
| `show.setup` | `show.setup` (dialog) |
| `show.rehearse` | `show.rehearse` |
| `show.presenterView` | `present.start {from: 'current', presenter: true}` (unchanged) |
| `view.ruler` | `view.ruler` |
| `view.gridlines` | `view.gridlines` |
| `insert.comment` | `insert.comment` (draft in the comments panel) or `api.comments.add` |
| `review.prevComment` / `review.nextComment` | same names |

Comments: use `api.comments` (same shape as the app's `CommentsApi`) and
run `comments.migrate` once to move old `officeComments` threads in.

Keys added: Strg+Alt+M comment, Strg+Umschalt+C format painter (then click,
or Strg+Umschalt+V on a selection), Esc ends painter, crop mode and preview.
Present: Strg+P pen, Strg+I highlighter, Strg+E eraser, Strg+A arrow, E
clears the drawings of the slide; touch: tap = next, swipe left/right.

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

Round 2 additions (all additive; a round-1 document opens unchanged):

```
getMap('masters')  'master' and 'layout:<id>' -> pseudo slide (same shape as a
                   slide, plus name, pos). Non-placeholder elements are art
                   drawn under every slide (master) or the slides of that layout.
                   Placeholders define new slides; changing one moves/restyles
                   it on every slide that still has the layout's value.
getMap('sections') id -> { id, name, start: slide id }. Deleting or moving
                   the first slide moves the section start to the next slide.
getMap('comments') id -> Y.Map { id, slideId, elementId|null, quote, authorId,
                   author, color, text, mentions, createdAt, resolved,
                   resolvedBy, replies: Y.Array } (Docs shape; not undoable)
deck 'footer'      { number, text, date: none|auto|fixed, dateText, skipTitle }
deck 'show'        { loop, noAnimations, useTimings, from, to, penColor }
slide 'advance'    { onClick?: false, after?: ms }
slide 'transition' { type: none|fade|push|wipe|zoom|cover|morph, duration, dir? }
element 'anim'     { type, order, start?: onClick|withPrevious|afterPrevious,
                     duration?, delay?, dir? }
element 'mid'      morph identity (a duplicated slide's copies keep the
                   original's id here; morph pairs elements by mid ?? id)
element 'crop'     { l, t, r, b } fractions; 'filter' { grayscale, brightness,
                   contrast, saturate, sepia }; 'natural' { w, h }
element 'deco'     decoration made by a design idea
table element      rowIds: Y.Array, colIds: Y.Array (stable ids),
                   cells: Y.Map<"rowId:colId", string | Y.Text>,
                   merges: Y.Map<"rowId:colId", { rs, cs }>,
                   cellStyle: Y.Map<"rowId:colId", { fill, color, bold,
                   italic, align, valign }>, colWidths: Y.Map<colId, weight>,
                   tableStyle, bandRows, firstCol, lastRow
```

- Effects plan (`src/model/anim.ts`): pane order; an `onClick` effect starts
  a click (same order = same click, as imported decks have it);
  `withPrevious` starts with the effect before, `afterPrevious` when it ends;
  `delay` adds. Step 0 = effects before the first click. Entrance effects are
  hidden before their click, exit effects after it.
- Table cells become Y.Text on the first edit in the cell editor, so two
  people typing in one cell merge character by character. Concurrent
  overlapping merges: the merge with the earlier anchor wins on every peer.
  A round-1 table (index keys) gets ids "0", "1", … on its first row/column
  change, which keeps its keys valid.
- Snapshot (`SlideSnapshot`) adds `advance`, `underlay` (master/layout art),
  `overlay` (footer, date, number as text elements), `baseBackground`;
  `DeckSnapshot` adds `sections`, `footer`, `show`.
- Awareness `slides` adds `caret: { el, anchor, head, cell? }` (Y relative
  positions in the element's Y.Text or cell Y.Text). Every peer draws the
  carets and selections of the others with a name label, also when it is not
  editing that box.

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

Round 2 tools:

| Tool | Does |
|---|---|
| `slide_generate_from_outline {slides: [{title, subtitle?, bullets?, right?, notes?, layout?, section?, chart?, table?}], index?}` | several slides in one step; layout from the content (title, bullets, two columns, chart/table, section) |
| `slide_designer {slide, idea?}` | without idea: the design ideas; with idea (number or id): apply it |
| `slide_add_chart {slide, kind, labels, series, title?, x?, y?, w?, h?}` | any chart kind |
| `slide_add_table {slide, cells, style?, header?, merges?, …}` | table with a style and merged cells |
| `slide_set_transition {slide \| all, type, duration? s, dir?, after? s}` | transition incl. morph and slide timing |
| `slide_add_comment {slide, elementId?, text}` | comment as "KI" (`authorId 'ai'`), @mentions |

`slide_render` and `slide_check` carry `readOnly: true`.

Text for the model: `\n` = new paragraph, `- ` = bullet, `1. ` = numbered.
Each changing call is one transaction with origin `AiOrigin { kind: 'ai',
toolCall }`; one undo removes one AI step. Errors come back as
`{ ok: false, result: 'Fehler: …' }`, never as exceptions. In the browser
`slide_check` measures text in the DOM; in Node it estimates.

## Design ideas ("Designer")

`designIdeas(slide, size, theme)` (`src/model/design.ts`) makes 6 to 8
layouts from the content of a slide, offline and rule based: title,
subtitle, the lines of all body text boxes, the first picture, chart, table
or icon, and the rest. Ideas: Klassisch, Akzentleiste, Geteilt, Zentriert,
Bild/Grafik/Symbol links, Vollbild (picture with a dark band), Karten (one
card per point, 2 to 6 points), Schritte (numbered circles, 3 to 5 points),
Große Aussage (short body), Zwei Spalten (4 or more points). Applying keeps
the ids of title, body and pictures (comments stay attached); decorations
carry `deco` and are replaced by the next idea; small decoration shapes of
the old design (lines, dots, numbered circles) and the text boxes whose
lines went into the body are removed. Theme variants (`themeVariants`) and
table styles (`TABLE_STYLES`: Akzent, Streifen, Hell, Raster, Dunkel,
Einfach, Ohne Linien) and shape quick styles (`QUICK_STYLES`) live in the
same file.

## Pictures and the blob store

With `EditorProps.blobs` (`{ put(bytes, mime), url(ref), get(ref) }`, the
shape of `opened.putBlob / blobUrl / getBlob`) inserted, replaced and
imported pictures, background pictures and videos are stored there and the
Y.Doc keeps only the ref (`office-blob:1:…`). Screens show
`blobs.url(ref)` (cached); exports (pptx, PDF, PNG, the AI's
`slide_render`) resolve refs to data URLs first (`resolveDeckRefs`). Without
`blobs` the package falls back to data URLs. Crop (`crop`, fractions like
pptx `srcRect`), replace (keeps the box), reset (no crop, no filter, natural
ratio) and filters (CSS on screen, `a:grayscl`/`a:lum` in pptx, baked into
the PDF picture).

## PDF

`exportFile('pdf')` writes a vector PDF (`src/io/pdfVector.ts`, pdf-lib +
fontkit): the browser lays the slide out once (same renderer), then every
word, shape path, chart primitive, table cell, line, picture (with crop and
filters) is drawn at the measured place; rotation and flips are PDF
transforms. Text is real text in embedded Geist (Regular, SemiBold, Bold,
Italic, subset), so it can be selected and searched; each word is fitted to
the width the browser measured. Other fonts fall back to Helvetica/Times
(WinAnsi). `pdf:raster` keeps the old JPEG-per-page export; `pdf` falls back
to it if the vector export fails.

## Format fidelity

| Feature | pptx import | pptx export | Round trip (ours to pptx to ours) |
|---|---|---|---|
| Text runs: bold, italic, underline, strike, colour, size, font, link | yes | yes | yes |
| Paragraphs: align, bullets, numbering, indent level | yes | yes | yes |
| Autofit (shrink / resize) | shrink, resize | yes (`normAutofit`/`spAutoFit`) | yes |
| Line spacing | no (paragraph spacing dropped) | multiple | partly |
| Shapes: rect, rounded rect, ellipse, triangle, line, arrow, star, callout | yes; other presets become rectangles (warning) | yes | yes |
| Fill, outline colour/width/dash, rotation, flip | solid; gradient = first stop | yes | yes |
| Images | yes, crop (`srcRect`), brightness/contrast/saturation | yes, crop as `srcRect`, grayscale and brightness/contrast as blip effects | crop |
| Tables | cell text, column widths, merged cells, cell fill/colour/bold/align | yes, merges (row/colspan), cell styles, table style resolved per cell | text, merges, cell fills |
| Charts | bar, horizontal bar, stacked, line, area, pie, doughnut, scatter | native pptx charts of the same kinds | data and kind |
| Icons (lucide) | n/a (arrive as images) | PNG picture (SVG in Node) | as image |
| Groups, SmartArt | flattened, members share a group id | flattened | group lost |
| Speaker notes | yes | yes | yes |
| Slide background colour / image | yes | yes | yes |
| Hidden slides | yes (read from the slide XML) | yes (`show="0"`) | yes |
| Transitions | fade, push, wipe, zoom, cover/pull, morph (`p159:morph`), direction, duration, click/after timing | the same (morph in `mc:AlternateContent` with a fade fallback; shapes that morph share a `!!` name) | yes |
| Effects | entrance appear/fly in/fade/wipe/zoom, emphasis pulse/spin, exit disappear/fly out/fade/zoom; start (click/with/after), duration, delay, direction | the same (`p:timing` with PowerPoint preset ids) | yes |
| Sections | yes (`p14:sectionLst`) | yes | yes |
| Theme | accent colours, major/minor fonts | heading/body fonts | fonts |
| Master / layouts | one layout pseudo slide per pptx layout with its art (master + layout graphics), name from the layout; slides refer to it | art and footers flattened onto each slide; slides on a blank layout | art kept (flattened) |
| Footer, date, slide number | n/a (as part of the art) | text boxes | as text |
| Video, audio, equations | no; equations as fallback picture | no | no |
| Slide size | 16:9 / 4:3, other sizes scaled | yes | yes |
| PDF | n/a | vector, selectable text (`pdf`); raster fallback (`pdf:raster`) | n/a |
| PNG per slide | n/a | 1920 x 1080 (scale 2) | n/a |

Round trip checked by tests: our pptx opens in LibreOffice 24 headless,
converts to PDF with one page per slide, and the rendered pages match our
own PDF export (fonts aside: LibreOffice substitutes Geist when it is not
installed). Look at `_scratch/office/slides/e2e-io/lo_sheet.png` and
`ours_sheet.png` after `npm run e2e`.

Fixtures (`fixtures/`, rebuild with `npm run fixtures`): `round2.pptx`
(hidden slide, merged and coloured cells, cropped picture, layout art,
sections, fly-in + fade-after-previous with delay, wipe transition with
timing; raw XML where python-pptx has no API), `picture.png`, `basic.pptx` and
`images_tables.pptx` from python-pptx (title, bullets with formatting, 7
shapes, line, notes, picture, table, bar and pie chart, full-bleed picture),
`libreoffice.pptx` converted by LibreOffice from a generated flat ODP.

## Security (hostile files)

Limits, the zip/XML check, the URL check, SVG sanitising, the import worker
and the time budget: `../docs/README.md`, "Security". This package's own
parts: `io/importRunner.ts` + `io/import.worker.ts`, picture and link checks in `io/pptxImport.ts` and `io/html.ts`, checked values in `paragraphsToHtml` (the only `dangerouslySetInnerHTML`), `shownSrc` in `render/blobs.tsx`. Corpus `test/fixtures/malicious/`, tests `test/security.test.ts`
and `e2e/malicious.spec.ts`.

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
| @fontsource-variable/geist | OFL-1.1 | Geist font for UI and PNG export |
| pdf-lib | MIT | vector PDF export |
| @pdf-lib/fontkit | MIT | font embedding (subset) for the PDF |
| Geist TTF (Regular, SemiBold, Bold, Italic, SemiBold Italic, Bold Italic; copied to `src/fonts/`) | OFL-1.1 (`src/fonts/OFL.txt`) | fonts embedded in the PDF |
| react, react-dom | MIT | UI |
| dev: vite, @vitejs/plugin-react, vitest, typescript, jsdom | MIT / Apache-2.0 | build and tests |
| dev: @playwright/test | Apache-2.0 | e2e (system Chrome, no browser download) |
| fixtures: python-pptx (MIT), Pillow (MIT-CMU), LibreOffice (MPL-2.0, CLI only) | | test files |

## Limits

- PDF: text in fonts other than Geist uses Helvetica/Times (WinAnsi; other
  characters become "?"); hyperlinks are not clickable in the PDF; video
  frames are not drawn (the poster or a dark box is).
- Morph moves and resizes paired elements and fades the others; it does not
  morph shape outlines, colours or text character by character.
- Exit/emphasis effects and timings play in our present mode and round-trip
  through pptx; PowerPoint may render the fly paths slightly differently.
- Concurrent table edits: two overlapping merges made at once keep one (the
  earlier anchor); the texts the losing merge had moved stay in its (hidden)
  anchor cell. A round-1 table that two people change structurally at the
  same moment for the first time can lose the rows/columns of one side
  (both create the id arrays).
- Pptx import: layout placeholders of a pptx layout are not read (a new
  slide on an imported layout gets its art but no placeholders); master
  footers come in as art. Grayscale/sepia filters are not read back from
  pptx (brightness/contrast/saturation are).
- Video: stored and played in present mode; pptx export embeds it only when
  it is a data URL (no blob store) and pptxgenjs accepts it.
- The presenter window needs pop-ups allowed; otherwise use the split
  presenter view (R). Fullscreen may be refused in a WebView; the show then
  fills the WebView.
- Spell checking is the browser's (`spellcheck` + `lang="de"`), not our own.
- Without `blobs`, pictures are still stored as data URLs in the Y.Doc.
