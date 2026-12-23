// Docs: import -> feature checks -> export to every format -> re-import ->
// round trips. Runs the package's conversion layer exactly like
// DocsEditor.importFile / exportFile do (settings, comments, block ids).
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'
import * as Y from 'yjs'
import { EditorState } from '@tiptap/pm/state'
import type { Node as PMNode, Schema } from '@tiptap/pm/model'
import { createPandocInstance } from 'pandoc-wasm/core'
import { exportDoc, importDoc, type ExportContext } from '../../../../packages/docs/src/convert'
import { setPandocLoader } from '../../../../packages/docs/src/convert/odt'
import { setTypstEnv } from '../../../../packages/docs/src/convert/pdf'
import { getDocsSchema, ensureBlockIds } from '../../../../packages/docs/src/extensions'
import { getSettings, setSettings, type DocSettings } from '../../../../packages/docs/src/collab/ydoc'
import { type Manifest, normText, missingWords, OUT, PKG, Recorder, writeOut, SCRATCH } from './record'

const DOCS = join(PKG, 'docs')
export const IMPORT_FORMATS = ['docx', 'odt', 'md', 'html', 'txt']
export const EXPORT_FORMATS = ['docx', 'odt', 'pdf', 'md', 'html', 'txt']

let envReady = false
export function setupDocsEnv() {
  if (envReady) return
  const read = (p: string) => new Uint8Array(readFileSync(join(DOCS, p)))
  const fonts = ['Geist-Regular', 'Geist-Italic', 'Geist-Medium', 'Geist-SemiBold', 'Geist-SemiBoldItalic', 'Geist-Bold', 'Geist-BoldItalic', 'GeistMono-Regular', 'GeistMono-Bold'].map((f) => read(`src/fonts/${f}.ttf`))
  setTypstEnv({
    wasm: async () => read('node_modules/@myriaddreamin/typst-ts-web-compiler/pkg/typst_ts_web_compiler_bg.wasm'),
    fonts: async () => fonts,
    rendererWasm: async () => read('node_modules/@myriaddreamin/typst-ts-renderer/pkg/typst_ts_renderer_bg.wasm'),
  })
  const wasm = readFileSync(join(DOCS, 'node_modules/pandoc-wasm/src/pandoc.wasm'))
  setPandocLoader(async () => (await createPandocInstance(wasm)) as never)
  envReady = true
}

export const schema: Schema = getDocsSchema()

export interface Loaded {
  doc: PMNode
  comments: Awaited<ReturnType<typeof importDoc>>['comments']
  settings: DocSettings
  warnings: string[]
}

/** importFile of the editor, without the editor. */
export async function load(bytes: Uint8Array, format: string): Promise<Loaded> {
  const res = await importDoc(bytes, format, schema)
  let st = EditorState.create({ schema, doc: res.doc })
  const tr = ensureBlockIds(st)
  if (tr) st = st.apply(tr)
  const y = new Y.Doc()
  if (res.settings) setSettings(y, res.settings)
  return { doc: st.doc, comments: res.comments, settings: getSettings(y), warnings: res.warnings }
}

/** exportFile of the editor. */
export async function save(l: Loaded, format: string): Promise<Uint8Array> {
  const s = l.settings
  const ctx: ExportContext = { comments: l.comments.map((c) => ({ ...c })), header: s.header, footer: s.footer, title: s.title, settings: s }
  return exportDoc(l.doc, format, ctx)
}

// ------------------------------------------------------------------ summary

export interface Summary {
  text: string
  headings: string[]
  titles: string[]
  marks: Record<string, string[]>
  fonts: string[]
  sizes: string[]
  colors: string[]
  highlights: string[]
  align: string[]
  paraFormat: string[]
  shading: string[]
  bullets: string[]
  numbered: string[]
  starts: number[]
  tasks: string[]
  tables: string[]
  spans: string[]
  tableHeaders: number
  tableBorders: string[]
  cellFill: string[]
  images: number
  alts: string[]
  wraps: string[]
  footnotes: string[]
  endnotes: string[]
  pageBreaks: number
  toc: number
  links: string[]
  internalLinks: string[]
  bookmarks: string[]
  equations: string[]
  textBoxes: number
  insertions: string[]
  deletions: string[]
  formatChanges: number
  quotes: number
  code: number
  hr: number
  comments: string[]
  replies: string[]
  resolved: string[]
  header: string
  footer: string
  firstPage: string
  page: string
  columns: number
  orientation: string
}

const t = (s: string) => normText(s).slice(0, 60)

