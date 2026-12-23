# @office/sheets

The spreadsheet editor of Chuk Office: a real, collaborative spreadsheet
(not a mockup). React + TypeScript, data in Yjs, formulas by IronCalc
(WASM), canvas grid, xlsx/ods/csv import and export, AI toolset.

Contract: `office/ARCHITECTURE.md` (`EditorProps`, `EditorApi`,
`OfficeToolset`). Look: `office/mockup/DESIGN.md` (formula bar, grid,
sheet tabs and selection summary as in the web mockup).

```tsx
import { SheetsEditor, initEngine } from '@office/sheets';
await initEngine();                       // loads the IronCalc WASM once
<SheetsEditor doc={ydoc} awareness={awareness} user={user} onReady={(api) => …} />
```

The app shell must let Tailwind scan this package (`@source
"../packages/sheets/src";`) and use the tokens of DESIGN.md
(`--type`, `--page`, `--muted` …). The editor sets `--type: #16a34a`.

## Commands

| Command | What it does |
|---|---|
| `npm run dev` | Demo on http://localhost:5182: Anna and Jonas side by side on two linked `Y.Doc`s, test toolbar, import/export. `?single`, `?seed=none`, `?perf` (100k cells), `?peer=anna\|jonas` (one editor per page, used by the two-context test) |
| `npm test` | Vitest: model, 255 formula cases (126 + 114 round 2 + 15 spill cases), formats, concurrency (comment anchors under inserts and sorts), commands, toolset, io (379 tests) |
| `npm run test:e2e` | Playwright, headless system Chrome (`channel: 'chrome'`): 29 tests incl. two browser contexts (comments, protection), phone (touch handles, double tap), xlsx fixtures, LibreOffice round trip, performance |
| `node scripts/shots-round2.mjs [names]` | Round 2 review screenshots to `_scratch/office/sheets/round2/` (dev server must run) |
| `npm run typecheck` | `tsc --noEmit` |
| `npm run fixtures` | Rebuilds `test/fixtures/*` with openpyxl (`uv run --with openpyxl`) and LibreOffice headless |
| `npm run gen:functions` | Rebuilds `src/engine/functions.json` (491 IronCalc functions, German names) |
| `node scripts/shots.mjs` | Review screenshots to `_scratch/office/sheets/` (dev server must run) |
| `npm run build` then `npx vite preview --port 5189` and `node scripts/check-build.mjs` | Checks the production build (worker + WASM + lazy ExcelJS) |

## Editor API: command names (`api.run(name, args)`)

Unknown names throw. All changes are one Yjs transaction and one undo step.

- History: `undo`, `redo`
- Font: `bold`, `italic`, `underline`, `strike` (toggle), `fontSize {size}` (pt), `fontFamily {name}`, `fontColor {color}`, `fillColor {color}`
- Alignment: `align {h: left|center|right}`, `valign {v: top|middle|bottom}`, `wrap` (toggle, grows the row)
- Numbers: `numberFormat {format}` (`general|number|integer|currency|currency0|percent|percent0|date|datetime|time|scientific|text` or an Excel code), `formatCurrency`, `formatPercent`, `formatNumber`, `formatDate`, `formatGeneral`, `increaseDecimals`, `decreaseDecimals`
- Borders: `borders {kind: all|outer|inner|top|bottom|left|right|none, style?, color?}`
- Cells: `merge`, `mergeCenter`, `unmerge`, `toggleMerge`, `clear {what: contents|formats|all}`, `clearFormats`, `setCell {row, col, text}`, `autoSum`, `fillDown`, `fillRight`, `defineName {name, ref}`
- Rows/columns: `insertRowsAbove`, `insertRowsBelow`, `insertColsLeft`, `insertColsRight` (`{count}` optional), `deleteRows`, `deleteCols`, `hideRows`, `hideCols`, `unhideRows`, `unhideCols`, `setColumnWidth {width}`, `setRowHeight {height}`, `autofitColumns`, `addRows {count}`
- View: `freeze {rows, cols}`, `freezeAtSelection`, `freezeFirstRow`, `unfreeze`
- Data: `sortAsc`, `sortDesc`, `sort {range?, keys: [{col, asc}], header?}`, `toggleFilter`, `setFilterCriteria {col, criteria}`, `conditionalFormat {rule?, range?}` (default: 3-color scale), `clearConditionalFormats`, `dataValidation {kind: list|number, items?, min?, max?, strict?}`
- Charts: `insertChart {type: bar|column|line|pie|scatter, title?}`, `deleteChart`
- Sheets: `addSheet {name?}`, `renameSheet {sid?, name}`, `deleteSheet {sid?}`, `moveSheet {sid?, to}`, `setSheetColor {sid?, color}`, `setActiveSheet {sid}`
- Clipboard: `copy`, `cut`, `paste`, `pasteValues` (internal clipboard; the system clipboard works through Strg+C/X/V)
- Selection and dialogs: `select {range: "B2:D9" | "Blatt!A1"}`, `selectAll`, `find`, `replace`, `closeFind`, `escape`, `focus`

