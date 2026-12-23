import {
  AlignmentType,
  Bookmark,
  BorderStyle,
  ColumnBreak,
  EndnoteReferenceRun,
  HorizontalPositionAlign,
  HorizontalPositionRelativeFrom,
  InternalHyperlink,
  Math as DocxMath,
  MathRun,
  PageBorderDisplay,
  PageBorderOffsetFrom,
  PageOrientation,
  PageReference,
  TableOfContents,
  TextWrappingSide,
  TextWrappingType,
  VerticalPositionRelativeFrom,
  CommentRangeEnd,
  CommentRangeStart,
  CommentReference,
  DeletedTextRun,
  Document,
  ExternalHyperlink,
  Footer,
  FootnoteReferenceRun,
  Header,
  HeadingLevel,
  ImageRun,
  InsertedTextRun,
  LevelFormat,
  Packer,
  PageBreak,
  PageNumber,
  Paragraph,
  ShadingType,
  Table,
  TableCell,
  TableRow,
  TextRun,
  WidthType,
  type FileChild,
  type IRunOptions,
  type ParagraphChild,
} from 'docx'
import { safeLinkUrl } from '../security/url'
import { TextWatermark } from 'docx/watermarks'
import type { Mark, Node as PMNode } from '@tiptap/pm/model'
import { decodeDataUrl } from './image'
import { collectHeadings } from '../extensions/nodes'
import { captionLabels, citedSources, crossRefText, formatDate } from '../extensions/objects'
import { DEFAULT_FOOTER, PAPER_MM, bibliographyLine, citationLabel, getTheme, normalizePage, type DocSettings, type Source } from '../collab/ydoc'
import { cssColorToHex, cssSizeToPt, firstFamily } from './css'
import { latexToText } from './math'

export { cssColorToHex, cssSizeToPt, firstFamily }

export interface CommentExport {
  id: string
  author: string
  date: number
  text: string
  from: number
  to: number
  resolved: boolean
  replies: { author: string; date: number; text: string }[]
}

export interface DocxExportOptions {
  comments?: CommentExport[]
  header?: string
  footer?: string
  title?: string
  settings?: DocSettings
  sources?: Source[]
  /** Page of a document position (TOC page numbers). */
  pageOf?: (pos: number) => number | null
}

const TWIPS_PER_CM = 1440 / 2.54
let CONTENT_TWIPS = 11906 - 2 * 1440 // A4 width minus 2.54 cm margins; set per export
let CONTENT_PX = 602
const TWIPS_PER_INDENT = 709 // 1.25 cm

type Mutable<T> = { -readonly [K in keyof T]: T[K] }

interface Ctx {
  events: { pos: number; kind: 'start' | 'end'; n: number }[]
  ev: number
  footnotes: Record<number, { children: Paragraph[] }>
  footnoteN: number
  endnotes: Record<number, { children: Paragraph[] }>
  endnoteN: number
  revision: number
  orderedInstance: number
  doc: PMNode
  sources: Map<string, Source>
  /** Ids (block ids, bookmark ids) that something links to: they get a Word bookmark. */
  targets: Set<string>
  pageOf?: (pos: number) => number | null
}

function bm(id: string) {
  return '_b' + String(id).replace(/[^A-Za-z0-9_]/g, '')
}

function runOptions(marks: readonly Mark[]): Mutable<IRunOptions> {
  const o: Mutable<IRunOptions> = {}
  for (const m of marks) {
    switch (m.type.name) {
      case 'bold':
        o.bold = true
        break
      case 'italic':
        o.italics = true
        break
      case 'underline':
        o.underline = {}
        break
      case 'strike':
        o.strike = true
        break
      case 'subscript':
        o.subScript = true
        break
      case 'superscript':
        o.superScript = true
        break
      case 'code':
        o.font = 'Geist Mono'
        break
      case 'highlight': {
        const fill = cssColorToHex(m.attrs.color) ?? 'FFF59D'
        o.shading = { type: ShadingType.CLEAR, fill, color: 'auto' }
        break
      }
      case 'textStyle': {
        const color = cssColorToHex(m.attrs.color)
        if (color) o.color = color
        const pt = cssSizeToPt(m.attrs.fontSize)
        if (pt) o.size = Math.round(pt * 2)
        const fam = firstFamily(m.attrs.fontFamily)
        if (fam) o.font = fam
        break
      }
    }
  }
  return o
}

