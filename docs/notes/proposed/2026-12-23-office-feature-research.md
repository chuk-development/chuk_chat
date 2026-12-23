# Chuk Office: feature inventory (research, 2026-12-23)

Plane: CHAT-407. Status: research input for the build agents.
Read first: `office/ARCHITECTURE.md` and
`docs/notes/proposed/2026-12-22-proposal-office-docs.md`.

## Purpose

This file lists the features of the market leaders and the main
competitors. Each row has a priority and an E2E impact. The build agents
use the lists to find what is missing. The checklists in section
"Must-have for v1" are the P0 items per package.

## Legend

**Who has it** (short codes):

| Code | Product | Code | Product |
|---|---|---|---|
| G | Google Docs / Sheets / Slides | M | Microsoft Word / Excel / PowerPoint (Microsoft 365) |
| N | Notion | P | Proton Docs / Sheets |
| C | CryptPad | O | OnlyOffice |
| Z | Zoho Writer / Sheet / Show | Q | Quip |
| Cr | Craft | Co | Coda |
| At | Airtable | Pi | Pitch |
| Ga | Gamma | T | Tome |
| Cv | Canva Docs / Presentations | F | Fileverse (dDocs, dSheets) |
| S | Skiff Pages (closed 2024) | A | Apple Pages / Numbers / Keynote |
| all | G, M and most others | | |

**Priority:**

- **P0**: must have. Without it, Chuk Office is not a credible Google Docs replacement.
- **P1**: users expect it. Build soon after v1.
- **P2**: nice to have.
- **P3**: later, or only when users ask.

**E2E impact:**

- **none**: the feature works on plaintext in the client. The server is not involved.
- **client**: the feature needs work that a normal suite does on the server. We must do it in the client (WASM, local index, client-side rendering).
- **hard**: the feature needs the server to read content, or needs a trusted third party. We need a special design, or we leave it out.

**Note on dates.** The newest 2026 features come from vendor blogs (Google
Workspace Updates, Microsoft Tech Community, Notion releases, Apple
Newsroom). Some items come from third-party reviews. Where a source was
weak, the note says "unverified".

---

## 1. Docs (word processor)

### 1.1 Text and formatting

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Bold, italic, underline, strikethrough, superscript, subscript | all | P0 | none | Keyboard shortcuts Ctrl+B/I/U must match Google and Word. |
| Font family, font size, text colour, highlight colour | all | P0 | none | Font list: bundle open fonts (no Google Fonts call at run time, privacy). |
| Paragraph styles: Normal, Title, Subtitle, Heading 1 to 6 | all | P0 | none | Styles map to docx styles on export. |
| Edit and save custom styles ("Update Heading 1 to match") | G, M, O, Z, A | P1 | none | Word has a full style gallery and style pane. |
| Alignment: left, center, right, justify | all | P0 | none | |
| Line spacing, space before and after paragraph | all | P0 | none | |
| Indent, first-line indent, hanging indent, ruler with tab stops | G, M, O, Z, A | P1 | none | Ruler is expected on desktop. |
| Bulleted list, numbered list, multi-level list | all | P0 | none | Restart numbering, continue numbering. |
| Checklist (task list) with strike-through when done | G, M, N, Cr, Q, Co | P0 | none | Google has it since 2021. |
| Clear formatting (Ctrl+\\) | all | P0 | none | |
| Paint format (format painter) | G, M, O, Z, A | P1 | none | |
| Case change (UPPER, lower, Title) | G, M, O | P2 | none | |
| Drop cap, columns (2 or 3 text columns) | G (columns), M, O, A | P2 | none | Typst can set columns. |
| Text direction RTL and mixed scripts | G, M, O, C | P2 | none | OnlyOffice 8 added RTL. |
| Markdown shortcuts while typing (`#`, `-`, `**`, `>`) | G (opt-in), N, Cr, Co, F | P0 | none | Users from Notion expect it. |
| Paste from Markdown, copy as Markdown, export .md | G, N, O (9.0 .md), Cr | P1 | none | Google added "Copy as Markdown" and .md import/export. |
| Slash command menu (`/`) to insert blocks | N, Cr, Co, C (BlockNote plan), Z (`//` for AI) | P1 | none | Google uses `@` for the same menu. Support both `/` and `@`. |
| Emoji reactions on text | G | P3 | client | Our design rule: no emoji in UI. Skip or use icons. |

### 1.2 Structure and layout

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Pages view with paper size, margins, orientation | all | P0 | none | Typst sets the pages. Live page breaks in the editor are expected. |
| Pageless mode (no page breaks, wide text) | G | P1 | none | Google default option. Good for screen docs and mobile. |
| Page break, section break | G, M, O, A | P0 (page) / P1 (section) | none | |
| Headers and footers, different first page, odd/even | G, M, O, Z, A | P0 (basic) / P1 (first, odd/even) | none | |
| Page numbers (in header/footer, start at n) | all | P0 | none | |
| Footnotes | G, M, O, Z, A | P1 | none | Endnotes: M only, P3. |
| Table of contents (with links, update button) | G, M, O, Z, A | P0 | none | Word Copilot (July 2026) can insert and update a TOC. |
| Document outline (side pane from headings) | G, M (navigation pane), O, N | P0 | none | |
| Document tabs and sub-tabs (several "pages" in one doc) | G (2024) | P1 | none | Google Docs tabs: each tab has its own outline. Fits our one Yjs doc per file. |
| Horizontal line | all | P0 | none | |
| Watermark (text or image) | G, M, O | P2 | none | |
| Page colour, page borders | G (colour), M | P3 | none | |
| Line numbers | M, O | P3 | none | Legal users. |
| Hyphenation | M, A (June 2026, iOS) | P2 | none | Typst has hyphenation. |
| Show invisibles (paragraph marks) | M, A | P2 | none | |
| Full-screen / focus mode / compact mode | G, M (Focus), Cr | P2 | none | |
| Screen view / reflow for phone | A (Pages Screen View, Sept 2026), M (Mobile view) | P1 | none | Pageless view can do this on mobile. |

