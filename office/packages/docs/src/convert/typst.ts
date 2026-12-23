import type { Mark, Node as PMNode } from '@tiptap/pm/model'
import { safeLinkUrl } from '../security/url'
import { decodeDataUrl } from './image'
import { cssColorToHex, cssSizeToPt, firstFamily } from './css'
import { latexToTypst } from './math'
import { DEFAULT_FOOTER, getTheme, bibliographyLine, citationLabel, normalizePage, type DocSettings, type Source } from '../collab/ydoc'
import { captionLabels, citedSources, crossRefText, formatDate } from '../extensions/objects'

/**
 * ProseMirror JSON -> Typst markup. Typst sets the pages (page size and
 * margins, columns, header, footer, page numbers, footnotes, line numbers,
 * watermark, page border); the PDF comes from Typst.
 */

export interface TypstOptions {
  header?: string
  footer?: string
  title?: string
  settings?: DocSettings
  sources?: Source[]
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

function label(id: string) {
  return `<b${String(id).replace(/[^A-Za-z0-9_-]/g, '')}>`
}

const MARK_ORDER = ['link', 'insertion', 'deletion', 'textStyle', 'highlight', 'bold', 'italic', 'underline', 'strike', 'subscript', 'superscript']

const PAPER: Record<string, string> = { A4: 'a4', A5: 'a5', Letter: 'us-letter', Legal: 'us-legal' }

interface Ctx {
  files: Record<string, Uint8Array>
  images: number
  doc: PMNode
  sources: Map<string, Source>
  endnotes: string[]
  targets: Set<string>
}

function wrap(content: string, m: Mark, ctx: Ctx): string {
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
    case 'link': {
      const href = String(m.attrs.href ?? '')
      if (href.startsWith('#') && ctx.targets.has(href.slice(1))) return `#link(${label(href.slice(1))})[${content}];`
      const safe = safeLinkUrl(href, { fragment: false })
      return safe ? `#link(${typstString(safe)})[${content}];` : content
    }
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

function inline(node: PMNode, ctx: Ctx): string {
  let out = ''
  node.forEach((child) => {
    let s: string
    if (child.isText) {
      const code = child.marks.some((m) => m.type.name === 'code')
      s = code ? `#raw(${typstString(child.text ?? '')});` : escapeTypst(child.text ?? '')
    } else {
      switch (child.type.name) {
        case 'hardBreak':
          s = '#linebreak();'
          break
        case 'footnote':
          if (child.attrs.kind === 'endnote') {
            ctx.endnotes.push(String(child.attrs.text ?? ''))
            s = `#super[${roman(ctx.endnotes.length)}];`
          } else s = `#footnote[${escapeTypst(String(child.attrs.text ?? ''))}];`
          break
        case 'image':
          s = imageCall(child, ctx)
          break
        case 'mention':
          s = `#text(fill: rgb("#2563eb"))[\\@${escapeTypst(String(child.attrs.name ?? ''))}];`
          break
        case 'dateChip':
          s = escapeTypst(formatDate(String(child.attrs.date ?? '')))
          break
        case 'docChip':
          s = safeLinkUrl(child.attrs.url, { fragment: false }) ? `#link(${typstString(safeLinkUrl(child.attrs.url, { fragment: false })!)})[${escapeTypst(child.attrs.title ?? '')}];` : escapeTypst(String(child.attrs.title ?? ''))
          break
        case 'bookmark':
          s = child.attrs.id ? `#metadata(none)${label(child.attrs.id)}` : ''
          break
        case 'crossRef': {
          const t = String(child.attrs.target ?? '')
          if (child.attrs.show === 'page' && ctx.targets.has(t)) s = `#context { let q = query(${label(t)}); if q.len() > 0 { str(counter(page).at(q.first().location()).first()) } }`
          else {
            const text = escapeTypst(crossRefText(ctx.doc, t, child.attrs.show, () => null))
            s = ctx.targets.has(t) ? `#link(${label(t)})[${text}];` : text
          }
          break
        }
        case 'citation':
          s = escapeTypst(citationLabel(ctx.sources.get(child.attrs.source), child.attrs.page ?? undefined))
          break
        case 'equation': {
          const m = latexToTypst(String(child.attrs.latex ?? ''))
          s = child.attrs.display ? `$ ${m} $` : `$${m}$`
          break
        }
        default:
          s = escapeTypst(child.textContent)
      }
    }
    const marks = [...child.marks].filter((m) => m.type.name !== 'code').sort((a, b) => MARK_ORDER.indexOf(b.type.name) - MARK_ORDER.indexOf(a.type.name))
    for (const m of marks) s = wrap(s, m, ctx)
    out += s
  })
  return out
}

function roman(n: number) {
  const r: [number, string][] = [[10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i']]
  let out = ''
  for (const [v, s] of r) while (n >= v) {
    out += s
    n -= v
  }
  return out
}

function imageCall(node: PMNode, ctx: Ctx): string {
  const img = decodeDataUrl(String(node.attrs.src ?? ''))
  if (!img) return `[${escapeTypst('Bild' + (node.attrs.alt ? ': ' + node.attrs.alt : ''))}]`
  const name = `img-${++ctx.images}.${img.ext === 'jpg' ? 'jpg' : img.ext}`
  ctx.files[name] = img.bytes
  const w = Math.min(((node.attrs.width as number | null) ?? img.width) * 0.75, 451.5)
  const call = `#image(${typstString(name)}, width: ${w.toFixed(1)}pt${node.attrs.alt ? `, alt: ${typstString(node.attrs.alt)}` : ''})`
  const wrapMode = node.attrs.wrap
  if (wrapMode === 'center') return `#align(center)[${call}]`
  if (wrapMode === 'right') return `#align(right)[${call}]`
  return call
}

function paragraph(node: PMNode, ctx: Ctx, body: string): string {
  const a = node.attrs
  let s = body || '#v(0.6em)'
  if (a.caption) {
    const lab = captionLabels(ctx.doc).get(a.bid) ?? ''
    s = `#text(size: 9.5pt)[#strong[${escapeTypst(lab)}:] #emph[${s}]]`
    if (a.bid && ctx.targets.has(a.bid)) s = `#metadata(none)${label(a.bid)}${s}`
  }
  if (a.subtitle) s = `#text(size: 13pt, fill: rgb("#71717a"))[${s}]`
  const parSet: string[] = []
  if (a.lineHeight) parSet.push(`leading: ${(0.65 * a.lineHeight).toFixed(2)}em`)
  if (a.firstLine && a.firstLine > 0) parSet.push(`first-line-indent: (amount: ${a.firstLine}pt, all: true)`)
  if (a.firstLine && a.firstLine < 0) parSet.push(`hanging-indent: ${-a.firstLine}pt`)
  if (parSet.length) s = `#[#set par(${parSet.join(', ')}); ${s}]`
  if (a.textAlign && a.textAlign !== 'left') s = `#align(${a.textAlign === 'justify' ? 'left' : a.textAlign})[${a.textAlign === 'justify' ? '#set par(justify: true); ' : ''}${s}]`
  if (a.shading) s = `#block(fill: ${rgb(cssColorToHex(a.shading))}, inset: (x: 3pt, y: 2pt), width: 100%)[${s}]`
  if (a.indent) s = `#pad(left: ${(a.indent * 1.25).toFixed(2)}cm)[${s}]`
  if (a.spaceBefore != null) s = `#v(${a.spaceBefore}pt)\n${s}`
  if (a.spaceAfter != null) s = `${s}\n#v(${a.spaceAfter}pt)`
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
  if (name === 'orderedList') {
    const e = `#enum(tight: true, start: ${node.attrs.start ?? 1}, ${items.join(', ')})`
    return node.attrs.multilevel ? `#[#set enum(full: true, numbering: "1.1."); ${e}]` : e
  }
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
      const args: string[] = []
      if (cs > 1) args.push(`colspan: ${cs}`)
      if (rs > 1) args.push(`rowspan: ${rs}`)
      const fill = cssColorToHex(cell.attrs.background)
      if (fill) args.push(`fill: ${rgb(fill)}`)
      cells.push(args.length ? `table.cell(${args.join(', ')})${content}` : content)
    })
    if (ri === 0 && allHeader) {
      headerRow = true
      rows.push(`table.header(${cells.map((c) => (c.startsWith('[') ? `[#strong${c}]` : c)).join(', ')})`)
    } else rows.push(cells.join(', '))
  })
  const borders = node.attrs.borders ?? 'all'
  const stroke = borders === 'none' || borders === 'outer' ? 'stroke: none, ' : borders === 'horizontal' ? 'stroke: (x: none, y: 0.5pt + rgb("#d4d4d8")), ' : ''
  const t = `#table(columns: (${Array(cols).fill('1fr').join(', ')},), ${stroke}${headerRow ? 'fill: (_, y) => if y == 0 { rgb("#f4f4f5") }, ' : ''}${rows.join(',\n  ')})`
  return borders === 'outer' ? `#block(stroke: 0.5pt + rgb("#d4d4d8"))[${t}]` : t
}

function block(node: PMNode, ctx: Ctx): string {
  switch (node.type.name) {
    case 'paragraph':
      return paragraph(node, ctx, inline(node, ctx))
    case 'heading': {
      if (node.attrs.isTitle) return paragraph(node, ctx, `#text(size: 20pt, weight: "semibold")[${inline(node, ctx)}]`)
      const lab = node.attrs.bid && ctx.targets.has(node.attrs.bid) ? ` ${label(node.attrs.bid)}` : ''
      return paragraph(node, ctx, `#heading(level: ${node.attrs.level})[${inline(node, ctx)}]${lab}`)
    }
    case 'blockquote': {
      const inner: string[] = []
      node.forEach((c) => inner.push(block(c, ctx)))
      return `#block(stroke: (left: 2pt + rgb("#e4e4e7")), inset: (left: 12pt, y: 3pt))[#set text(fill: rgb("#52525b")); ${inner.join('\n\n')}]`
    }
    case 'textBox': {
      const inner: string[] = []
      node.forEach((c) => inner.push(block(c, ctx)))
      return `#block(stroke: 0.5pt + rgb("#d4d4d8"), inset: 8pt, radius: 4pt, width: 100%)[${inner.join('\n\n')}]`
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
    case 'horizontalRule': {
      const v = node.attrs.variant
      if (v === 'double') return '#line(length: 100%, stroke: 0.5pt + rgb("#71717a"))#v(-0.8em)#line(length: 100%, stroke: 0.5pt + rgb("#71717a"))'
      const dash = v === 'dashed' ? ', dash: "dashed"' : v === 'dotted' ? ', dash: "dotted"' : ''
      return `#line(length: 100%, stroke: (paint: rgb("#d4d4d8"), thickness: ${v === 'thick' ? 1.5 : 0.5}pt${dash}))`
    }
    case 'pageBreak':
      return node.attrs.kind === 'column' ? '#colbreak()' : '#pagebreak()'
    case 'tableOfContents':
      return '#outline(title: [Inhaltsverzeichnis])'
    case 'bibliography': {
      const list = citedSources(ctx.doc, [...ctx.sources.values()])
      const lines = list.map((s) => `#par(hanging-indent: 1.5em)[${escapeTypst(bibliographyLine(s))}]`)
      return `#heading(level: 2, outlined: false)[Literaturverzeichnis]\n${lines.join('\n')}`
    }
    default:
      return escapeTypst(node.textContent)
  }
}

function hfMarkup(template: string, title: string): string {
  return template
    .split(/(\{page\}|\{pages\}|\{title\}|\{date\})/)
    .map((p) =>
      p === '{page}'
        ? '#counter(page).display()'
        : p === '{pages}'
          ? '#counter(page).final().first()'
          : p === '{title}'
            ? escapeTypst(title)
            : p === '{date}'
              ? escapeTypst(new Date().toLocaleDateString('de-DE'))
              : escapeTypst(p),
    )
    .join('')
}

/** Ids of headings, captions and bookmarks that something links or refers to. */
function referenced(doc: PMNode): Set<string> {
  const out = new Set<string>()
  doc.descendants((n) => {
    if (n.type.name === 'crossRef' && n.attrs.target) out.add(n.attrs.target)
    for (const m of n.marks) if (m.type.name === 'link' && String(m.attrs.href ?? '').startsWith('#')) out.add(String(m.attrs.href).slice(1))
    return true
  })
  // Only ids that exist as labelled things (heading, caption, bookmark).
  const exist = new Set<string>()
  doc.descendants((n) => {
    if (n.type.name === 'heading' && n.attrs.bid && !n.attrs.isTitle) exist.add(n.attrs.bid)
    if (n.type.name === 'paragraph' && n.attrs.caption && n.attrs.bid) exist.add(n.attrs.bid)
    if (n.type.name === 'bookmark' && n.attrs.id) exist.add(n.attrs.id)
    return true
  })
  return new Set([...out].filter((x) => exist.has(x)))
}

export function docToTypst(doc: PMNode, opts: TypstOptions = {}): TypstSource {
  const s = opts.settings
  const ctx: Ctx = { files: {}, images: 0, doc, sources: new Map((opts.sources ?? []).map((x) => [x.id, x])), endnotes: [], targets: referenced(doc) }
  // Bookmarks are labelled even when nothing refers to them (internal targets stay valid).
  doc.descendants((n) => void (n.type.name === 'bookmark' && n.attrs.id && ctx.targets.add(n.attrs.id)))
  const body: string[] = []
  doc.forEach((n) => body.push(block(n, ctx)))
  if (ctx.endnotes.length) {
    body.push(`#v(1.2em)#line(length: 30%, stroke: 0.5pt + rgb("#d4d4d8"))\n#text(size: 9pt)[#strong[Endnoten]\n\n${ctx.endnotes.map((t, i) => `#super[${roman(i + 1)}] ${escapeTypst(t)}`).join(' #linebreak() ')}]`)
  }
  const title = opts.title || s?.title || 'Dokument'
  const page = normalizePage(s?.page)
  const theme = getTheme(s?.theme ?? 'standard')
  const headerText = (opts.header ?? s?.header ?? '').trim()
  const footerText = opts.footer ?? s?.footer ?? DEFAULT_FOOTER
  const hAlign = s?.headerAlign ?? 'center'
  const fAlign = s?.footerAlign ?? 'center'
  const hf = (t: string, align: string) => (t.trim() ? `align(${align}, text(size: 9pt, fill: rgb("#71717a"))[${hfMarkup(t, title)}])` : 'none')
  const firstDiff = !!s?.firstPageDifferent
  const header = firstDiff ? `context if counter(page).get().first() == 1 { ${hf(s?.headerFirst ?? '', hAlign)} } else { ${hf(headerText, hAlign)} }` : headerText ? hf(headerText, hAlign) : 'none'
  const footer = firstDiff ? `context if counter(page).get().first() == 1 { ${hf(s?.footerFirst ?? '', fAlign)} } else { ${hf(footerText, fAlign)} }` : `context ${hf(footerText, fAlign)}`
  const bg: string[] = []
  if (s?.watermark?.text) {
    const w = s.watermark
    const size = Math.round(Math.min(110, 560 / Math.max(4, w.text.length * 0.62)))
    const alpha = Math.round((1 - Math.max(0.05, Math.min(1, w.opacity))) * 100)
    bg.push(`place(center + horizon, rotate(${w.layout === 'horizontal' ? 0 : -45}deg, text(size: ${size}pt, weight: "semibold", fill: ${rgb(cssColorToHex(w.color) ?? 'A1A1AA')}.transparentize(${alpha}%))[${escapeTypst(w.text)}]))`)
  }
  if (s?.pageBorder) {
    const b = s.pageBorder
    const dash = b.style === 'dashed' ? ', dash: "dashed"' : b.style === 'dotted' ? ', dash: "dotted"' : ''
    const stroke = `(paint: ${rgb(cssColorToHex(b.color) ?? '71717A')}, thickness: ${b.width}pt${dash})`
    bg.push(`place(top + left, dx: 24pt, dy: 24pt, rect(width: 100% - 48pt, height: 100% - 48pt, stroke: ${stroke}))`)
    if (b.style === 'double') bg.push(`place(top + left, dx: 27pt, dy: 27pt, rect(width: 100% - 54pt, height: 100% - 54pt, stroke: ${stroke}))`)
  }
  const m = page.margins
  const pageArgs = [
    `paper: "${PAPER[page.size] ?? 'a4'}"`,
    page.orientation === 'landscape' ? 'flipped: true' : '',
    `margin: (top: ${m.top}cm, right: ${m.right}cm, bottom: ${m.bottom}cm, left: ${m.left}cm)`,
    page.columns > 1 ? `columns: ${page.columns}` : '',
    s?.pageColor ? `fill: ${rgb(cssColorToHex(s.pageColor))}` : '',
    `header: ${header}`,
    `footer: ${footer}`,
    bg.length ? `background: { ${bg.join('; ')} }` : '',
  ].filter(Boolean)
  const lang = (s?.language ?? 'de-DE').split('-')
  const bodyFont = s?.font || theme.exportBody
  const headFont = s?.headingFont || s?.font || theme.exportHeading
  const hc = cssColorToHex(theme.headingColor) ?? '09090B'
  const pre = [
    `#set document(title: ${typstString(title)})`,
    `#set page(${pageArgs.join(', ')})`,
    page.columns > 1 ? `#set columns(gutter: ${page.columnGap}cm)` : '',
    `#set text(font: (${typstString(bodyFont)}, "Geist"), size: 11pt, lang: "${lang[0]}"${lang[1] ? `, region: "${lang[1]}"` : ''})`,
    `#set par(leading: ${(0.7 * theme.spacing).toFixed(2)}em, spacing: ${(0.9 * theme.spacing).toFixed(2)}em)`,
    s?.lineNumbers ? '#set par.line(numbering: n => text(size: 7pt, fill: rgb("#a1a1aa"))[#n], numbering-scope: "page")' : '',
    `#show heading: set text(weight: ${theme.weight >= 600 ? '"semibold"' : '"regular"'}, fill: ${rgb(hc)}, font: (${typstString(headFont)}, "Geist"))`,
    `#show heading: set block(above: ${(1.4 * theme.spacing).toFixed(2)}em, below: ${(0.7 * theme.spacing).toFixed(2)}em)`,
    theme.caps ? '#show heading.where(level: 2): it => upper(it)' : '',
    '#show heading.where(level: 1): set text(size: 21pt)',
    '#show heading.where(level: 2): set text(size: 14.25pt)',
    '#show heading.where(level: 3): set text(size: 12.5pt)',
    '#show heading.where(level: 4): set text(size: 11.5pt)',
    '#show heading.where(level: 5): set text(size: 11pt)',
    '#show heading.where(level: 6): set text(size: 10.5pt)',
    '#show raw: set text(font: "Geist Mono", size: 9.5pt)',
    '#set table(stroke: 0.5pt + rgb("#d4d4d8"), inset: 6pt)',
    '#show link: set text(fill: rgb("#2563eb"))',
    '#show raw.where(block: true): block.with(fill: rgb("#fafafa"), stroke: 0.5pt + rgb("#e4e4e7"), inset: 8pt, radius: 4pt, width: 100%)',
    '',
  ].filter((l, i, arr) => l !== '' || i === arr.length - 1)
  return { source: pre.join('\n') + body.join('\n\n') + '\n', files: ctx.files }
}