function commentEvents(ctx: Ctx, upTo: number, inclusive: boolean, out: ParagraphChild[]) {
  while (ctx.ev < ctx.events.length) {
    const e = ctx.events[ctx.ev]
    if (inclusive ? e.pos > upTo : e.pos >= upTo) break
    if (e.kind === 'start') out.push(new CommentRangeStart(e.n))
    else {
      out.push(new CommentRangeEnd(e.n))
      out.push(new TextRun({ children: [new CommentReference(e.n)] }))
    }
    ctx.ev++
  }
}

function textRuns(text: string, marks: readonly Mark[], ctx: Ctx): ParagraphChild[] {
  const opts = runOptions(marks)
  const ins = marks.find((m) => m.type.name === 'insertion')
  const del = marks.find((m) => m.type.name === 'deletion')
  const link = marks.find((m) => m.type.name === 'link')
  let run: ParagraphChild
  if (del) {
    run = new DeletedTextRun({ ...opts, text, id: ctx.revision++, author: del.attrs.author || 'Unbekannt', date: new Date(del.attrs.time || Date.now()).toISOString() })
  } else if (ins) {
    run = new InsertedTextRun({ ...opts, text, id: ctx.revision++, author: ins.attrs.author || 'Unbekannt', date: new Date(ins.attrs.time || Date.now()).toISOString() })
  } else run = new TextRun({ ...opts, text, ...(link ? { style: 'Hyperlink' } : {}) })
  if (link && !del && !ins) {
    const href = String(link.attrs.href ?? '')
    if (href.startsWith('#') && ctx.targets.has(href.slice(1))) return [new InternalHyperlink({ anchor: bm(href.slice(1)), children: [run as TextRun] })]
    const safe = safeLinkUrl(href, { fragment: false })
    return safe ? [new ExternalHyperlink({ link: safe, children: [run as TextRun] })] : [run]
  }
  return [run]
}

function inlineChildren(block: PMNode, contentStart: number, ctx: Ctx): ParagraphChild[] {
  const out: ParagraphChild[] = []
  commentEvents(ctx, contentStart, false, out) // pending events from before this block
  block.forEach((child, offset) => {
    const pos = contentStart + offset
    if (child.isText) {
      const text = child.text ?? ''
      let i = 0
      // Split at comment boundaries inside the text.
      while (i < text.length) {
        commentEvents(ctx, pos + i, true, out)
        let j = text.length
        const next = ctx.events[ctx.ev]
        if (next && next.pos > pos + i && next.pos < pos + text.length) j = next.pos - pos
        out.push(...textRuns(text.slice(i, j), child.marks, ctx))
        i = j
      }
    } else {
      commentEvents(ctx, pos, true, out)
      const opts = runOptions(child.marks)
      const name = child.type.name
      if (name === 'hardBreak') out.push(new TextRun({ text: '', break: 1 }))
      else if (name === 'footnote' && child.attrs.kind === 'endnote') {
        const n = ++ctx.endnoteN
        ctx.endnotes[n] = { children: [new Paragraph({ children: [new TextRun(String(child.attrs.text ?? ''))] })] }
        out.push(new EndnoteReferenceRun(n))
      } else if (name === 'footnote') {
        const n = ++ctx.footnoteN
        ctx.footnotes[n] = { children: [new Paragraph({ children: [new TextRun(String(child.attrs.text ?? ''))] })] }
        out.push(new FootnoteReferenceRun(n))
      } else if (name === 'image') {
        const img = imageRun(child)
        if (img) out.push(img)
      } else if (name === 'mention') out.push(new TextRun({ ...opts, text: '@' + String(child.attrs.name ?? ''), color: '2563EB' }))
      else if (name === 'dateChip') out.push(new TextRun({ ...opts, text: formatDate(String(child.attrs.date ?? '')) }))
      else if (name === 'docChip') {
        const t = new TextRun({ ...opts, text: String(child.attrs.title ?? ''), style: 'Hyperlink' })
        out.push(safeLinkUrl(child.attrs.url, { fragment: false }) ? new ExternalHyperlink({ link: safeLinkUrl(child.attrs.url, { fragment: false })!, children: [t] }) : t)
      } else if (name === 'citation') out.push(new TextRun({ ...opts, text: citationLabel(ctx.sources.get(child.attrs.source), child.attrs.page ?? undefined) }))
      else if (name === 'equation') out.push(new DocxMath({ children: [new MathRun(latexToText(String(child.attrs.latex ?? '')))] }))
      else if (name === 'bookmark' && child.attrs.id) out.push(new Bookmark({ id: bm(child.attrs.id), children: [] }))
      else if (name === 'crossRef') {
        const t = String(child.attrs.target ?? '')
        if (child.attrs.show === 'page' && ctx.targets.has(t)) out.push(new PageReference(bm(t), { hyperlink: true }))
        else {
          const text = new TextRun({ ...opts, text: crossRefText(ctx.doc, t, child.attrs.show, ctx.pageOf ?? (() => null)) })
          out.push(ctx.targets.has(t) ? new InternalHyperlink({ anchor: bm(t), children: [text] }) : text)
        }
      }
    }
  })
  commentEvents(ctx, contentStart + block.content.size, true, out)
  return out
}

