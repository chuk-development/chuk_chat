# @office/docs

The Docs editor of Chuk Office: a word processor like Word or Google Docs.
React + TypeScript, TipTap v3 (ProseMirror), Yjs. Contract:
`office/ARCHITECTURE.md`. Look: `office/mockup/DESIGN.md`.

The editor does not draw the ribbon. The app shell calls commands through
`EditorApi.run()` and reads `getState()` / `getStatus()`.

## Commands

```bash
npm install
npm run dev        # demo on http://localhost:5181 (two editors, Anna and Jonas)
npm test           # Vitest: commands, suggestions, comments, AI tools, conversions, round 2
npm run e2e        # Playwright, headless system Chrome (channel: 'chrome')
npm run typecheck
npm run fixtures   # rebuild test/fixtures (python-docx via uv, LibreOffice headless)
```

Demo URL options: `?layout=single` (one editor, 100 %), `?seed=empty`,
`?zoom=80`, `?blobs=1` (in-memory blob store, refs `office-blob:1:demo-n`),
`?modeB=comment` (Jonas may only comment), `?perf=235` (a 200-page document),
`?solo=1` (no hidden second editor), `?bare=1` (no demo toolbar). The demo
puts `window.__docs = { a, b, docA, docB, blobs, snapshot(), zipNames() }`
for tests.

## Use

```tsx
import { DocsEditor, type EditorApi } from '@office/docs'

<DocsEditor doc={ydoc} awareness={awareness} user={{ id, name, color }}
  mode="edit" blobs={opened.blobs} searchDocuments={find} onOpenLink={open}
  onReady={(api: EditorApi) => …} />
```

| Prop | Meaning |
|---|---|
| `doc`, `awareness`, `user` | Y.Doc, presence, the person |
| `mode` | `edit`, `suggest` (track changes), `comment` (may comment, not edit or suggest), `view` |
| `readOnly` | forces `view` |
| `blobs?` | `{ put(bytes, mime) → ref, url(ref), get(ref) }` (= `@office/sync` blob client). Pictures go there; without it data URLs (demo) |
| `searchDocuments?(q)` | documents for document chips in the "@" menu: `{ id, title, url?, app? }[]` |
| `onOpenLink?(url)` | open a document chip (default: new tab) |
| `people?` | people for "@" mentions besides the awareness and comment authors |

Data in the Y doc:

| Y type | Content |
|---|---|
| `XmlFragment('default')` | The document (TipTap/ProseMirror JSON via y-tiptap). Images keep a blob ref (or a data URL without blob store) |
| `Map('comments')` | One `Y.Map` per thread: anchors (Y relative positions), text, author, mentions, resolved, `replies` (`Y.Array`) |
| `Map('docSettings')` | `header`, `footer` (`{page}`, `{pages}`, `{title}`, `{date}`), `title`, `headerAlign`, `footerAlign`, `firstPageDifferent`, `headerFirst`, `footerFirst`, `page` ({size A4/A5/Letter/Legal, orientation, margins in cm, columns 1–3, columnGap}), `pageColor`, `watermark`, `pageBorder`, `theme`, `font`, `headingFont`, `lineNumbers`, `language`, `restrict` |
| `Map('docSources')` | citation sources `{ id, author, title, year, publisher?, url? }` |

## Command names (`api.run(name, args)`)

Unknown names throw. Arguments are one object. Some commands return a value
(`addComment`, `addSource`, `citation`, `bookmark` return the new id;
`shape`, `icon`, `imageFile` return a promise).

