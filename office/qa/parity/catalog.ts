/*
 * Every P0 and P1 feature of docs/notes/proposed/2026-12-23-office-feature-research.md
 * (sections 1 to 8, plus the app checklist of section 10), one row per probe id.
 * weight (1..5): how much a Google Docs / Microsoft 365 user misses it; used to rank gaps.
 */
export type Prio = 'P0' | 'P1'
export interface Feature {
  id: string
  area: string
  sec: string
  name: string
  prio: Prio
  weight: number
}

const f = (id: string, area: string, sec: string, prio: Prio, weight: number, name: string): Feature => ({ id, area, sec, name, prio, weight })

export const AREAS = ['Docs', 'Sheets', 'Slides', 'Collaboration', 'Sharing and security', 'AI', 'Files', 'Mobile and offline', 'App shell'] as const

export const CATALOG: Feature[] = [
  // 1.1
  f('docs.charfmt', 'Docs', '1.1', 'P0', 5, 'Bold, italic, underline, strikethrough, super/subscript with Word/Google shortcuts'),
  f('docs.font', 'Docs', '1.1', 'P0', 5, 'Font family, size, text colour, highlight colour'),
  f('docs.styles', 'Docs', '1.1', 'P0', 5, 'Paragraph styles Normal, Title, Subtitle, Heading 1-6'),
  f('docs.customStyles', 'Docs', '1.1', 'P1', 2, 'Edit and save custom styles ("Update Heading 1 to match")'),
  f('docs.align', 'Docs', '1.1', 'P0', 4, 'Alignment left, center, right, justify'),
  f('docs.spacing', 'Docs', '1.1', 'P0', 4, 'Line spacing, space before and after paragraph'),
  f('docs.indent', 'Docs', '1.1', 'P1', 3, 'Indent, first-line, hanging indent, ruler with tab stops'),
  f('docs.lists', 'Docs', '1.1', 'P0', 5, 'Bulleted, numbered, multi-level list; restart/continue numbering'),
  f('docs.checklist', 'Docs', '1.1', 'P0', 4, 'Checklist with strike-through when done'),
  f('docs.clearfmt', 'Docs', '1.1', 'P0', 3, 'Clear formatting (Strg+Leertaste / Ctrl+\\)'),
  f('docs.painter', 'Docs', '1.1', 'P1', 3, 'Format painter ("Format übertragen")'),
  f('docs.markdown', 'Docs', '1.1', 'P0', 3, 'Markdown shortcuts while typing'),
  f('docs.pasteMd', 'Docs', '1.1', 'P1', 2, 'Paste from Markdown, copy as Markdown, export .md'),
  f('docs.slash', 'Docs', '1.1', 'P1', 2, 'Slash (/) and @ insert menu'),
  // 1.2
  f('docs.pages', 'Docs', '1.2', 'P0', 5, 'Pages view with paper size, margins, orientation, live page breaks'),
  f('docs.pageless', 'Docs', '1.2', 'P1', 2, 'Pageless mode'),
  f('docs.pagebreak', 'Docs', '1.2', 'P0', 4, 'Page break (Strg+Enter)'),
  f('docs.sectionbreak', 'Docs', '1.2', 'P1', 2, 'Section break'),
  f('docs.headerfooter', 'Docs', '1.2', 'P0', 4, 'Headers and footers (basic)'),
  f('docs.headerfooterAdv', 'Docs', '1.2', 'P1', 2, 'Different first page, odd/even headers'),
  f('docs.pagenumbers', 'Docs', '1.2', 'P0', 4, 'Page numbers (start at n)'),
  f('docs.footnotes', 'Docs', '1.2', 'P1', 3, 'Footnotes'),
  f('docs.toc', 'Docs', '1.2', 'P0', 4, 'Table of contents with links and update'),
  f('docs.outline', 'Docs', '1.2', 'P0', 3, 'Document outline pane'),
  f('docs.tabs', 'Docs', '1.2', 'P1', 1, 'Document tabs and sub-tabs'),
  f('docs.hr', 'Docs', '1.2', 'P0', 2, 'Horizontal line'),
  // 1.3
  f('docs.images', 'Docs', '1.3', 'P0', 5, 'Images: upload, paste, drag, resize, crop'),
  f('docs.imageWrap', 'Docs', '1.3', 'P1', 3, 'Image wrap (inline, wrap, break)'),
  f('docs.altText', 'Docs', '1.3', 'P1', 2, 'Image alt text'),
  f('docs.tables', 'Docs', '1.3', 'P0', 5, 'Tables: insert, add/delete rows and columns, merge, borders, cell colour'),
  f('docs.tableAdv', 'Docs', '1.3', 'P1', 2, 'Table header repeat, sort, column width drag'),
  f('docs.links', 'Docs', '1.3', 'P0', 5, 'Links (Strg+K)'),
  f('docs.bookmarks', 'Docs', '1.3', 'P1', 1, 'Bookmarks and links to headings'),
  f('docs.equations', 'Docs', '1.3', 'P1', 2, 'Special characters, equations'),
  f('docs.codeblock', 'Docs', '1.3', 'P1', 1, 'Code block with syntax colours'),
  f('docs.dropdownChip', 'Docs', '1.3', 'P1', 1, 'Dropdown chips'),
  f('docs.dateChip', 'Docs', '1.3', 'P1', 1, 'Date chip (@date)'),
  f('docs.mentionChip', 'Docs', '1.3', 'P0', 3, 'People chip (@name)'),
  f('docs.fileChip', 'Docs', '1.3', 'P1', 1, 'File chip (@file)'),
  f('docs.buildingBlocks', 'Docs', '1.3', 'P1', 1, 'Building blocks (meeting notes, roadmap …)'),
  // 1.4
  f('docs.spell', 'Docs', '1.4', 'P0', 5, 'Spell check with suggestions (German, English)'),
  f('docs.grammar', 'Docs', '1.4', 'P1', 2, 'Grammar check'),
  f('docs.dictionary', 'Docs', '1.4', 'P1', 2, 'Personal dictionary'),
  f('docs.wordcount', 'Docs', '1.4', 'P0', 3, 'Word and character count, live in the status bar'),
  f('docs.find', 'Docs', '1.4', 'P0', 5, 'Find and replace (match case, whole word, regex)'),
  f('docs.translate', 'Docs', '1.4', 'P1', 2, 'Translate document'),
  // 1.5
  f('docs.suggest', 'Docs', '1.5', 'P0', 5, 'Suggestion mode with accept / reject per change'),
  f('docs.acceptAll', 'Docs', '1.5', 'P1', 3, 'Accept all / reject all'),
  // 1.6
  f('docs.print', 'Docs', '1.6', 'P0', 4, 'Print (PDF via Typst)'),
  f('docs.printPreview', 'Docs', '1.6', 'P1', 2, 'Print preview'),
  f('docs.paper', 'Docs', '1.6', 'P0', 3, 'Paper sizes A4, Letter, Legal, A5, custom'),

  // 2.1
  f('sheets.grid100k', 'Sheets', '2.1', 'P0', 4, 'Smooth grid with 100k+ rows'),
  f('sheets.tabs', 'Sheets', '2.1', 'P0', 4, 'Sheets: add, rename, colour, hide, reorder, duplicate'),
  f('sheets.celledit', 'Sheets', '2.1', 'P0', 5, 'Cell edit in cell and in the formula bar'),
  f('sheets.select', 'Sheets', '2.1', 'P0', 5, 'Range, multi-range (Strg+click), row/column select'),
  f('sheets.clipboard', 'Sheets', '2.1', 'P0', 5, 'Copy, cut, paste, paste special (values, format, transpose)'),
  f('sheets.pasteExcel', 'Sheets', '2.1', 'P0', 4, 'Paste from Excel/Google keeps formats'),
  f('sheets.fill', 'Sheets', '2.1', 'P0', 5, 'Fill handle (series)'),
  f('sheets.smartfill', 'Sheets', '2.1', 'P1', 2, 'Flash fill / Smart fill'),
  f('sheets.rowsCols', 'Sheets', '2.1', 'P0', 5, 'Insert/delete rows and columns, resize, auto-fit'),
  f('sheets.freeze', 'Sheets', '2.1', 'P0', 4, 'Freeze rows and columns'),
  f('sheets.hideGroup', 'Sheets', '2.1', 'P1', 3, 'Hide and group rows/columns'),
  f('sheets.keyboard', 'Sheets', '2.1', 'P0', 5, 'Excel keyboard model (Enter, Tab, arrows, Strg+arrows, F2)'),
  f('sheets.find', 'Sheets', '2.1', 'P0', 4, 'Find and replace'),
  f('sheets.names', 'Sheets', '2.1', 'P1', 2, 'Named ranges'),
  f('sheets.protect', 'Sheets', '2.1', 'P1', 2, 'Protected ranges and sheets'),
  f('sheets.merge', 'Sheets', '2.1', 'P0', 4, 'Merge cells'),
  f('sheets.notes', 'Sheets', '2.1', 'P1', 2, 'Cell notes'),
  f('sheets.checkbox', 'Sheets', '2.1', 'P0', 3, 'Checkbox in cell'),
  f('sheets.dropdown', 'Sheets', '2.1', 'P0', 4, 'Dropdown in cell'),
  // 2.2
  f('sheets.numfmt', 'Sheets', '2.2', 'P0', 5, 'Number formats incl. custom codes'),
  f('sheets.locale', 'Sheets', '2.2', 'P0', 5, 'German locale (1.234,56, TT.MM.JJJJ)'),
  f('sheets.cellfmt', 'Sheets', '2.2', 'P0', 5, 'Font, fill, borders, alignment, wrap, rotate'),
  f('sheets.cf', 'Sheets', '2.2', 'P0', 4, 'Conditional formatting: single colour rules'),
  f('sheets.cfAdv', 'Sheets', '2.2', 'P1', 2, 'Colour scale, data bars, icon sets, formula rule'),
  f('sheets.banding', 'Sheets', '2.2', 'P1', 2, 'Alternating colours'),
  f('sheets.tableStyle', 'Sheets', '2.2', 'P1', 3, 'Format as table / Tables'),
  f('sheets.painter', 'Sheets', '2.2', 'P1', 3, 'Format painter'),
  // 2.3
  f('sheets.formulas', 'Sheets', '2.3', 'P0', 5, 'Formula engine, most used functions (German names)'),
  f('sheets.autocomplete', 'Sheets', '2.3', 'P0', 4, 'Formula autocomplete, argument hints'),
  f('sheets.rangeHighlight', 'Sheets', '2.3', 'P0', 3, 'Coloured range references'),
  f('sheets.errors', 'Sheets', '2.3', 'P0', 4, 'Error values'),
  f('sheets.errorCards', 'Sheets', '2.3', 'P1', 2, 'Error cards ("Hilfe zu diesem Fehler")'),
  f('sheets.crossSheet', 'Sheets', '2.3', 'P0', 4, 'Cross-sheet references'),
  f('sheets.f4', 'Sheets', '2.3', 'P0', 3, 'F4 toggles absolute refs'),
  f('sheets.spill', 'Sheets', '2.3', 'P1', 2, 'Dynamic arrays and spill'),
  f('sheets.importrange', 'Sheets', '2.3', 'P1', 1, 'IMPORTRANGE'),
  f('sheets.volatile', 'Sheets', '2.3', 'P0', 2, 'NOW, TODAY, RAND'),
  f('sheets.aiFn', 'Sheets', '2.3', 'P1', 2, 'AI function in a cell (=AI / =COPILOT)'),
  // 2.4
  f('sheets.sort', 'Sheets', '2.4', 'P0', 5, 'Sort range, multi-column sort'),
  f('sheets.filter', 'Sheets', '2.4', 'P0', 5, 'Filter on the header'),
  f('sheets.filterViews', 'Sheets', '2.4', 'P1', 2, 'Personal filter views'),
  f('sheets.validation', 'Sheets', '2.4', 'P0', 3, 'Data validation (list, number, reject)'),
  f('sheets.validationAdv', 'Sheets', '2.4', 'P1', 1, 'Validation: date, text length, custom formula'),
  f('sheets.cleanup', 'Sheets', '2.4', 'P1', 2, 'Remove duplicates, trim, split text to columns'),
  f('sheets.pivot', 'Sheets', '2.4', 'P1', 3, 'Pivot tables'),
  // 2.5
  f('sheets.charts', 'Sheets', '2.5', 'P0', 5, 'Charts: column, bar, line, area, pie, donut, scatter'),
  f('sheets.chartsAdv', 'Sheets', '2.5', 'P1', 2, 'Combo, stacked, secondary axis'),
  f('sheets.chartEditor', 'Sheets', '2.5', 'P0', 4, 'Chart editor panel'),
  f('sheets.recommendedCharts', 'Sheets', '2.5', 'P1', 2, 'Recommended charts'),

  // 3.1
  f('slides.size', 'Slides', '3.1', 'P0', 3, '16:9, 4:3, custom size'),
  f('slides.sorter', 'Slides', '3.1', 'P0', 5, 'Thumbnails: add, duplicate, delete, hide, drag reorder'),
  f('slides.layouts', 'Slides', '3.1', 'P0', 4, 'Layouts'),
  f('slides.themes', 'Slides', '3.1', 'P0', 4, 'Themes and theme switch'),
  f('slides.masters', 'Slides', '3.1', 'P1', 2, 'Master slides and layout editing'),
  f('slides.autofit', 'Slides', '3.1', 'P0', 3, 'Text boxes with autofit'),
  f('slides.shapes', 'Slides', '3.1', 'P0', 4, 'Shapes, lines, arrows (connectors P1)'),
  f('slides.images', 'Slides', '3.1', 'P0', 5, 'Images: insert, crop, replace'),
  f('slides.tables', 'Slides', '3.1', 'P0', 3, 'Tables on slides'),
  f('slides.charts', 'Slides', '3.1', 'P1', 2, 'Charts on slides'),
  f('slides.icons', 'Slides', '3.1', 'P1', 2, 'Icons library'),
  f('slides.arrange', 'Slides', '3.1', 'P0', 4, 'Align, distribute, group, lock, z-order'),
  f('slides.guides', 'Slides', '3.1', 'P0', 3, 'Smart guides and snapping'),
  f('slides.notes', 'Slides', '3.1', 'P0', 4, 'Speaker notes'),
  f('slides.numbers', 'Slides', '3.1', 'P1', 2, 'Slide numbers, footer'),
  // 3.2
  f('slides.present', 'Slides', '3.2', 'P0', 5, 'Present full screen with keyboard'),
  f('slides.presenter', 'Slides', '3.2', 'P0', 4, 'Presenter view (notes, next slide, timer)'),
  f('slides.transitions', 'Slides', '3.2', 'P1', 3, 'Slide transitions'),
  f('slides.animations', 'Slides', '3.2', 'P1', 3, 'Object animations'),

  // 4.1
  f('collab.coedit', 'Collaboration', '4.1', 'P0', 5, 'Real-time co-editing'),
  f('collab.cursors', 'Collaboration', '4.1', 'P0', 4, 'Live cursors with names'),
  f('collab.selections', 'Collaboration', '4.1', 'P0', 3, 'Live selections in user colour'),
  f('collab.avatars', 'Collaboration', '4.1', 'P0', 4, 'Presence avatars in the title bar'),
  f('collab.jump', 'Collaboration', '4.1', 'P1', 2, "Click avatar to jump to that user's cursor"),
  f('collab.sheetCell', 'Collaboration', '4.1', 'P0', 4, "Sheets: other users' active cell and sheet"),
  f('collab.slideAvatars', 'Collaboration', '4.1', 'P1', 2, 'Slides: avatar on the thumbnail'),
  f('collab.offlineMerge', 'Collaboration', '4.1', 'P0', 5, 'Conflict-free offline merge'),
  f('collab.status', 'Collaboration', '4.1', 'P0', 4, 'Connection / save status'),
  f('collab.undoPerUser', 'Collaboration', '2.1', 'P0', 4, 'Undo per user in live collaboration (Docs)'),
  f('collab.sheetUndo', 'Collaboration', '2.1', 'P0', 4, 'Undo per user in live collaboration (Sheets)'),
  // 4.2
  f('comments.anchor', 'Collaboration', '4.2', 'P0', 5, 'Comments anchored to text / cell / element'),
  f('comments.thread', 'Collaboration', '4.2', 'P0', 4, 'Reply threads, edit, delete'),
  f('comments.resolve', 'Collaboration', '4.2', 'P0', 4, 'Resolve and reopen'),
  f('comments.list', 'Collaboration', '4.2', 'P0', 3, 'Comment sidebar (list)'),
  f('comments.filters', 'Collaboration', '4.2', 'P1', 2, 'Comment filters'),
  f('comments.mentions', 'Collaboration', '4.2', 'P0', 4, '@mentions in comments'),
  f('comments.assign', 'Collaboration', '4.2', 'P1', 2, 'Assign a comment as a task'),
  f('comments.notify', 'Collaboration', '4.2', 'P1', 3, 'Notification on mention / reply'),
  // 4.3
  f('history.auto', 'Collaboration', '4.3', 'P0', 4, 'Automatic version history'),
  f('history.name', 'Collaboration', '4.3', 'P0', 3, 'Name a version'),
  f('history.preview', 'Collaboration', '4.3', 'P1', 3, 'Preview an old version with changes per author'),
  f('history.restore', 'Collaboration', '4.3', 'P0', 4, 'Restore a version'),
  f('history.copy', 'Collaboration', '4.3', 'P1', 2, 'Make a copy from an old version'),
  f('history.namedFilter', 'Collaboration', '4.3', 'P1', 1, 'Show only named versions'),
  f('history.tamper', 'Collaboration', '4.3', 'P0', 3, 'Tamper-proof history (visible to the user)'),

  // 5 (+2.6, 3.3)
  f('ai.panel', 'AI', '5', 'P0', 5, 'AI side panel with chat about the open doc'),
  f('ai.agent', 'AI', '5', 'P0', 5, 'Agent edits the doc through tool calls'),
  f('ai.steps', 'AI', '5', 'P0', 4, 'Step list of every tool call'),
  f('ai.suggest', 'AI', '5/1.5', 'P0', 5, 'AI edits as suggestions (track changes) by default'),
  f('ai.undo', 'AI', '5', 'P0', 4, 'One undo removes one AI step'),
  f('ai.review', 'AI', '5/2.6', 'P1', 3, 'Grouped change cards with "why"'),
  f('ai.inline', 'AI', '5', 'P0', 5, 'Inline AI on a selection (rewrite, shorten, tone …)'),
  f('ai.draft', 'AI', '5', 'P0', 4, 'Draft from prompt, other files as sources'),
  f('ai.summarize', 'AI', '5', 'P0', 4, 'Summarize document'),
  f('ai.qa', 'AI', '5', 'P1', 3, 'Answers with citations to paragraphs / cells'),
  f('ai.web', 'AI', '5', 'P1', 2, 'Web research with citations'),
  f('ai.explainFormula', 'AI', '2.6/5', 'P1', 3, 'Explain this formula / fix this error'),
  f('ai.crossApp', 'AI', '5/3.3', 'P1', 2, 'Deck from doc, sheet from doc table'),
  f('ai.charts', 'AI', '5', 'P1', 2, 'Generate charts from data'),
  f('ai.comments', 'AI', '5/4.2', 'P1', 2, 'AI comments: summarize, reply, resolve'),
  f('ai.render', 'AI', '5', 'P0', 3, 'Render check (AI sees the page / slide)'),
  f('ai.models', 'AI', '5', 'P1', 2, 'Model picker'),
  f('ai.privacy', 'AI', '5', 'P0', 3, 'UI states which model sees the text; no training'),
  f('ai.viewLinks', 'AI', '5/2.6', 'P1', 2, 'AI in read-only / view links'),
  f('ai.cost', 'AI', '5', 'P1', 2, 'Cost and usage limits'),
  f('ai.sheetBuild', 'AI', '2.6', 'P0', 4, 'Build a spreadsheet from a prompt'),
  f('ai.fillColumn', 'AI', '2.4', 'P1', 2, 'Fill a column with AI, cell citations'),
  f('ai.deck', 'AI', '3.3', 'P0', 4, 'Generate a deck from a prompt, outline first'),
  f('ai.designer', 'AI', '3.3', 'P1', 2, 'Designer / layout suggestions'),
  f('ai.notesFromSlides', 'AI', '3.3', 'P1', 1, 'Speaker notes from slides'),
  f('ai.summarizeDeck', 'AI', '3.3', 'P1', 1, 'Summarize a deck'),

  // 6
  f('files.docxIn', 'Files', '6', 'P0', 5, 'Import .docx'),
  f('files.docxOut', 'Files', '6', 'P0', 5, 'Export .docx'),
  f('files.pdf', 'Files', '6', 'P0', 5, 'Export .pdf'),
  f('files.mdOut', 'Files', '6', 'P1', 2, 'Export .md, .txt, .html'),
  f('files.xlsxIn', 'Files', '6', 'P0', 5, 'Import .xlsx, .csv'),
  f('files.xlsxOut', 'Files', '6', 'P0', 5, 'Export .xlsx, .csv'),
  f('files.sheetPdf', 'Files', '6', 'P1', 2, 'Export sheet .pdf'),
  f('files.chartXlsx', 'Files', '2.5', 'P1', 2, 'Chart export to xlsx as a native chart'),
  f('files.pptxIn', 'Files', '6', 'P0', 5, 'Import .pptx'),
  f('files.pptxOut', 'Files', '6', 'P0', 5, 'Export .pptx, .pdf'),
  f('files.slidePng', 'Files', '6', 'P1', 2, 'Export slide as PNG/JPG/SVG'),
  f('files.gpicker', 'Files', '6', 'P1', 2, 'Import from Google Drive (Picker)'),

  // 7
  f('share.people', 'Sharing and security', '7', 'P0', 5, 'Share with people (viewer, commenter, editor)'),
  f('share.link', 'Sharing and security', '7', 'P0', 5, 'Share link (view / edit)'),
  f('share.password', 'Sharing and security', '7', 'P0', 4, 'Password-protected link'),
  f('share.expiry', 'Sharing and security', '7', 'P1', 2, 'Link expiry date'),
  f('share.revoke', 'Sharing and security', '7', 'P0', 4, 'Revoke access / change link'),
  f('share.commenter', 'Sharing and security', '7/4.2', 'P1', 3, 'Commenter role'),
  f('share.request', 'Sharing and security', '7', 'P1', 3, 'Request access'),
  f('share.folders', 'Sharing and security', '7', 'P1', 3, 'Folders, shared drives'),
  f('share.searchTitles', 'Sharing and security', '7', 'P0', 4, 'Search titles'),
  f('share.searchContent', 'Sharing and security', '7', 'P1', 3, 'Search document content'),
  f('share.lists', 'Sharing and security', '7', 'P0', 4, 'Starred, recent, shared with me'),
  f('share.trash', 'Sharing and security', '7', 'P0', 3, 'Trash with restore'),
  f('share.templates', 'Sharing and security', '7', 'P1', 2, 'Templates gallery (German first)'),
  f('share.encMeta', 'Sharing and security', '7', 'P0', 4, 'Encrypted file names and metadata'),
  f('share.signed', 'Sharing and security', '7', 'P0', 3, 'Signed updates'),
  f('share.2fa', 'Sharing and security', '7', 'P0', 2, '2FA, passkeys for the account'),

  // 8
  f('mobile.offline', 'Mobile and offline', '8', 'P0', 5, 'Full offline editing on desktop and web'),
  f('mobile.offlineMobile', 'Mobile and offline', '8', 'P0', 4, 'Offline on Android / iOS'),
  f('mobile.availableOffline', 'Mobile and offline', '8', 'P1', 2, 'Make a file available offline'),
  f('mobile.docs', 'Mobile and offline', '8', 'P0', 5, 'Mobile Docs editor (toolbar)'),
  f('mobile.sheets', 'Mobile and offline', '8', 'P0', 5, 'Mobile Sheets editor (cell edit, formula bar, keypad)'),
  f('mobile.slides', 'Mobile and offline', '8', 'P0', 4, 'Mobile Slides: view, present'),
  f('mobile.pageless', 'Mobile and offline', '8', 'P0', 4, 'Reflow on phones'),
  f('mobile.shareSheet', 'Mobile and offline', '8', 'P1', 2, 'Open files from other apps (share sheet)'),
  f('mobile.push', 'Mobile and offline', '8', 'P1', 2, 'Push notifications for mentions'),
  f('mobile.tablet', 'Mobile and offline', '8', 'P1', 3, 'Tablet layout with ribbon'),
  f('mobile.desktopApp', 'Mobile and offline', '8', 'P0', 2, 'Desktop app'),

  // 10 app checklist
  f('app.home', 'App shell', '10', 'P0', 4, 'Home: new document, list, rename in title bar'),
  f('app.themes', 'App shell', '10', 'P0', 2, 'Light and dark theme'),
]

export const BY_ID = new Map(CATALOG.map((c) => [c.id, c]))
