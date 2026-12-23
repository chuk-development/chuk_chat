import JSZip from 'jszip'
import mammoth from 'mammoth'
import { EditorState } from '@tiptap/pm/state'
import type { Node as PMNode, Schema } from '@tiptap/pm/model'
import { htmlToDoc } from './markdown'

/**
 * docx import: mammoth (BSD-2) converts the body to HTML. Before that we put
 * markers (⟦…⟧) into word/document.xml for what mammoth drops: comment
 * ranges, page breaks, paragraph alignment, text color, highlight, font and
 * size. After the HTML is parsed into ProseMirror, the markers become real
 * attributes, marks, page break nodes and comment anchors, and are removed.
 */

export interface ImportedComment {
  id: string
  author: string
  date: number
  text: string
  from: number
  to: number
  resolved: boolean
  replies: { author: string; date: number; text: string }[]
}

export interface DocxImportResult {
  doc: PMNode
  comments: ImportedComment[]
  warnings: string[]
}

const HIGHLIGHT: Record<string, string> = {
  yellow: '#ffff00',
  green: '#00ff00',
  cyan: '#00ffff',
  magenta: '#ff00ff',
  blue: '#0000ff',
  red: '#ff0000',
  darkBlue: '#000080',
  darkCyan: '#008080',
  darkGreen: '#008000',
  darkMagenta: '#800080',
  darkRed: '#800000',
  darkYellow: '#808000',
  lightGray: '#c0c0c0',
  darkGray: '#808080',
  black: '#000000',
}

const STYLE_MAP = [
  'u => u',
  'strike => s',
  "p[style-name='Title'] => h1.title:fresh",
  "p[style-name='Subtitle'] => p:fresh",
  "p[style-name='Quote'] => blockquote > p:fresh",
  "p[style-name='Intense Quote'] => blockquote > p:fresh",
  "p[style-name='Quotations'] => blockquote > p:fresh",
  "p[style-name='Code'] => pre:separator('\\n')",
  "p[style-name='Preformatted Text'] => pre:separator('\\n')",
  "p[style-name='Source Code'] => pre:separator('\\n')",
  "p[style-name='Horizontal Line'] => hr",
  "p[style-name='TOC Heading'] => p.od-toc-heading:fresh",
  "p[style-name='Contents Heading'] => p.od-toc-heading:fresh",
  "p[style-name='toc 1'] => p.od-toc-entry:fresh",
  "p[style-name='toc 2'] => p.od-toc-entry:fresh",
  "p[style-name='toc 3'] => p.od-toc-entry:fresh",
  "p[style-name='Contents 1'] => p.od-toc-entry:fresh",
  "p[style-name='Contents 2'] => p.od-toc-entry:fresh",
  "p[style-name='Contents 3'] => p.od-toc-entry:fresh",
]

function xmlUnescape(s: string) {
  return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&')
}

function attr(tag: string, name: string): string | null {
  const m = new RegExp(`${name}="([^"]*)"`).exec(tag)
  return m ? xmlUnescape(m[1]) : null
}

interface Defaults {
  font: string | null
  size: number | null
}

function readDefaults(styles: string | null): Defaults {
  if (!styles) return { font: null, size: null }
  const dd = /<w:docDefaults>([\s\S]*?)<\/w:docDefaults>/.exec(styles)?.[1] ?? ''
  const normal = /<w:style [^>]*w:styleId="Normal"[^>]*>([\s\S]*?)<\/w:style>/.exec(styles)?.[1] ?? ''
  const fontTag = /<w:rFonts [^>]*>/.exec(normal)?.[0] ?? /<w:rFonts [^>]*>/.exec(dd)?.[0] ?? ''
  const sizeTag = /<w:sz [^>]*>/.exec(normal)?.[0] ?? /<w:sz [^>]*>/.exec(dd)?.[0] ?? ''
  return { font: attr(fontTag, 'w:ascii'), size: sizeTag ? Number(attr(sizeTag, 'w:val')) : null }
}