// 1×1 white PNG: the fallback picture Word needs next to an SVG.
const PNG_1PX = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII='), (c) => c.charCodeAt(0))

function imageRun(node: PMNode): ImageRun | null {
  const img = decodeDataUrl(String(node.attrs.src ?? ''))
  if (!img) return null
  let w = (node.attrs.width as number | null) ?? img.width
  w = Math.min(w, CONTENT_PX)
  const h = Math.round((w * img.height) / Math.max(1, img.width))
  const wrap = node.attrs.wrap
  const floating =
    wrap === 'left' || wrap === 'right'
      ? {
          floating: {
            horizontalPosition: { relative: HorizontalPositionRelativeFrom.MARGIN, align: wrap === 'left' ? HorizontalPositionAlign.LEFT : HorizontalPositionAlign.RIGHT },
            verticalPosition: { relative: VerticalPositionRelativeFrom.PARAGRAPH, offset: 0 },
            wrap: { type: TextWrappingType.SQUARE, side: TextWrappingSide.BOTH_SIDES },
            margins: { left: 114300, right: 114300, top: 0, bottom: 57150 },
          },
        }
      : {}
  const altText = { name: String(node.attrs.alt ?? 'Bild'), description: String(node.attrs.alt ?? ''), title: String(node.attrs.title ?? '') }
  if (img.ext === 'svg') {
    return new ImageRun({ type: 'svg', data: img.bytes, fallback: { type: 'png', data: PNG_1PX }, transformation: { width: Math.round(w), height: h }, altText, ...floating } as never)
  }
  return new ImageRun({
    type: img.ext,
    data: img.bytes,
    transformation: { width: Math.round(w), height: h },
    altText,
    ...floating,
  } as never)
}

function paraOptions(node: PMNode) {
  const a = node.attrs
  const align = a.textAlign as string | undefined
  const fl = a.firstLine as number | null
  const indent = a.indent || fl ? { ...(a.indent ? { left: a.indent * TWIPS_PER_INDENT + (fl && fl < 0 ? Math.round(-fl * 20) : 0) } : fl && fl < 0 ? { left: Math.round(-fl * 20) } : {}), ...(fl && fl > 0 ? { firstLine: Math.round(fl * 20) } : {}), ...(fl && fl < 0 ? { hanging: Math.round(-fl * 20) } : {}) } : undefined
  const shade = cssColorToHex(a.shading)
  return {
    ...(shade ? { shading: { type: ShadingType.CLEAR, fill: shade, color: 'auto' } } : {}),
    alignment:
      align === 'center' ? AlignmentType.CENTER : align === 'right' ? AlignmentType.RIGHT : align === 'justify' ? AlignmentType.JUSTIFIED : undefined,
    indent,
    spacing:
      a.lineHeight || a.spaceBefore != null || a.spaceAfter != null
        ? {
            ...(a.lineHeight ? { line: Math.round(240 * a.lineHeight) } : {}),
            ...(a.spaceBefore != null ? { before: Math.round(a.spaceBefore * 20) } : {}),
            ...(a.spaceAfter != null ? { after: Math.round(a.spaceAfter * 20) } : {}),
          }
        : undefined,
  }
}

const HEADINGS = [HeadingLevel.HEADING_1, HeadingLevel.HEADING_2, HeadingLevel.HEADING_3, HeadingLevel.HEADING_4, HeadingLevel.HEADING_5, HeadingLevel.HEADING_6]

/** Children wrapped in a Word bookmark when something refers to the block. */
function withTarget(node: PMNode, children: ParagraphChild[], ctx: Ctx): ParagraphChild[] {
  return node.attrs.bid && ctx.targets.has(node.attrs.bid) ? [new Bookmark({ id: bm(node.attrs.bid), children })] : children
}

