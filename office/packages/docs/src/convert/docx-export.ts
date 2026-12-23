import {
  AlignmentType,
  BorderStyle,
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
import type { Mark, Node as PMNode } from '@tiptap/pm/model'
import { decodeDataUrl } from './image'
import { collectHeadings } from '../extensions/nodes'
import { DEFAULT_FOOTER } from '../collab/ydoc'
import { cssColorToHex, cssSizeToPt, firstFamily } from './css'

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
}

const CONTENT_TWIPS = 11906 - 2 * 1440 // A4 width minus 2.54 cm margins
const CONTENT_PX = 602
const TWIPS_PER_INDENT = 709 // 1.25 cm

type Mutable<T> = { -readonly [K in keyof T]: T[K] }

interface Ctx {
  events: { pos: number; kind: 'start' | 'end'; n: number }[]
  ev: number
  footnotes: Record<number, { children: Paragraph[] }>
  footnoteN: number
  revision: number
  orderedInstance: number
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
  if (link && !del && !ins) return [new ExternalHyperlink({ link: String(link.attrs.href ?? ''), children: [run as TextRun] })]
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
      if (child.type.name === 'hardBreak') out.push(new TextRun({ text: '', break: 1 }))
      else if (child.type.name === 'footnote') {
        const n = ++ctx.footnoteN
        ctx.footnotes[n] = { children: [new Paragraph({ children: [new TextRun(String(child.attrs.text ?? ''))] })] }
        out.push(new FootnoteReferenceRun(n))
      } else if (child.type.name === 'image') {
        const img = imageRun(child)
        if (img) out.push(img)
      }
    }
  })
  commentEvents(ctx, contentStart + block.content.size, true, out)
  return out
}

function imageRun(node: PMNode): ImageRun | null {
  const img = decodeDataUrl(String(node.attrs.src ?? ''))
  if (!img || img.ext === 'svg') return null
  let w = (node.attrs.width as number | null) ?? img.width
  w = Math.min(w, CONTENT_PX)
  const h = Math.round((w * img.height) / Math.max(1, img.width))
  return new ImageRun({
    type: img.ext,
    data: img.bytes,
    transformation: { width: Math.round(w), height: h },
    altText: { name: String(node.attrs.alt ?? 'Bild'), description: String(node.attrs.alt ?? ''), title: String(node.attrs.title ?? '') },
  })
}

