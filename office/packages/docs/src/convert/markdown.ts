import { marked } from 'marked'
import { DOMParser as PMDOMParser, type Mark, type Node as PMNode, type Schema, type Fragment } from '@tiptap/pm/model'
import { bibliographyLine, citationLabel, type Source } from '../collab/ydoc'
import { captionLabels, citedSources, crossRefText, formatDate } from '../extensions/objects'
import { sanitizeHtml } from '../security/sanitizeHtml'
import { checkTextSize } from '../security/limits'

// ---------------------------------------------------------------------------
// Serializer: ProseMirror document -> Markdown (also the AI read view)

export interface MarkdownOptions {
  /** Prefix blocks with `[id] ` (AI read view). */
  ids?: boolean
  /** Replace data URLs of images with a short placeholder (AI read view). */
  shortImages?: boolean
  /** Footnotes inline as `^[text]` (AI view) instead of `[^n]` + definitions. */
  inlineFootnotes?: boolean
  /** Only blocks whose id is in this set (AI read view range). */
  only?: Set<string>
  /** Sources for citations and the bibliography. */
  sources?: Source[]
}

const MARK_ORDER = ['link', 'insertion', 'deletion', 'bold', 'italic', 'underline', 'strike', 'highlight', 'subscript', 'superscript', 'code']

function open(m: Mark): string {
  switch (m.type.name) {
    case 'bold':
      return '**'
    case 'italic':
      return '*'
    case 'strike':
      return '~~'
    case 'code':
      return '`'
    case 'underline':
      return '<u>'
    case 'subscript':
      return '<sub>'
    case 'superscript':
      return '<sup>'
    case 'highlight':
      return '<mark>'
    case 'link':
      return '['
    case 'insertion':
      return '{++'
    case 'deletion':
      return '{--'
    default:
      return ''
  }
}

function close(m: Mark): string {
  switch (m.type.name) {
    case 'bold':
      return '**'
    case 'italic':
      return '*'
    case 'strike':
      return '~~'
    case 'code':
      return '`'
    case 'underline':
      return '</u>'
    case 'subscript':
      return '</sub>'
    case 'superscript':
      return '</sup>'
    case 'highlight':
      return '</mark>'
    case 'link':
      return `](${String(m.attrs.href ?? '').replace(/\)/g, '%29')})`
    case 'insertion':
      return '++}'
    case 'deletion':
      return '--}'
    default:
      return ''
  }
}