function blocks(node: PMNode, pos: number, ctx: Ctx, extra: { style?: string; listLevel?: number; numbering?: { reference: string; level: number; instance?: number } } = {}): FileChild[] {
  // `pos` is the position before `node`.
  const contentStart = pos + 1
  switch (node.type.name) {
    case 'paragraph': {
      let children = inlineChildren(node, contentStart, ctx)
      let style = extra.style
      if (node.attrs.caption) {
        style = 'Caption'
        children = withTarget(node, [new TextRun({ text: `${captionLabels(ctx.doc).get(node.attrs.bid) ?? ''}: `, bold: true }), ...children], ctx)
      } else if (node.attrs.subtitle) style = 'Subtitle'
      return [
        new Paragraph({
          ...paraOptions(node),
          ...(style ? { style } : {}),
          ...(extra.numbering ? { numbering: extra.numbering } : {}),
          children,
        }),
      ]
    }
    case 'heading':
      return [
        new Paragraph({
          ...paraOptions(node),
          heading: node.attrs.isTitle ? HeadingLevel.TITLE : HEADINGS[Math.min(6, node.attrs.level) - 1],
          children: withTarget(node, inlineChildren(node, contentStart, ctx), ctx),
        }),
      ]
    case 'textBox': {
      const inner: FileChild[] = []
      node.forEach((c, off) => inner.push(...blocks(c, contentStart + off, ctx)))
      const line = { style: BorderStyle.SINGLE, size: 4, color: 'D4D4D8' }
      return [new Table({ width: { size: CONTENT_TWIPS, type: WidthType.DXA }, columnWidths: [CONTENT_TWIPS], rows: [new TableRow({ children: [new TableCell({ children: (inner.length ? inner : [new Paragraph('')]) as (Paragraph | Table)[], borders: { top: line, bottom: line, left: line, right: line }, margins: { top: 113, bottom: 113, left: 170, right: 170 } })] })] })]
    }
    case 'bibliography': {
      const list = citedSources(ctx.doc, [...ctx.sources.values()])
      return [new Paragraph({ heading: HeadingLevel.HEADING_2, children: [new TextRun('Literaturverzeichnis')] }), ...list.map((x) => new Paragraph({ indent: { left: 567, hanging: 567 }, children: [new TextRun(bibliographyLine(x))] }))]
    }
    case 'blockquote': {
      const out: FileChild[] = []
      node.forEach((c, off) => out.push(...blocks(c, contentStart + off, ctx, { style: 'Quote' })))
      return out
    }
    case 'codeBlock': {
      const lines = node.textContent.split('\n')
      const out: FileChild[] = []
      const marks: ParagraphChild[] = []
      commentEvents(ctx, contentStart + node.content.size, true, marks)
      lines.forEach((l, i) =>
        out.push(new Paragraph({ style: 'Code', children: [...(i === 0 ? marks : []), new TextRun({ text: l, font: 'Geist Mono' })] })),
      )
      return out
    }
    case 'bulletList':
    case 'orderedList':
    case 'taskList':
      return listBlocks(node, pos, ctx, extra.listLevel ?? 0)
    case 'table':
      return [tableBlock(node, pos, ctx)]
    case 'image': {
      const run = imageRun(node)
      const center = node.attrs.wrap === 'center'
      return [new Paragraph({ ...(center ? { alignment: AlignmentType.CENTER } : node.attrs.wrap === 'right' ? { alignment: AlignmentType.RIGHT } : {}), children: run ? [run] : [new TextRun(`[Bild${node.attrs.alt ? ': ' + node.attrs.alt : ''}]`)] })]
    }
    case 'horizontalRule': {
      const v = node.attrs.variant
      const style = v === 'dashed' ? BorderStyle.DASHED : v === 'dotted' ? BorderStyle.DOTTED : v === 'double' ? BorderStyle.DOUBLE : BorderStyle.SINGLE
      return [new Paragraph({ style: 'HorizontalLine', border: { bottom: { style, size: v === 'thick' ? 18 : 6, color: v === 'double' ? '71717A' : 'D4D4D8', space: 1 } }, children: [] })]
    }
    case 'pageBreak':
      return [new Paragraph({ children: [node.attrs.kind === 'column' ? new ColumnBreak() : new PageBreak()] })]
    case 'tableOfContents': {
      // A real Word field (Update Table works), with the entries and page numbers written in.
      const entries = collectHeadings(ctx.doc, 3).map((e) => ({ title: e.text, level: e.level, ...(ctx.pageOf && e.pos != null && ctx.pageOf(e.pos) ? { page: ctx.pageOf(e.pos)! } : {}) }))
      const pages = entries.every((e) => 'page' in e)
      return [
        new Paragraph({ style: 'TOCHeading', children: [new TextRun('Inhaltsverzeichnis')] }),
        new TableOfContents('Inhaltsverzeichnis', { hyperlink: true, headingStyleRange: '1-3', cachedEntries: entries, beginDirty: !pages } as never),
      ]
    }
    default:
      return []
  }
}