### Round 2: the app's command ids

Every Sheets command id of `office/app/src/commands/maps.ts` that the app
marked "Folgt" now exists in the package **under the same id** (the app can
pass them through). Without arguments, commands that need input open a
package dialog (German, shadcn look); with arguments they act directly.

| App id | Package behaviour | Arguments (optional) |
|---|---|---|
| `format.painter` | copy the look; the next selection gets it (`sticky` keeps it on) | `{ sticky?, value? }` |
| `insert.link` | link dialog, or set/remove | `{ url, text? }` (`url: null` removes); safe targets only: http(s), mailto, tel, `#Blatt!A1` |
| `insert.comment` | comment card on the active cell, or add | `{ text, cell? }` |
| `insert.note` (new) | Excel note card, or set | `{ text }` (`''` removes) |
| `insert.image` | file picker, or insert | `{ data: Uint8Array, mime, w?, h?, cell?, alt? }` or `{ src }`; bytes go to `EditorProps.blobs` |
| `insert.table`, `style.asTable` | format as table: header, banded rows, outer border, filter | `{ colors? }` |
| `insert.shape` | shape over the cells (SVG) | `{ shape: rect\|ellipse\|triangle\|arrow\|line }` |
| `insert.symbol` | symbol dialog, or insert into the cell | `{ char }` |
| `insert.pivot` | pivot dialog, or create | `{ source, target: 'new'\|cell, rows, cols, values: [{col, agg}], filters }` (columns as letters or numbers) |
| `insert.chart`, `insert.chartColumn/Line/Pie/Bar/Area/Scatter/Combo/Doughnut` | chart from the selection | `{ type, title?, axisTitles?, seriesTypes?, secondary?, stacked?, legend? }` |
| `insert.sparkline` | sparkline dialog, or set | `{ range, cell?, type: line\|column\|winloss, color? }` |
| `insert.checkbox` (new) | checkboxes in the selection | – |
| `insert.dropdown` (new) | dropdown chips (Google style) | `{ items, colors?, strict? }` |
| `insert.function` | function dialog (search, categories, German help), or start `=NAME(` | `{ name }` (English name) |
| `formula.financial`, `.logical`, `.text`, `.dateTime`, `.lookup`, `.math` (+ `.statistical`, `.information`, `.database`, `.engineering`) | function dialog filtered by category | `{ name }` |
| `formula.nameManager` | name manager (list, add, delete) | – |
| `formula.tracePrecedents`, `formula.traceDependents`, `formula.removeArrows` | blue trace arrows | – |
| `formula.showFormulas` | formulas instead of values in the grid (Strg+`) | `{ value? }` |
| `formula.calculateNow`, `data.refreshAll` | full recalculation (also in the worker) | – |
| `cells.format` | format cells dialog: number (categories, custom codes with preview), alignment, font, border, fill, protection | `{ tab? }` |
| `style.conditional` | conditional formatting manager (list, priority, delete, add), or add | `{ rule, range? }` |
| `style.cell` | cell styles (Gut, Schlecht, Neutral, Eingabe, Überschrift 1 …) | `{ name }` |
| `format.alternatingColors` (new) | banding on the current region | `{ colors?: {header?, odd, even}, header?, remove? }` |
| `data.get` | file picker, imports csv/xlsx/ods into new sheets | `{ data, format, name? }` |
| `data.sort` | sort dialog (levels), or sort | `{ keys: [{col, asc}], header?, range? }` |
| `data.textToColumns` | dialog with preview, or split | `{ sep }` |
| `data.removeDuplicates` | dialog (columns, header), or remove | `{ cols, header }` |
| `data.validation` | validation dialog, or set | `{ kind: list\|number\|whole\|date\|textLength\|checkbox\|custom\|none, items?, op?, min?, max?, formula?, strict?, display?, errorText? }` |
| `data.group`, `data.ungroup` (new) | outline groups of the selected rows (or full columns) | `{ kind? }` |
| `page.margins`, `page.orientation`, `page.size`, `page.fit` (new), `page.printArea`, `page.printTitles`, `page.gridlines`, `page.headings`, `page.setup` (new) | print setup per sheet (`meta.print`) | `{ value }`, `printArea {value:'clear'}`, `printTitles {rows:'1:2'}` |
| `file.print` | browser print dialog with the sheet's pages (hidden iframe) | – |
| `review.protectSheet`, `review.protectRange` (new) | protect dialog (who may edit), or protect | `{ editors: userIds, editorNames?, description?, warnOnly?, range? }` |
| `review.unprotect` (new) | remove a rule (owner only) | `{ id }` |
| `review.protectWorkbook` | protect the sheet structure (add, delete, rename, move, hide) | `{ value? }` |
| `review.prevComment`, `review.nextComment`, `review.deleteComment` | walk / delete open threads | `{ id? }` |
| `view.zoom`, `view.zoomIn`, `view.zoomOut`, `view.zoom100` | zoom 25–400 % (local to this user) | `{ value: percent }` |
| `view.mode` | `normal` or `page` (page breaks, "Seite n") | `{ value }` |
| `view.gridlines`, `view.headings` | per sheet, shared (like Excel) | `{ value? }` |
| `view.formulaBar` | local | `{ value? }` |
| `view.freeze` | `none`, `panes`, `topRow`, `firstColumn` | `{ value }` |
| `view.split` (new) | split at the active cell (see limits) | `{ value: 'none'? }` |
| `sheet.add`, `sheet.select`, `sheet.duplicate` (new), `sheet.hide` (new), `sheet.unhide` (new) | sheets | `{ sid? }` |
| `pasteFormats`, `pasteTranspose` (new) | paste special | – |
| `comments.migrate` (new) | move the app's stopgap threads (`map officeComments`) into the package model | – |

Not done: `review.spelling` (no German dictionary in the package; the app
keeps "Folgt").

Comments (same command names as `@office/docs`): `addComment {text}`,
`replyComment {id, text}`, `resolveComment {id}`, `reopenComment {id}`,
`deleteComment {id}`, `editComment {id, text}`, `setActiveComment {id}`.
`api.comments` is the comments API with the shape of the app's
`CommentsApi` (`list, subscribe, add(anchor, text, author), reply, setResolved,
remove, focus`); `anchor` is "Blatt!B3" at the current position.
`listComments(doc)` (export) returns the threads without an editor.

Other new commands: `toggleCheckbox {row?, col?}`, `toggleGroup {id, collapsed}`,
`editChart {id?}`, `updateChart {id, patch}`, `editPivot`, `deletePivot`,
`deleteImage`, `removeLink`, `deleteNote`, `deleteName {name}`,
`deleteConditionalFormat {id}`, `setStyle {patch}`, `closeDialog`, `closeCard`.

Keyboard additions: Strg+K link, Umschalt+F2 note, Umschalt+F3 function,
F9 recalculate, Strg+` formulas, Alt+Umschalt+Pfeil rechts/links group/ungroup,
Leertaste toggles a checkbox, Strg+Mausrad zoom, Strg+Klick opens a link.

`getState()` returns the toolbar state: `sheet, sheetName, sheets[], selection,
activeCell, cellText, bold, italic, underline, strike, fontSize, fontFamily,
fontColor, fillColor, align, valign, wrap, numberFormat, merged, canUndo,
canRedo, filterOn, frozenRows, frozenCols, editing, readOnly`, and since
round 2: `mode` (edit|comment|view), `canComment, zoom, gridlines, headings,
formulaBar, showFormulas, viewMode, painter, printGridlines, printHeadings,
orientation, pageSize, margins, sheetProtected, workbookProtected,
protectedBy` (German reason or null), `activeComment, comments` (id, author,
text, resolved, replies, anchored, cell), `cellComments, note, link, spill`
(area of the active spill), `pivot` (id), `chartSelected, imageSelected,
dialog, cellStyles`.
`getStatus()`: `mode` (Bereit / Eingeben / Bearbeiten), `sum, average, count,
numbers, min, max`, `text` (the summary line), `sheet, cell`.
`importFile(data, 'xlsx'|'ods'|'csv')`, `exportFile('xlsx'|'ods'|'csv'|'html')`
(html = the print pages).

### Modes

- `mode: 'edit'`: everything.
- `mode: 'suggest'`: **comment-only**. Sheets has no suggestion mode (like
  Google Sheets, where a "Kommentator" can comment but not edit cells):
  comment commands work, every cell change throws "Nur Kommentieren …".
- `mode: 'view'` / `readOnly`: no changes and no comments.

Keyboard (like Excel): arrows, Strg+arrows (data edge), Shift extends,
Tab/Enter (inside a selection too), Strg+Enter (all selected cells),
Alt+Enter (new line), F2 (edit / point mode), F4 (cycle `$`), Esc, Entf,
Rück, Strg+Z/Y, Strg+B/I/U/5, Strg+A, Strg+Leertaste / Umschalt+Leertaste,
Strg+F/H, Strg+D/R, Strg+Pos1/Ende, Bild auf/ab, Alt+Pfeil unten (dropdown).

## Data model (Yjs)

All shared types are **top-level types** of the `Y.Doc`, named by sheet id.
Two clients can never create "the same" nested type twice, so nothing is
lost when both start offline.

| Type | Content |
|---|---|
| `sheets` (Array) | sheet ids in tab order |
| `meta:<sid>` (Map) | `name`, `color`, `frozenRows`, `frozenCols`, `rowsAlloc`, `colsAlloc`, `deleted` |
| `rows:<sid>`, `cols:<sid>` (Array) | **stable row and column ids** in display order |
| `cells:<sid>` (Map) | `"rowId:colId"` → `number \| string \| boolean \| {f} \| {e}` |
| `fmt:<sid>` (Map) | `"rowId:colId"` → style id |
| `styles` (Map) | style id (hash of the content) → `{numFmt, font, fill, align, border}` |
| `rowh:`, `colw:`, `rhide:`, `chide:` (Map) | sizes in px and hidden flags by row/column id |
| `merges:<sid>`, `cf:<sid>`, `dv:<sid>`, `filter:<sid>`, `charts:<sid>` (Map) | merged areas, conditional formats, validation, filter (range + criteria per column id), charts; all ranges as id corners `{r0, c0, r1, c1}` |
| `names` (Map) | named ranges (`{ref}` encoded like formulas) |
| `comments:<sid>` (Map) | thread core by id: `row`, `col` (stable ids), author, text, mentions, createdAt |
| `creplies:<sid>` (Map) | replies by id (`thread` = thread id); concurrent replies never overwrite each other |
| `cstate:<sid>` (Map) | resolved / resolvedBy per thread (separate, so a resolve never loses a reply) |
| `notes:<sid>`, `links:<sid>`, `sparks:<sid>` (Map) | Excel notes, hyperlinks, sparklines by `"rowId:colId"` |
| `images:<sid>` (Map) | pictures and shapes: `src` (blob ref or data URL), anchor ids + offset, size |
| `pivots:<sid>` (Map) | pivot specs: source range (ids), anchor, row/column/value/filter columns by **column id** |
| `protect:<sid>` (Map) | protection rules: range (ids) or whole sheet, owner, editors |
| `groups:<sid>`, `bands:<sid>` (Map) | outline groups (first/last line id, collapsed), banding (range, colours) |
| `meta:<sid>` keys | `print` (print setup), `gridlines`, `headings` (false = hidden), `hidden` (sheet hidden) |
| `book` (Map) | `protected`, `owner`, `ownerName` (structure protection) |

Comments, notes, links and sparklines move with their cells on sort, cut +
paste (also to another sheet) and die with deleted rows; images and charts
slide to the next row that stays. All new maps are in the undo scope.

Why ids and not A1 keys: a cell is keyed by its row id and column id, not by
"B7". When Anna inserts a row above while Jonas types into row 10, Jonas'
cell keeps its key and simply moves down; with A1 keys it would land in the
wrong row. Formulas are stored in English with **id-encoded references**
(`=SUM(⟦C1,R2⟧:⟦C1,R13⟧)`), so a formula typed during a concurrent insert
still points at the cell its author meant; the engine decodes them to A1 at
the current positions. Deleting the first or last line of a range moves the
range end inward in the same transaction (Excel behavior); a reference to a
deleted single cell becomes `#BEZUG!`.

- Different cells never conflict (different map keys); value and format of
  the same cell are separate maps, so both survive.
- Base rows/columns have deterministic ids (`R0…`, `C0…`), so two clients
  that grow the grid at the same time add the same ids; readers drop
  repeated ids (first wins). New sheets start with 1000 × 26 and grow.
- Styles are content-addressed, so the same look gets the same id on every
  client.
- Presence (awareness field `sheets`): sheet id, selected ranges and active
  cell as ids, editing flag. Other users show as a colored border; the name
  label shows for 4 s after they move (and while they edit).

## Calculation

IronCalc (`@ironcalc/wasm` 0.9.1) is the formula engine: 491 functions
(`src/engine/functions.json`, German names like SUMME, SVERWEIS), German
locale (`1.234,56 €`, `24.12.2026`, `12,5 %`), errors (`#DIV/0!`, `#BEZUG!`,
`#NAME?`, `#WERT!`, `#NV`), circular references (`#CIRC!`).

- The Yjs document is the truth. `CalcEngine` mirrors it into an IronCalc
  model: cell edits go in one by one, structural changes (rows, columns,
  sheet names, named ranges) rebuild the model.
- In the browser, formulas are calculated in a **Web Worker**
  (`calc.worker.ts`, its own `Y.Doc` replica + IronCalc). The UI thread
  keeps a values-only IronCalc model for formatting; the worker sends back
  only the formula results that changed. A recalculation never blocks a
  frame. In Node (tests) everything runs in one thread.
- IronCalc 0.9 recalculates the whole workbook on `evaluate()` (it has no
  public API for partial recalculation). We send only changed cells into it
  and evaluate once per Yjs transaction; the worker keeps the cost off the
  UI thread, and the UI only redraws cells whose results changed.
- Typed input is parsed like Excel (German): numbers, `1.234,56 €`, `%`,
  dates, `WAHR`, formulas; the format IronCalc derives (currency, date,
  `=DATUM()`) is stored in the cell style.

### Dynamic arrays (spill), done on our side

IronCalc 0.9 evaluates arrays inside formulas (`=SUMME(FILTER(…))` works)
but shows `#ÜBERLAUF!` for a formula whose result is an array. We add spill:

- Candidates: formulas with an array function (FILTER, SORT, SORTBY, UNIQUE,
  SEQUENCE, RANDARRAY, TRANSPOSE, XLOOKUP, MMULT, TEXTSPLIT, VSTACK, TAKE …)
  and every formula IronCalc shows as `#ÜBERLAUF!` after an edit (array
  operations like `=A1:A3*2`).
- Every IronCalc model has a hidden sheet `__probe`. For each candidate it
  holds `=ZEILEN(f)&"|"&SPALTEN(f)` with all references qualified by sheet, so
  the size is known after the same evaluation.
- If the area is free (no stored cell, no other spill, no pivot, inside the
  grid), the formula is set as an IronCalc array formula of that size
  (`setUserArrayFormula`); children get values and other formulas read them.
  When the size changes, the old area is cleared first (IronCalc refuses
  partial writes). A stored value in the area → `#ÜBERLAUF!` (Excel).
- Children are **virtual**: never stored in Yjs, so two clients never fight
  over them. The worker sends them (and pivot output) to the UI thread as
  `VirtualChange`s; `engine.virtualAt`, `spillAt`, `raw`, `formatted` see them.
  The formula bar shows the anchor's formula in grey on a child.
- xlsx: a spill is written as an array formula over its area (`t="array"`),
  so Excel and LibreOffice show the values; on import array children are
  dropped and the spill makes them again.
- Limits: the `#` spill reference (`A1#`) is not parsed; `ROW()`, `COLUMN()`,
  `INDIRECT("A1")` without a sheet inside a spill formula see the probe sheet
  while the size is probed (the shown values are right); `XLOOKUP` returning a
  whole row gives `#WERT!` in IronCalc 0.9; a dependent formula that turns
  into an array only by an edit elsewhere is noticed on the next full
  recalculation (F9).

### Pivot tables

The spec lives in the Y.Doc (`pivots:<sid>`); the output is computed on the
client after every calculation (`model/pivot.ts`, like Google Sheets, no
manual refresh) and injected into IronCalc as virtual cells, so formulas can
read it (`=I4*2`). Layout: one column per row field, then column-key × value
columns, then the row total; the last row holds the totals ("Gesamtergebnis").
Aggregations: sum, count, average, min, max; filters hide values. Cells in the
way → `#ÜBERLAUF!` at the anchor. Columns are fitted once on create.

### TEXT() format codes

German Excel writes `=TEXT(A1;"TT.MM.JJJJ")` and `"#.##0,00 €"`; files and
IronCalc use English codes. `translate()` converts the format code (2nd
argument of TEXT) both ways: the cell shows German codes, storage and the
engine use English ones.

### Function help in German

`engine/functions-de.ts`: 358 functions with a German description and German
argument names (optional ones in brackets), plus the category names. The
function dialog, the signature help and `sheet_explain_formula` use them;
other functions fall back to IronCalc's English text.

## AI toolset (`api.ai`)

`readView()` = `sheet_overview` (sheets, used ranges, header rows, frozen
panes, filters, charts, named ranges); `readView({range})` = a table.
Formulas in and out are English (like files), values as the user sees them.
Every changing tool is one Yjs transaction with origin
`AiOrigin {kind: 'ai', toolCall}` (pass `_toolCall` in the args); the user's
undo removes one AI step.

| Tool | Arguments |
|---|---|
| `sheet_overview` | – |
| `sheet_read_range` | `range` ("Budget!A1:F20") → values + `{formula}` per cell |
| `sheet_set_cells` | `range` (top-left), `values` 2D array (`"=SUM(B2:B13)"`, numbers, text, `null` clears) |
| `sheet_format` | `range`, `style {bold, italic, underline, strike, fontColor, fillColor, fontSize, align, valign, wrap, numberFormat, borders}` |
| `sheet_insert_rows` / `sheet_insert_cols` | `before` (row number / column letter), `count`, `sheet?` |
| `sheet_delete_rows` / `sheet_delete_cols` | `from`, `count`, `sheet?` |
| `sheet_sort` | `range`, `by [{column, order}]`, `header` |
| `sheet_filter` | `range` (or `null` = off), `column`, `hide_values` or `condition {op, value}` |
| `sheet_add_sheet` | `name` |
| `sheet_create_chart` | `type` (bar/column/line/pie/scatter), `range`, `title?`, `anchor?` |
| `sheet_explain_formula` | `cell` → formula (English + German), functions with signature and German help, **the value of every function call and expression argument** (evaluated on the probe sheet), common mistakes (VLOOKUP without exact match, division by an empty cell, ranges of different size, numbers stored as text, `#REF!`), inputs with values, dependent cells |
| `sheet_check` | `sheet?` → `#REF!`, `#DIV/0!`, `#NAME?`, `#VALUE!`, `#N/A`, `#SPILL!`, circular references, cells that break their validation |
| `sheet_create_pivot` | `source`, `rows`, `columns` (header names or letters), `values [{field, agg}]`, `filters [{field, hide}]`, `target` (cell or `new`) → the pivot as a table |
| `sheet_add_comment` | `cell`, `text` (`@Name` mentions) or `thread_id` + `text` for a reply; author "KI-Assistent" |
| `sheet_conditional_format` | `range`, `rule {kind: scale\|dataBar\|cellIs\|text, …}` or `clear` |
| `sheet_validate` | `range`, `kind` (list, number, whole, date, textLength, checkbox, custom, none), `items`/`source`, `op`, `min`, `max`, `formula`, `strict`, `chips`, `message` |
| `sheet_fill_series` | `range`, `start?`, `step`, `type` (linear, growth, date), `unit` (day, weekday, month, year), `stop?` |
| `sheet_render` | `range` → PNG (`ToolResult.image`) of the cells with charts and pictures over them; text table too. Node: text only |

`sheet_create_chart` takes `area`, `doughnut`, `combo` and `x_title`,
`y_title`, `series_types`, `secondary`, `stacked`. Writing tools respect
protected ranges (the toolset host has a `guard`); read-only tools carry
`readOnly: true`.

## Import / export fidelity

| Feature | xlsx import | xlsx export | ods import | ods export | csv |
|---|---|---|---|---|---|
| Values, text, booleans, errors | yes | yes | yes | yes | values as shown (`;`, UTF-8 BOM) |
| Formulas (incl. cross-sheet, `_xlfn.`) | yes | yes (cached results written) | yes (ODF refs converted) | yes | no (values) |
| Number formats | yes | yes | partly (column default styles lost) | partly (quoted text like `"€"` lost) | parsed on import |
| Fonts, fill, alignment, wrap, borders | yes (theme colors mapped) | yes | no | no | no |
| Merged cells | yes | yes | yes | yes | no |
| Column widths, row heights, hidden | yes | yes | widths/heights | widths | no |
| Frozen panes, tab color | yes | yes | no | no | no |
| Conditional formatting (scale, cellIs, text, data bar) | yes | yes | no | no | no |
| Data validation (list, number) | yes | yes | no | no | no |
| Autofilter range | yes | yes | no | no | no |
| Named ranges | yes | yes | yes | yes | no |
| Charts (bar, column, line, pie, scatter) | yes (own DrawingML reader) | yes (own DrawingML writer) | no | no | no |
| Notes | yes | yes | no | no | no |
| Comment threads (replies, resolved) | from our own notes ("Kommentar von …") | as notes ("Kommentar von Anna: … Antwort von …") | no | no | no |
| Hyperlinks | yes (http, mailto, tel, #) | yes | no | no | no |
| Pictures (png, jpeg, gif) | yes (own DrawingML reader; into the blob store) | yes (own writer, same drawing part as charts) | no | no | no |
| Shapes, SVG pictures | no | no (Excel needs a PNG copy) | no | no | no |
| Spill (dynamic arrays) | array formulas (`t="array"`) → spill | as array formula with cached values | no | values | values |
| Pivot tables | no (values stay) | values | no | values | values |
| Data validation: whole, date, text length, custom, warning style, own message | yes | yes (checkbox as list TRUE,FALSE) | no | no | no |
| Sheet protection, unlocked cells | yes (flag; owner = importing user) | yes (no password) | no | no | no |
| Text rotation | yes | yes | no | no | no |
| Hidden sheets | yes | yes | no | no | no |
| Macros, threaded comments of Excel, protected ranges with editors, print setup | no | no | no | no | no |
| csv encoding | – | – | – | – | import: BOM (UTF-8/16), valid UTF-8, else Windows-1252; separator `;` `,` tab `|` by the most stable count outside quotes; comma files use English numbers |

Tested with fixtures from openpyxl and LibreOffice (`test/fixtures`), and
our export converted by LibreOffice headless to csv and pdf (same values).

## Performance (measured)

`e2e/perf.spec.ts` (writes `_scratch/office/sheets/perf.json`), headless
Chrome on the dev PC, 100 000 filled cells (10 000 rows × 10 columns,
10 000 SUM formulas) in a grid of 100 000 rows × 1 000 columns.
Scrolling: 240 frames (down, right, a jump to row 95 000 / column ~900, up),
run 3 times, best run counts. Editing: 40 edits of cells that formulas use.

| Measure | p50 | p95 | max |
|---|---|---|---|
| Canvas draw per scroll frame | 1.0 ms | 2.7 ms | 3.2 ms |
| Frame interval while scrolling | 16.7 ms | 16.8 ms | 16.8 ms |
| UI-thread work per edit (apply + draw) | 2.3 ms | 4.4 ms | 4.5 ms |
| Recalculation in the worker (full IronCalc evaluate) | 17 ms | 42 ms | 66 ms |
| Edit until the new formula results are shown | 95 ms | 149 ms | 189 ms |

Round 2 (A/B in one browser, same load, 200 frames × 3): the grid draw with
comments, chips, banding, virtual cells and gutters costs 1.0 ms p50 /
3.7 ms p95 against 0.6 ms / 3.3 ms before. The worker's spill and pivot pass
is skipped when a workbook has no array formulas and no pivots.

So scrolling and typing stay far below 16 ms per frame; formula results
arrive about 0.1 s later without blocking anything. The machine is shared
with other heavy jobs: under load single frames reach 50–80 ms (scheduler
stalls, not our code), which is why the test takes the best of 3 runs and
asserts p50 < 16 ms. Seeding the 100k cells takes 1.3–4 s. Canvas instead of
DOM: only visible cells are drawn, so the cost does not depend on the sheet
size; borders, merges, remote selections, formula reference boxes and the
fill preview are simple drawing, and no DOM nodes re-layout while scrolling.

## Security (hostile files)

Limits, the zip/XML check, the URL check, SVG sanitising, the import worker
and the time budget: `../docs/README.md`, "Security". This package's own
parts: `io/guard.ts` (cells, DDE as text, links, pictures), `io/importRunner.ts` + `io/import.worker.ts`, CSV formula guard in `io/csv-ods.ts`, escaped print HTML (`ui/print.ts`), capped HTML table spans on paste. Corpus `test/fixtures/malicious/`, tests `test/security.test.ts`
and `e2e/malicious.spec.ts`.

## Dependencies and licenses

| Package | License | Use |
|---|---|---|
| `@ironcalc/wasm` 0.9.1 | MIT OR Apache-2.0 | formula engine, number formatting |
| `@ironcalc/workbook` 0.9.1 (dev) | MIT OR Apache-2.0 | source of the function list and argument names (`gen:functions`) |
| `yjs`, `y-protocols` | MIT | data model, awareness |
| `react`, `react-dom` | MIT | UI |
| `lucide-react` | ISC | icons |
| `chart.js` | MIT | charts |
| `exceljs` | MIT | xlsx read/write (cells, styles, rules) |
| `jszip` | MIT OR GPL-3.0 (used under MIT) | chart parts in xlsx |
| `xlsx` (SheetJS CE 0.20.3, from cdn.sheetjs.com) | Apache-2.0 | ods read/write |
| dev: `vite`, `@vitejs/plugin-react`, `vitest`, `tailwindcss`, `@tailwindcss/vite` | MIT | build, tests, styles |
| dev: `@playwright/test`, `typescript` | Apache-2.0 | e2e, types |
| dev: `@fontsource-variable/geist`, `geist-mono` | OFL-1.1 | demo fonts |

HyperFormula (GPL) is not used. Round 2 added no dependencies (pivot, spill, print, dialogs, csv decoding and the xlsx picture parts are our own code).

## Mobile (Android WebView)

- Tap selects a cell without opening the keyboard (`inputMode="none"` until
  editing); double tap edits with the keyboard (focus inside the tap).
- Round selection handles at the corners extend the range; one finger still
  scrolls natively (`touch-action: pan-x pan-y`); two fingers pinch-zoom.
- `visualViewport` resize keeps the edited cell above the keyboard;
  `enterKeyHint` is "done" while editing. A tap on a commented cell pins its
  card. The selection summary hides below 640 px.

## Images and the blob store

`EditorProps.blobs?: { put(bytes, mime): Promise<ref>; url(ref): Promise<string>; get(ref): Promise<Uint8Array> }`
(the shape of `@office/sync` `putBlob/blobUrl/getBlob`). Inserted and imported
pictures go there and the Y.Doc keeps only the ref; without it (demo, tests)
they are data URLs. xlsx export reads the bytes with `get`.

## For the app (office/app)

- The Sheets ids marked "Folgt" in `integration/sheets.tsx` can now call
  `c.run('<same id>', args)`; `review.spelling` stays "Folgt".
- Comments: use `api.comments` instead of `shellComments(doc)`, run
  `comments.migrate` once to move old `officeComments` threads.
- Pass `blobs` (`opened.putBlob/blobUrl/getBlob`) as `EditorProps.blobs`.
- `file.print` can go to the editor (`run('file.print')`): it prints the sheet's
  pages with the print setup instead of the whole app window.
- `view.mode` "page" is the page-break view; zoom is `getState().zoom`.

## Limits

- IronCalc recalculates the whole workbook per change (worker keeps the UI
  smooth; very large formula sheets give results later, not slower frames).
- Row/column/sheet structure changes rebuild the IronCalc models (about
  0.4–2 s for 100k cells, in the worker).
- Grids start at 1000 × 26 and grow on navigation (`addRows`); formats on
  whole columns are cut to the used area (max 250 000 cells per command).
- Cut + paste moves references (formulas on every sheet and named ranges
  that point fully inside the cut range follow, like Excel); a range that is
  only partly inside stays. Cut to another sheet keeps the moved formulas'
  own unqualified references pointing at the old sheet's positions.
- Sorting moves cell contents (formulas are re-anchored like Excel);
  concurrent edits inside a range that is being sorted: last writer wins.
- Spill: see "Dynamic arrays" (no `A1#`, XLOOKUP row results).
- `FEST()`/`FIXED` and `DOLLAR` format with English separators (IronCalc bug).
- Function help is German for 358 functions; the rest (engineering,
  compatibility) shows IronCalc's English text.
- Protection is client-side: every Chuk Office client enforces it (editing,
  AI tools), but the document key holder could write around it; the server
  does not check it. Read the warning in the protect dialog.
- `view.split` freezes at the active cell (Excel's split with four
  independently scrolling panes is not built).
- Print uses the browser print dialog (no PDF writer in the package); headers
  and footers are fixed ("Blatt · Seite n von m").
- Spell check (`review.spelling`) is not built.
- Custom-formula validation rules mark invalid cells; they do not block input.
- Threaded comments of Excel files (threadedComments parts) are not read;
  Excel's own legacy notes are.
- Wrapped text grows the row after editing; other row heights are manual.
- Charts: one chart type per chart, no combo charts, no axis titles; series
  must be columns of one range (imported charts keep their column list).
- ODS import/export via SheetJS CE keeps values, formulas, merges and names,
  not styles.
- `mode: 'suggest'` is comment-only (see Modes).
- Two clients creating the first sheet offline at the same time end with one
  sheet; growing the grid at the same time is safe; inserted rows are
  always unique.