export function summarize(l: Loaded): Summary {
  const s: Summary = {
    text: '', headings: [], titles: [], marks: {}, fonts: [], sizes: [], colors: [], highlights: [], align: [], paraFormat: [], shading: [],
    bullets: [], numbered: [], starts: [], tasks: [], tables: [], spans: [], tableHeaders: 0, tableBorders: [], cellFill: [], images: 0, alts: [], wraps: [],
    footnotes: [], endnotes: [], pageBreaks: 0, toc: 0, links: [], internalLinks: [], bookmarks: [], equations: [], textBoxes: 0, insertions: [], deletions: [],
    formatChanges: 0, quotes: 0, code: 0, hr: 0, comments: [], replies: [], resolved: [], header: '', footer: '', firstPage: '', page: '', columns: 1, orientation: '',
  }
  const texts: string[] = []
  const listDepth = (stack: string[]) => stack.length
  const walk = (n: PMNode, lists: string[]) => {
    const name = n.type.name
    const a = n.attrs as Record<string, any>
    if (n.isTextblock) {
      texts.push(n.textContent)
      if (a.textAlign && a.textAlign !== 'left') s.align.push(`${a.textAlign}:${t(n.textContent).slice(0, 20)}`)
      const pf = ['indent', 'firstLine', 'lineHeight', 'spaceBefore', 'spaceAfter'].filter((k) => a[k]).map((k) => `${k}=${a[k]}`)
      if (pf.length) s.paraFormat.push(pf.join(','))
      if (a.shading) s.shading.push(String(a.shading).toLowerCase())
    }
    if (name === 'heading') (a.isTitle ? s.titles : s.headings).push(a.isTitle ? t(n.textContent) : `H${a.level}:${t(n.textContent)}`)
    if (name === 'listItem' && lists.length) {
      const kind = lists[lists.length - 1]
      const first = n.firstChild?.textContent ?? ''
      ;(kind === 'orderedList' ? s.numbered : s.bullets).push(`${listDepth(lists)}:${t(first)}`)
    }
    if (name === 'taskItem') s.tasks.push(`${a.checked ? 'x' : ' '}:${t(n.textContent)}`)
    if (name === 'orderedList' && !lists.length) s.starts.push(Number(a.start ?? 1))
    if (name === 'table') {
      let cols = 0
      n.firstChild?.forEach((c) => (cols += (c.attrs.colspan as number) || 1))
      s.tables.push(`${n.childCount}x${cols}`)
      if (a.borders) s.tableBorders.push(String(a.borders))
    }
    if (name === 'tableCell' || name === 'tableHeader') {
      if (a.colspan > 1 || a.rowspan > 1) s.spans.push(`${a.colspan}x${a.rowspan}:${t(n.textContent)}`)
      if (name === 'tableHeader') s.tableHeaders++
      const bg = a.backgroundColor ?? a.background ?? a.fill ?? a.shading
      if (bg) s.cellFill.push(String(bg).toLowerCase())
    }
    if (name === 'image') {
      s.images++
      if (a.alt) s.alts.push(String(a.alt))
      s.wraps.push(String(a.wrap ?? a.float ?? 'inline'))
    }
    if (name === 'footnote') (a.kind === 'endnote' ? s.endnotes : s.footnotes).push(t(String(a.text ?? n.textContent)))
    if (name === 'pageBreak') s.pageBreaks++
    if (name === 'tableOfContents') s.toc++
    if (name === 'bookmark') s.bookmarks.push(String(a.name || a.id))
    if (name === 'equation') s.equations.push(String(a.latex))
    if (name === 'textBox') s.textBoxes++
    if (name === 'blockquote') s.quotes++
    if (name === 'codeBlock') s.code++
    if (name === 'horizontalRule') s.hr++
    if (n.isText) {
      for (const m of n.marks) {
        const ma = m.attrs as Record<string, any>
        const mn = m.type.name
        if (['bold', 'italic', 'underline', 'strike', 'subscript', 'superscript', 'code'].includes(mn)) (s.marks[mn] ??= []).push(t(n.text!))
        if (mn === 'textStyle') {
          if (ma.fontFamily) s.fonts.push(String(ma.fontFamily).replace(/["']/g, '').split(',')[0].trim())
          if (ma.fontSize) s.sizes.push(String(ma.fontSize))
          if (ma.color) s.colors.push(String(ma.color).toLowerCase())
        }
        if (mn === 'highlight') s.highlights.push(String(ma.color ?? 'yes').toLowerCase())
        if (mn === 'link') (String(ma.href).startsWith('#') ? s.internalLinks : s.links).push(String(ma.href))
        if (mn === 'insertion') s.insertions.push(t(n.text!))
        if (mn === 'deletion') s.deletions.push(t(n.text!))
        if (mn === 'formatChange') s.formatChanges++
      }
    }
    const next = name === 'bulletList' || name === 'orderedList' ? [...lists, name] : lists
    n.forEach((c) => walk(c, next))
  }
  walk(l.doc, [])
  s.text = texts.join('\n') + '\n' + [...s.footnotes, ...s.endnotes].join('\n')
  for (const k of ['fonts', 'sizes', 'colors', 'highlights'] as const) s[k] = [...new Set(s[k])].sort()
  for (const k of Object.keys(s.marks)) s.marks[k] = mergeRuns(s.marks[k])
  s.comments = l.comments.map((c) => `${c.author}:${t(c.text)}`)
  s.replies = l.comments.flatMap((c) => c.replies.map((r) => `${r.author}:${t(r.text)}`))
  s.resolved = l.comments.filter((c) => c.resolved).map((c) => t(c.text))
  const st = l.settings
  s.header = normText(st.header ?? '')
  s.footer = normText(st.footer ?? '')
  s.firstPage = st.firstPageDifferent ? `${normText(st.headerFirst)}|${normText(st.footerFirst)}` : ''
  const m = st.page.margins
  s.page = `${st.page.size} ${st.page.orientation} ${m.top}/${m.right}/${m.bottom}/${m.left}`
  s.columns = st.page.columns
  s.orientation = st.page.orientation
  return s
}

/** Adjacent runs with the same mark are one string after normalisation. */
function mergeRuns(xs: string[]) {
  return xs.filter((x) => x.trim()).map((x) => x.trim())
}

// ------------------------------------------------------------------ features

type Val = unknown
interface Feature {
  id: string
  label: string
  value: (s: Summary) => Val
  /** Expected value for a known source; return pass/partial/fail. */
  impact: number
}

export const FEATURES: Feature[] = [
  { id: 'text', label: 'Text content', value: (s) => s.text, impact: 5 },
  { id: 'headings', label: 'Headings (levels)', value: (s) => s.headings, impact: 4 },
  { id: 'title', label: 'Title / subtitle style', value: (s) => s.titles, impact: 2 },
  { id: 'bold_italic', label: 'Bold, italic, underline, strike', value: (s) => ['bold', 'italic', 'underline', 'strike'].map((k) => `${k}:${(s.marks[k] ?? []).join('|')}`), impact: 4 },
  { id: 'subsup', label: 'Sub/superscript', value: (s) => [...(s.marks.subscript ?? []), ...(s.marks.superscript ?? [])], impact: 2 },
  { id: 'fonts', label: 'Font families and sizes', value: (s) => [...s.fonts, ...s.sizes], impact: 3 },
  { id: 'colors', label: 'Text colour and highlight', value: (s) => [...s.colors, ...s.highlights.map((h) => 'hl' + h)], impact: 3 },
  { id: 'align', label: 'Paragraph alignment', value: (s) => s.align, impact: 3 },
  { id: 'para_format', label: 'Indents, spacing, line height, shading', value: (s) => [...s.paraFormat, ...s.shading], impact: 2 },
  { id: 'bullets', label: 'Bulleted lists (nested)', value: (s) => s.bullets, impact: 4 },
  { id: 'numbered', label: 'Numbered lists (nested)', value: (s) => s.numbered, impact: 4 },
  { id: 'numbering_start', label: 'Numbering restart / start value', value: (s) => s.starts, impact: 3 },
  { id: 'tasks', label: 'Task lists', value: (s) => s.tasks, impact: 2 },
  { id: 'tables', label: 'Tables (rows x columns)', value: (s) => s.tables, impact: 4 },
  { id: 'table_merges', label: 'Merged table cells', value: (s) => s.spans, impact: 3 },
  { id: 'table_style', label: 'Table header row, borders, cell fill', value: (s) => [`th=${s.tableHeaders}`, ...s.tableBorders, ...s.cellFill], impact: 2 },
  { id: 'images', label: 'Images (count)', value: (s) => s.images, impact: 4 },
  { id: 'image_alt', label: 'Image alt text', value: (s) => s.alts, impact: 2 },
  { id: 'image_wrap', label: 'Floating image / text wrap', value: (s) => s.wraps, impact: 2 },
  { id: 'header_footer', label: 'Header and footer text, page fields', value: (s) => [s.header, s.footer], impact: 3 },
  { id: 'first_page', label: 'Different first page header/footer', value: (s) => s.firstPage, impact: 2 },
  { id: 'footnotes', label: 'Footnotes', value: (s) => s.footnotes, impact: 3 },
  { id: 'endnotes', label: 'Endnotes', value: (s) => s.endnotes, impact: 2 },
  { id: 'comments', label: 'Comments', value: (s) => s.comments, impact: 4 },
  { id: 'comment_replies', label: 'Comment replies and resolved state', value: (s) => [...s.replies, ...s.resolved.map((r) => 'resolved:' + r)], impact: 3 },
  { id: 'tracked', label: 'Tracked changes (ins/del)', value: (s) => [...s.insertions.map((x) => '+' + x), ...s.deletions.map((x) => '-' + x)], impact: 4 },
  { id: 'toc', label: 'Table of contents', value: (s) => s.toc, impact: 2 },
  { id: 'page_setup', label: 'Page size, orientation, margins', value: (s) => s.page, impact: 3 },
  { id: 'columns', label: 'Text columns', value: (s) => s.columns, impact: 2 },
  { id: 'page_breaks', label: 'Page breaks', value: (s) => s.pageBreaks, impact: 3 },
  { id: 'links', label: 'External hyperlinks', value: (s) => s.links, impact: 3 },
  { id: 'internal_links', label: 'Internal links and bookmarks', value: (s) => [...s.internalLinks, ...s.bookmarks.map((b) => 'bm:' + b)], impact: 2 },
  { id: 'equations', label: 'Equations', value: (s) => s.equations, impact: 2 },
  { id: 'text_box', label: 'Text boxes', value: (s) => s.textBoxes, impact: 2 },
  { id: 'quote_code', label: 'Quote, code block, rule', value: (s) => [`q=${s.quotes}`, `code=${s.code}`, `hr=${s.hr}`], impact: 2 },
]

// Expected values of the known sources (by corpus file). Each entry: feature -> check.
type Expect = (s: Summary) => [boolean | 'partial', unknown, unknown]
const has = (xs: string[], want: string[]) => {
  const found = want.filter((w) => xs.some((x) => normText(x).toLowerCase().includes(normText(w).toLowerCase())))
  return [found.length === want.length ? true : found.length ? 'partial' : false, want, found.length === want.length ? found : { found, missing: want.filter((w) => !found.includes(w)) }] as [boolean | 'partial', unknown, unknown]
}
const textHas = (want: string[]): Expect => (s) => has([s.text], want).map((v, i) => (i === 2 ? (v as any).missing ?? 'all found' : v)) as [boolean | 'partial', unknown, unknown]

const WORD: Record<string, Record<string, Expect>> = {
  headings: {
    title: (s) => has(s.titles, ['Jahresbericht 2027']),
    headings: (s) => has(s.headings, ['H1:Einleitung', 'H2:Hintergrund', 'H3:Details', 'H4:Tiefer']),
    quote_code: (s) => [s.quotes >= 1, 'blockquote', `quotes=${s.quotes}`],
  },
  styles_fonts: {
    bold_italic: (s) => has(['bold', 'italic', 'underline', 'strike'].map((k) => `${k}:${(s.marks[k] ?? []).join('|')}`), ['bold:Fett', 'italic:Kursiv', 'underline:Unterstrichen', 'strike:Durchgestrichen']),
    subsup: (s) => [(s.marks.subscript ?? []).includes('2') && (s.marks.superscript ?? []).includes('2'), 'H2O sub, x2 sup', s.marks],
    fonts: (s) => has([...s.fonts, ...s.sizes], ['Arial', 'Times New Roman', 'Courier New', '14pt', '10pt']),
    colors: (s) => has([...s.colors, ...s.highlights], ['#ff0000', '#2563eb', '#ffff00']),
    align: (s) => has(s.align, ['center:Zentrierter', 'right:Rechtsb', 'justify:Blocksatz']),
    para_format: (s) => has([...s.paraFormat, ...s.shading], ['lineHeight=2', 'indent', 'firstLine', '#e2efda']),
    small_caps: (s) => [s.text.includes('KAPITÄLCHEN') || s.text.includes('GROSSBUCHSTABEN') || s.text.includes('GROẞBUCHSTABEN') ? true : false, 'caps/small caps shown in capitals', 'plain text, caps flag lost'],
  },
  lists_nested: {
    bullets: (s) => has(s.bullets, ['1:Punkt eins', '2:Unterpunkt eins a', '3:Unter-unterpunkt', '2:Unterpunkt eins b', '1:Punkt zwei']),
    numbered: (s) => has(s.numbered, ['1:Erstens', '2:Erstens a', '3:Erstens a i', '1:Zweitens', '1:Drittens']),
  },
  numbering_restart: {
    numbered: (s) => has(s.numbered, ['1:Liste A eins', '1:Liste B eins', '1:Liste C fünf']),
    numbering_start: (s) => [JSON.stringify(s.starts) === '[1,1,5]', [1, 1, 5], s.starts],
  },
  table_merges: {
    tables: (s) => [s.tables.includes('4x4'), ['4x4'], s.tables],
    table_merges: (s) => has(s.spans, ['1x2:Nord', '3x1:Süd und West']),
    table_style: (s) => [s.tableHeaders >= 4 && s.cellFill.length > 0 ? true : s.tableHeaders >= 4 || s.cellFill.length ? 'partial' : false, 'header row (4 th) + cell fill #d9e2f3/#fff2cc', `th=${s.tableHeaders} fill=${s.cellFill}`],
    caption: textHas(['Tabelle 1: Umsatz je Region']),
  },
  image_inline: {
    images: (s) => [s.images === 1, 1, s.images],
    image_alt: (s) => has(s.alts, ['Blaues Rechteck und oranger Kreis']),
    image_inline_flow: (s) => [/Vor dem Bild\s*nach dem Bild/.test(normText(s.text.replace(/\n/g, ' '))) && !s.text.includes('Vor dem Bild\n'), 'image inside the paragraph "Vor dem Bild [img] nach dem Bild."', s.text.includes('Vor dem Bild\n') ? 'paragraph split around the image' : 'ok'],
  },
  image_floating: {
    images: (s) => [s.images === 1, 1, s.images],
    image_wrap: (s) => [s.wraps.some((w) => w !== 'inline'), 'square wrap, right', s.wraps],
  },
  header_footer: {
    header_footer: (s) => [s.header.includes('Kopfzeile Bericht') && /\{page\}/.test(s.footer) && /\{pages\}/.test(s.footer), 'header "Kopfzeile Bericht", footer "Seite {page} von {pages}"', [s.header, s.footer]],
    first_page: (s) => [s.firstPage.includes('Titelseite Kopf'), 'first page: "Titelseite Kopf" / "Erste Seite {page}"', s.firstPage || 'none'],
    page_breaks: (s) => [s.pageBreaks === 2, 2, s.pageBreaks],
  },
  footnotes_endnotes: {
    footnotes: (s) => has(s.footnotes, ['Erste Fußnote mit Quelle.', 'Zweite Fußnote.']),
    endnotes: (s) => [s.endnotes.some((e) => e.includes('Endnote am Schluss')), 'Endnote am Schluss. (as endnote)', s.endnotes.length ? s.endnotes : s.footnotes.some((f) => f.includes('Endnote')) ? 'became a footnote' : 'missing'],
  },
  comments_replies: {
    comments: (s) => has(s.comments, ['Anna Berg:Bitte Zahl prüfen.', 'Anna Berg:Erledigter Hinweis.']),
    comment_replies: (s) => has([...s.replies, ...s.resolved.map((r) => 'resolved:' + r)], ['Jonas Keller:Geprüft, stimmt.', 'resolved:Erledigter Hinweis.']),
  },
  tracked_changes: {
    tracked: (s) => has([...s.insertions.map((x) => '+' + x), ...s.deletions.map((x) => '-' + x)], ['+am Dienstag', '-am Montag']),
    format_change: (s) => [s.formatChanges > 0, 'w:rPrChange as format suggestion', `formatChange marks=${s.formatChanges}`],
  },
  toc_field: {
    toc: (s) => [s.toc === 1 && !s.text.includes('Kapitel Eins\tl') ? true : s.toc ? 'partial' : false, 'one TOC node, cached entries not duplicated as text', `toc=${s.toc}`],
    headings: (s) => has(s.headings, ['H1:Kapitel Eins', 'H2:Abschnitt 1.1', 'H1:Kapitel Zwei']),
  },
  page_setup: {
    page_setup: (s) => [s.page.startsWith('Letter portrait 2.54/2.54/2.54/2.54'), 'Letter portrait 2.54/2.54/2.54/2.54', s.page],
  },
  sections_orientation: {
    page_setup: (s) => [false, 'section 2 landscape (3 sections: portrait, landscape, portrait)', `one page setup for the whole document: ${s.page}`],
    page_breaks: (s) => [s.pageBreaks >= 2, 'section breaks as page breaks (2)', s.pageBreaks],
  },
  columns: {
    columns: (s) => [s.columns === 2 ? 'partial' : false, 'two columns for the middle section only', `whole document columns=${s.columns}`],
  },
  hyperlinks_bookmarks: {
    links: (s) => has(s.links, ['https://example.org/seite?a=1&b=2', 'mailto:info@example.org']),
    internal_links: (s) => [s.internalLinks.includes('#Ziel') && s.bookmarks.length > 0 ? true : s.internalLinks.includes('#Ziel') ? 'partial' : false, '#Ziel link + bookmark "Ziel"', [...s.internalLinks, ...s.bookmarks.map((b) => 'bm:' + b)]],
  },
  equations: {
    equations: (s) => [s.equations.length >= 2, '2 equations (E=mc^2, a/b + sqrt x)', s.equations],
  },
  text_box: {
    text_box: (s) => [s.textBoxes > 0 ? true : s.text.includes('Text im Kasten') ? 'partial' : false, 'text box node with "Text im Kasten"', s.textBoxes ? `textBox=${s.textBoxes}` : s.text.includes('Text im Kasten') ? 'flattened to a paragraph' : 'lost'],
  },
  emoji_rtl: {
    umlauts: textHas(['ÄÖÜ äöü ß', '€ ©']),
    emoji: textHas(['😀', '🚀', '👍🏽', '👨‍👩‍👧', '🇩🇪']),
    rtl: (s) => [s.text.includes('مرحبا بالعالم') && s.text.includes('שלום עולם') ? 'partial' : false, 'Arabic and Hebrew text with right-to-left paragraph direction', s.text.includes('مرحبا') ? 'text kept, no paragraph direction in the model' : 'text lost'],
    cjk: textHas(['中文 日本語 한국어', 'Ελληνικά', 'Русский']),
  },
  page_breaks: {
    page_breaks: (s) => [s.pageBreaks === 4, 4, s.pageBreaks],
  },
  long_doc: {
    headings: (s) => [s.headings.length === 15, '15 headings', s.headings.length],
  },
}

const PANDOC_RICH: Record<string, Expect> = {
  headings: (s) => has(s.headings, ['Bericht 2027', 'Liste', 'Ende']),
  bold_italic: (s) => has(['bold', 'italic', 'strike'].map((k) => `${k}:${(s.marks[k] ?? []).join('|')}`), ['bold:fett', 'italic:kursiv', 'strike:durchgestrichen']),
  bullets: (s) => has(s.bullets, ['1:eins', '2:zwei a', '3:zwei a i']),
  numbered: (s) => has(s.numbered, ['1:erstens', '2:zweitens a']),
  tables: (s) => [s.tables.includes('3x3'), ['3x3'], s.tables],
  footnotes: (s) => has(s.footnotes, ['Die Quelle der Fußnote.', 'Zweite Fußnote mit Format.']),
  links: (s) => has(s.links, ['https://example.org/pfad?x=1']),
  images: (s) => [s.images >= 1, '>= 1', s.images],
  equations: (s) => [s.equations.length >= 2 ? true : s.text.includes('mc') ? 'partial' : false, '2 equations', s.equations.length ? s.equations : s.text.includes('mc') ? 'equation as plain text' : 'lost'],
  quote_code: (s) => [s.quotes >= 1 && s.code >= 1, 'quote + code block', `q=${s.quotes} code=${s.code}`],
  emoji: textHas(['😀', 'äöü ÄÖÜ ß']),
}
const LO_RICH: Record<string, Expect> = {
  title: (s) => [s.titles.length > 0 || s.headings.some((h) => h.includes('LibreOffice Bericht')) ? true : false, 'title "LibreOffice Bericht"', s.titles],
  headings: (s) => has(s.headings, ['Einleitung', 'Listen', 'Tabelle', 'Notizen']),
  bold_italic: (s) => has(['bold', 'italic', 'underline'].map((k) => `${k}:${(s.marks[k] ?? []).join('|')}`), ['bold:fett', 'italic:kursiv', 'underline:unterstrichen']),
  colors: (s) => has([...s.colors, ...s.highlights], ['#c00000', '#ffff00']),
  bullets: (s) => has(s.bullets, ['1:Punkt eins', '2:Unterpunkt']),
  numbered: (s) => has(s.numbered, ['1:Erstens', '2:Zweitens a']),
  table_merges: (s) => has(s.spans, ['Nord', 'Süd zusammen']),
  footnotes: (s) => has(s.footnotes, ['Fußnotentext aus LibreOffice.']),
  endnotes: (s) => [s.endnotes.length > 0, 'Endnotentext.', s.endnotes.length ? s.endnotes : s.footnotes.some((f) => f.includes('Endnotentext')) ? 'became a footnote' : 'missing'],
  comments: (s) => has(s.comments, ['Bitte prüfen.']),
  comment_replies: (s) => has(s.replies, ['Antwort auf den Kommentar.']),
  tracked: (s) => has([...s.insertions.map((x) => '+' + x), ...s.deletions.map((x) => '-' + x)], ['+am Dienstag', '-am Montag']),
  links: (s) => has(s.links, ['https://example.org/']),
  header_footer: (s) => [s.header.includes('LibreOffice Kopfzeile') && s.footer.includes('{page}'), 'header "LibreOffice Kopfzeile", footer with {page}', [s.header, s.footer]],
  text_box: (s) => [s.textBoxes > 0 ? true : s.text.includes('Text im Rahmen') ? 'partial' : false, 'text frame "Text im Rahmen"', s.textBoxes ? s.textBoxes : s.text.includes('Text im Rahmen') ? 'flattened' : 'lost'],
}

export function expectationsFor(name: string): Record<string, Expect> {
  const m = /^docx_(.+)\.docx$/.exec(name)
  if (m) {
    if (m[1] === 'kitchen_sink') {
      const all: Record<string, Expect> = {}
      for (const [k, v] of Object.entries(WORD)) if (!['sections_orientation', 'columns', 'long_doc', 'page_setup', 'page_breaks', 'header_footer'].includes(k)) for (const [f, e] of Object.entries(v)) all[f] ??= e
      return all
    }
    return WORD[m[1]] ?? {}
  }
  if (name.startsWith('pandoc_rich') || name === 'rich.md') return PANDOC_RICH
  if (name.startsWith('lo_rich')) return LO_RICH
  if (name === 'lo_resaved_kitchen_sink.docx' || name === 'lo_from_word_kitchen_sink.odt') return expectationsFor('docx_kitchen_sink.docx')
  if (name === 'gdocs_export.html')
    return {
      headings: (s) => has([...s.headings, ...s.titles], ['Überschrift Eins', 'Liste', 'Tabelle']),
      bold_italic: (s) => [(s.marks.bold ?? []).includes('fett') && (s.marks.italic ?? []).includes('kursiv') ? true : (s.marks.bold ?? []).length ? 'partial' : false, 'class-styled "fett" bold, "kursiv" italic (CSS classes as Google Docs writes them)', s.marks],
      colors: (s) => has(s.colors, ['#ff0000', '#2563eb']),
      align: (s) => has(s.align, ['center:Zentrierter']),
      numbering_start: (s) => [s.starts.includes(3), 'ol start=3', s.starts],
      table_merges: (s) => has(s.spans, ['2x1:Kopf über zwei', '1x2:A']),
      links: (s) => [s.links.some((l) => l === 'https://example.org/'), 'https://example.org/ (Google redirect unwrapped)', s.links],
      images: (s) => [s.images === 1, 1, s.images],
    }
  return {}
}

/** Reference plain text of a file by pandoc (independent of our importer). */
export function pandocText(file: string, format: string): string | null {
  if (format === 'txt') return null
  const from = format === 'md' ? 'markdown' : format
  try {
    return execFileSync('pandoc', [file, '-f', from, '-t', 'plain', '--wrap=none'], { maxBuffer: 64 << 20 }).toString()
  } catch {
    return null
  }
}

// ------------------------------------------------------------------ comparisons

export function sameValue(a: Val, b: Val): { status: 'pass' | 'partial' | 'fail'; lost?: unknown; added?: unknown } {
  if (JSON.stringify(a) === JSON.stringify(b)) return { status: 'pass' }
  if (typeof a === 'string' && typeof b === 'string') {
    const { missing, total } = missingWords(a, b)
    const extra = missingWords(b, a)
    // Extra words only (alt text or note markers written as text) lose nothing.
    if (!missing.length) return { status: 'pass' }
    const share = total ? 1 - missing.length / total : 1
    return { status: share >= 0.98 && extra.missing.length <= Math.max(3, total * 0.02) ? 'partial' : share >= 0.6 ? 'partial' : 'fail', lost: missing.slice(0, 12), added: extra.missing.slice(0, 12) }
  }
  if (Array.isArray(a) && Array.isArray(b)) {
    const bag = [...b].map((x) => JSON.stringify(x))
    const lost: unknown[] = []
    for (const x of a) {
      const i = bag.indexOf(JSON.stringify(x))
      if (i >= 0) bag.splice(i, 1)
      else lost.push(x)
    }
    if (!lost.length && !bag.length) return { status: 'pass' }
    if (!a.length) return { status: 'partial', added: bag }
    return { status: lost.length < a.length ? 'partial' : 'fail', lost, added: bag.map((x) => JSON.parse(x)) }
  }
  return { status: 'fail', lost: a, added: b }
}

export function isEmptyVal(v: Val) {
  return v === 0 || v === '' || (Array.isArray(v) && (!v.length || v.every((x) => typeof x === 'string' && /^(\w+:|th=0|q=0|code=0|hr=0|)$/.test(x))))
}

/** Features a target format cannot hold by design (package README, "Formats and fidelity"): not tested there. */
const NOT_IN: Record<string, string[]> = {
  md: ['fonts', 'colors', 'align', 'para_format', 'table_style', 'image_wrap', 'header_footer', 'first_page', 'page_setup', 'columns', 'comments', 'comment_replies', 'title', 'subsup', 'text_box', 'endnotes', 'page_breaks'],
  html: ['header_footer', 'first_page', 'page_setup', 'columns', 'comments', 'comment_replies', 'endnotes'],
  txt: FEATURES_ALL_BUT_TEXT(),
}
function FEATURES_ALL_BUT_TEXT() {
  return ['headings', 'title', 'bold_italic', 'subsup', 'fonts', 'colors', 'align', 'para_format', 'numbering_start', 'tables', 'table_merges', 'table_style', 'images', 'image_alt', 'image_wrap', 'header_footer', 'first_page', 'footnotes', 'endnotes', 'comments', 'comment_replies', 'tracked', 'toc', 'page_setup', 'columns', 'page_breaks', 'links', 'internal_links', 'equations', 'text_box', 'quote_code', 'tasks']
}
export const notIn = (fmt: string, feature: string) => (NOT_IN[fmt] ?? []).includes(feature)


// ------------------------------------------------------------------ runner

export interface DocsArtifact { name: string; format: string; source: string; exports: Record<string, string>; roundtrip?: Record<string, string> }

export async function runDocsFile(m: Manifest, rec: Recorder, artifacts: DocsArtifact[]) {
  setupDocsEnv()
  const bytes = new Uint8Array(readFileSync(m.file))
  const name = m.name
  const imp = rec.for(name, m.format, 'import', `import ${name} (${m.format})`)
  let l0: Loaded
  try {
    l0 = await load(bytes, m.format)
  } catch (e) {
    imp.fail('open', String((e as Error).message ?? e), { impact: 5, expected: 'file opens' })
    return
  }
  imp.ok('open', true, 'opens', `${l0.warnings.length} warnings`)
  const s0 = summarize(l0)
  writeOut(`docs/${name}/import.json`, JSON.stringify({ summary: s0, warnings: l0.warnings }, null, 1))

  // Text against pandoc's plain text of the same file.
  const ref = pandocText(m.file, m.format) ?? (m.format === 'txt' ? decodeRef(m.file) : null)
  if (ref !== null) {
    // Unique words; pandoc's own markup in plain text (~~x~~, $$, superscript note numbers) is ignored.
    const clean = (x: string) => x.replace(/~~|\$\$|\[\^?\d+\]/g, ' ').replace(/[¹²³⁰⁴-⁹]+/g, (m, o, str) => (/\w/.test(str[o - 1] ?? '') ? ' ' : m))
    const ours = [s0.text, s0.comments.join('\n'), s0.header, s0.footer, s0.equations.join(' '), s0.alts.join(' ')].join('\n')
    const uniq = (x: string) => [...new Set(normText(clean(x)).toLowerCase().split(/[\s.,;:!?()[\]{}"'|/\\*_#=<>+-]+/).filter((w) => w.length > 1))].join(' ')
    const { missing, total } = missingWords(uniq(ref), uniq(ours))
    imp.share('text', total - missing.length, total, { impact: 5, min: 0.9, missing: missing.slice(0, 15), note: 'distinct words of pandoc -t plain found in our import' })
  }
  // Known features of the source.
  for (const [fid, ex] of Object.entries(expectationsFor(name))) {
    try {
      const [ok, expd, act] = ex(s0)
      imp.ok(fid, ok, expd, act, { impact: FEATURES.find((f) => f.id === fid)?.impact ?? 2 })
    } catch (e) {
      imp.fail(fid, 'check crashed: ' + String(e))
    }
  }

  // Exports and re-import.
  const art: DocsArtifact = { name, format: m.format, source: m.file, exports: {} }
  const reimported: Record<string, Summary> = {}
  for (const fmt of EXPORT_FORMATS) {
    const exp = rec.for(name, fmt, 'export', `import ${name} -> export ${fmt}` + (IMPORT_FORMATS.includes(fmt) ? ' -> import' : ''))
    let out: Uint8Array
    try {
      out = await save(l0, fmt)
    } catch (e) {
      exp.fail('write', String((e as Error).message ?? e), { impact: 5, expected: `${fmt} written` })
      continue
    }
    const p = writeOut(`docs/${name}/export.${fmt}`, out)
    art.exports[fmt] = p
    exp.ok('write', out.length > 0, 'non-empty file', `${out.length} bytes`)
    if (!IMPORT_FORMATS.includes(fmt)) continue
    let l1: Loaded
    try {
      l1 = await load(out, fmt)
    } catch (e) {
      exp.fail('open', `our own ${fmt} does not open: ${String((e as Error).message ?? e)}`, { impact: 5 })
      continue
    }
    const s1 = summarize(l1)
    writeOut(`docs/${name}/export.${fmt}.import.json`, JSON.stringify(s1, null, 1))
    reimported[fmt] = s1
    for (const f of FEATURES) {
      const v0 = f.value(s0)
      if (isEmptyVal(v0) || notIn(fmt, f.id)) continue
      const v1 = f.value(s1)
      const r = sameValue(v0, v1)
      exp.ok(f.id, r.status === 'pass' ? true : r.status, v0, r.status === 'pass' ? v1 : { lost: r.lost, added: r.added }, { impact: f.impact })
    }
  }

  // Round trip in the source's own format (twice): stable and loss-free?
  if (['docx', 'odt', 'md', 'html'].includes(m.format)) {
    const fmt = m.format
    const rt = rec.for(name, fmt, 'roundtrip', `import ${name} -> export ${fmt} -> import -> export ${fmt} -> import`)
    try {
      const s1 = reimported[fmt] ?? summarize(await load(await save(l0, fmt), fmt))
      const l1 = await load(await save(l0, fmt), fmt)
      const out2 = await save(l1, fmt)
      writeOut(`docs/${name}/roundtrip2.${fmt}`, out2)
      const s2 = summarize(await load(out2, fmt))
      for (const f of FEATURES) {
        const v0 = f.value(s0)
        if (isEmptyVal(v0) || notIn(fmt, f.id)) continue
          const v1 = f.value(s1)
        const v2 = f.value(s2)
        const stable = sameValue(v1, v2).status === 'pass'
        const kept = sameValue(v0, v2).status === 'pass'
        rt.ok(f.id, stable && kept ? true : stable ? 'partial' : false, v0, stable ? (kept ? v2 : { stableButLost: sameValue(v0, v2) }) : { round1: v1, round2: v2 }, {
          impact: f.impact,
          note: stable ? (kept ? undefined : 'stable after round 1, but lossy') : 'changes again in round 2 (not stable)',
        })
      }
    } catch (e) {
      rt.fail('roundtrip', String((e as Error).message ?? e), { impact: 4 })
    }
  }
  artifacts.push(art)
}

function decodeRef(file: string): string {
  const b = readFileSync(file)
  if (b[0] === 0xff && b[1] === 0xfe) return new TextDecoder('utf-16le').decode(b)
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(b)
  } catch {
    return new TextDecoder('windows-1252').decode(b)
  }
}

export function saveArtifacts(shard: string, artifacts: DocsArtifact[]) {
  writeOut(`docs-artifacts-${shard}.json`, JSON.stringify(artifacts, null, 1))
}

export { basename, resolve, writeFileSync, SCRATCH, OUT }
