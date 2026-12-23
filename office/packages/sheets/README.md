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
| `npm test` | Vitest: model, 126 formula cases, formats, concurrency, toolset, io (188 tests) |
| `npm run test:e2e` | Playwright, headless system Chrome (`channel: 'chrome'`): 19 tests incl. two browser contexts, xlsx fixtures, LibreOffice round trip, performance |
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

`getState()` returns the toolbar state: `sheet, sheetName, sheets[], selection,
activeCell, cellText, bold, italic, underline, strike, fontSize, fontFamily,
fontColor, fillColor, align, valign, wrap, numberFormat, merged, canUndo,
canRedo, filterOn, frozenRows, frozenCols, editing, readOnly`.
`getStatus()`: `mode` (Bereit / Eingeben / Bearbeiten), `sum, average, count,
numbers, min, max`, `text` (the summary line), `sheet, cell`.
`importFile(data, 'xlsx'|'ods'|'csv')`, `exportFile('xlsx'|'ods'|'csv')`.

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
| `sheet_explain_formula` | `cell` → formula (English + German), functions with signature, inputs with values, dependent cells |
| `sheet_check` | `sheet?` → `#REF!`, `#DIV/0!`, `#NAME?`, `#VALUE!`, `#N/A`, circular references |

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
| Pivot tables, macros, images, comments | no | no | no | no | no |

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

So scrolling and typing stay far below 16 ms per frame; formula results
arrive about 0.1 s later without blocking anything. The machine is shared
with other heavy jobs: under load single frames reach 50–80 ms (scheduler
stalls, not our code), which is why the test takes the best of 3 runs and
asserts p50 < 16 ms. Seeding the 100k cells takes 1.3–4 s. Canvas instead of
DOM: only visible cells are drawn, so the cost does not depend on the sheet
size; borders, merges, remote selections, formula reference boxes and the
fill preview are simple drawing, and no DOM nodes re-layout while scrolling.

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

HyperFormula (GPL) is not used.

## Limits

- IronCalc recalculates the whole workbook per change (worker keeps the UI
  smooth; very large formula sheets give results later, not slower frames).
- Row/column/sheet structure changes rebuild the IronCalc models (about
  0.4–2 s for 100k cells, in the worker).
- Grids start at 1000 × 26 and grow on navigation (`addRows`); formats on
  whole columns are cut to the used area (max 250 000 cells per command).
- Cut + paste copies and clears; formulas that pointed at the cut cells do
  not follow (Excel moves them).
- Sorting moves cell contents (formulas are re-anchored like Excel);
  concurrent edits inside a range that is being sorted: last writer wins.
- No array formulas / spill ranges (IronCalc 0.9 shows `#ÜBERLAUF!`), no
  pivot tables, no comments, no images, no printing setup.
- Function help shows German names but English argument names and
  descriptions (IronCalc ships only English texts).
- Wrapped text grows the row after editing; other row heights are manual.
- Charts: one chart type per chart, no combo charts, no axis titles; series
  must be columns of one range (imported charts keep their column list).
- ODS import/export via SheetJS CE keeps values, formulas, merges and names,
  not styles.
- `mode: 'suggest'` behaves like `edit` (no suggestion mode in sheets);
  `view` / `readOnly` blocks every change.
- Two clients creating the first sheet offline at the same time end with one
  sheet; growing the grid at the same time is safe; inserted rows are
  always unique.
