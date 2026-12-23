import JSZip from 'jszip'
import mammoth from 'mammoth'
import { EditorState } from '@tiptap/pm/state'
import type { Node as PMNode, Schema } from '@tiptap/pm/model'
import { htmlToDoc } from './markdown'
import { checkOfficeZip } from '../security/zip'
import { inertBody, sanitizeElement, type SanitizeReport } from '../security/sanitizeHtml'
import { DEFAULT_LIMITS, type Deadline, type ImportLimits } from '../security/limits'
import { normalizePage, type DocSettings, type HFAlign } from '../collab/ydoc'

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
  /** Page setup, header and footer of the (last) section. */
  settings?: Partial<DocSettings>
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

function enc(v: string) {
  return encodeURIComponent(v).replace(/[;=⟧]/g, (c) => '%' + c.charCodeAt(0).toString(16).toUpperCase())
}

/** Put the markers into document.xml. */
export function markDocumentXml(xml: string, defaults: Defaults): string {
  // 0. Tracked changes: w:ins and w:del become our suggestions. mammoth keeps inserted
  //    text and drops deleted text, so deleted runs are turned back into normal runs.
  const marker = (m: string) => `<w:r><w:t xml:space="preserve">${m}</w:t></w:r>`
  xml = xml.replace(/<w:ins\b([^>]*[^/])>([\s\S]*?)<\/w:ins>/g, (_all, attrs: string, inner: string) => {
    if (!/<w:t[\s>]/.test(inner)) return inner
    const meta = `${enc(attr(attrs, 'w:author') ?? 'Unbekannt')};${enc(attr(attrs, 'w:date') ?? '')};${enc(attr(attrs, 'w:id') ?? '')}`
    return marker(`⟦ins:${meta}⟧`) + inner + marker('⟦/ins⟧')
  })
  xml = xml.replace(/<w:del\b([^>]*[^/])>([\s\S]*?)<\/w:del>/g, (_all, attrs: string, inner: string) => {
    if (!/<w:delText[\s>]/.test(inner)) return ''
    const meta = `${enc(attr(attrs, 'w:author') ?? 'Unbekannt')};${enc(attr(attrs, 'w:date') ?? '')};${enc(attr(attrs, 'w:id') ?? '')}`
    const body = inner.replace(/<w:delText\b/g, '<w:t').replace(/<\/w:delText>/g, '</w:t>')
    return marker(`⟦del:${meta}⟧`) + body + marker('⟦/del⟧')
  })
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
    // Indents and spacing (not for list paragraphs: their indent comes from the numbering).
    const pf: string[] = []
    const ind = /<w:ind [^>]*\/?>/.exec(pPr[1])?.[0]
    if (ind && !/<w:numPr>/.test(pPr[1])) {
      const left = Number(attr(ind, 'w:left') ?? attr(ind, 'w:start') ?? 0)
      const first = Number(attr(ind, 'w:firstLine') ?? 0)
      const hang = Number(attr(ind, 'w:hanging') ?? 0)
      if (left > 0) pf.push(`ind=${left}`)
      if (first > 0) pf.push(`fl=${first}`)
      if (hang > 0) pf.push(`fl=${-hang}`)
    }
    const sp = /<w:spacing [^>]*\/?>/.exec(pPr[1])?.[0]
    if (sp) {
      const b = attr(sp, 'w:before')
      const a = attr(sp, 'w:after')
      const line = attr(sp, 'w:line')
      const rule = attr(sp, 'w:lineRule')
      if (b != null) pf.push(`sb=${b}`)
      if (a != null) pf.push(`sa=${a}`)
      if (line != null && (!rule || rule === 'auto')) pf.push(`lh=${line}`)
    }
    const shd = /<w:shd [^>]*w:fill="([0-9A-Fa-f]{6})"/.exec(pPr[1])?.[1]
    if (shd && shd.toUpperCase() !== 'FFFFFF' && shd.toUpperCase() !== 'AUTO') pf.push(`sh=${shd}`)
    if (pf.length) markers.push(`⟦pf:${pf.join(';')}⟧`)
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

const MARKER_RE = /⟦(\/st|st|cs|ce|pb|al|pf|ins|\/ins|del|\/del)(?::([^⟧]*))?⟧/g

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
  // Paragraph indents and spacing.
  for (const p of placed.filter((x) => x.kind === 'pf')) {
    const $p = tr.doc.resolve(at(p, 1))
    if (!$p.parent.isTextblock || !('indent' in $p.parent.attrs)) continue
    const kv = Object.fromEntries(p.val.split(';').map((x) => x.split('=') as [string, string]))
    const attrs: Record<string, unknown> = { ...$p.parent.attrs }
    if (kv.ind) attrs.indent = Math.min(8, Math.max(0, Math.round(Number(kv.ind) / 709)))
    if (kv.fl) attrs.firstLine = Math.round(Number(kv.fl) / 2) / 10
    if (kv.sb) attrs.spaceBefore = Math.round(Number(kv.sb) / 2) / 10
    if (kv.sa) attrs.spaceAfter = Math.round(Number(kv.sa) / 2) / 10
    if (kv.lh) {
      const v = Math.round((Number(kv.lh) / 240) * 100) / 100
      // Word's "single" (240) and its default 1.08 (259) are our normal line height.
      if (v > 1.1 || v < 0.95) attrs.lineHeight = v
    }
    if (kv.sh) attrs.shading = '#' + kv.sh.toLowerCase()
    tr.setNodeMarkup($p.before($p.depth), undefined, attrs)
  }
  // Tracked changes -> suggestion marks.
  const sorted = [...placed].sort((a, b) => a.pos - b.pos)
  for (const kind of ['ins', 'del'] as const) {
    const markType = schema.marks[kind === 'ins' ? 'insertion' : 'deletion']
    if (!markType) continue
    const open: (Found & { step: number })[] = []
    for (const p of sorted) {
      if (p.kind === kind) open.push(p)
      else if (p.kind === '/' + kind) {
        const o = open.pop()
        if (!o) continue
        const from = at(o, 1)
        const to = at(p, -1)
        if (to <= from) continue
        const [author, date, id] = o.val.split(';').map((x) => decodeURIComponent(x ?? ''))
        tr.addMark(from, to, markType.create({ id: `docx-${kind}-${id || o.pos}`, authorId: 'import:' + author, author, color: '#52525b', time: Date.parse(date) || 0, kind: 'user' }))
      }
    }
  }
  // Run styles.
  const stack: (Found & { step: number })[] = []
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

/** Header/footer text: fields PAGE and NUMPAGES become {page} and {pages}. */
export function headerFooterText(xml: string): { text: string; align: HFAlign; watermark: string | null } {
  const paras: string[] = []
  let align: HFAlign = 'left'
  let cur = ''
  let inInstr = ''
  let fieldDepth = 0
  let showResult = true
  const re = /<w:p[\s>]|<w:jc [^>]*w:val="(\w+)"|<w:fldChar [^>]*w:fldCharType="(begin|separate|end)"[^>]*\/>|<w:instrText[^>]*>([^<]*)<\/w:instrText>|<w:t(?:\s[^>]*)?>([^<]*)<\/w:t>|<w:fldSimple [^>]*w:instr="([^"]*)"[^>]*>|<\/w:fldSimple>|<\/w:p>|<w:tab\/>/g
  let simple: string | null = null
  for (const m of xml.matchAll(re)) {
    const t = m[0]
    if (t.startsWith('<w:p') && !t.startsWith('</')) cur = ''
    else if (m[1]) {
      const v = m[1]
      if (v === 'center') align = 'center'
      else if (v === 'right' || v === 'end') align = 'right'
    } else if (m[2] === 'begin') {
      fieldDepth++
      inInstr = ''
      showResult = true
    } else if (m[2] === 'separate') {
      const f = inInstr.trim().split(/\s+/)[0]?.toUpperCase()
      if (f === 'PAGE') cur += '{page}'
      else if (f === 'NUMPAGES' || f === 'SECTIONPAGES') cur += '{pages}'
      else if (f === 'TITLE') cur += '{title}'
      else if (f === 'DATE') cur += '{date}'
      showResult = !['PAGE', 'NUMPAGES', 'SECTIONPAGES', 'TITLE', 'DATE'].includes(f ?? '')
    } else if (m[2] === 'end') {
      fieldDepth = Math.max(0, fieldDepth - 1)
      showResult = true
    } else if (m[3] != null) inInstr += m[3]
    else if (m[4] != null) {
      if (fieldDepth && !showResult) continue
      if (simple) continue
      cur += xmlUnescape(m[4])
    } else if (m[5] != null) {
      const f = m[5].trim().split(/\s+/)[0]?.toUpperCase()
      simple = f === 'PAGE' ? '{page}' : f === 'NUMPAGES' || f === 'SECTIONPAGES' ? '{pages}' : f === 'TITLE' ? '{title}' : null
      if (simple) cur += simple
    } else if (t === '</w:fldSimple>') simple = null
    else if (t === '<w:tab/>') cur += ' '
    else if (t === '</w:p>') {
      if (cur.trim()) paras.push(cur.trim())
      cur = ''
    }
  }
  const wm = /<v:textpath [^>]*string="([^"]*)"/.exec(xml)?.[1]
  return { text: paras.join(' · '), align, watermark: wm ? xmlUnescape(wm) : null }
}