function escapeText(t: string): string {
  return t.replace(/([\\*_`[\]<~|])/g, '\\$1')
}

interface Ctx {
  opts: MarkdownOptions
  footnotes: string[]
  doc?: PMNode
}

export function inlineToMarkdown(node: PMNode, ctx: Ctx): string {
  let out = ''
  let stack: Mark[] = []
  const closeTo = (keep: number) => {
    // Move trailing spaces outside closing delimiters.
    const trail = /\s+$/.exec(out)?.[0] ?? ''
    if (stack.length > keep && trail) out = out.slice(0, -trail.length)
    while (stack.length > keep) out += close(stack.pop()!)
    if (trail && !out.endsWith(trail)) out += trail
  }
  node.forEach((child) => {
    const marks = child.marks.filter((m) => MARK_ORDER.includes(m.type.name)).sort((a, b) => MARK_ORDER.indexOf(a.type.name) - MARK_ORDER.indexOf(b.type.name))
    let keep = 0
    while (keep < stack.length && marks.some((m) => m.eq(stack[keep]))) keep++
    closeTo(keep)
    let text: string
    if (child.isText) {
      const isCode = marks.some((m) => m.type.name === 'code')
      text = isCode ? child.text ?? '' : escapeText(child.text ?? '')
    } else if (child.type.name === 'hardBreak') text = '<br>'
    else if (child.type.name === 'footnote') {
      if (ctx.opts.inlineFootnotes) text = `^[${child.attrs.text}]`
      else {
        ctx.footnotes.push(child.attrs.text)
        text = `[^${ctx.footnotes.length}]`
      }
    } else if (child.type.name === 'image') text = imageMd(child, ctx)
    else text = inlineAtomMd(child, ctx)
    const lead = /^\s+/.exec(text)?.[0] ?? ''
    if (lead && marks.length > stack.length) {
      out += lead
      text = text.slice(lead.length)
    }
    for (const m of marks) {
      if (!stack.some((s) => s.eq(m))) {
        out += open(m)
        stack.push(m)
      }
    }
    out += text
  })
  closeTo(0)
  stack = []
  return out
}

function inlineAtomMd(child: PMNode, ctx: Ctx): string {
  const a = child.attrs
  switch (child.type.name) {
    case 'mention':
      return `@${escapeText(String(a.name ?? ''))}`
    case 'dateChip':
      return formatDate(String(a.date ?? ''))
    case 'docChip':
      return a.url ? `[${escapeText(String(a.title ?? ''))}](${String(a.url).replace(/\)/g, '%29')})` : escapeText(String(a.title ?? ''))
    case 'citation':
      return escapeText(citationLabel(ctx.opts.sources?.find((x) => x.id === a.source), a.page ?? undefined))
    case 'crossRef':
      return ctx.doc ? `[${escapeText(crossRefText(ctx.doc, String(a.target ?? ''), a.show, () => null))}](#${a.target})` : `[→](#${a.target})`
    case 'equation':
      return a.display ? `$$${a.latex}$$` : `$${a.latex}$`
    case 'bookmark':
      return ctx.opts.ids ? `<a id="${a.id}"></a>` : ''
    default:
      return child.textContent
  }
}

function imageMd(node: PMNode, ctx: Ctx): string {
  const alt = String(node.attrs.alt ?? '')
  const src = String(node.attrs.src ?? '')
  const extra = node.attrs.wrap && node.attrs.wrap !== 'inline' ? `, ${node.attrs.wrap}` : ''
  if (ctx.opts.shortImages && src.startsWith('data:')) {
    const kb = Math.round((src.length * 3) / 4 / 1024)
    return `![${alt}](bild ${node.attrs.width ? node.attrs.width + 'px, ' : ''}${kb} KB${extra})`
  }
  if (ctx.opts.shortImages && (node.attrs.width || extra)) return `![${alt}](${src} "${node.attrs.width ? node.attrs.width + 'px' : ''}${extra}")`
  return `![${alt}](${src})`
}

function prefixLines(text: string, first: string, rest: string): string {
  return text
    .split('\n')
    .map((l, i) => (i === 0 ? first : rest) + l)
    .join('\n')
}

function cellText(cell: PMNode, ctx: Ctx): string {
  const parts: string[] = []
  cell.forEach((b) => parts.push(b.isTextblock ? inlineToMarkdown(b, ctx) : b.textContent))
  return parts.join('<br>').replace(/\|/g, '\\|').replace(/\n/g, ' ')
}

function tableMd(node: PMNode, ctx: Ctx): string {
  const rows: string[][] = []
  node.forEach((row) => {
    const cells: string[] = []
    row.forEach((cell) => {
      cells.push(cellText(cell, ctx))
      for (let i = 1; i < (cell.attrs.colspan ?? 1); i++) cells.push('')
    })
    rows.push(cells)
  })
  const cols = Math.max(1, ...rows.map((r) => r.length))
  const pad = (r: string[]) => [...r, ...Array(cols - r.length).fill('')]
  const lines = [`| ${pad(rows[0] ?? []).join(' | ')} |`, `|${Array(cols).fill('---').join('|')}|`]
  for (const r of rows.slice(1)) lines.push(`| ${pad(r).join(' | ')} |`)
  return lines.join('\n')
}

function listMd(node: PMNode, ctx: Ctx, depth: number): string[] {
  const lines: string[] = []
  const ordered = node.type.name === 'orderedList'
  const task = node.type.name === 'taskList'
  let n = (node.attrs.start as number) ?? 1
  node.forEach((item) => {
    const marker = ordered ? `${n++}. ` : task ? `- [${item.attrs.checked ? 'x' : ' '}] ` : '- '
    const indent = '  '.repeat(depth)
    const id = ctx.opts.ids && item.attrs.bid ? `[${item.attrs.bid}] ` : ''
    let first = true
    item.forEach((child) => {
      if (child.type.name === 'bulletList' || child.type.name === 'orderedList' || child.type.name === 'taskList') {
        lines.push(...listMd(child, ctx, depth + 1))
      } else {
        const text = blockMd(child, ctx)
        if (first) lines.push(prefixLines(text, `${id}${indent}${marker}`, `${indent}${' '.repeat(marker.length)}`))
        else lines.push(prefixLines(text, `${indent}${' '.repeat(marker.length)}`, `${indent}${' '.repeat(marker.length)}`))
        first = false
      }
    })
  })
  return lines
}

function blockMd(node: PMNode, ctx: Ctx): string {
  switch (node.type.name) {
    case 'paragraph':
      if (node.attrs.caption && ctx.doc) return `*${captionLabels(ctx.doc).get(node.attrs.bid) ?? ''}: ${inlineToMarkdown(node, ctx)}*`
      return inlineToMarkdown(node, ctx)
    case 'heading':
      return `${'#'.repeat(node.attrs.isTitle ? 1 : node.attrs.level)} ${inlineToMarkdown(node, ctx)}`
    case 'blockquote': {
      const inner: string[] = []
      node.forEach((c) => inner.push(blockMd(c, ctx)))
      return prefixLines(inner.join('\n\n'), '> ', '> ')
    }
    case 'codeBlock':
      return '```' + (node.attrs.language ?? '') + '\n' + node.textContent + '\n```'
    case 'bulletList':
    case 'orderedList':
    case 'taskList':
      return listMd(node, ctx, 0).join('\n')
    case 'table':
      return tableMd(node, ctx)
    case 'image':
      return imageMd(node, ctx)
    case 'horizontalRule':
      return '---'
    case 'pageBreak':
      return '<!-- pagebreak -->'
    case 'tableOfContents':
      return '[TOC]'
    case 'textBox': {
      const inner: string[] = []
      node.forEach((c) => inner.push(blockMd(c, ctx)))
      return ['<div data-type="text-box">', ...inner, '</div>'].join('\n\n')
    }
    case 'bibliography': {
      const list = ctx.doc ? citedSources(ctx.doc, ctx.opts.sources ?? []) : []
      return ['## Literaturverzeichnis', ...list.map((x) => escapeText(bibliographyLine(x)))].join('\n\n')
    }
    default:
      return node.textContent
  }
}

const LIST_TYPES = new Set(['bulletList', 'orderedList', 'taskList'])

/** Markdown of the whole document. With `ids`, each block line starts with `[bid] `. */
export function docToMarkdown(doc: PMNode, opts: MarkdownOptions = {}): string {
  const ctx: Ctx = { opts, footnotes: [], doc }
  const blocks: string[] = []
  doc.forEach((node) => {
    if (LIST_TYPES.has(node.type.name)) {
      let lines = listMd(node, ctx, 0)
      if (opts.only) lines = lines.filter((l) => { const m = /^\[([a-z0-9]+)\]/.exec(l); return !m || opts.only!.has(m[1]) })
      if (lines.length) blocks.push(lines.join('\n'))
      return
    }
    if (opts.only && !opts.only.has(node.attrs.bid)) return
    const md = blockMd(node, ctx)
    blocks.push(opts.ids && node.attrs.bid ? `[${node.attrs.bid}] ${md}` : md)
  })
  let out = blocks.join(opts.ids ? '\n' : '\n\n')
  if (ctx.footnotes.length) out += '\n\n' + ctx.footnotes.map((t, i) => `[^${i + 1}]: ${t}`).join('\n')
  return out + '\n'
}

// ---------------------------------------------------------------------------
// Parser: Markdown -> HTML -> ProseMirror

function escAttr(s: string) {
  return s.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;')
}

export function markdownToHtml(md: string): string {
  // Footnote definitions -> inline footnotes.
  const defs = new Map<string, string>()
  md = md.replace(/^\[\^([^\]]+)\]:\s*(.*)$/gm, (_all, id: string, text: string) => {
    defs.set(id, text)
    return ''
  })
  md = md.replace(/\[\^([^\]]+)\]/g, (all, id: string) => (defs.has(id) ? `^[${defs.get(id)}]` : all))
  // Inline footnotes ^[text].
  md = md.replace(/\^\[([^\]]*)\]/g, (_all, t: string) => `<sup data-footnote data-text="${escAttr(t)}"></sup>`)
  // CriticMarkup from the read view: keep insertions, drop deletions.
  md = md.replace(/\{\+\+([\s\S]*?)\+\+\}/g, '$1').replace(/\{--([\s\S]*?)--\}/g, '')
  md = md.replace(/^<!--[ \t]*pagebreak[ \t]*-->[ \t]*$/gim, '<div data-type="page-break"></div>')
  md = md.replace(/^\[TOC\][ \t]*$/gim, '<div data-type="toc"></div>')
  return marked.parse(md, { gfm: true, breaks: false, async: false }) as string
}