| Group | Name | Arguments |
|---|---|---|
| Characters | `bold`, `italic`, `underline`, `strike`, `code`, `subscript`, `superscript` | none (toggle) |
| | `highlight` | `{ color }` (`null` removes) |
| | `textColor` | `{ color }` |
| | `fontFamily` | `{ family }` |
| | `fontSize` | `{ size }`: `12`, `"12pt"`, `"16px"` |
| | `clearFormatting` | none: marks, alignment, indents, spacing, shading; heading becomes Standard |
| | `changeCase` | `{ value }`: `upper`, `lower`, `title`, `sentence` |
| | `formatPainter` | `{ sticky? }` toggle: copies the format of the selection; the next mouse-up applies it |
| | `applyFormat` | none (apply the copied format to the selection or the word at the cursor) |
| Styles | `setStyle` | `{ style }`: `standard`, `title`, `subtitle`, `heading1`–`heading6`, `quote`, `code`, `caption` (German names too) |
| Lists | `bulletList`, `orderedList`, `taskList`, `checklist`, `multilevelList` | none (toggle); multilevel = 1., 1.1., 1.1.1. |
| | `indent`, `outdent` | none: list level, else paragraph indent (1.25 cm steps) |
| Paragraph | `align` | `{ value }`: `left`, `center`, `right`, `justify` (on a selected image: its position) |
| | `lineSpacing` | `{ value }` (`null` = default) |
| | `paragraphSpacing` | `{ before?, after? }` pt |
| | `indentLeft` | `{ value }` cm |
| | `firstLineIndent` | `{ value }` cm, negative = hanging |
| | `shading` | `{ color }` paragraph background |
| Insert | `link` | `{ href, text? }` (empty href removes); `unlink` |
| | `linkToTarget` | `{ target, text? }` link to a heading, caption or bookmark |
| | `image` | `{ src or ref, alt?, width?, wrap? }` |
| | `imageFile` | `{ file: Blob, alt? }` (blob store when present) |
| | `imageWrap` | `{ value }`: `inline`, `left`, `right`, `center` (selected image) |
| | `imageAlt`, `imageWidth` | `{ alt }`, `{ width }` |
| | `shape` | `{ shape: rect / ellipse / triangle / arrow / line, fill?, stroke? }` (SVG picture) |
| | `icon` | `{ name, color?, size? }` (Lucide icon as SVG picture; names in `INSERT_ICONS`) |
| | `table` | `{ rows?, cols?, header? }`: in an empty line it takes the line, otherwise it goes after the block (selected text stays) |
| | table editing | `addRowBefore`, `addRowAfter`, `deleteRow`, `addColumnBefore`, `addColumnAfter`, `deleteColumn`, `mergeCells`, `splitCell`, `toggleHeaderRow`, `toggleHeaderColumn`, `deleteTable`, `cellColor { color }`, `tableBorders { value: all/outer/horizontal/none }` |
| | `horizontalRule`, `divider` | `{ variant?: solid/dashed/dotted/double/thick }` |
| | `pageBreak`, `columnBreak`, `blankPage` | none |
| | `coverPage` | `{ title?, subtitle?, author? }` |
| | `textBox` | `{ text? }` |
| | `equation` | `{ latex, display? }` (KaTeX; selected text becomes the formula); `editEquation { latex }` |
| | `insertDate` | `{ format: long/short/time/datetime }` (text) |
| | `dateChip`, `mention`, `docChip` | `{ date }` / `{ id?, name, color? }` / `{ id, title, url?, app? }` |
| | `specialChar`, `symbol` | `{ char }` (list: `SPECIAL_CHARS`); `insertText { text }` |
| References | `footnote`, `endnote` | `{ text }` (after the selection); `editFootnote { text }` |
| | `tableOfContents`, `updateToc` | none (live, with page numbers) |
| | `caption` | `{ kind: figure/table/equation, text }` (after the selected image/table or the block) |
| | `bookmark` | `{ name, id? }` → id |
| | `crossReference` | `{ target, show: text/page/number/above }` |
| | `addSource` | `{ author, title, year, publisher?, url? }` → id |
| | `citation` | `{ source }` or the source fields, `page?` |
| | `bibliography` | none |
| Header/footer | `setHeader`, `setFooter`, `setTitle` | `{ text }` |
| | `headerFooter` | `{ header?, footer?, headerAlign?, footerAlign?, firstPageDifferent?, headerFirst?, footerFirst? }` |
| | `editHeader`, `editFooter` | none (opens the in-place editor; double click on a header does the same) |
| | `pageNumber` | `{ position: header/footer, align, format: n / page-n / page-n-of-m }` |
| Design | `setTheme` | `{ value }`: `standard`, `modern`, `klassisch`, `elegant`, `kompakt` (`THEMES`) |
| | `setDocFont` | `{ body, heading? }` |
| | `pageColor` | `{ color }` |
| | `watermark` | `{ text, color?, opacity?, layout: diagonal/horizontal }` (empty text removes) |
| | `pageBorder` | `{ style: single/double/dashed/dotted/none, color?, width? pt }` |
| Layout | `pageSetup` | `{ size?, orientation?, margins? (preset or {top,right,bottom,left} cm), columns?, columnGap? }` |
| | `margins`, `orientation`, `pageSize`, `columns` | `{ value }` |
| | `lineNumbers` | `{ value? }` toggle (restart on each page) |
| Find | `find` `{ query, caseSensitive? }`, `findNext`, `findPrev`, `clearFind`, `replace`, `replaceAll` `{ replacement }` | |
| History | `undo`, `redo` | own changes and own AI steps only |
| Comments | `addComment` `{ text }`, `replyComment` `{ id, text }`, `resolveComment`, `reopenComment`, `deleteComment`, `setActiveComment` `{ id }` | |
| Review | `setMode` | `{ mode }`: `edit`, `suggest`, `comment`, `view` |
| | `trackChanges` | `{ value? }` toggle suggest/edit |
| | `acceptSuggestion`, `rejectSuggestion` | `{ id }` or `{ ids }` |
| | `acceptAll`, `rejectAll`, `nextChange`, `prevChange`, `acceptAndNext`, `rejectAndNext` | none |
| | `compareVersions` | `{ doc: Y.Doc or Uint8Array (update/state), label? }`; `closeCompare` |
| | `protect` | `{ value: none/comment/suggest/view }` (document restriction, client side like Word without password) |
| | `setLanguage` | `{ lang: 'de-DE', … }` (spell check and PDF language) |
| | `spellcheck` | `{ value? }` toggle (browser spell check) |
| | `aiSuggestions` | `{ value }`: AI changes as suggestions (default true) |
| View (per person) | `ruler`, `navigation`, `focusMode`, `gridlines`, `darkPaper`, `showMarks` | `{ value? }` toggle |
| | `zoom` `{ value }`, `zoomIn`, `zoomOut`, `setPageless` `{ value }`, `togglePageless` | |
| | `goTo` | `{ target }` (block id or bookmark id) |
| Other | `focus`, `selectAll`, `clearError`, `selectText { text, occurrence? }`, `selectNode { pos }` | |