/** Put the markers into document.xml. */
export function markDocumentXml(xml: string, defaults: Defaults): string {
  // 1. Run formatting that mammoth drops.
  xml = xml.replace(/<w:r(?=[\s>])([^>]*)>([\s\S]*?)<\/w:r>/g, (all, attrs: string, inner: string) => {
    const rPr = /<w:rPr>([\s\S]*?)<\/w:rPr>/.exec(inner)?.[1]
    if (!rPr || !/<w:t[\s>]/.test(inner)) return all
    const parts: string[] = []
    const color = /<w:color [^>]*w:val="([0-9A-Fa-f]{6})"/.exec(rPr)?.[1]
    if (color && color.toUpperCase() !== '000000') parts.push(`c=${color}`)
    const hl = /<w:highlight [^>]*w:val="(\w+)"/.exec(rPr)?.[1]
    const shd = /<w:shd [^>]*w:fill="([0-9A-Fa-f]{6})"/.exec(rPr)?.[1]
    if (hl && HIGHLIGHT[hl]) parts.push(`b=${HIGHLIGHT[hl].slice(1)}`)
    else if (shd && shd.toUpperCase() !== 'FFFFFF') parts.push(`b=${shd}`)
    const sz = /<w:sz [^>]*w:val="(\d+)"/.exec(rPr)?.[1]
    if (sz && Number(sz) !== defaults.size) parts.push(`s=${sz}`)
    const font = /<w:rFonts [^>]*w:ascii="([^"]+)"/.exec(rPr)?.[1]
    if (font && font !== defaults.font) parts.push(`f=${font.replace(/[;=⟧]/g, '')}`)
    if (!parts.length) return all
    const ts = [...inner.matchAll(/<w:t(?=[\s>])[^>]*>[\s\S]*?<\/w:t>/g)]
    if (!ts.length) return all
    let out = inner
    const lastT = ts[ts.length - 1][0]
    const firstT = ts[0][0]
    if (ts.length === 1) {
      out = out.replace(firstT, firstT.replace(/>([\s\S]*?)<\/w:t>$/, `>⟦st:${parts.join(';')}⟧$1⟦/st⟧</w:t>`).replace(/<w:t(?=[\s>])[^>]*>/, '<w:t xml:space="preserve">'))
    } else {
      out = out.replace(firstT, firstT.replace(/<w:t(?=[\s>])[^>]*>/, `<w:t xml:space="preserve">⟦st:${parts.join(';')}⟧`))
      const idx = out.lastIndexOf(lastT)
      out = out.slice(0, idx) + lastT.replace(/<\/w:t>$/, '⟦/st⟧</w:t>') + out.slice(idx + lastT.length)
    }
    return `<w:r${attrs}>${out}</w:r>`
  })
  // 2. Paragraph alignment and "page break before".
  xml = xml.replace(/<w:p(?=[\s>])([^>]*)>([\s\S]*?)<\/w:p>/g, (all, attrs: string, inner: string) => {
    const pPr = /<w:pPr>([\s\S]*?)<\/w:pPr>/.exec(inner)
    if (!pPr) return all
    const markers: string[] = []
    const jc = /<w:jc [^>]*w:val="(\w+)"/.exec(pPr[1])?.[1]
    const align = jc === 'center' ? 'center' : jc === 'right' || jc === 'end' ? 'right' : jc === 'both' || jc === 'distribute' ? 'justify' : null
    if (align) markers.push(`⟦al:${align}⟧`)
    if (/<w:pageBreakBefore(?:\s*\/>|\s+w:val="(?:1|true|on)")/.test(pPr[1])) markers.push('⟦pb⟧')
    if (!markers.length) return all
    const run = `<w:r><w:t xml:space="preserve">${markers.join('')}</w:t></w:r>`
    return `<w:p${attrs}>${inner.replace(pPr[0], pPr[0] + run)}</w:p>`
  })
  // 3. Comment ranges and page breaks.
  xml = xml.replace(/<w:commentRangeStart [^>]*w:id="(\d+)"[^>]*\/>/g, '<w:r><w:t xml:space="preserve">⟦cs:$1⟧</w:t></w:r>')
  xml = xml.replace(/<w:commentRangeEnd [^>]*w:id="(\d+)"[^>]*\/>/g, '<w:r><w:t xml:space="preserve">⟦ce:$1⟧</w:t></w:r>')
  xml = xml.replace(/<w:br [^>]*w:type="page"[^>]*\/>/g, '<w:t xml:space="preserve">⟦pb⟧</w:t>')
  return xml
}

