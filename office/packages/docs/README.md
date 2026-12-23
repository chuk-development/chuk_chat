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
npm test           # Vitest: commands, suggestions, comments, AI tools, conversions
npm run e2e        # Playwright, headless system Chrome (channel: 'chrome')
npm run typecheck
npm run fixtures   # rebuild test/fixtures (python-docx via uv, LibreOffice headless)
```

Demo URL options: `?layout=single` (one editor, 100 %, for mockup
comparison), `?seed=empty` (no sample text), `?zoom=80`. The demo puts
`window.__docs = { a, b, docA, docB }` for tests.

## Use

```tsx
import { DocsEditor, type EditorApi } from '@office/docs'

<DocsEditor doc={ydoc} awareness={awareness} user={{ id, name, color }}
  mode="edit" onReady={(api: EditorApi) => …} />
```

Any Yjs provider works: the editor only needs the `Y.Doc` and an
`Awareness`. Data in the Y doc:

| Y type | Content |
|---|---|
| `XmlFragment('default')` | The document (TipTap/ProseMirror JSON via y-tiptap). Images are data URLs in it. |
| `Map('comments')` | One `Y.Map` per thread: anchors (Y relative positions), text, author, mentions, resolved, `replies` (`Y.Array`) |
| `Map('docSettings')` | `header`, `footer` (`{page}`, `{pages}`), `title` |

`mode`: `edit`, `suggest` (track changes), `view` (read only). `readOnly`
forces `view`.

## Command names (`api.run(name, args)`)

Unknown names throw. Arguments are one object.

| Group | Name | Arguments |
|---|---|---|
| Characters | `bold`, `italic`, `underline`, `strike`, `code`, `subscript`, `superscript` | none (toggle) |
| | `highlight` | `{ color }` (CSS color; `null` removes) |
| | `textColor` | `{ color }` (`null` removes) |
| | `fontFamily` | `{ family }` (`null` removes) |
| | `fontSize` | `{ size }`: `12`, `"12pt"`, `"16px"` (`null` removes) |
| | `clearFormatting` | none: marks, alignment, indent, spacing; heading becomes Standard |
| Styles | `setStyle` | `{ style }`: `standard`, `heading1`, `heading2`, `heading3`, `title`, `quote`, `code` (also German names: `Standard`, `Überschrift 1`…, `Titel`, `Zitat`, `Code`) |
| Lists | `bulletList`, `orderedList`, `taskList` | none (toggle) |
| | `indent`, `outdent` | none: list level, else paragraph indent (1.25 cm steps, max 8) |
| Paragraph | `align` | `{ value }`: `left`, `center`, `right`, `justify` |
| | `lineSpacing` | `{ value }`: e.g. `1`, `1.15`, `1.5`, `2` (`null` = default) |
| | `paragraphSpacing` | `{ before?, after? }` in pt (`null` = default) |
| Insert | `link` | `{ href, text? }` (empty href removes) |
| | `unlink` | none |
| | `image` | `{ src, alt?, width? }` (data URL, max 5 MB) |
| | `imageFile` | `{ file: Blob, alt? }` |
| | `table` | `{ rows?, cols?, header? }` |
| | `addRowBefore`, `addRowAfter`, `deleteRow`, `addColumnBefore`, `addColumnAfter`, `deleteColumn`, `mergeCells`, `splitCell`, `toggleHeaderRow`, `toggleHeaderColumn`, `deleteTable` | none |
| | `horizontalRule`, `pageBreak`, `tableOfContents` | none |
| | `footnote` | `{ text }` |
| | `editFootnote` | `{ text }` (selected footnote) |
| | `specialChar` | `{ char }` (list: `SPECIAL_CHARS`) |
| | `insertText` | `{ text }` |
| Find | `find` | `{ query, caseSensitive? }` |
| | `findNext`, `findPrev`, `clearFind` | none |
| | `replace`, `replaceAll` | `{ replacement }` |
| History | `undo`, `redo` | none (Yjs undo manager, only this user's own changes and this user's AI steps) |
| Comments | `addComment` | `{ text }` on the selection; without text: opens the draft card |
| | `replyComment` | `{ id, text }` (`@Name` = mention) |
| | `resolveComment`, `reopenComment`, `deleteComment` | `{ id }` |
| | `setActiveComment` | `{ id }` or `{ id: null }` |
| Suggestions | `setMode` | `{ mode }`: `edit`, `suggest`, `view` |
| | `acceptSuggestion`, `rejectSuggestion` | `{ id }` or `{ ids: [] }` |
| | `acceptAll`, `rejectAll` | none |
| | `aiSuggestions` | `{ value }`: AI changes as suggestions (default `true`) |
| View | `zoom` | `{ value }` 50–200 |
| | `zoomIn`, `zoomOut` | none (10 % steps) |
| | `setPageless` | `{ value }` |
| | `togglePageless` | none |
| Document | `setHeader`, `setFooter`, `setTitle` | `{ text }` |
| Other | `focus`, `selectAll`, `clearError` | none |
| | `selectText` | `{ text, occurrence? }` (select the n-th match; tests and scripts) |

`getState()` keys: `bold`, `italic`, `underline`, `strike`, `code`,
`subscript`, `superscript`, `highlight`, `color`, `fontFamily`, `fontSize`,
`style`, `align`, `lineHeight`, `spaceBefore`, `spaceAfter`, `indent`,
`list`, `inTable`, `link`, `canUndo`, `canRedo`, `selectionEmpty`,
`selectedText`, `mode`, `zoom`, `pageless`, `find`, `activeComment`,
`comments`, `suggestions`, `aiSuggestions`, `header`, `footer`, `pages`,
`error`, `commands`.

`getStatus()`: `page`, `pages`, `words`, `characters`,
`charactersWithSpaces`, `selectionWords`, `language`, `pageLabel`
("Seite 1 von 3"), `wordLabel` ("412 Wörter").

`importFile(data, format)`: `docx`, `odt`, `md`, `html`, `txt`. Replaces the
document and its comments (imported comments become threads). Undo can take
it back. `exportFile(format)`: `docx`, `odt`, `pdf`, `md`, `html`, `txt`,
`typ` (Typst source).

## Pages: how the paginated view works

Choice: **page decorations**, not a second layout engine. The document
stays one ProseMirror DOM (so editing, IME, collaboration carets and
selection stay native). After each change the pagination plugin measures
the top-level blocks and puts a spacer widget before each block that does
not fit on the current page any more, or that follows a manual page break.
React draws the white A4 sheets (794 × 1123 px, 2.54 cm margins), header,
footer and footnotes behind the text at the same page grid. Footnotes take
space at the bottom of the text area of their page. A block moves as a
whole ("keep lines together"). The measurement uses layout offsets, so zoom
(CSS transform, 50–200 %) does not change it. Pageless mode removes the
spacers and draws one long sheet.

Typst makes the PDF with its own, exact page layout. Page numbers in the
editor and in the PDF are the same for normal documents; long tables and
very long paragraphs can split differently (see limits).

## Collaboration

- Remote carets and selections in the user color, with the name label
  (`@tiptap/extension-collaboration-caret`, awareness field `user`).
- Undo/redo: Yjs `UndoManager` per editor; it tracks only local changes and
  the AI origin, so one user never undoes the other.
- Comments: anchored with Y relative positions, so the anchor moves with
  concurrent edits. Threads, replies, `@` mentions (autocomplete from the
  people in the awareness and the comment authors), resolve, reopen,
  delete. Cards next to the page like the mockup; click opens the thread.
- Suggestion mode: inserted text gets an `insertion` mark, deleted text
  stays with a `deletion` mark (author, author id, color, time, kind
  `user`/`ai`). Deleting own suggested text deletes it for real. Accept or
  reject one (card) or all. AI suggestions show a sparkle marker in the left
  margin.

## AI toolset (`api.ai`)

`readView()` is Markdown with block ids, one block per line:

```
[b1nda99] # Angebot: Website-Relaunch
[bdacrj8] Alle Preise … {--monatlich nach Aufwand.--}{++pauschal.++}
[bapt8p4] - Konzept, Seitenstruktur und Texte
[bqi961p] | Leistung | Aufwand | Preis |
…
Kommentare:
[cz5nlav19] zu „Alle Preise“ (Anna Berg): Rabatt prüfen?
```

Tools: `doc_read` (range `b3-b9`), `doc_replace_block`, `doc_insert_after`
(`start`/`end` allowed), `doc_delete_block`, `doc_find_replace`,
`doc_format` (marks on text found by text; `align`, `style`),
`doc_insert_table`, `doc_comment`, `doc_render` (page → PNG data URL via
html-to-image), `doc_check` (empty headings, outline jumps, empty or fake
list items, table column counts, images without alt text, wide/too tall
blocks, bad links, open suggestions).

Each changing tool runs in **one Yjs transaction with the origin
`AiOrigin { kind: 'ai', toolCall: '<tool>#<n>' }`**. The undo manager tracks
that origin, so one undo removes one AI step. With `aiSuggestions` on
(default) the change is a suggestion by "KI". `doc_replace_block` changes
only the words that differ, so comments and unchanged text stay. The
toolset also works without an editor (`createDocsToolset({ doc, schema })`),
for example on a server-free test or a background agent.

## Formats and fidelity

docx import: mammoth (BSD-2) + our own markers for what mammoth drops.
docx export: `docx` (MIT). odt: pandoc-wasm (export docx → odt, import odt
→ docx → our import). PDF: Typst via typst.ts. Tested with python-docx and
LibreOffice files (`test/fixtures`) and by opening our docx in LibreOffice.

| Feature | docx import | docx export | odt (pandoc) | Markdown | HTML | txt | PDF (Typst) |
|---|---|---|---|---|---|---|---|
| Headings 1–4, Title | yes | yes (Word styles) | yes | yes (title = `#`) | yes | text | yes |
| Bold, italic, underline, strike | yes | yes | yes | yes (`<u>`) | yes | no | yes |
| Sub-/superscript | yes | yes | yes | `<sub>`/`<sup>` | yes | no | yes |
| Text color, highlight, font, size | yes (markers) | yes | partly | no | yes | no | yes |
| Alignment | yes (markers) | yes | partly | no | yes | no | yes |
| Indent, line/paragraph spacing | no | yes | partly | no | yes | no | yes |
| Links | yes | yes | yes | yes | yes | no | yes |
| Bullet / numbered lists, nesting | yes | yes | yes | yes | yes | yes | yes |
| Task lists | as text ☐/☒ | as text ☐/☒ | as text | yes (`- [x]`) | yes | `[x]` | yes |
| Tables, header row | yes | yes | yes (cells may turn bold) | yes (GFM) | yes | tabs | yes |
| Merged cells | yes | yes | partly | no | yes | no | yes |
| Images | yes (data URL, size from docx) | yes | yes | data URL | yes | `[Bild]` | yes |
| Quote, code block, horizontal rule | yes (style names) | yes (styles Quote, Code, Horizontal Line) | partly | yes | yes | yes | yes |
| Page breaks | yes (`w:br`, page break before) | yes | yes | `<!-- pagebreak -->` | yes | form feed | yes |
| Footnotes | yes | yes (real footnotes) | yes | `[^1]` | list at end | no | yes |
| Table of contents | yes (TOC styles) | static list | static list | `[TOC]` | yes | text | `#outline()` |
| Comments, replies, resolved | yes (comments.xml, commentsExtended.xml) | yes (threads, resolved) | no | no | no | no | no |
| Suggestions (track changes) | no (mammoth takes the text as is) | yes (`w:ins`/`w:del`) | no | CriticMarkup `{++ ++}` (import keeps insertions) | yes | text | shown colored |
| Header / footer, page numbers | no | yes (`{page}`, `{pages}`) | via docx | no | no | no | yes |