### App command id -> package command

The package also accepts the app's ids (`office/app/COMMANDS.md`) directly,
with `{ value }` arguments like there. So the app can call
`pkg.run(id, args)` for these instead of "Folgt":

| App id | Package command |
|---|---|
| `format.painter` | `formatPainter` |
| `format.subscript`, `format.superscript`, `format.highlight` `{value}` | `subscript`, `superscript`, `highlight` |
| `paragraph.multilevelList` | `multilevelList` |
| `paragraph.showMarks` | `showMarks` |
| `paragraph.shading` `{value}` | `shading` |
| `insert.shape` `{shape}` | `shape` |
| `insert.icon` `{name}` | `icon` (without name the app shows a picker from `INSERT_ICONS` / `INSERT_ICON_LABELS`) |
| `insert.textbox` | `textBox` |
| `insert.coverPage` | `coverPage` |
| `insert.blankPage`, `insert.pageBreak` | `blankPage`, `pageBreak` |
| `insert.pageNumber` | `pageNumber` |
| `insert.header`, `insert.footer` | `editHeader`, `editFooter` (in-place editor) |
| `insert.date` `{chip?}` | `insertDate` or `dateChip` |
| `insert.equation`, `insert.bookmark`, `insert.crossReference`, `insert.mention`, `insert.checklist`, `insert.divider` | `equation`, `bookmark`, `crossReference`, `mention`, `taskList`, `horizontalRule` |
| `design.theme` `{value}` | `setTheme` |
| `design.fonts` `{value, heading?}` | `setDocFont` |
| `design.pageColor` `{value}` | `pageColor` |
| `design.watermark` `{text}` | `watermark` |
| `design.pageBorders` `{value}` | `pageBorder` |
| `layout.margins`, `layout.orientation`, `layout.size`, `layout.columns` `{value}` | `margins`, `orientation`, `pageSize`, `columns` |
| `layout.breaks` `{value?: 'column'}` | `pageBreak` / `columnBreak` |
| `layout.lineNumbers` | `lineNumbers` |
| `layout.position`, `layout.wrap` `{value}` | `imageWrap` (selected image) |
| `layout.indentLeft`, `layout.firstLine`, `layout.spacing` | `indentLeft`, `firstLineIndent`, `paragraphSpacing` |
| `references.toc`, `references.updateToc` | `tableOfContents`, `updateToc` |
| `references.footnote`, `references.endnote` `{text}` | `footnote`, `endnote` |
| `references.citation`, `references.bibliography`, `references.caption`, `references.crossReference` | `citation`, `bibliography`, `caption`, `crossReference` |
| `review.spelling` | `spellcheck` (toggle) |
| `review.language` `{value}` | `setLanguage` |
| `review.trackChanges` | `trackChanges` |
| `review.accept`, `review.reject` | `acceptAndNext`, `rejectAndNext` (Word: this change, then the next) |
| `review.acceptAll`, `review.rejectAll`, `review.nextChange`, `review.prevChange` | `acceptAll`, `rejectAll`, `nextChange`, `prevChange` |
| `review.compare` `{doc}` | `compareVersions` |
| `review.protect` `{value}` | `protect` |
| `view.ruler`, `view.gridlines`, `view.navigation`, `view.focus`, `view.darkPaper`, `view.zoom` | `ruler`, `gridlines`, `navigation`, `focusMode`, `darkPaper`, `zoom` |
| `layout.bringForward`, `layout.group` | not implemented: Docs has no overlapping objects (pictures are in the text flow or float beside it) |