function paraOptions(node: PMNode) {
  const a = node.attrs
  const align = a.textAlign as string | undefined
  return {
    alignment:
      align === 'center' ? AlignmentType.CENTER : align === 'right' ? AlignmentType.RIGHT : align === 'justify' ? AlignmentType.JUSTIFIED : undefined,
    indent: a.indent ? { left: a.indent * TWIPS_PER_INDENT } : undefined,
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

const HEADINGS = [HeadingLevel.HEADING_1, HeadingLevel.HEADING_2, HeadingLevel.HEADING_3, HeadingLevel.HEADING_4]

function blocks(node: PMNode, pos: number, ctx: Ctx, extra: { style?: string; listLevel?: number; numbering?: { reference: string; level: number; instance?: number } } = {}): FileChild[] {
  // `pos` is the position before `node`.
  const contentStart = pos + 1
  switch (node.type.name) {
    case 'paragraph':
      return [
        new Paragraph({
          ...paraOptions(node),
          ...(extra.style ? { style: extra.style } : {}),
          ...(extra.numbering ? { numbering: extra.numbering } : {}),
          children: inlineChildren(node, contentStart, ctx),
        }),
      ]
    case 'heading':
      return [
        new Paragraph({
          ...paraOptions(node),
          heading: node.attrs.isTitle ? HeadingLevel.TITLE : HEADINGS[Math.min(4, node.attrs.level) - 1],
          children: inlineChildren(node, contentStart, ctx),
        }),
      ]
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
      return [new Paragraph({ children: run ? [run] : [new TextRun(`[Bild${node.attrs.alt ? ': ' + node.attrs.alt : ''}]`)] })]
    }
    case 'horizontalRule':
      return [new Paragraph({ style: 'HorizontalLine', border: { bottom: { style: BorderStyle.SINGLE, size: 6, color: 'D4D4D8', space: 1 } }, children: [] })]
    case 'pageBreak':
      return [new Paragraph({ children: [new PageBreak()] })]
    case 'tableOfContents': {
      const docNode = ctx as unknown as { doc?: PMNode }
      const entries = docNode.doc ? collectHeadings(docNode.doc) : []
      return [
        new Paragraph({ style: 'TOCHeading', children: [new TextRun('Inhaltsverzeichnis')] }),
        ...entries.map((e) => new Paragraph({ style: `TOC${Math.min(3, e.level)}`, children: [new TextRun(e.text)] })),
      ]
    }
    default:
      return []
  }
}

function listBlocks(list: PMNode, pos: number, ctx: Ctx, level: number): FileChild[] {
  const out: FileChild[] = []
  const ordered = list.type.name === 'orderedList'
  const task = list.type.name === 'taskList'
  const instance = ordered ? ++ctx.orderedInstance : undefined
  let itemPos = pos + 1
  list.forEach((item) => {
    let childPos = itemPos + 1
    let first = true
    item.forEach((child) => {
      if (['bulletList', 'orderedList', 'taskList'].includes(child.type.name)) {
        out.push(...listBlocks(child, childPos, ctx, level + 1))
      } else if (child.isTextblock) {
        const children = inlineChildren(child, childPos + 1, ctx)
        if (task && first) children.unshift(new TextRun(item.attrs.checked ? '☒ ' : '☐ '))
        out.push(
          new Paragraph({
            ...paraOptions(child),
            ...(first && !task
              ? { numbering: { reference: ordered ? 'numbers' : 'bullets', level: Math.min(level, 8), ...(instance ? { instance } : {}) } }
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
          shading: cell.type.name === 'tableHeader' ? { type: ShadingType.CLEAR, fill: 'F4F4F5', color: 'auto' } : undefined,
        }),
      )
      cellPos += cell.nodeSize
    })
    rows.push(new TableRow({ children: cells, tableHeader: header && ri === 0 }))
    rowPos += row.nodeSize
  })
  return new Table({ rows, width: { size: CONTENT_TWIPS, type: WidthType.DXA }, columnWidths: Array(cols).fill(colW) })
}

function footerChildren(template: string): Paragraph {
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

/** Build a .docx (Word 2007+) from the document. Returns the file bytes. */
export async function docToDocx(doc: PMNode, opts: DocxExportOptions = {}): Promise<Uint8Array> {
  const ctx: Ctx & { doc: PMNode } = { events: [], ev: 0, footnotes: {}, footnoteN: 0, revision: 1, orderedInstance: 0, doc }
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
  const levels = (ordered: boolean) =>
    Array.from({ length: 9 }, (_, i) => ({
      level: i,
      format: ordered ? LevelFormat.DECIMAL : LevelFormat.BULLET,
      text: ordered ? `%${i + 1}.` : bulletText[i % 3],
      alignment: AlignmentType.LEFT,
      style: { paragraph: { indent: { left: 720 * (i + 1), hanging: 360 } } },
    }))

  const header = opts.header?.trim()
  const document = new Document({
    title: opts.title || undefined,
    creator: 'Chuk Office',
    styles: {
      default: {
        document: { run: { font: 'Geist', size: 22 }, paragraph: { spacing: { after: 120, line: 264 } } },
        title: { run: { font: 'Geist', size: 52, bold: true, color: '09090B' }, paragraph: { spacing: { after: 160 } } },
        heading1: { run: { font: 'Geist', size: 42, bold: true, color: '09090B' }, paragraph: { spacing: { before: 360, after: 120 } } },
        heading2: { run: { font: 'Geist', size: 28, bold: true, color: '09090B' }, paragraph: { spacing: { before: 320, after: 80 } } },
        heading3: { run: { font: 'Geist', size: 24, bold: true, color: '09090B' }, paragraph: { spacing: { before: 240, after: 60 } } },
        heading4: { run: { font: 'Geist', size: 22, bold: true, color: '09090B' }, paragraph: { spacing: { before: 200, after: 40 } } },
        hyperlink: { run: { color: '2563EB', underline: {} } },
      },
      paragraphStyles: [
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
      ],
    },
    comments: commentDefs.length ? { children: commentDefs } : undefined,
    footnotes: ctx.footnotes,
    sections: [
      {
        properties: {
          page: { size: { width: 11906, height: 16838 }, margin: { top: 1440, right: 1440, bottom: 1440, left: 1440, header: 708, footer: 708 } },
        },
        headers: header ? { default: new Header({ children: [new Paragraph({ alignment: AlignmentType.CENTER, children: [new TextRun({ text: header, size: 18, color: '71717A' })] })] }) } : undefined,
        footers: { default: new Footer({ children: [footerChildren(opts.footer ?? DEFAULT_FOOTER)] }) },
        children,
      },
    ],
  })
  const buf = await Packer.toArrayBuffer(document)
  return new Uint8Array(buf)
}