/** Fix up HTML from marked (task lists) before ProseMirror parses it. */
function fixTaskLists(root: HTMLElement) {
  root.querySelectorAll('li').forEach((li) => {
    const input = li.querySelector(':scope > input[type="checkbox"], :scope > p > input[type="checkbox"]') as HTMLInputElement | null
    if (!input) return
    const ul = li.parentElement
    if (ul) ul.setAttribute('data-type', 'taskList')
    li.setAttribute('data-type', 'taskItem')
    li.setAttribute('data-checked', input.hasAttribute('checked') ? 'true' : 'false')
    input.remove()
  })
}

/**
 * Untrusted HTML (marked output keeps raw HTML) as an element of an inert
 * document, cleaned (SEC-09): no innerHTML on the live page, no handler or
 * image load can fire, unsafe URLs and elements are gone.
 */
export function htmlToElement(html: string): HTMLElement {
  return sanitizeHtml(html)
}

export function htmlToDoc(html: string | HTMLElement, schema: Schema): PMNode {
  const el = typeof html === 'string' ? htmlToElement(html) : html
  fixTaskLists(el)
  // marked ends code blocks with a newline.
  el.querySelectorAll('pre > code').forEach((c) => {
    const last = c.lastChild
    if (last && last.nodeType === 3 && last.textContent?.endsWith('\n')) last.textContent = last.textContent.slice(0, -1)
  })
  return PMDOMParser.fromSchema(schema).parse(el)
}

/**
 * Deep quotes and indents make marked and ProseMirror recurse once per
 * level; more than 64 levels are cut to 64 (the HTML depth limit) first.
 */
export function clampMarkdownNesting(md: string): string {
  return md.replace(/^(?:[ \t]{0,3}>){65,}/gm, '>'.repeat(64)).replace(/^[ \t]{257,}/gm, ' '.repeat(256))
}

export function markdownToDoc(md: string, schema: Schema): PMNode {
  checkTextSize(md.length)
  return htmlToDoc(markdownToHtml(clampMarkdownNesting(md)), schema)
}

/** Block content for AI inserts. */
export function markdownToFragment(md: string, schema: Schema): Fragment {
  return markdownToDoc(md, schema).content
}