### 1.3 Insert objects

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Images: upload, paste, drag, resize, crop | all | P0 | client | Images are blobs. Encrypt each blob with the doc key. Upload to blind storage. |
| Image wrap: inline, wrap text, break text, behind/in front | G, M, O, A | P1 | none | Inline only for v1 is acceptable. |
| Image alt text | G, M, O | P1 | none | Accessibility. |
| Tables: insert, add/delete rows and columns, merge cells, borders, cell colour | all | P0 | none | |
| Table: header row repeat, sort table, column width drag | G, M, O | P1 | none | |
| Links (Ctrl+K), link preview card | all | P0 (link) / P2 (preview) | hard (preview) | A link preview needs a fetch of the target. Fetch from the client through a proxy, or skip. |
| Bookmarks and links to headings inside the doc | G, M, O | P1 | none | |
| Special characters, equations (LaTeX / equation editor) | G, M, O, N, Cr | P1 | none | KaTeX or Typst math. Typst math is native. |
| Drawings (simple vector sketch in doc) | G (Drawings), M (Draw tab), C | P2 | none | The chat app has markdraw already (`vendor/markdraw`). |
| Charts from Sheets, linked and refreshable | G, M | P2 | client | Link between two E2E docs: the client needs both doc keys. |
| Code block with syntax colours | G (code blocks), N, Cr, Co, F | P1 | none | |
| Callout / quote block, toggle (collapsible) block | N, Cr, Co | P2 | none | Google added callouts-like "building blocks". |
| Embedded media (YouTube, maps) | N, Cr, Co, Cv | P3 | hard | Third-party embed leaks the view to that site. Click-to-load only. |
| Dropdown chips (status: Not started / Blocked / Done) | G | P1 | none | Google smart chip "dropdown". |
| Date chip (`@date`), with calendar picker | G | P1 | none | |
| People chip (`@name`) with mention notification | G, M (@mention), N, Co, Q | P0 | client | Mention shows in our UI. The notification text must not leak doc content to the server. See 4.3. |
| File chip (`@file`) linking another document | G, N, Co | P1 | client | Link holds doc id. The reader needs access to the target doc. |
| Calendar event chip, place chip (Maps), finance chip, rating chip, variable chip, stopwatch/timer chip | G | P2 | client / hard | Place and finance chips need a live lookup. Do it from the client through an anonymous proxy, or skip. |
| Building blocks / templates inside the doc: meeting notes, project roadmap, product brief, email draft, review tracker | G | P1 | none | Insert a structured block with chips and tables. |
| Custom building blocks (save a part as reusable snippet) | G | P2 | none | Store snippets in the user's encrypted settings. |
| Email draft block ("send to Mail") | G | P3 | none | We can hand it to the chat `<email>` card. |
| Live data table from Sheets inside Docs (synced block) | Co, N (database views), M (Loop components), Q (live apps) | P2 | client | "Loop component" style block: a part of one doc lives in another. |
| eSignature fields (request signatures, sign) | G (eSignature), M (Word e-sign, 2025), Z (Zoho Sign) | P3 | hard | A legally valid e-signature needs identity proof and an audit trail. Our Ed25519 signatures prove the author key, not the person. |
| Form fields / content controls (fill-in fields) | M, O, Z | P3 | none | |
| Mail merge | M, Z, G (2024, Workspace) | P3 | client | |

### 1.4 Proofing and language

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Spell check with suggestions | all | P0 | client | Server-side spell check leaks text. Use browser spellcheck or a WASM dictionary (Hunspell/nspell, open dictionaries). German and English first. |
| Grammar check | G, M (Editor), O (9.2 AI), Z (Zia) | P1 | client | Use our AI with user consent, or LanguageTool self-hosted. Never a third-party API by default. |
| Personal dictionary | G, M, O | P1 | none | Store in encrypted user settings. |
| Word count, character count, live word count on screen | all | P0 | none | Status bar. |
| Find and replace (match case, whole word, regex) | all | P0 | none | Regex: G, O. |
| Translate document | G, M, Z (70 languages) | P1 | client | Use our AI. The model sees the text, as in chat. |
| Dictionary / define word, thesaurus | M, A | P3 | none | |
| Read aloud (text to speech) | M, G (audio overview 2025) | P2 | client | |
| Voice typing (dictation) | G, M | P2 | client | Use the chat app speech-to-text path. |
| Readability score | Z, M (Editor) | P3 | none | |
| Accessibility checker (alt text, heading order, contrast) | M, G (partial) | P2 | none | |

### 1.5 Review (Docs specific)

Comments, suggestions and versions are in section 4 because they are shared by all three apps.

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Suggestion mode ("Suggesting") with accept / reject per change | G, M (Track Changes), P, O, Z, C | P0 | none | Stored in the Yjs doc as marks. Proton has it with E2E. |
| Accept all / reject all, filter by author | G, M, O | P1 | none | |
| Compare two documents (redline) | G, M, O | P2 | none | Client-side diff of two Yjs states. |
| Show edit history per paragraph ("Show editors") | G | P2 | client | Needs per-update author. Our signed updates give it. |
| Lock document / mark as final / approvals workflow | G (approvals), M | P2 | client | Approval = signed statement by each approver key. |
| Citations and bibliography (APA, MLA, Chicago) | G, M, Z | P2 | none | |
| Word-level track changes for AI edits | M (Copilot, 2026) | P0 | none | Our AI edits go into suggestion mode by choice. See section 5. |

### 1.6 Page setup and print

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Print (browser print or PDF) | all | P0 | client | PDF from Typst WASM. |
| Print preview | M, O, A | P1 | client | Typst render is the preview. |
| Paper sizes A4, Letter, Legal, A5, custom | all | P0 | none | Default A4 for German users. |
| Page setup per section | M, O, A | P3 | none | |

---

## 2. Sheets (spreadsheet)

### 2.1 Grid and editing

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Grid with smooth scroll for 100k+ rows | all | P0 | none | Canvas rendering. Google limit: 10 million cells. |
| Multiple sheets (tabs), rename, colour, hide, reorder, duplicate | all | P0 | none | |
| Cell edit in cell and in formula bar | all | P0 | none | |
| Select range, multi-range (Ctrl+click), select column/row | all | P0 | none | |
| Copy, cut, paste, paste special (values only, format only, transpose) | all | P0 | none | Paste from Excel and Google keeps formats (HTML clipboard). |
| Fill handle (drag to copy and extend series) | all | P0 | none | |
| Smart fill / Flash fill (pattern from examples) | G (Smart Fill), M (Flash Fill), Z | P1 | client | Simple rules in WASM, or AI. |
| Insert/delete rows and columns, resize, auto-fit | all | P0 | none | |
| Freeze rows and columns | all | P0 | none | |
| Hide and group rows/columns (outline +/-) | all | P1 | none | |
| Undo/redo per user in live collaboration | all | P0 | none | Yjs UndoManager with tracked origin. |
| Data entry keyboard model (Enter, Tab, arrows, Ctrl+arrows, F2) | all | P0 | none | Must feel like Excel. |
| Find and replace (in formulas too, regex) | all | P0 | none | |
| Named ranges | all | P1 | none | |
| Protected ranges and sheets | G, M, O, Z | P1 | hard | A protected range must be enforced by the server, or by signature checks in every client. See 7. |
| Focus cell (highlight row and column of active cell) | M (2025) | P2 | none | |
| Navigation pane (list of sheets, tables, charts) | M (2025) | P2 | none | |
| Center across selection, merge cells | all (merge) / M (center across) | P0 (merge) / P2 | none | |
| Notes (old-style cell notes) | G, M | P1 | none | Separate from threaded comments. |
| Checkbox in cell | G, M (2024–2025), Z | P0 | none | Users use it for task lists. |
| Dropdown in cell (data validation list, chips style) | G, M, Z, At | P0 | none | Google chips-style dropdown with colours. |
| Smart chips in cells (people, file, date) | G | P2 | client | |
| Row-level edit history ("Show edit history" for a cell) | G | P2 | client | From signed updates. |

### 2.2 Formatting

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Number formats: number, percent, currency, date, time, scientific, custom format strings | all | P0 | none | IronCalc supports Excel format codes. |
| Locale settings (decimal comma, date order, German) | all | P0 | none | Important for German users: `1.234,56`. |
| Font, bold, colour, fill colour, borders, alignment, wrap, rotate text | all | P0 | none | |
| Conditional formatting: single colour rules | all | P0 | none | |
| Conditional formatting: colour scale, data bars, icon sets, custom formula rule | M (all), G (colour scale, formula), O, Z | P1 | none | |
| Alternating colours / banded rows | G, M (table styles) | P1 | none | |
| Table styles / "Format as table" / Google "Tables" (typed columns, filters, named table) | G (Tables 2024), M (Excel Tables), At | P1 | none | Google Tables give column types (dropdown, date, people). |
| Themes (sheet colours and fonts) | G, M | P2 | none | |
| Format painter | all | P1 | none | |
| Dark mode for grid ("Dark Document") | O (9.4), M | P2 | none | |