function listBlocks(list: PMNode, pos: number, ctx: Ctx, level: number): FileChild[] {
  const out: FileChild[] = []
  const ordered = list.type.name === 'orderedList'
  const multi = ordered && !!list.attrs.multilevel
  const task = list.type.name === 'taskList'
  const instance = ordered ? ++ctx.orderedInstance : undefined
  let itemPos = pos + 1
  list.forEach((item) => {
    let childPos = itemPos + 1
    let first = true
    item.forEach((child) => {
      if (['bulletList', 'orderedList', 'taskList'].includes(child.type.name)) {
        out.push(...listBlocks(multi && child.type.name === 'orderedList' ? child.type.create({ ...child.attrs, multilevel: true }, child.content) : child, childPos, ctx, level + 1))
      } else if (child.isTextblock) {
        const children = inlineChildren(child, childPos + 1, ctx)
        if (task && first) children.unshift(new TextRun(item.attrs.checked ? '☒ ' : '☐ '))
        out.push(
          new Paragraph({
            ...paraOptions(child),
            ...(first && !task
              ? { numbering: { reference: multi ? 'multilevel' : ordered ? 'numbers' : 'bullets', level: Math.min(level, 8), ...(instance ? { instance } : {}) } }
              : { indent: { left: 720 * (level + 1) } }),
            children,
          }),
        )
        first = false
      } else out.push(...blocks(child, childPos, ctx))
      childPos += child.nodeSize
    })
    itemPos += item.nodeSize
  })
  return out
}

function tableBlock(table: PMNode, pos: number, ctx: Ctx): Table {
  let cols = 0
  table.firstChild?.forEach((c) => (cols += c.attrs.colspan ?? 1))
  cols = Math.max(1, cols)
  const colW = Math.floor(CONTENT_TWIPS / cols)
  const rows: TableRow[] = []
  let rowPos = pos + 1
  table.forEach((row, _o, ri) => {
    const cells: TableCell[] = []
    let header = true
    let cellPos = rowPos + 1
    row.forEach((cell) => {
      if (cell.type.name !== 'tableHeader') header = false
      const children: FileChild[] = []
      let p = cellPos + 1
      cell.forEach((b) => {
        children.push(...blocks(b, p, ctx))
        p += b.nodeSize
      })
      const span = cell.attrs.colspan ?? 1
      cells.push(
        new TableCell({
          children: (children.length ? children : [new Paragraph('')]) as (Paragraph | Table)[],
          columnSpan: span > 1 ? span : undefined,
          rowSpan: (cell.attrs.rowspan ?? 1) > 1 ? cell.attrs.rowspan : undefined,
          width: { size: colW * span, type: WidthType.DXA },
          shading: cssColorToHex(cell.attrs.background) ? { type: ShadingType.CLEAR, fill: cssColorToHex(cell.attrs.background)!, color: 'auto' } : cell.type.name === 'tableHeader' ? { type: ShadingType.CLEAR, fill: 'F4F4F5', color: 'auto' } : undefined,
        }),
      )
      cellPos += cell.nodeSize
    })
    rows.push(new TableRow({ children: cells, tableHeader: header && ri === 0 }))
    rowPos += row.nodeSize
  })
  const b = table.attrs.borders ?? 'all'
  const line = { style: BorderStyle.SINGLE, size: 4, color: 'D4D4D8' }
  const none = { style: BorderStyle.NONE, size: 0, color: 'FFFFFF' }
  const borders =
    b === 'none'
      ? { top: none, bottom: none, left: none, right: none, insideHorizontal: none, insideVertical: none }
      : b === 'outer'
        ? { top: line, bottom: line, left: line, right: line, insideHorizontal: none, insideVertical: none }
        : b === 'horizontal'
          ? { top: line, bottom: line, left: none, right: none, insideHorizontal: line, insideVertical: none }
          : undefined
  return new Table({ rows, width: { size: CONTENT_TWIPS, type: WidthType.DXA }, columnWidths: Array(cols).fill(colW), ...(borders ? { borders } : {}) })
}