`review.wordCount` stays a dialog of the shell: `getStatus()` has `words`,
`characters`, `charactersWithSpaces`, `paragraphs`, `pages`,
`selectionWords`, `selectionCharacters`.

### State

`getState()` keys: `bold`, `italic`, `underline`, `strike`, `code`,
`subscript`, `superscript`, `highlight`, `color`, `fontFamily`, `fontSize`,
`style`, `align`, `lineHeight`, `spaceBefore`, `spaceAfter`, `indent`,
`firstLine`, `shading`, `list`, `multilevelList`, `inTable`, `link`,
`image` (`{wrap, alt, width}` of a selected image), `canUndo`, `canRedo`,
`selectionEmpty`, `selectedText`, `mode`, `requestedMode`, `trackChanges`,
`zoom`, `pageless`, `find`, `activeComment`, `comments`, `suggestions`
(`{id, type: insertion/deletion/format/split/join, node?, detail?, author, kind, text}`),
`pageSize`, `orientation`, `margins` (preset or `custom`), `marginsCm`,
`columns`, `designTheme`, `themes`, `docFont`, `headingFont`, `pageColor`,
`watermark`, `pageBorder`, `lineNumbers`, `language`, `languages`,
`restrict`, `headerAlign`, `footerAlign`, `firstPageDifferent`, `ruler`,
`navigation`, `focus`, `gridlines`, `darkPaper`, `showMarks`, `spellcheck`,
`formatPainter`, `captions`, `sources`, `outline` (`{level, text, bid, page}`),
`compare` (`{active, label, insertions, deletions}`), `aiSuggestions`,
`error`, `header`, `footer`, `pages`, `commands`.

`getStatus()`: `page`, `pages`, `words`, `characters`,
`charactersWithSpaces`, `paragraphs`, `selectionWords`,
`selectionCharacters`, `language`, `languageCode`, `pageLabel`
("Seite 1 von 3"), `wordLabel` ("412 Wörter").

`importFile(data, format)`: `docx`, `odt`, `md`, `html`, `txt`. Replaces the
document, its comments and (docx) the page setup, header and footer.
`exportFile(format)`: `docx`, `odt`, `pdf`, `md`, `html`, `txt`, `typ`.

## Pages: how the paginated view works

Page decorations, not a second layout engine. The document stays one
ProseMirror DOM (editing, IME, carets and selection stay native). After a
change the pagination plugin measures the top-level blocks and puts a
spacer widget before each block that does not fit on the page any more.
React draws the sheets (page size, margins and orientation from
`docSettings.page`), header, footer, footnotes, endnotes, watermark and page
border at the same page grid.