const PAPERS: { size: 'A4' | 'A5' | 'Letter' | 'Legal'; w: number; h: number }[] = [
  { size: 'A4', w: 210, h: 297 },
  { size: 'A5', w: 148, h: 210 },
  { size: 'Letter', w: 215.9, h: 279.4 },
  { size: 'Legal', w: 215.9, h: 355.6 },
]

/** Page setup, header and footer from the last section of the document. */
export async function readSection(docXml: string, text: (p: string) => Promise<string | null>): Promise<Partial<DocSettings>> {
  const all = [...docXml.matchAll(/<w:sectPr[\s>][\s\S]*?<\/w:sectPr>/g)]
  const sect = all[all.length - 1]?.[0]
  if (!sect) return {}
  const out: Partial<DocSettings> = {}
  const pgSz = /<w:pgSz [^>]*\/?>/.exec(sect)?.[0]
  const pgMar = /<w:pgMar [^>]*\/?>/.exec(sect)?.[0]
  const cols = /<w:cols [^>]*\/?>/.exec(sect)?.[0]
  const cm = (tw: string | null) => (tw == null ? null : Math.round((Number(tw) / 1440) * 2.54 * 100) / 100)
  const page: Record<string, unknown> = {}
  if (pgSz) {
    const w = Number(attr(pgSz, 'w:w') ?? 0)
    const h = Number(attr(pgSz, 'w:h') ?? 0)
    const land = attr(pgSz, 'w:orient') === 'landscape' || w > h
    const mmW = ((land ? h : w) / 1440) * 25.4
    const mmH = ((land ? w : h) / 1440) * 25.4
    const best = PAPERS.map((p) => ({ p, d: Math.abs(p.w - mmW) + Math.abs(p.h - mmH) })).sort((a, b) => a.d - b.d)[0]
    if (best && best.d < 12) page.size = best.p.size
    page.orientation = land ? 'landscape' : 'portrait'
  }
  if (pgMar) page.margins = { top: cm(attr(pgMar, 'w:top')) ?? 2.54, right: cm(attr(pgMar, 'w:right')) ?? 2.54, bottom: cm(attr(pgMar, 'w:bottom')) ?? 2.54, left: cm(attr(pgMar, 'w:left')) ?? 2.54 }
  if (cols && Number(attr(cols, 'w:num') ?? 1) > 1) {
    page.columns = Number(attr(cols, 'w:num'))
    page.columnGap = cm(attr(cols, 'w:space')) ?? 1.25
  }
  if (Object.keys(page).length) out.page = normalizePage(page)
  if (/<w:titlePg(\s*\/>|\s+w:val="(1|true|on)")/.test(sect)) out.firstPageDifferent = true
  if (/<w:lnNumType /.test(sect)) out.lineNumbers = true
  const rels = (await text('word/_rels/document.xml.rels')) ?? ''
  const target = (id: string) => {
    const m = new RegExp(`<Relationship [^>]*Id="${id}"[^>]*>`).exec(rels)?.[0]
    const t = m ? attr(m, 'Target') : null
    return t ? 'word/' + t.replace(/^\/?word\//, '').replace(/^\.\//, '') : null
  }
  for (const m of sect.matchAll(/<w:(header|footer)Reference [^>]*\/>/g)) {
    const kind = m[1] as 'header' | 'footer'
    const type = attr(m[0], 'w:type') ?? 'default'
    const id = attr(m[0], 'r:id')
    const file = id ? target(id) : null
    const xml = file ? await text(file) : null
    if (!xml) continue
    const hf = headerFooterText(xml)
    if (hf.watermark && !out.watermark) out.watermark = { text: hf.watermark, color: '#a1a1aa', opacity: 0.35, layout: 'diagonal' }
    if (type === 'first') {
      if (kind === 'header') out.headerFirst = hf.text
      else out.footerFirst = hf.text
    } else if (type === 'default') {
      if (kind === 'header') {
        out.header = hf.text
        out.headerAlign = hf.align
      } else {
        out.footer = hf.text
        out.footerAlign = hf.align
      }
    }
  }
  // A document with a section but no footer has no footer (not our default page numbers).
  if (out.footer == null) out.footer = ''
  return out
}

async function readZip(data: ArrayBuffer | Uint8Array, limits: ImportLimits, deadline?: Deadline) {
  // Zip bomb, DTD and nesting checks before mammoth sees the file (SEC-16).
  const { zip } = await checkOfficeZip(data, JSZip, limits, deadline)
  const text = async (p: string) => (zip.file(p) ? await zip.file(p)!.async('string') : null)
  return { zip, text }
}

export interface DocxImportOptions {
  limits?: ImportLimits
  deadline?: Deadline
}

export async function docxToDoc(data: ArrayBuffer | Uint8Array, schema: Schema, opts: DocxImportOptions = {}): Promise<DocxImportResult> {
  const limits = opts.limits ?? DEFAULT_LIMITS
  const { zip, text } = await readZip(data, limits, opts.deadline)
  const docXml = await text('word/document.xml')
  if (!docXml) throw new Error('Keine gültige docx-Datei (word/document.xml fehlt).')
  const defaults = readDefaults(await text('word/styles.xml'))
  const settings = await readSection(docXml, text)
  const imageWidths = [...docXml.matchAll(/<w:drawing>[\s\S]*?<wp:extent cx="(\d+)" cy="(\d+)"/g)].map((m) => Number(m[1]) / 9525)
  zip.file('word/document.xml', markDocumentXml(docXml, defaults))
  const marked = await zip.generateAsync({ type: 'uint8array' })
  const input: Record<string, unknown> = { arrayBuffer: marked.buffer.slice(marked.byteOffset, marked.byteOffset + marked.byteLength) }
  // Node (tests) reads `buffer`, the browser build reads `arrayBuffer`.
  if (typeof Buffer !== 'undefined') input.buffer = Buffer.from(marked)
  const result = await mammoth.convertToHtml(input as unknown as { arrayBuffer: ArrayBuffer }, { styleMap: STYLE_MAP, includeDefaultStyleMap: true })
  opts.deadline?.checkNow()
  // mammoth's HTML goes into an inert document and is cleaned there (SEC-09).
  const root = inertBody(result.value, { ...limits, maxTextBytes: Math.max(limits.maxTextBytes, limits.zipMaxTotalBytes * 2) })
  fixMammothHtml(root, imageWidths)
  const report: SanitizeReport = { removedElements: 0, removedAttributes: 0, flattened: 0, droppedImages: 0 }
  sanitizeElement(root, { limits, report })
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
  const warnings = result.messages.map((m) => m.message)
  if (report.droppedImages) warnings.push(`${report.droppedImages} Bild${report.droppedImages === 1 ? '' : 'er'} nicht übernommen (zu groß oder ungültig).`)
  if (report.flattened) warnings.push('Zu tief verschachtelter Inhalt wurde als einfacher Text übernommen.')
  return { doc, comments, warnings, settings }
}