interface RawComment {
  id: string
  author: string
  date: number
  text: string
  paraId: string | null
}

export function parseCommentsXml(xml: string | null, extended: string | null) {
  const out: RawComment[] = []
  if (!xml) return { comments: out, parent: new Map<string, string>(), done: new Set<string>() }
  for (const m of xml.matchAll(/<w:comment(?=[\s>])([^>]*)>([\s\S]*?)<\/w:comment>/g)) {
    const tag = m[1]
    const paras = [...m[2].matchAll(/<w:p(?=[\s>])([^>]*)>([\s\S]*?)<\/w:p>/g)]
    const text = paras
      .map((p) => [...p[2].matchAll(/<w:t(?=[\s>])[^>]*>([\s\S]*?)<\/w:t>/g)].map((t) => xmlUnescape(t[1])).join(''))
      .join('\n')
      .trim()
    const lastPara = paras[paras.length - 1]?.[1] ?? ''
    out.push({
      id: attr(tag, 'w:id') ?? String(out.length),
      author: attr(tag, 'w:author') ?? 'Unbekannt',
      date: Date.parse(attr(tag, 'w:date') ?? '') || Date.now(),
      text,
      paraId: attr(lastPara, 'w14:paraId'),
    })
  }
  const parent = new Map<string, string>() // paraId -> parent paraId
  const done = new Set<string>()
  for (const m of (extended ?? '').matchAll(/<w15:commentEx [^>]*\/>/g)) {
    const p = attr(m[0], 'w15:paraId')
    const pp = attr(m[0], 'w15:paraIdParent')
    if (p && pp) parent.set(p, pp)
    if (p && attr(m[0], 'w15:done') === '1') done.add(p)
  }
  return { comments: out, parent, done }
}

/** Footnotes / endnotes from mammoth's HTML become inline footnote nodes; TOC paragraphs become a TOC node. */
function fixMammothHtml(root: HTMLElement, imageWidths: number[]) {
  for (const kind of ['footnote', 'endnote']) {
    const items = root.querySelectorAll(`li[id^="${kind}-"]`)
    const texts = new Map<string, string>()
    items.forEach((li) => {
      li.querySelectorAll(`a[href^="#${kind}-ref-"]`).forEach((a) => a.remove())
      texts.set(li.id, (li.textContent ?? '').trim())
    })
    root.querySelectorAll(`a[href^="#${kind}-"]`).forEach((a) => {
      const id = (a.getAttribute('href') ?? '').slice(1)
      if (!texts.has(id)) return
      const sup = document.createElement('sup')
      sup.setAttribute('data-footnote', '')
      sup.setAttribute('data-text', texts.get(id) ?? '')
      const host = a.parentElement?.tagName === 'SUP' ? a.parentElement : a
      host.replaceWith(sup)
    })
    items.forEach((li) => {
      const ol = li.parentElement
      li.remove()
      if (ol && ol.tagName === 'OL' && !ol.children.length) ol.remove()
    })
  }
  // Comment references and lists (comments come from comments.xml instead).
  root.querySelectorAll('a[href^="#comment-"]').forEach((a) => (a.parentElement?.tagName === 'SUP' ? a.parentElement : a).remove())
  root.querySelectorAll('dl').forEach((dl) => dl.querySelector('dt[id^="comment-"]') && dl.remove())
  root.querySelectorAll('p.od-toc-heading').forEach((h) => {
    let n = h.nextElementSibling
    while (n && n.tagName === 'P' && n.classList.contains('od-toc-entry')) {
      const next = n.nextElementSibling
      n.remove()
      n = next
    }
    const toc = document.createElement('div')
    toc.setAttribute('data-type', 'toc')
    h.replaceWith(toc)
  })
  root.querySelectorAll('p.od-toc-entry').forEach((p) => p.classList.remove('od-toc-entry'))
  root.querySelectorAll('img').forEach((img, i) => {
    if (imageWidths[i]) img.setAttribute('width', String(Math.round(imageWidths[i])))
  })
}