- **Splitting:** a block that crosses the page bottom splits there when it
  can: tables between rows, lists between items, quotes and text boxes
  between their blocks, paragraphs between lines (at least two lines on each
  page, like Word's widow/orphan control). The split is a spacer inside the
  block (a `tr`, `div` or block `span`). Short paragraphs (< 4 lines) move
  as a whole. A heading stays with the block after it.
- **Incremental:** a change measures from the changed block on and stops
  when a block lands where it was before (typically 2–4 blocks per key). The
  spacers live in a mapped `DecorationSet`; it is rebuilt only when a spacer
  changes. Width changes, fonts and image loads measure everything again.
- **Columns (2, 3):** each column is a slot of one text-area height; blocks
  move whole to the next column and get a CSS transform to their place.
- **Centring:** the page is centred in the scroll area like Word. With
  margin cards (comments, suggestions) it moves left only as far as the
  cards need, like Google Docs.

Typst makes the PDF with its own exact layout (same page setup, header,
footer, columns, line numbers, watermark, border).

## Suggestions (track changes)

- Text: `insertion` and `deletion` marks; character format changes: mark
  `formatChange` with the marks from before (reject puts them back).
- Blocks: attribute `sug` = `{ id, type, author, … }` with type `split` (a
  new paragraph, Enter), `join` (Backspace at a paragraph start, or a
  deletion across paragraphs), `insert` / `delete` (images, tables, rules,
  table rows, text boxes …), `format` (paragraph style, alignment, indents,
  spacing; keeps the old type and attributes).
- Deleting or undoing own suggested content removes it for real (also an
  own Enter followed by Backspace).
- Accept/reject per id, all, or `acceptAndNext`/`rejectAndNext` with
  `nextChange`/`prevChange`. Cards next to the page describe each change
  ("Neuer Absatz", "Absätze verbunden", "Formatiert: Fett", "Bild eingefügt").
- Mode `comment`: no editing, no suggesting; comments and replies work.
- Not tracked: wrapping into lists or quotes, table cell merges.

## Collaboration

- Remote carets and selections in the user colour with name labels.
- Undo/redo per user (Yjs `UndoManager`, local and own AI origin).
- Comments anchored with Y relative positions; threads, replies, mentions,
  resolve, reopen, delete.

## AI toolset (`api.ai`)

`readView()` is Markdown with block ids, one block per line (chips, citations,
cross references and equations as text, images with size and wrap).

Tools: `doc_read`, `doc_outline` (title, headings with ids, levels, pages;
page setup), `doc_replace_block`, `doc_insert_after`, `doc_delete_block`,
`doc_find_replace`, `doc_format`, `doc_set_style` (`ids` range or list,
`style`), `doc_insert_table`, `doc_insert_image` (`after`, `ref` = blob ref,
`alt`, `width`, `wrap`, `caption`), `doc_page_setup` (size, orientation,
margins, columns; no arguments = show), `doc_comment`, `doc_render` (page
image: the live view, or the Typst print layout when no editor is mounted or
`print: true`), `doc_check`. Read tools carry `readOnly: true`.

Each changing tool runs in one Yjs transaction with origin
`AiOrigin { kind: 'ai', toolCall, run }`; with `aiSuggestions` on the change
is a suggestion by "KI" (format and style changes too).

## Formats and fidelity

| Feature | docx import | docx export | PDF (Typst) | Markdown / HTML |
|---|---|---|---|---|
| Page size, orientation, margins | yes (sectPr) | yes | yes | no |
| Columns | yes | yes | yes | no |
| Header/footer, first page different, alignment, page numbers | yes (text, PAGE/NUMPAGES fields) | yes | yes | no |
| Watermark (text) | yes (VML text) | yes (Word watermark) | yes | no |
| Page colour, page border, line numbers | line numbers | yes | yes | no |
| Indents (left, first line, hanging), spacing, line height, shading | yes | yes | yes | HTML |
| Tracked changes (w:ins / w:del) | yes → suggestions | yes (text) | shown coloured | CriticMarkup |
| Table of contents | TOC styles | real Word field with entries and page numbers | `#outline()` | `[TOC]` |
| Footnotes / endnotes | yes / as footnotes | yes / yes | yes / list at the end | `[^n]` |
| Captions, cross references, bookmarks | text | numbered text, bookmarks, PAGEREF fields, internal links | labels, links, page numbers | text, `#id` links |
| Citations, bibliography | text | text | text | text |
| Equations | no | Word math (linear) | Typst math | `$…$` |
| Images, wrap, alt text | yes | yes (floating left/right), SVG with fallback | yes (wrap as alignment) | yes |
| Mentions, date and document chips | text | text / links | text / links | text |
| Comments | yes | yes | no | no |

## Performance (200 A4 pages)

`e2e/perf.spec.ts`: production build, 204 pages, 1356 blocks, caret on page
~100, three rounds of 58 key presses, Chrome trace (main-thread CPU time of
all tasks between one key and the next: key handling, ProseMirror, Yjs,
plugins, React, rAF, style, layout, paint). Numbers in
`_scratch/office/docs/round2/perf.json`.

| Measure (2026-12-23, shared machine, headless Chrome) | Value |
|---|---|
| CPU per key, median (best round / rounds) | 15.2 ms / 15.1–17.3 ms |
| p95 per key | 23 ms (line wraps that move content to the next page) |
| Pagination per key | 3 blocks measured, 0.4–0.5 ms; 0 full re-measures while typing |
| Small document (10 pages) | 4–6 ms per key |

Where the 15 ms go: Chrome's own editing and event dispatch in a large
contenteditable ~5 ms, style/layout/paint ~4 ms, y-prosemirror (diff and
relative cursor positions) ~2 ms, ProseMirror ~2 ms, our plugins, React and
state ~2 ms. The test fails above 18 ms (target 16 ms; the build machine is
shared, so a stricter guard is flaky).

What made it fast: incremental pagination with convergence, mapped spacer
decorations, kept splits of unchanged blocks, per-block caches (word counts,
suggestions, captions, block ids), memoised page chrome, editor options
built once, no chrome re-render for documents without margin cards.

## Security (hostile files and content)

SEC-09, SEC-12 and SEC-16 of `_scratch/office/security/REPORT.md`. The shared
module `src/security/` (`url`, `limits`, `zip`, `image`, `svg`) is copied,
identical, into docs, sheets and slides; `test/security-parity.test.ts`
fails when the copies drift. Docs adds `sanitizeHtml.ts` (DOM, inert).

- **No untrusted HTML in the live DOM.** Markdown import, AI inserts
  (`markdownToFragment`), HTML import, paste (`transformPastedHTML`) and
  mammoth's docx HTML are parsed with `DOMParser` (an inert document: no
  script, no image load, no handler) and cleaned there: dropped elements
  (script, style, iframe, object, svg, math, form, ...), no `on*`, URLs
  through the URL check, `style` only without `url()`/`expression`/escapes,
  nesting deeper than 64 kept as text. Then ProseMirror reads it.