## Dependencies and licenses

| Package | License | Use |
|---|---|---|
| @tiptap/* 3.35 (core, react, pm, starter-kit, extensions) | MIT | Editor |
| @tiptap/y-tiptap 3.3 | MIT | ProseMirror ↔ Yjs binding |
| yjs 13.6, y-protocols 1.0 | MIT | CRDT, awareness |
| react 19, react-dom 19 | MIT | UI |
| lucide-react | ISC | Icons |
| mammoth 1.13 | BSD-2-Clause | docx import |
| docx 9.19 | MIT | docx export |
| jszip 3.10 | MIT or GPL-3.0 (we use MIT) | docx zip |
| marked 18 | MIT | Markdown parser |
| html-to-image 2.3 | MIT | `doc_render` |
| @myriaddreamin/typst.ts, typst-ts-web-compiler 0.7 | Apache-2.0 | PDF (Typst in WASM, loaded on first use) |
| pandoc-wasm 1.2 | GPL-2.0-or-later | odt only. Separate WASM program, loaded on first use; no pandoc code in our source |
| Geist, Geist Mono (`geist`, `@fontsource-variable/geist`) | OFL-1.1 | Fonts; the TTFs for Typst are in `src/fonts` with `OFL.txt` |
| Dev: vite, vitest, happy-dom, @playwright/test, typescript | MIT / Apache-2.0 | Build and tests |

## Tests

- Vitest (76): `test/commands.test.ts` (every command family, undo per
  user), `suggestions.test.ts`, `comments.test.ts`, `toolset.test.ts` (every
  tool, AI origin, undo of one AI step), `convert.test.ts` (Markdown, HTML,
  text, docx round trip, the three fixtures, LibreOffice opens our docx,
  Typst via CLI and via typst.ts WASM, odt via pandoc-wasm).
- Playwright (15, `e2e/docs.spec.ts`): typing and carets across two
  editors, comments (create, reply with mention, resolve), suggestions
  (accept, reject, accept all), tables, import of each fixture, docx export
  opened by LibreOffice, PDF page count, undo only own changes, `doc_render`,
  zoom/pageless/page flow, image paste/drop/limit, footnotes/TOC/find.
  Screenshots go to `_scratch/office/docs/`.
- `scripts/shot.mjs` and `scripts/eval.mjs`: headless screenshot / evaluate
  JS on the running demo (needs `npm run dev`).

## Known limits

- Pagination moves whole blocks. A table or paragraph taller than one page
  runs over the page gap in the editor (the PDF splits it correctly).
- Paragraph splits and joins are not tracked in suggestion mode (they apply
  directly). Formatting changes are not tracked either. Block images and
  tables inserted in suggestion mode are not marked.
- docx import drops tracked changes, fields, sections, columns, text boxes,
  headers/footers and comment anchors outside paragraphs. Indent and
  spacing are not imported. Comment replies need `commentsExtended.xml`.
- odt goes through pandoc: comments are lost, some formatting is lost, the
  WASM file is about 60 MB (loaded only when odt is used).
- Footnotes are simple: text only, edited with `editFootnote`; numbering is
  by order in the document.
- Images: no resize handles yet (width via `image { width }` or the AI).
  5 MB limit per image; images live in the Y doc as data URLs.
- The table of contents in docx/odt is a static list, not a Word field.
- `doc_render` needs the live view (it renders the DOM, not Typst).
- Spell check is the browser's (`lang="de"`).