### 2.3 Formulas and calculation

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Formula engine with the 300 most used functions (SUM, IF, VLOOKUP, XLOOKUP, INDEX/MATCH, SUMIFS, COUNTIFS, TEXT, DATE, ROUND …) | all | P0 | none | IronCalc. Check its function list against the top-300 list from Excel usage. |
| Formula autocomplete, argument hints, function help card | all | P0 | none | |
| Formula highlighting of referenced ranges (colour boxes) | all | P0 | none | |
| Error values (#REF!, #DIV/0!, #N/A, #VALUE!, #NAME?) with descriptive error card and "Fix this error" | all (values), M (error cards, Nov 2026), G | P0 (values) / P1 (cards) | none | Excel: hover card explains cause and fix; "Fix this error" asks Copilot. |
| Cross-sheet references (`Sheet2!A1`) | all | P0 | none | |
| Absolute/relative refs, F4 toggle | all | P0 | none | |
| Dynamic arrays and spill (`FILTER`, `SORT`, `UNIQUE`, `SEQUENCE`, `#` spill ref) | M, G (array formulas), O | P1 | none | Check IronCalc spill support. |
| `LAMBDA`, `LET`, named functions, `MAP`/`REDUCE`/`SCAN`/`BYROW`/`BYCOL` | M, G (named functions, LAMBDA) | P2 | none | |
| `GROUPBY`, `PIVOTBY`, `TRIMRANGE`, `REGEX*` functions | M (2024–2025), G (REGEX*) | P2 | none | |
| `IMPORTCSV`, `IMPORTTEXT` (file into dynamic array) | M (Insiders, Jan 2026) | P3 | none | |
| `IMPORTRANGE` (data from another spreadsheet) | G | P1 | client | E2E: the client needs the key of the source sheet. The reader must have access to both. |
| `IMPORTXML`, `IMPORTHTML`, `IMPORTDATA`, `GOOGLEFINANCE`, `GOOGLETRANSLATE`, `IMAGE(url)` | G | P2 | hard | Needs a server fetch. Do it from the client through an anonymous proxy. The proxy sees the URL, not the sheet. Mark as "fetches from the web". |
| Stocks / Geography data types (linked data cards) | M | P3 | hard | Needs a lookup service. |
| Iterative calculation, manual recalc | G, M | P3 | none | |
| Volatile functions: NOW, TODAY, RAND | all | P0 | none | Each client computes. Results can differ by a second. Accept. |
| Goal seek, Solver, scenario manager, what-if data tables | M, O, Z | P3 | none | |
| Python in Excel (`=PY()`) | M | P3 | client | Microsoft runs Python in its cloud. We can run Pyodide (WASM) in the client. A differentiator: local Python without upload. |
| AI function in cell (`=AI()` in Google, `=COPILOT()` in Excel) | G, M (beta 2025) | P1 | client | Each call goes to our model. The cell must cache the result in the doc. Mark the cell as AI. Cost limit per sheet. |
| Formula by example, formula completion | M (2025–2026) | P2 | client | AI. |

### 2.4 Data tools

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Sort range / sort sheet, multi-column sort | all | P0 | none | |
| Filter (auto filter on header) | all | P0 | none | |
| Filter views (personal filter that others do not see) | G | P1 | none | Store per user in awareness or in user settings. |
| Slicers | G, M | P2 | none | |
| Data validation (number range, date, list, custom formula, reject input) | all | P0 (list, number) / P1 (rest) | none | |
| Remove duplicates, trim whitespace, split text to columns | G, M, Z | P1 | none | |
| Data cleanup suggestions | G, Z | P2 | client | AI. |
| Pivot tables (create, rows, columns, values, filters, grouping by date) | all | P1 | none | Must have for v1.x. IronCalc: check. Otherwise compute pivot in TS. |
| Compact pivot layout | G (2026) | P2 | none | |
| Pivot grouping by AI ("group by month") | M (Nov 2026 Insiders) | P2 | client | |
| Explore / "Analyze Data" / quick insights | G, M, Z (Zia) | P2 | client | Our AI. |
| Connected data (BigQuery, Power Query, external DB) | G, M | P3 | hard | Out of scope. |
| Forms that write into a sheet | G (Forms), M (Forms), At, Z | P3 | client | A form answer must be encrypted for the sheet owner (public key). Later. |
| Automations / macros / Apps Script / Office Scripts / VBA | G, M, O (macro recording 9.2), Z | P3 | hard | A script that runs on the server breaks E2E. Client-side scripts only, with a sandbox. |
| Convert pasted text to table with AI | G (April 2026) | P2 | client | |
| "Fill with Gemini" (fill a column from a prompt, with web sources) | G (March 2026) | P1 | client | Our AI, column by column. Show citations per cell. |
| Cell-level web source citations for AI cells | G (2026) | P1 | client | |
| Database-like views: grid, kanban, calendar, gallery, timeline on the same rows | At, N, Co, G (timeline view) | P2 | none | Google Sheets has Timeline view. |
| Linked records between tables | At, N, Co | P3 | none | |

### 2.5 Charts

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Chart types: column, bar, line, area, pie, donut, scatter | all | P0 | none | Our chat `<chart>` renderer can be a base. |
| Combo chart, stacked, 100 % stacked, secondary axis | all | P1 | none | |
| Scatter with several x-series | M, G (July 2026) | P2 | none | |
| Histogram, box plot, waterfall, candlestick, treemap, sunburst, funnel, map/geo chart, gauge, scorecard | G, M (most) | P2 | none | |
| Chart editor side panel (data range, series, axis, legend, labels, colours) | all | P0 | none | |
| Recommended charts / quick chart from selection | G, M | P1 | none | |
| Sparklines (`SPARKLINE()` or sparkline objects) | G, M | P2 | none | |
| Chart export to xlsx as a native chart | M, G | P1 | client | IronCalc does not export charts yet (proposal says charts are lost on import). Build a chart writer. |

### 2.6 Sheets AI (current leaders)

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Build a whole spreadsheet from a prompt (tables, formulas, charts, pivots) | G (2026), M (Agent Mode GA April 2026) | P0 (as part of AI tools) | client | |
| Agent edits with a step list in a side panel | M | P0 | client | Our AI panel shows each tool call. |
| "Show changes" pane, grouped AI change cards | M (Nov 2026) | P1 | client | |
| Explain this formula | M, G, Z | P1 | client | |
| Ask questions about a read-only workbook | M (Nov 2026) | P1 | client | Our AI works with view links too (read tools only). |
| Accounting skills: reconcile, journal entries | M (Frontier, Nov 2026) | P3 | client | |
| Background AI task (keeps working after app close) | M (iOS, Nov 2026) | P3 | hard | Needs the plaintext on a server. With E2E: only on a device of the user that stays on, or by the Agents host (user's own machine). |

---

## 3. Slides (presentations)

### 3.1 Editing

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Fixed 16:9 canvas, 4:3 and custom size | all | P0 | none | |
| Slide sorter (thumbnails pane), drag reorder, duplicate, delete, hide slide | all | P0 | none | |
| Layouts (Title, Title and content, Two columns, Section header, Blank …) | all | P0 | none | |
| Themes (colours, fonts) and theme switch | all | P0 | none | |
| Master slides and layout editing | G, M, O, A, Z | P1 | none | |
| Text boxes with autofit / shrink on overflow | all | P0 | none | |
| Shapes (rectangle, circle, arrows, lines, connectors) | all | P0 | none | Connectors that stay attached: P1. |
| Images: insert, crop, mask to shape, replace image | all | P0 | client | Encrypted blobs. |
| Tables on slides | all | P0 | none | |
| Charts on slides (from data or linked to Sheets) | all | P1 | client | |
| Icons library | M, Cv, Pi, Ga | P1 | none | Lucide icons (MIT). |
| Stock images library | M, Cv, Pi, Ga, G (Gemini images) | P2 | hard | A stock search reveals the query to the provider. Through anonymous proxy. |
| Align, distribute, group, lock, z-order | all | P0 | none | |
| Smart guides and snapping | all | P0 | none | |
| Speaker notes | all | P0 | none | |
| Video and audio on slides | all | P2 | client | Encrypted blobs, large. |
| Diagrams / SmartArt (process, cycle, org chart) | M (SmartArt), G (Gemini diagrams), Cv, Ga | P2 | none | |
| Format painter, eyedropper | M, G (format), Cv | P2 | none | |
| Slide numbers, footer | all | P1 | none | |
| Sections in slide list | M, O, A | P2 | none | |
| Replace fonts across deck | M | P2 | none | |

### 3.2 Animation and presenting

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Present full screen with keyboard control | all | P0 | none | |
| Presenter view (notes, next slide, timer) | all | P0 | none | Second window on desktop. |
| Slide transitions (fade, push, slide) | all | P1 | none | |
| Morph transition / Magic Move | M (Morph), A (Magic Move), Pi | P2 | none | |
| Object animations (appear, fade, fly in, on click / after previous) | all | P1 | none | pptx import loses animations (proposal). |
| Laser pointer, pen and highlighter during show | M, G (laser), A | P2 | none | |
| Remote control from phone | G (old), A, M | P2 | client | Phone and laptop share the doc; use awareness channel. |
| Audience Q&A during presentation | G (old, removed), Pi | P3 | hard | |
| Live captions / subtitles during presentation | G, M | P2 | client | Local speech-to-text. |
| Presenter Coach / Speaker Coach (pace, filler words) | M | P3 | client | |
| Record a presentation with camera bubble (cameo, record video) | M (Recording Studio, Cameo), G (recording 2024), Pi, Cv | P3 | client | |
| Rehearse timings, loop, kiosk mode | M, A | P3 | none | |
| Publish to web / embed player | G, M, Pi, Ga, Cv | P2 | client | Share-link view mode works for this. |
| View analytics (who viewed, how long) | Pi, Ga, Cv, T | P3 | hard | Analytics data is metadata. Opt-in only. Store encrypted for the owner. |

### 3.3 Slides AI and design help

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Generate a full editable deck from a prompt, with outline review first | G (June 2026), M (Copilot), Ga, Pi, T, Cv, A (Sept–Oct 2026), O (AI agent) | P0 (as AI tool) | client | Google: outline first, user approves, then slides. Copy this flow. |
| Generate deck from a document (Docs to Slides) | M (Create from file), G (Drive sources), Ga | P1 | client | Our AI reads the Docs view and writes Slides. Both docs open in the client. |
| Match style of an existing deck / brand | G (2026), M (brand kits), Cv (brand kit) | P2 | client | |
| Designer / "Beautify this slide" / layout suggestions | M (Designer), G (Beautify), Cv, Ga (smart layouts) | P1 | client | AI with `slide_render` check. |
| Generate images on slides | G, M, Cv, Ga, A | P2 | client | The chat app has image generation already. |
| Speaker notes from slides | M, A (Keynote 2026) | P1 | client | |
| Summarize a deck | M, G | P1 | client | |
| Card-based / responsive "doc-like" decks (scroll, not fixed slides) | Ga, T | P3 | none | Gamma's core format. Not our model (fixed canvas). |
| AI comments in slides (write, reply, resolve) | M (2026) | P2 | client | |

---

## 4. Shared: collaboration, comments, history

### 4.1 Live collaboration

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Real-time co-editing (character level) | G, M, P, C, O, Z, N, Q, Co, Cr, Pi, F | P0 | client | Yjs. Encrypted updates. Proton and CryptPad prove it works. |
| Live cursors with name labels (named cursors) | G, M, P, C, O, F | P0 | client | Awareness messages must be encrypted too (Proton encrypts cursor and presence). |
| Live selections in user colour | G, M, P, O | P0 | client | |
| Presence avatars in title bar (who is here now) | G, M, P, C, N, Pi | P0 | client | |
| Click avatar to jump to that user's cursor | G, M | P1 | client | |
| Follow mode (my view follows another user, mainly in Slides and presenting) | M (Loop/Whiteboard), Pi, Figma-like tools | P2 | client | |
| Sheet: show other users' active cell and sheet tab | G, M, O | P0 | client | |
| Slides: show which slide each user is on (avatar on thumbnail) | G, M, Pi | P1 | client | |
| Typing indicator in comments | G | P3 | client | |
| Conflict-free offline merge | G (offline mode), M, F, our Yjs | P0 | none | Yjs. |
| Connection status ("Saving…", "All changes saved", "Offline") | all | P0 | none | |
| Anonymous viewers ("Anonymous Otter") | G | P2 | client | For share links without account. |
| In-doc chat | G (old), C | P3 | client | We have Chuk Chat. Link the doc to a chat instead. |

### 4.2 Comments

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Comments anchored to a text range / cell / slide element | all | P0 | none | Comment threads live in the Yjs doc (or a second encrypted doc). |
| Reply threads, edit, delete | all | P0 | none | |
| Resolve and reopen | all | P0 | none | |
| Comment sidebar with filter (open, resolved, for me) | G, M, O | P0 (list) / P1 (filters) | none | |
| @mentions in comments | G, M, P (partial), N, Co | P0 | client | |
| Assign a comment as a task (action item) | G, M, N | P1 | client | |
| Email or push notification on mention / reply | G, M, N | P1 | hard | The server must not see the comment text. Send "You have a new comment in a doc" only. Content is decrypted in the app. |
| Reactions on comments | G, M | P3 | none | |
| Comment on images and drawings | G, M | P2 | none | |
| AI: summarize comment threads, draft replies, apply requested edits | G (July 2026), M (Copilot 2026) | P1 | client | |
| Comment from a view-only link ("commenter" role) | G, M | P1 | hard | Commenter must write comments but not content. Needs a separate signing key for comments. See 7. |

### 4.3 Version history

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Automatic version history (time list) | all | P0 | client | Encrypted snapshots + updates. |
| Name a version ("Name current version") | G, M (2025), O | P0 | client | |
| Preview an old version with highlighted changes per author | G, M, O | P1 | client | Diff in the client. |
| Restore a version | all | P0 | client | Restore = new update on top (do not delete history). |
| Make a copy from an old version | G, M | P1 | client | |
| Show only named versions filter | G | P1 | none | |
| AI changes shown as their own steps | M (Show Changes), our design | P0 | none | Origin `ai` per tool call. |
| Activity dashboard (who viewed) | G | P3 | hard | Viewer list is metadata. Skip or owner-only, encrypted. |
| Tamper-proof history (no silent rewrite by server or member) | none fully | P0 | client | Proton Docs/Sheets have published integrity attacks (history rewriting, context manipulation, censorship; ACM CCS 2026). Use signed updates, hash chain per author, and snapshot signatures. Make this a selling point. |

---

## 5. AI (cross-app, AI-native 2026)

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| AI side panel with chat about the open doc | G, M, N, Z, O, A, Cv, Co, Cr | P0 | client | The model sees the text through the chat path. State this in UI. |
| Agent edits the doc through tool calls (multi-step, plans, checks) | M (Agent Mode GA 2026), G (2026), N (agents), O (AI agent), Ga | P0 | client | Our `OfficeToolset`. |
| Step list of every tool call in the panel | M | P0 | none | |
| AI edits as suggestions (track changes) by default, accept/reject | M (Copilot with track changes, June 2026), G ("suggested edits only visible to you until you approve") | P0 | none | Our `mode: 'suggest'` for the AI origin. |
| One undo removes one AI step | our design, M (partial) | P0 | none | |
| AI change review: grouped change cards, "why" per change | M (Show Changes, Nov 2026), N ("Review for me" mode, Oct 2026) | P1 | none | |
| Inline AI on selection (rewrite, shorten, expand, tone, fix grammar) | all AI players | P0 | client | |
| Help me write / draft from prompt, from other files as sources | G, M, N, Z, A | P0 | client | Sources = docs the user picks. The client sends their text. |
| Match writing style / match doc format | G (March 2026) | P2 | client | |
| Summarize document, TL;DR at top | all | P0 | client | |
| Ask questions about the doc with citations to paragraphs / cells | G, M, N, Co | P1 | client | Answer links to block ids. Click scrolls to the block. |
| Web research with citations inserted as footnotes | G (Sheets cell citations), N, Gemini Deep Research | P1 | client | Our chat has deep research and search tools. |
| Explain this formula / fix this error | M, G | P1 | client | |
| Generate deck from doc / doc from deck / sheet from doc table | M, G, Ga | P1 | client | Cross-app tool calls. |
| Generate images, diagrams, infographics in the doc | G (July 2026), M, Cv, A | P2 | client | |
| Generate charts from data | G, M, O | P1 | client | |
| AI comments: summarize, reply, resolve | G, M | P1 | client | |
| Render check: AI sees the page or slide as an image | M (agent), our `doc_render`/`slide_render` | P0 (slides) | client | |
| Model picker (several models) | M (Nov 2026: GPT and Claude models), N, Z (bring your own model), O (many providers, local) | P1 | none | Chuk Chat has a model list already. |
| Local / on-device model option | O (local AI), P (Lumo local mode in Mail), F (local LLM plugin, unverified), A (Apple Intelligence) | P2 | none | Strong E2E story: text never leaves the device. |
| Bring your own API key | Z, N (Enterprise alpha), O | P3 | none | |
| No training on user data, zero retention routes | P, F, A, M/G (enterprise) | P0 | none | State it in the UI and the privacy page. |
| Custom agents with triggers (on change, on schedule) | N (Custom Agents), M (agents) | P3 | hard | Scheduled agents need plaintext on a machine. Use the user's Agents host (own machine). |
| Meeting notes into a doc | G (Meet notes), M (Teams), N | P3 | client | |
| Voice prompt to the AI | N (April 2026), G | P2 | client | Chat app has voice input. |
| AI in read-only / view links | M (Nov 2026) | P1 | client | Read tools only. |
| Cost and usage limits per doc | M (credits), N (credits) | P1 | none | Chuk Chat billing. |

---

## 6. File formats (import and export)

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Import .docx | all | P0 | client | pandoc-wasm (GPL: separate WASM tool only) or mammoth.js (BSD) for basic docx. |
| Export .docx | all | P0 | client | docx (npm, MIT) can write docx from TipTap JSON. Less risk than pandoc. |
| Export .pdf | all | P0 | client | Typst. |
| Import/export .odt | G, M, O, C, Z | P2 | client | |
| Export .md, .txt, .html | G, N, O, Cr | P1 | none | |
| Export .epub | G | P3 | client | |
| Import .xlsx, .xls, .csv, .tsv, .ods | all | P0 (xlsx, csv) / P2 (xls, ods) | client | IronCalc for xlsx. SheetJS CE (Apache-2.0) for xls/ods. |
| Export .xlsx, .csv, .pdf | all | P0 (xlsx, csv) / P1 (pdf) | client | |
| Import .pptx | all | P0 | client | pptxtojson. Weakest path (proposal). Test real files. |
| Export .pptx, .pdf | all | P0 | client | pptxgenjs, Typst or canvas to PDF. |
| Export slide as PNG/JPG/SVG | G, M, Cv | P1 | client | |
| Import Google Docs/Sheets/Slides via Google Picker (`drive.file` scope) | M (no), P (Drive import), O | P1 | client | Google exports as docx/xlsx/pptx. Avoid restricted scope (CASA audit cost). |
| Open .docx/.xlsx/.pptx in place and save back in the same format | M, O, C, G ("Office editing mode") | P2 | client | Proton converts to its own model. So do we. Round-trip loss is normal. Warn the user. |
| Keep unknown parts on round trip (do not lose what we cannot show) | M, O | P2 | client | Store the original file as an encrypted attachment. Offer "download original". |
| Import from Notion / Markdown folder | N, Cr | P3 | client | |
| Typst source view and .typ export | none | P3 | none | Unique. Power users. |

---

## 7. Sharing, permissions, security

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Share with people by account (viewer, commenter, editor) | all | P0 | client | Wrap the doc key for each user's public key. |
| Share link: anyone with the link can view / edit | G, M, C, P, F | P0 | client | `#k=` key in fragment. |
| Password-protected link | M (OneDrive), C, P (Drive), Pi | P0 | client | Argon2id wrap (our design). |
| Link expiry date | M, P, C | P1 | client | Server deletes the wrapped key at expiry. The server can enforce it, because it holds only the wrapped key. |
| Revoke access / change link | all | P0 | client | Key rotation: new doc key, re-encrypt snapshot, new links. |
| Commenter role (can comment, cannot edit) | G, M | P1 | hard | Needs a separate comment signing key, and comments in a separate Yjs subdoc the server accepts with that key. |
| Owner transfer | G, M | P2 | client | |
| Request access (button, owner approves) | G, M, A (Sept 2026) | P1 | client | Request carries the requester's public key. Owner app wraps the key. |
| Disable download / copy / print for viewers | G, M | P3 | hard | No real protection when the client has plaintext. UI hint only. |
| Folders, shared drives / team spaces | G, M, C, P, N | P1 | client | Folder key wraps doc keys. |
| Search across all docs (titles and content) | all | P0 (titles) / P1 (content) | client | Server cannot index. Local index (encrypted at rest on device) built from synced docs. Proton and CryptPad search only titles or local data. |
| Starred, recent, shared with me lists | all | P0 | client | Metadata in the user's encrypted settings. |
| Trash with restore (30 days) | all | P0 | none | |
| Templates gallery (CV, letter, invoice, budget, project plan, pitch deck) | all | P1 | none | German templates first (Brief nach DIN 5008, Rechnung). |
| Encrypted file names and metadata | P, C, F, S | P0 | client | Proton encrypts file names. The server sees only sizes and times. |
| Signed updates: each edit proves its author key | C (partial), our design | P0 | client | Fixes the Proton-type integrity attacks. |
| Verified collaborator keys (safety number / key fingerprint) | C (partial), P (address keys) | P2 | client | Stops a malicious server from inserting a fake user key. |
| Audit log for admins | G, M | P3 | hard | Metadata only. |
| DLP, labels, retention policies | G, M | P3 | hard | Server cannot scan. Out of scope for consumers. |
| Self-host option | C, O, F | P3 | none | Blind server is simple. Could be a selling point later. |
| Post-quantum crypto (ML-KEM, ML-DSA) | F (post-quantum claim), C (research 2025) | P3 | client | Plan crypto agility now: version byte in every envelope. |
| 2FA, passkeys for the account | all | P0 | none | Chuk Chat account. |

---

## 8. Mobile and offline

| Feature | Who has it | Priority | E2E impact | Note |
|---|---|---|---|---|
| Full offline editing on desktop and web | G (offline mode, Chrome), M (desktop apps), F | P0 | none | IndexedDB + Yjs. Proton has no documented offline editing (2026 review): our advantage. |
| Offline on mobile (Android, iOS) | G, M, A | P0 | none | Flutter WebView + local store. |
| Make a file "available offline" / keep all offline | G, M | P1 | none | Default: all opened docs stay. |
| Mobile editor for Docs (toolbar above keyboard) | all | P0 | none | |
| Mobile editor for Sheets (cell edit, formula bar, keypad) | all | P0 | none | |
| Mobile Slides: view, present, light edit | all | P0 (view, present) / P1 (edit) | none | |
| Pageless / reflow on phones | G, M (Mobile view), A | P0 | none | |
| Scan document with camera into doc (OCR) | M (Lens), G (Drive scan), A | P2 | client | On-device OCR. |
| Share sheet integration (open docx from other apps) | all | P1 | client | |
| Push notifications for mentions | G, M | P1 | hard | Content-free push. |
| Tablet layout with ribbon | M, G | P1 | none | |
| Desktop app (Linux, Windows, macOS) | M, O, A, C (no), P (Drive app) | P0 | none | Chuk Chat desktop app has it. |
| Background sync after app close | G, M | P2 | none | |

---

## 9. Competitor notes

### 9.1 What the others have that Google and Microsoft do not

- **Notion:** blocks with `/` menu, databases with views (table, board, calendar, timeline, gallery), synced blocks, custom AI agents with triggers and run logs, AI Autofill in database columns, "Review for me" mode (Oct 2026), memory and MCP skills.
- **Coda:** docs that contain live tables with formulas, buttons that run actions, Packs (integrations). One doc = small app.
- **Craft:** very clean block editor, cards and pages inside pages, free AI, good native apps.
- **Quip:** chat next to each document, live Salesforce data inside docs.
- **Airtable:** typed columns, linked records, interfaces, automations.
- **Gamma, Tome:** card-based decks that scroll like a web page, one-prompt generation, built-in analytics. Tome turned to sales use (late 2025, unverified).
- **Pitch:** team workspace for decks, view analytics, strong live collaboration, templates.
- **Canva Docs / Presentations:** large asset library, brand kit, Magic Write, docs that turn into designs.
- **Zoho:** bring-your-own AI model for admins (OpenAI, Gemini, Claude), `//` AI command, readability score, Zia data questions by voice on mobile.
- **OnlyOffice:** best docx/xlsx/pptx fidelity among open products, AI agent with many providers and local models, macro recording, self-host.
- **Apple iWork:** Magic Move, very good typography, Screen View for phone reading (Sept 2026), on-device AI (Apple Intelligence, beta Oct 2026).
- **Fileverse:** accountless docs, local-first (IndexedDB), optional decentralized sync, post-quantum claims.

### 9.2 E2E players: what they leave out, and how they solve it

| Player | What it has | What it leaves out because of E2E | How it solves problems |
|---|---|---|---|
| **Proton Docs / Sheets** (Docs 2024, Sheets Dec 2025) | Live editing, cursors, presence, comments, suggestion mode, "most common" formulas, charts, encrypted file names | No documented offline editing; formatting weaker than Google; no rich integrations; external users must make a Proton account; no in-place docx/xlsx; AI (Lumo) is not inside Docs (unverified) | Encrypts content, keystrokes, cursor and presence. Imports Office files into its own model. **Weak point:** CCS 2026 paper shows history rewriting, context manipulation and censorship attacks that evade detection. |
| **CryptPad** (XWiki) | Rich text, code, sheets/docs/slides via OnlyOffice (Euro-Office, 2026), kanban, forms, whiteboard, calendar, teams | No AI; no server search of content; slow on big instance (rewrite of back end in progress); rich text on old CKEditor 4 (moving to BlockNote) | Key in the URL fragment, every change encrypted in the browser; OnlyOffice runs fully in the client. Crypto agility and post-quantum research. |
| **Skiff Pages** (closed Aug 2024) | E2E docs, collaboration | Everything, after Notion bought it | Lesson: users lost data because the shutdown was poorly communicated. Offer full export at all times. |
| **Fileverse** | Accountless docs and sheets, local storage, IPFS sync | Few office features; no Office fidelity | Local-first; data lives on the device; sync is optional. |
| **Standard Notes / Notesnook** | E2E notes | No real office suite | Not a direct competitor. |

General patterns of E2E players:

1. **Search:** they search titles, or a local index. Nobody does server-side full-text search.
2. **Previews and thumbnails:** generated in the client and stored encrypted.
3. **Notifications:** content-free ("someone commented").
4. **Link previews, web functions, stock images:** left out.
5. **AI:** left out (CryptPad), or a separate product (Proton Lumo). Nobody has a good agent inside an E2E editor. **This is our gap to fill.**
6. **Server-side conversion:** left out. CryptPad runs OnlyOffice in the browser. Proton converts on import.

---

## 10. Must-have for v1 (P0 checklist per package)

Tick each item when it works, has tests, and has a screenshot in
`_scratch/office/<package>/`.

### docs (`@office/docs`)

- [ ] Bold, italic, underline, strikethrough, super/subscript, with Google/Word shortcuts
- [ ] Font family (bundled open fonts), size, text colour, highlight
- [ ] Styles Normal, Title, Subtitle, Heading 1–6
- [ ] Alignment, line spacing, space before/after
- [ ] Bulleted, numbered, multi-level lists; checklist
- [ ] Clear formatting
- [ ] Markdown shortcuts while typing
- [ ] Pages view (A4 default, Letter), margins, orientation, live page breaks
- [ ] Page break
- [ ] Header and footer, page numbers
- [ ] Table of contents with update
- [ ] Document outline pane
- [ ] Horizontal line
- [ ] Images: insert, paste, resize, crop (encrypted blobs)
- [ ] Tables: rows, columns, merge, borders, cell colour
- [ ] Links (Ctrl+K)
- [ ] People mention chip (`@name`)
- [ ] Spell check in the client (German, English)
- [ ] Word and character count in status bar
- [ ] Find and replace
- [ ] Suggestion mode with accept/reject per change
- [ ] Comments anchored to text (with the shared comment model)
- [ ] Print and PDF export via Typst
- [ ] Import .docx, export .docx
- [ ] Mobile editing toolbar and pageless reflow on phones

### sheets (`@office/sheets`)

- [ ] Canvas grid, smooth with 100k rows
- [ ] Several sheets: add, rename, colour, hide, reorder, duplicate
- [ ] Cell edit in cell and formula bar; Excel keyboard model
- [ ] Range and multi-range select; copy, cut, paste, paste special (values, format, transpose)
- [ ] Paste from Excel/Google keeps formats
- [ ] Fill handle with series
- [ ] Insert/delete/resize rows and columns; freeze rows/columns
- [ ] Merge cells
- [ ] Checkbox in cell; dropdown in cell
- [ ] Number formats incl. custom codes; German locale (`1.234,56`, `TT.MM.JJJJ`)
- [ ] Font, fill, borders, alignment, wrap
- [ ] Conditional formatting (single colour rules)
- [ ] Formula engine with top-300 functions; autocomplete and argument hints; range colour boxes
- [ ] Error values; cross-sheet refs; F4 toggles absolute refs
- [ ] Sort, filter
- [ ] Data validation (list, number)
- [ ] Charts: column, bar, line, area, pie, scatter, with chart editor panel
- [ ] Find and replace
- [ ] Other users' active cell and sheet shown
- [ ] Import .xlsx and .csv; export .xlsx and .csv
- [ ] Mobile cell editing with keypad

### slides (`@office/slides`)

- [ ] 16:9 canvas (4:3, custom)
- [ ] Slide sorter: add, duplicate, delete, hide, drag reorder
- [ ] Layouts and themes (colours, fonts)
- [ ] Text boxes with autofit
- [ ] Shapes, lines, arrows
- [ ] Images (encrypted blobs), crop
- [ ] Tables on slides
- [ ] Align, distribute, group, z-order, smart guides and snapping
- [ ] Speaker notes
- [ ] Present full screen; presenter view with notes, next slide, timer
- [ ] Other users shown on slide thumbnails (P1, but cheap: do it with cursors)
- [ ] Import .pptx; export .pptx and .pdf
- [ ] Mobile: view and present

### sync (`@office/sync`, `@office/crypto`, `@office/server`)

- [ ] Real-time co-editing over the blind relay, encrypted Yjs updates
- [ ] Encrypted awareness: cursors, selections, names, presence
- [ ] Offline editing on web, desktop and mobile (IndexedDB), merge on reconnect
- [ ] Connection and save status events
- [ ] Automatic version history (encrypted snapshots + updates)
- [ ] Named versions; restore as a new update on top
- [ ] AI changes kept as separate history steps (origin `ai`)
- [ ] Signed updates (Ed25519) checked by server and by every client
- [ ] Hash chain or snapshot signatures so a server or member cannot rewrite history silently
- [ ] Encrypted blob store for images and attachments
- [ ] Share link with key in fragment (view and edit)
- [ ] Password link (Argon2id wrap)
- [ ] Share with accounts (wrap doc key for user public key)
- [ ] Revoke: key rotation and new links
- [ ] Encrypted titles and metadata; version byte in every envelope (crypto agility)

### app (`@office/app`)

- [ ] Home: document list with recent, starred, shared with me, owned by me
- [ ] New Docs/Sheets/Slides; templates (blank + a few German templates)
- [ ] Title bar: rename, star, move, save status, presence avatars, share button
- [ ] Ribbon (Microsoft 365 layout) that calls editor commands
- [ ] Share dialog: people, roles (viewer, editor), link, password link
- [ ] Comment sidebar: list, reply, resolve, reopen, @mention
- [ ] Version history pane: list, preview, name, restore
- [ ] Search titles (local index; content search is P1)
- [ ] Trash with restore
- [ ] Import (docx, xlsx, csv, pptx) and export menu (docx, xlsx, csv, pptx, pdf)
- [ ] Light and dark theme (shadcn tokens, no glow)
- [ ] German UI text
- [ ] Works the same in web and Flutter WebView; Flutter bridge for keys and file open

### ai (`@office/ai`)

- [ ] AI side panel with chat about the open doc
- [ ] Agent loop with tool calls for Docs, Sheets, Slides (read view with stable ids + write tools)
- [ ] Step list of every tool call in the panel
- [ ] AI edits go into suggestion mode by default (user can switch to direct edit)
- [ ] One undo removes one AI step
- [ ] Inline AI on a selection: rewrite, shorten, expand, tone, fix grammar, translate
- [ ] Draft from prompt; summarize doc
- [ ] Build a sheet from a prompt (tables, formulas, charts)
- [ ] Generate an editable deck from a prompt, outline first, user approves
- [ ] Render check for slides (`slide_render`) and pages (`doc_render`)
- [ ] Tool errors back to the model (`#REF!`, overflow, element off slide)
- [ ] UI states which model sees the text; no training; no retention route

---

## 11. What makes us different (E2E + AI ideas the others do not have)

1. **An agent inside an E2E editor.** Proton keeps AI outside Docs. CryptPad has no AI. Google and Microsoft have agents, but they read your files on their servers. We run the tools in the client. Only the model call sees text, the same as in Chuk Chat, and the store stays blind.
2. **Provable history.** Every update is signed by its author key. Snapshots are signed and chained. The app can show "this history is complete and not changed" and prove who wrote each change. Proton has published attacks on exactly this point (CCS 2026). We can write "We fixed what the researchers found in other E2E suites".
3. **AI edits are always reviewable.** Each AI tool call is one history step, one undo, and by default a suggestion. Microsoft added Copilot track changes only in 2026. We have it from day one. The panel shows "AI changed rows 4 to 9" with a "why" line.
4. **AI that is signed as AI.** AI updates carry the origin `ai` and the user who started them. Readers see which text a model wrote. Useful for schools, law, journalism.
5. **Chat and documents in one app.** "Write the offer from this chat", "Make a deck from this doc", "Put this table into a sheet". Cross-app tool calls without upload to a third party.
6. **Local Python and local data tools.** Run Pyodide in the browser for `=PY()`-like cells. Microsoft runs Python in its cloud; we run it on the device.
7. **Local model option.** For the most private docs, the user picks an on-device model. Text never leaves the device. OnlyOffice and Apple show this works.
8. **Offline-first everywhere, also on mobile.** Proton has no offline editing. We do, with conflict-free merge.
9. **Password links that the server cannot open.** The server stores only a wrapped key. A link can expire, and the server can enforce the expiry without seeing the key.
10. **Content-free notifications.** Push says only "new comment". The text decrypts in the app.
11. **Typst-quality PDF.** Better typography than browser print. Same pages in web, app and PDF. Optional Typst source export for power users.
12. **Private web lookups.** `IMPORTHTML`, link previews and stock images go through an anonymous proxy. The proxy sees a URL, never the document, and never the user identity.
13. **AI citations to blocks and cells.** Every AI answer links to the block id or cell it used. Click to jump. Web sources go in as footnotes.
14. **Agents host for background AI work.** Microsoft runs background tasks in its cloud. We can run long AI jobs on the user's own Agents host (their machine), so plaintext stays with the user.
15. **Always exportable.** One click exports all docs as docx/xlsx/pptx/pdf. This answers the Skiff lesson: users fear lock-in in small E2E products.

---

## 12. Sources

Google:

- New ways to create faster with Gemini in Docs, Sheets, Slides and Drive (March 2026): https://blog.google/products-and-platforms/products/workspace/gemini-workspace-updates-march-2026/
- New Gemini capabilities in Google Docs (April 2026): https://workspaceupdates.googleblog.com/2026/04/new-gemini-capabilities-in-google-docs-help-you-go-from-blank-page-to-brilliance.html
- Gemini-powered comment workflows in Google Docs (July 2026): https://workspaceupdates.googleblog.com/2026/07/streamline-collaboration-in-google-docs-with-Gemini-powered-comment-workflows.html
- Workspace Updates, July 2026 (visuals in Docs, scatter charts with several x-series): https://workspaceupdates.googleblog.com/2026/07/
- Workspace Updates, October 2026: https://workspaceupdates.googleblog.com/2026/10/
- Convert pasted text to Sheets tables with Gemini (April 2026): https://workspaceupdates.googleblog.com/2026/04/paste-and-convert-unformatted-text-into-Google-Sheets-tables-with-Gemini.html
- Expanded language support for Gemini in Sheets (June 2026): https://workspaceupdates.googleblog.com/2026/06/expanded-language-support-for-gemini-in-sheets.html
- Sheets Gemini update with source citations: https://www.androidauthority.com/google-sheets-gemini-update-3729506/
- Create fully native and editable presentations with Gemini in Slides (June 2026): https://workspaceupdates.googleblog.com/2026/06/create-fully-native-and-editable-presentations-with-Gemini-in-Google-Slides.html
- Generate editable slides in Google Slides (April 2026): https://workspaceupdates.googleblog.com/2026/04/enerate-beautiful-and-editable-slides-with-ease-in-Google-Slides.html
- Google Docs product page (smart chips, building blocks, tabs, eSignature): https://workspace.google.com/intl/en_au/products/docs
- Smart canvas announcement: https://workspace.google.com/blog/product-announcements/delivering-new-innovations-in-google-workspace-with-smart-canvas
- Google Docs help center: https://support.google.com/docs/topic/9046002
- What's new in Google Workspace: https://knowledge.workspace.google.com/admin/releases/whats-new

Microsoft:

- What's New in Excel (November 2026): https://techcommunity.microsoft.com/blog/excelblog/whats-new-in-excel-november-2026/4573867
- What's New in Excel (August 2026): https://techcommunity.microsoft.com/blog/excelblog/whats-new-in-excel-august-2026/4527283
- New Excel features January 2026 (IMPORTCSV, IMPORTTEXT): https://www.xda-developers.com/here-are-all-the-new-features-microsoft-added-to-excel-in-january-2026/
- Top Excel and Copilot updates 2026: https://www.excelcampus.com/tips-shortcuts/top-10-excel-copilot-updates-2026/
- What's New in Microsoft 365 Copilot (July 2026): https://techcommunity.microsoft.com/blog/microsoft-copilot-blog/what%E2%80%99s-new-in-microsoft-365-copilot--july-2026/4538332
- What's New in Microsoft 365 Copilot (January 2026): https://techcommunity.microsoft.com/blog/microsoft-copilot-blog/what%E2%80%99s-new-in-microsoft-365-copilot--january-2026/4488916
- Copilot in Word: new capabilities for document workflows (track changes, comments): https://techcommunity.microsoft.com/blog/microsoft-copilot-blog/copilot-in-word-new-capabilities-for-document-workflows/4508974
- Copilot Agent Mode in Word, Excel, PowerPoint explained: https://office-watch.com/2026/copilot-agent-mode-word-excel-powerpoint/
- Microsoft 365 roadmap: https://www.microsoft.com/en-us/microsoft-365/roadmap
- Microsoft 365 Copilot release notes: https://learn.microsoft.com/en-us/microsoft-365/copilot/release-notes
- Explore new features in PowerPoint: https://support.microsoft.com/en-us/powerpoint/explore-new-features-in-powerpoint
- Microsoft Loop: https://en.wikipedia.org/wiki/Microsoft_Loop

E2E competitors:

- Proton Sheets launch: https://proton.me/blog/sheets-proton-drive
- Proton Sheets coverage: https://www.androidauthority.com/proton-sheets-launched-3622419/ and https://www.macrumors.com/2025/12/04/proton-sheets-launches-encrypted-spreadsheet/
- Proton Workspace review 2026 (limits): https://ifeeltech.com/blog/proton-business-suite-review
- Proton Docs vs Google Docs 2026 (offline gap): https://scrib.blog/blog/proton-docs-vs-google-docs
- Integrity attacks on Proton Docs/Sheets (ACM CCS 2026): https://eprint.iacr.org/2026/1994
- Lumo security model: https://proton.me/blog/lumo-security-model
- Lumo writing assistant in Mail: https://proton.me/support/lumo-in-mail-writing-assistant
- CryptPad overview 2025: https://blog.cryptpad.org/2026/02/16/cryptpad-overview-2025/
- CryptPad FOSDEM 2026 slides: https://fosdem.org/2026/events/attachments/3VB7H8-cryptpad_updates_latest_in_private_real-time_collaboration/slides/266661/fosdem-20_1jfa23t.pdf
- Fileverse dDocs: https://ethereum.org/apps/fileverse-ddocs/ and https://fileverse.io/faq
- Skiff shutdown: https://tuta.com/blog/skiff-shutdown and https://en.wikipedia.org/wiki/Skiff_(email_service)

Other competitors:

- OnlyOffice Docs 9.0: https://www.onlyoffice.com/blog/en/2025/06/onlyoffice-docs-9-0-released
- OnlyOffice AI agent: https://onlyoffice.com/blog/2025/08/meet-the-new-ai-agent-for-onlyoffice
- OnlyOffice Docs 9.2: https://onlyoffice.com/blog/2025/12/onlyoffice-docs-9-2
- Notion releases: https://www.notion.com/releases/2026-04-14 and https://www.notion.com/releases/2025-09-18
- Notion agents (TechCrunch): https://techcrunch.com/2025/09/18/notion-launches-agents-for-data-analysis-and-task-automation/
- Zoho Writer AI: https://help.zoho.com/portal/en/kb/writer/getting-started/ai-powered-tools/articles/ai-in-zoho-writer
- AI in Zoho Workplace (bring your own model): https://www.zoho.com/workplace/help/ai-in-zoho-workplace.html
- Craft vs Coda: https://www.craft.do/compare/coda
- Quip vs Coda: https://toolradar.com/compare/quip-vs-coda
- AI presentation tools 2026 (Gamma, Pitch, Tome): https://resources.rework.com/tools/ai-tools/best-ai-presentation-tools-2026 and https://dev.to/pickuma/pitch-vs-tome-vs-beautifulai-ai-presentation-tools-compared-in-2026-mf3
- Apple Creator Studio updates (Sept 2026): https://www.apple.com/newsroom/2026/09/new-updates-coming-to-apple-creator-studio/
- Apple Creator Studio (June 2026): https://www.apple.com/uk/newsroom/2026/06/apple-creator-studio-gets-smarter-faster-and-more-connected/
- Pages, Keynote, Numbers AI features (Oct 2026): https://9to5mac.com/2026/10/22/pages-keynote-numbers-just-added-powerful-new-ai-features/

Classic features (formatting, grid, charts, presenting) come from general
product knowledge of Google Docs Editors and Microsoft 365. Check details
in the vendor help centers when you build a feature.