- **One URL check** (`safeLinkUrl`, `safeImageSrc`): links http, https,
  mailto, tel, `#anchor`; images also store refs, `blob:` and raster
  `data:` (png, jpeg, gif, webp, bmp, avif, ico). SVG data only after
  `sanitizeSvg`. Used for TipTap links (`isAllowedUri`), images, doc chips,
  `openLink`, Typst/docx export, Sheets hyperlinks (import, export, open),
  Slides run and element links, pptx export, AI tool arguments.
- **Limits** (`DEFAULT_LIMITS`, German `ImportLimitError`): file 100 MB,
  zip 10 000 entries, 200 MB unpacked in total, 100 MB per entry, ratio
  200:1 for entries above 1 MB, XML nesting 256, no DOCTYPE/ENTITY at all
  (no DTD, XXE, billion laughs), text formats 20 MB, HTML 300 000 nodes,
  images 16 384 px per side and 64 MP, SVG 5 MB, 1000 slides, 2000
  elements per slide, 200 sheets, 1 000 000 cells, 500 000 rows, 16 384
  columns, formulas 8192 and strings 32 767 characters, 60 s per import.
- **Zip check** (`checkOfficeZip`) reads the central directory by hand,
  then inflates every entry once as a stream with a hard cap (a zip that
  lies about sizes stops at its claim) and scans XML on the fly. It runs
  before mammoth, pandoc, ExcelJS, SheetJS and pptxtojson.