const MARKER_RE = /⟦(\/st|st|cs|ce|pb|al)(?::([^⟧]*))?⟧/g

interface Found {
  pos: number
  len: number
  kind: string
  val: string
}

/** Turn the markers into attributes, marks, page breaks and comment anchors. */
export function applyMarkers(doc: PMNode): { doc: PMNode; comments: Map<string, { from: number; to: number }> } {
  const schema = doc.type.schema
  const found: Found[] = []
  doc.descendants((node, pos) => {
    if (!node.isText) return true
    const t = node.text ?? ''
    for (const m of t.matchAll(MARKER_RE)) found.push({ pos: pos + m.index!, len: m[0].length, kind: m[1], val: m[2] ?? '' })
    return false
  })
  const comments = new Map<string, { from: number; to: number }>()
  if (!found.length) return { doc, comments }
  const state = EditorState.create({ doc })
  const tr = state.tr
  // Delete all markers, last first. Remember where each was.
  const placed: (Found & { step: number })[] = []
  for (const f of [...found].sort((a, b) => b.pos - a.pos)) {
    tr.delete(f.pos, f.pos + f.len)
    placed.push({ ...f, step: tr.steps.length })
  }
  const at = (p: Found & { step: number }, assoc: number) => tr.mapping.slice(p.step).map(p.pos, assoc)
  // Alignment.
  for (const p of placed.filter((x) => x.kind === 'al')) {
    const $p = tr.doc.resolve(at(p, 1))
    const depth = $p.parent.isTextblock ? $p.depth : -1
    if (depth > 0 && 'textAlign' in $p.parent.attrs) tr.setNodeMarkup($p.before(depth), undefined, { ...$p.parent.attrs, textAlign: p.val })
  }
  // Run styles.
  const stack: (Found & { step: number })[] = []
  const sorted = [...placed].sort((a, b) => a.pos - b.pos)
  for (const p of sorted) {
    if (p.kind === 'st') stack.push(p)
    else if (p.kind === '/st') {
      const o = stack.pop()
      if (!o) continue
      const from = at(o, 1)
      const to = at(p, -1)
      if (to <= from) continue
      const kv = Object.fromEntries(o.val.split(';').map((s) => s.split('=') as [string, string]))
      const style: Record<string, string> = {}
      if (kv.c) style.color = '#' + kv.c.toLowerCase()
      if (kv.s) style.fontSize = `${Number(kv.s) / 2}pt`
      if (kv.f) style.fontFamily = kv.f
      if (Object.keys(style).length && schema.marks.textStyle) tr.addMark(from, to, schema.marks.textStyle.create(style))
      if (kv.b && schema.marks.highlight) tr.addMark(from, to, schema.marks.highlight.create({ color: '#' + kv.b.toLowerCase() }))
    }
  }
  // Comment anchors (positions after the remaining steps are mapped below).
  const anchors: { id: string; start?: Found & { step: number }; end?: Found & { step: number } }[] = []
  for (const p of sorted) {
    if (p.kind !== 'cs' && p.kind !== 'ce') continue
    let a = anchors.find((x) => x.id === p.val)
    if (!a) anchors.push((a = { id: p.val }))
    if (p.kind === 'cs') a.start = p
    else a.end = p
  }
  const anchorPos = anchors.map((a) => ({
    id: a.id,
    from: a.start ? at(a.start, 1) : a.end ? at(a.end, -1) : 0,
    to: a.end ? at(a.end, -1) : a.start ? at(a.start, 1) : 0,
    step: tr.steps.length,
  }))
  // Page breaks, last first.
  const breaks = placed.filter((x) => x.kind === 'pb').map((p) => at(p, 1)).sort((a, b) => b - a)
  for (const b of breaks) {
    const pos = b
    const $p = tr.doc.resolve(pos)
    if (!$p.parent.isTextblock) continue
    const pb = schema.nodes.pageBreak.create()
    try {
      if ($p.parent.content.size === 0) tr.replaceWith($p.before(), $p.after(), pb)
      else if ($p.parentOffset === 0) tr.insert($p.before(), pb)
      else if ($p.parentOffset === $p.parent.content.size) tr.insert($p.after(), pb)
      else {
        tr.split(pos)
        tr.insert(pos + 1, pb)
      }
    } catch {
      /* not allowed here (e.g. inside a table): drop the break */
    }
  }
  for (const a of anchorPos) {
    const m = tr.mapping.slice(a.step)
    const from = m.map(a.from, 1)
    const to = m.map(a.to, -1)
    comments.set(a.id, { from: Math.min(from, to), to: Math.max(from, to) })
  }
  return { doc: tr.doc, comments }
}