function _footerChildren(template: string): Paragraph {
  const parts = template.split(/(\{page\}|\{pages\})/)
  const children: (string | typeof PageNumber.CURRENT)[] = []
  for (const p of parts) {
    if (p === '{page}') children.push(PageNumber.CURRENT)
    else if (p === '{pages}') children.push(PageNumber.TOTAL_PAGES)
    else if (p) children.push(p)
  }
  return new Paragraph({ alignment: AlignmentType.CENTER, children: [new TextRun({ children, size: 18, color: '71717A' })] })
}

function initials(name: string) {
  return name
    .split(/\s+/)
    .map((w) => w[0] ?? '')
    .join('')
    .slice(0, 3)
    .toUpperCase()
}

function hfParagraph(template: string, align: string | undefined, title: string, watermark?: TextWatermark): Paragraph {
  const parts = template.split(/(\{page\}|\{pages\}|\{title\}|\{date\})/)
  const children: (string | typeof PageNumber.CURRENT)[] = []
  for (const p of parts) {
    if (p === '{page}') children.push(PageNumber.CURRENT)
    else if (p === '{pages}') children.push(PageNumber.TOTAL_PAGES)
    else if (p === '{title}') children.push(title)
    else if (p === '{date}') children.push(new Date().toLocaleDateString('de-DE'))
    else if (p) children.push(p)
  }
  const alignment = align === 'left' ? AlignmentType.LEFT : align === 'right' ? AlignmentType.RIGHT : AlignmentType.CENTER
  return new Paragraph({ alignment, children: [...(watermark ? [watermark] : []), new TextRun({ children, size: 18, color: '71717A' })] })
}

/** Ids that something refers to (cross references, internal links) and every bookmark. */
function referencedIds(doc: PMNode): Set<string> {
  const out = new Set<string>()
  doc.descendants((n) => {
    if (n.type.name === 'crossRef' && n.attrs.target) out.add(n.attrs.target)
    if (n.type.name === 'bookmark' && n.attrs.id) out.add(n.attrs.id)
    for (const m of n.marks) if (m.type.name === 'link' && String(m.attrs.href ?? '').startsWith('#')) out.add(String(m.attrs.href).slice(1))
    return true
  })
  return out
}

