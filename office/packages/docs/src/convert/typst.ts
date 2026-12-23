import type { Mark, Node as PMNode } from '@tiptap/pm/model'
import { decodeDataUrl } from './image'
import { cssColorToHex, cssSizeToPt, firstFamily } from './css'
import { DEFAULT_FOOTER } from '../collab/ydoc'

/**
 * ProseMirror JSON -> Typst markup. Typst sets the pages (page breaks,
 * header, footer, page numbers, footnotes); the PDF comes from Typst.
 */

export interface TypstOptions {
  header?: string
  footer?: string
  title?: string
}

export interface TypstSource {
  source: string
  files: Record<string, Uint8Array>
}

/** Escape text for Typst markup mode. Every markup symbol gets a backslash. */
export function escapeTypst(text: string): string {
  return text.replace(/[\\#$*_`<>@[\]~=\-+/"'.]/g, (c) => '\\' + c)
}

export function typstString(s: string): string {
  return '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\n/g, '\\n') + '"'
}

function rgb(hex: string | undefined) {
  return hex ? `rgb("#${hex}")` : 'black'
}

const MARK_ORDER = ['link', 'insertion', 'deletion', 'textStyle', 'highlight', 'bold', 'italic', 'underline', 'strike', 'subscript', 'superscript']

function wrap(content: string, m: Mark): string {
  switch (m.type.name) {
    case 'bold':
      return `#strong[${content}];`
    case 'italic':
      return `#emph[${content}];`
    case 'underline':
      return `#underline[${content}];`
    case 'strike':
      return `#strike[${content}];`
    case 'subscript':
      return `#sub[${content}];`
    case 'superscript':
      return `#super[${content}];`
    case 'highlight':
      return `#highlight(fill: ${rgb(cssColorToHex(m.attrs.color) ?? 'FFF59D')})[${content}];`
    case 'link':
      return `#link(${typstString(String(m.attrs.href ?? ''))})[${content}];`
    case 'insertion':
      return `#underline(stroke: rgb("#16a34a"))[#text(fill: rgb("#15803d"))[${content}]];`
    case 'deletion':
      return `#strike(stroke: rgb("#dc2626"))[#text(fill: rgb("#dc2626"))[${content}]];`
    case 'textStyle': {
      const args: string[] = []
      const c = cssColorToHex(m.attrs.color)
      if (c) args.push(`fill: ${rgb(c)}`)
      const pt = cssSizeToPt(m.attrs.fontSize)
      if (pt) args.push(`size: ${pt}pt`)
      const f = firstFamily(m.attrs.fontFamily)
      if (f) args.push(`font: (${typstString(f)}, "Geist")`)
      return args.length ? `#text(${args.join(', ')})[${content}];` : content
    }
    default:
      return content
  }
}

interface Ctx {
  files: Record<string, Uint8Array>
  images: number
}

function inline(node: PMNode, ctx: Ctx): string {
  let out = ''
  node.forEach((child) => {
    let s: string
    if (child.isText) {
      const code = child.marks.some((m) => m.type.name === 'code')
      s = code ? `#raw(${typstString(child.text ?? '')});` : escapeTypst(child.text ?? '')
    } else if (child.type.name === 'hardBreak') s = '#linebreak();'
    else if (child.type.name === 'footnote') s = `#footnote[${escapeTypst(String(child.attrs.text ?? ''))}];`
    else if (child.type.name === 'image') s = imageCall(child, ctx)
    else s = escapeTypst(child.textContent)
    const marks = [...child.marks].filter((m) => m.type.name !== 'code').sort((a, b) => MARK_ORDER.indexOf(b.type.name) - MARK_ORDER.indexOf(a.type.name))
    for (const m of marks) s = wrap(s, m)
    out += s
  })
  return out
}

function imageCall(node: PMNode, ctx: Ctx): string {
  const img = decodeDataUrl(String(node.attrs.src ?? ''))
  if (!img) return `[${escapeTypst('Bild' + (node.attrs.alt ? ': ' + node.attrs.alt : ''))}]`
  const name = `img-${++ctx.images}.${img.ext === 'jpg' ? 'jpg' : img.ext}`
  ctx.files[name] = img.bytes
  const w = Math.min(((node.attrs.width as number | null) ?? img.width) * 0.75, 451.5)
  return `#image(${typstString(name)}, width: ${w.toFixed(1)}pt)`
}

function paragraph(node: PMNode, ctx: Ctx, body: string): string {
  const a = node.attrs
  let s = body || '#v(0.6em)'
  if (a.lineHeight) s = `#[#set par(leading: ${(0.65 * a.lineHeight).toFixed(2)}em); ${s}]`
  if (a.textAlign && a.textAlign !== 'left') s = `#align(${a.textAlign === 'justify' ? 'left' : a.textAlign})[${a.textAlign === 'justify' ? '#set par(justify: true); ' : ''}${s}]`
  if (a.indent) s = `#pad(left: ${(a.indent * 1.25).toFixed(2)}cm)[${s}]`
  if (a.spaceBefore != null) s = `#v(${a.spaceBefore}pt)\n${s}`
  if (a.spaceAfter != null) s = `${s}\n#v(${a.spaceAfter}pt)`
  void ctx
  return s
}

function listCall(node: PMNode, ctx: Ctx): string {
  const name = node.type.name
  const items: string[] = []
  node.forEach((item) => {
    const parts: string[] = []
    item.forEach((c) => parts.push(block(c, ctx)))
    let body = parts.join('\n\n')
    if (name === 'taskList') {
      const box = `#box(width: 0.75em, height: 0.75em, stroke: 0.6pt + rgb("#3f3f46"), baseline: 0.08em${item.attrs.checked ? ', fill: rgb("#18181b")' : ''})#h(0.4em)`
      body = box + body
    }
    items.push(`[${body}]`)
  })
  if (name === 'orderedList') return `#enum(tight: true, start: ${node.attrs.start ?? 1}, ${items.join(', ')})`
  if (name === 'taskList') return `#list(tight: true, marker: [], ${items.join(', ')})`
  return `#list(tight: true, ${items.join(', ')})`
}

function tableCall(node: PMNode, ctx: Ctx): string {
  let cols = 0
  node.firstChild?.forEach((c) => (cols += c.attrs.colspan ?? 1))
  cols = Math.max(1, cols)
  const rows: string[] = []
  let headerRow = false
  node.forEach((row, _o, ri) => {
    const cells: string[] = []
    let allHeader = true
    row.forEach((cell) => {
      if (cell.type.name !== 'tableHeader') allHeader = false
      const inner: string[] = []
      cell.forEach((b) => inner.push(block(b, ctx)))
      const content = `[${inner.join('\n\n')}]`
      const cs = cell.attrs.colspan ?? 1
      const rs = cell.attrs.rowspan ?? 1
      cells.push(cs > 1 || rs > 1 ? `table.cell(${cs > 1 ? `colspan: ${cs}` : ''}${cs > 1 && rs > 1 ? ', ' : ''}${rs > 1 ? `rowspan: ${rs}` : ''})${content}` : content)
    })
    if (ri === 0 && allHeader) {
      headerRow = true
      rows.push(`table.header(${cells.map((c) => (c.startsWith('[') ? `[#strong${c}]` : c)).join(', ')})`)
    } else rows.push(cells.join(', '))
  })
  return `#table(columns: (${Array(cols).fill('1fr').join(', ')},), ${headerRow ? 'fill: (_, y) => if y == 0 { rgb("#f4f4f5") }, ' : ''}${rows.join(',\n  ')})`
}

function block(node: PMNode, ctx: Ctx): string {
  switch (node.type.name) {
    case 'paragraph':
      return paragraph(node, ctx, inline(node, ctx))
    case 'heading':
      if (node.attrs.isTitle) return paragraph(node, ctx, `#text(size: 20pt, weight: "semibold")[${inline(node, ctx)}]`)
      return paragraph(node, ctx, `#heading(level: ${node.attrs.level})[${inline(node, ctx)}]`)
    case 'blockquote': {
      const inner: string[] = []
      node.forEach((c) => inner.push(block(c, ctx)))
      return `#block(stroke: (left: 2pt + rgb("#e4e4e7")), inset: (left: 12pt, y: 3pt))[#set text(fill: rgb("#52525b")); ${inner.join('\n\n')}]`
    }
    case 'codeBlock':
      return `#raw(block: true${node.attrs.language ? `, lang: ${typstString(node.attrs.language)}` : ''}, ${typstString(node.textContent)})`
    case 'bulletList':
    case 'orderedList':
    case 'taskList':
      return listCall(node, ctx)
    case 'table':
      return tableCall(node, ctx)
    case 'image':
      return imageCall(node, ctx)
    case 'horizontalRule':
      return '#line(length: 100%, stroke: 0.5pt + rgb("#d4d4d8"))'
    case 'pageBreak':
      return '#pagebreak()'
    case 'tableOfContents':
      return '#outline(title: [Inhaltsverzeichnis])'
    default:
      return escapeTypst(node.textContent)
  }
}

function footerMarkup(template: string): string {
  return template
    .split(/(\{page\}|\{pages\})/)
    .map((p) => (p === '{page}' ? '#counter(page).display()' : p === '{pages}' ? '#counter(page).final().first()' : escapeTypst(p)))
    .join('')
}

export function docToTypst(doc: PMNode, opts: TypstOptions = {}): TypstSource {
  const ctx: Ctx = { files: {}, images: 0 }
  const body: string[] = []
  doc.forEach((n) => body.push(block(n, ctx)))
  const header = opts.header?.trim() ? `align(center, text(size: 9pt, fill: rgb("#71717a"))[${escapeTypst(opts.header.trim())}])` : 'none'
  const footer = `context align(center, text(size: 9pt, fill: rgb("#71717a"))[${footerMarkup(opts.footer ?? DEFAULT_FOOTER)}])`
  const pre = [
    `#set document(title: ${typstString(opts.title || 'Dokument')})`,
    `#set page(paper: "a4", margin: 2.54cm, header: ${header}, footer: ${footer})`,
    '#set text(font: "Geist", size: 11pt, lang: "de")',
    '#set par(leading: 0.7em, spacing: 0.9em)',
    '#show heading: set text(weight: "semibold")',
    '#show heading: set block(above: 1.4em, below: 0.7em)',
    '#show heading.where(level: 1): set text(size: 21pt)',
    '#show heading.where(level: 2): set text(size: 14.25pt)',
    '#show heading.where(level: 3): set text(size: 12.5pt)',
    '#show raw: set text(font: "Geist Mono", size: 9.5pt)',
    '#set table(stroke: 0.5pt + rgb("#d4d4d8"), inset: 6pt)',
    '#show link: set text(fill: rgb("#2563eb"))',
    '#show raw.where(block: true): block.with(fill: rgb("#fafafa"), stroke: 0.5pt + rgb("#e4e4e7"), inset: 8pt, radius: 4pt, width: 100%)',
    '',
  ]
  return { source: pre.join('\n') + body.join('\n\n') + '\n', files: ctx.files }
}