async function readZip(data: ArrayBuffer | Uint8Array) {
  const zip = await JSZip.loadAsync(data)
  const text = async (p: string) => (zip.file(p) ? await zip.file(p)!.async('string') : null)
  return { zip, text }
}

export async function docxToDoc(data: ArrayBuffer | Uint8Array, schema: Schema): Promise<DocxImportResult> {
  const { zip, text } = await readZip(data)
  const docXml = await text('word/document.xml')
  if (!docXml) throw new Error('Keine gültige docx-Datei (word/document.xml fehlt).')
  const defaults = readDefaults(await text('word/styles.xml'))
  const imageWidths = [...docXml.matchAll(/<w:drawing>[\s\S]*?<wp:extent cx="(\d+)" cy="(\d+)"/g)].map((m) => Number(m[1]) / 9525)
  zip.file('word/document.xml', markDocumentXml(docXml, defaults))
  const marked = await zip.generateAsync({ type: 'uint8array' })
  const input: Record<string, unknown> = { arrayBuffer: marked.buffer.slice(marked.byteOffset, marked.byteOffset + marked.byteLength) }
  // Node (tests) reads `buffer`, the browser build reads `arrayBuffer`.
  if (typeof Buffer !== 'undefined') input.buffer = Buffer.from(marked)
  const result = await mammoth.convertToHtml(input as unknown as { arrayBuffer: ArrayBuffer }, { styleMap: STYLE_MAP, includeDefaultStyleMap: true })
  const root = document.createElement('div')
  root.innerHTML = result.value
  fixMammothHtml(root, imageWidths)
  const parsed = htmlToDoc(root, schema)
  const { doc, comments: anchors } = applyMarkers(parsed)

  const raw = parseCommentsXml(await text('word/comments.xml'), await text('word/commentsExtended.xml'))
  const byPara = new Map(raw.comments.filter((c) => c.paraId).map((c) => [c.paraId!, c]))
  const comments: ImportedComment[] = []
  const byId = new Map<string, ImportedComment>()
  for (const c of raw.comments) {
    const parentPara = c.paraId ? raw.parent.get(c.paraId) : undefined
    const parent = parentPara ? byPara.get(parentPara) : undefined
    if (parent && byId.has(parent.id)) {
      byId.get(parent.id)!.replies.push({ author: c.author, date: c.date, text: c.text })
      continue
    }
    const a = anchors.get(c.id)
    const ic: ImportedComment = {
      id: c.id,
      author: c.author,
      date: c.date,
      text: c.text,
      from: a?.from ?? 1,
      to: a?.to ?? 1,
      resolved: !!(c.paraId && raw.done.has(c.paraId)),
      replies: [],
    }
    byId.set(c.id, ic)
    comments.push(ic)
  }
  return { doc, comments, warnings: result.messages.map((m) => m.message) }
}