- **Time budget**: `withTimeBudget` + `Deadline.check()` in the loops.
  Sheets (xlsx, ods) and Slides (pptx) parse in a Web Worker in the page
  (`io/importRunner.ts`), terminated when the budget runs out; tests and
  Node use the same code on the main thread.
- **CSV**: export puts `'` before text cells that start with `= + - @`,
  tab or CR (`exportFile('csv', { csvFormulaGuard: false })` turns it
  off; numbers like -5 stay). Import keeps DDE (`cmd|'…'!A0`) and formulas
  with DDE, CALL, REGISTER, WEBSERVICE, IMPORTXML, ... as text; xlsx and
  ods imports do the same.
- **Corpus**: `test/fixtures/malicious/` (`make.mjs` builds it; zip bombs,
  100k rows and 5000 slides are built in the tests), unit tests
  `test/security.test.ts`, browser check `e2e/malicious.spec.ts`
  (`window.__pwned` stays undefined).

## Dependencies and licenses

| Package | License | Use |
|---|---|---|
| @tiptap/* 3.35, @tiptap/y-tiptap 3.3 | MIT | Editor, Yjs binding |
| yjs 13.6, y-protocols 1.0 | MIT | CRDT, awareness |
| react 19, react-dom 19 | MIT | UI |
| lucide-react | ISC | Icons (also inserted icons) |
| katex 0.16 | MIT | Equations (loaded on first use) |
| mammoth 1.13 | BSD-2-Clause | docx import |
| docx 9.19 | MIT | docx export (incl. `docx/watermarks`) |
| jszip 3.10 | MIT or GPL-3.0 (we use MIT) | docx zip |
| marked 18 | MIT | Markdown parser |
| html-to-image 2.3 | MIT | `doc_render` of the live view |
| @myriaddreamin/typst.ts, typst-ts-web-compiler, typst-ts-renderer 0.7 | Apache-2.0 | PDF and print-layout page images (WASM, loaded on first use) |
| pandoc-wasm 1.2 | GPL-2.0-or-later | odt only; separate WASM program, no pandoc code in our source |
| Geist, Geist Mono | OFL-1.1 | Fonts; TTFs for Typst in `src/fonts` |
| Dev: vite, vitest, happy-dom, @playwright/test, typescript | MIT / Apache-2.0 | Build and tests |

## Tests

- Vitest (`test/`): commands, suggestions (`suggestions`, `suggest2`:
  split, join, format, objects, two users, comment mode), comments, toolset,
  conversions, `round2` (bug fixes, page setup, design, references, objects,
  blob store, review, compare, math, Typst CLI compile, docx export opened
  by LibreOffice, docx round trip of tracked changes / header / page setup /
  indents, new AI tools, Typst page render in Node).
- Playwright (`e2e/`): `docs.spec.ts` (round 1), `round2.spec.ts`
  (centring, table/paragraph split, page setup and design with in-place
  header editing, references, "@" chips, blob-store images with resize,
  wrap and alt text, suggestions with a comment-only second user, compare,
  navigation, show marks, line numbers, focus, dark paper, inserted objects),
  `perf.spec.ts` (200 pages). Screenshots go to `_scratch/office/docs/` and
  `_scratch/office/docs/round2/`.

## Known limits

- Columns: blocks move whole between columns (no split inside a column).
- Paragraph splits use line positions; a paragraph of < 4 lines moves whole.
  Table header rows are not repeated on the next page.
- Text wrap around images: floats in the editor and in docx; Typst places
  the image left/centre/right without text flowing around it.
- Line numbers restart on each page and count text lines outside tables.
- Endnotes are drawn after the last block; Word endnote numbering is i, ii.
- Themes with a serif font (Klassisch) use Georgia in the editor and docx;
  the PDF falls back to Geist (only Geist is bundled for Typst).
- Restriction (`protect`) is a client rule like Word without password; real
  access control is the share link role.
- docx import: section breaks, text boxes and floating shapes of Word are
  flattened; paragraph-mark revisions (Word's inserted/deleted ¶) are not
  read; comment replies need `commentsExtended.xml`.
- odt goes through pandoc (about 60 MB WASM, loaded only for odt); comments
  are lost there.
- `layout.bringForward` and `layout.group` are not applicable in Docs.