/** Build a .docx (Word 2007+) from the document. Returns the file bytes. */
export async function docToDocx(doc: PMNode, opts: DocxExportOptions = {}): Promise<Uint8Array> {
  const set = opts.settings
  const page = normalizePage(set?.page)
  const mm = PAPER_MM[page.size]
  let pw = Math.round((mm.w / 25.4) * 1440)
  let ph = Math.round((mm.h / 25.4) * 1440)
  if (page.orientation === 'landscape') [pw, ph] = [ph, pw]
  const tw = (cm: number) => Math.round(cm * TWIPS_PER_CM)
  CONTENT_TWIPS = Math.max(1440, pw - tw(page.margins.left) - tw(page.margins.right))
  if (page.columns > 1) CONTENT_TWIPS = Math.round((CONTENT_TWIPS - (page.columns - 1) * tw(page.columnGap)) / page.columns)
  CONTENT_PX = Math.round(CONTENT_TWIPS / 15)
  const ctx: Ctx = {
    events: [],
    ev: 0,
    footnotes: {},
    footnoteN: 0,
    endnotes: {},
    endnoteN: 0,
    revision: 1,
    orderedInstance: 0,
    doc,
    sources: new Map((opts.sources ?? []).map((x) => [x.id, x])),
    targets: referencedIds(doc),
    pageOf: opts.pageOf,
  }
  const commentDefs: { id: number; author: string; initials: string; date: Date; children: Paragraph[]; parentId?: number; resolved?: boolean }[] = []
  let n = 0
  for (const c of opts.comments ?? []) {
    const id = n++
    commentDefs.push({ id, author: c.author, initials: initials(c.author), date: new Date(c.date), resolved: c.resolved, children: c.text.split('\n').map((t) => new Paragraph(t)) })
    ctx.events.push({ pos: c.from, kind: 'start', n: id }, { pos: c.to, kind: 'end', n: id })
    for (const r of c.replies) {
      const rid = n++
      commentDefs.push({ id: rid, parentId: id, author: r.author, initials: initials(r.author), date: new Date(r.date), resolved: c.resolved, children: r.text.split('\n').map((t) => new Paragraph(t)) })
      ctx.events.push({ pos: c.from, kind: 'start', n: rid }, { pos: c.to, kind: 'end', n: rid })
    }
  }
  ctx.events.sort((a, b) => a.pos - b.pos || (a.kind === b.kind ? a.n - b.n : a.kind === 'start' ? -1 : 1))

  const children: FileChild[] = []
  doc.forEach((node, offset) => children.push(...blocks(node, offset, ctx)))
  // Comments that end after the last text.
  if (ctx.ev < ctx.events.length) {
    const tail: ParagraphChild[] = []
    commentEvents(ctx, Number.MAX_SAFE_INTEGER, true, tail)
    children.push(new Paragraph({ children: tail }))
  }
  if (!children.length) children.push(new Paragraph(''))

  const bulletText = ['•', '◦', '▪']
  const levels = (ordered: boolean, multi = false) =>
    Array.from({ length: 9 }, (_, i) => ({
      level: i,
      format: ordered ? LevelFormat.DECIMAL : LevelFormat.BULLET,
      text: multi ? Array.from({ length: i + 1 }, (_, k) => `%${k + 1}`).join('.') + '.' : ordered ? `%${i + 1}.` : bulletText[i % 3],
      alignment: AlignmentType.LEFT,
      style: { paragraph: { indent: { left: 720 * (i + 1), hanging: multi ? 360 + 180 * i : 360 } } },
    }))

  const theme = getTheme(set?.theme ?? 'standard')
  const body = set?.font || theme.exportBody
  const head = set?.headingFont || set?.font || theme.exportHeading
  const hc = cssColorToHex(theme.headingColor) ?? '09090B'
  const title = opts.title || set?.title || ''
  const header = (opts.header ?? set?.header ?? '').trim()
  const footer = opts.footer ?? set?.footer ?? DEFAULT_FOOTER
  const wm = set?.watermark?.text ? () => new TextWatermark({ text: set.watermark!.text, color: cssColorToHex(set.watermark!.color) ?? 'C0C0C0', opacity: set.watermark!.opacity, layout: set.watermark!.layout, font: 'Geist' }) : null
  const mkHeader = (t: string) => (t || wm ? new Header({ children: [hfParagraph(t, set?.headerAlign, title, wm?.() ?? undefined)] }) : undefined)
  const mkFooter = (t: string) => (t ? new Footer({ children: [hfParagraph(t, set?.footerAlign, title)] }) : undefined)
  const first = !!set?.firstPageDifferent
  const headers: Record<string, Header> = {}
  const footers: Record<string, Footer> = {}
  const hd = mkHeader(header)
  if (hd) headers.default = hd
  const ft = mkFooter(footer)
  if (ft) footers.default = ft
  if (first) {
    const hf = mkHeader(set?.headerFirst ?? '')
    if (hf) headers.first = hf
    const ff = mkFooter(set?.footerFirst ?? '')
    if (ff) footers.first = ff
    // An empty first header/footer still needs its part so page 1 stays empty.
    if (!headers.first) headers.first = new Header({ children: [new Paragraph('')] })
    if (!footers.first) footers.first = new Footer({ children: [new Paragraph('')] })
  }
  const border = set?.pageBorder
  const bstyle = border ? (border.style === 'double' ? BorderStyle.DOUBLE : border.style === 'dashed' ? BorderStyle.DASHED : border.style === 'dotted' ? BorderStyle.DOTTED : BorderStyle.SINGLE) : null
  const bline = border && bstyle ? { style: bstyle, size: Math.max(2, Math.round(border.width * 8)), color: cssColorToHex(border.color) ?? '71717A', space: 24 } : null
  const pageColor = cssColorToHex(set?.pageColor)

  const document = new Document({
    title: opts.title || undefined,
    creator: 'Chuk Office',
    ...(pageColor ? { background: { color: pageColor } } : {}),
    styles: {
      default: {
        document: { run: { font: body, size: 22 }, paragraph: { spacing: { after: Math.round(120 * theme.spacing), line: 264 } } },
        title: { run: { font: head, size: 52, bold: theme.weight >= 600, color: hc }, paragraph: { spacing: { after: 160 } } },
        heading1: { run: { font: head, size: 42, bold: theme.weight >= 600, color: hc, allCaps: false }, paragraph: { spacing: { before: Math.round(360 * theme.spacing), after: 120 } } },
        heading2: { run: { font: head, size: 28, bold: theme.weight >= 600, color: hc, allCaps: theme.caps }, paragraph: { spacing: { before: Math.round(320 * theme.spacing), after: 80 } } },
        heading3: { run: { font: head, size: 24, bold: theme.weight >= 600, color: hc }, paragraph: { spacing: { before: Math.round(240 * theme.spacing), after: 60 } } },
        heading4: { run: { font: head, size: 22, bold: theme.weight >= 600, color: hc }, paragraph: { spacing: { before: 200, after: 40 } } },
        heading5: { run: { font: head, size: 22, bold: theme.weight >= 600, color: hc }, paragraph: { spacing: { before: 160, after: 40 } } },
        heading6: { run: { font: head, size: 21, bold: theme.weight >= 600, color: '71717A' }, paragraph: { spacing: { before: 160, after: 40 } } },
        hyperlink: { run: { color: '2563EB', underline: {} } },
      },
      paragraphStyles: [
        { id: 'Subtitle', name: 'Subtitle', basedOn: 'Normal', run: { size: 28, color: '71717A' }, paragraph: { spacing: { after: 160 } } },
        { id: 'Caption', name: 'caption', basedOn: 'Normal', run: { size: 19, italics: true, color: '52525B' }, paragraph: { spacing: { before: 40, after: 200 } } },
        { id: 'Quote', name: 'Quote', basedOn: 'Normal', run: { italics: true, color: '52525B' }, paragraph: { indent: { left: 567 }, border: { left: { style: BorderStyle.SINGLE, size: 12, color: 'D4D4D8', space: 8 } } } },
        { id: 'Code', name: 'Code', basedOn: 'Normal', run: { font: 'Geist Mono', size: 19 }, paragraph: { spacing: { before: 0, after: 0, line: 240 }, shading: { type: ShadingType.CLEAR, fill: 'F4F4F5', color: 'auto' } } },
        { id: 'HorizontalLine', name: 'Horizontal Line', basedOn: 'Normal' },
        { id: 'TOCHeading', name: 'TOC Heading', basedOn: 'Normal', run: { bold: true, size: 28 } },
        { id: 'TOC1', name: 'toc 1', basedOn: 'Normal' },
        { id: 'TOC2', name: 'toc 2', basedOn: 'Normal', paragraph: { indent: { left: 240 } } },
        { id: 'TOC3', name: 'toc 3', basedOn: 'Normal', paragraph: { indent: { left: 480 } } },
      ],
    },
    numbering: {
      config: [
        { reference: 'bullets', levels: levels(false) },
        { reference: 'numbers', levels: levels(true) },
        { reference: 'multilevel', levels: levels(true, true) },
      ],
    },
    comments: commentDefs.length ? { children: commentDefs } : undefined,
    footnotes: ctx.footnotes,
    ...(ctx.endnoteN ? { endnotes: ctx.endnotes } : {}),
    sections: [
      {
        properties: {
          titlePage: first,
          page: {
            size: { width: page.orientation === 'landscape' ? ph : pw, height: page.orientation === 'landscape' ? pw : ph, orientation: page.orientation === 'landscape' ? PageOrientation.LANDSCAPE : PageOrientation.PORTRAIT },
            margin: { top: tw(page.margins.top), right: tw(page.margins.right), bottom: tw(page.margins.bottom), left: tw(page.margins.left), header: 708, footer: 708 },
            ...(bline ? { borders: { pageBorders: { display: PageBorderDisplay.ALL_PAGES, offsetFrom: PageBorderOffsetFrom.PAGE }, pageBorderTop: bline, pageBorderRight: bline, pageBorderBottom: bline, pageBorderLeft: bline } } : {}),
          },
          ...(page.columns > 1 ? { column: { count: page.columns, space: tw(page.columnGap), equalWidth: true } } : {}),
          ...(set?.lineNumbers ? { lineNumbers: { countBy: 1, restart: 'newPage', distance: 284 } } : {}),
        },
        headers,
        footers,
        children,
      },
    ],
  } as never)
  const buf = await Packer.toArrayBuffer(document)
  return new Uint8Array(buf)
}
