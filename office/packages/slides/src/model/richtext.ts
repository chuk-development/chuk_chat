import * as Y from 'yjs'

import type { Align, ListKind, Paragraph, Run } from './schema'
import { safeCssColor, safeCssFont, safeLinkUrl } from '../security/url'

/*
 * Rich text of a text box is one Y.Text in Quill delta form:
 * inline marks are attributes on the characters (bold, italic, underline,
 * strike, color, size "24px", font, link); paragraph attributes (align,
 * list, indent) sit on the "\n" that ends the paragraph. The text always
 * ends with "\n". This is the format y-quill binds to, so the in-place
 * editor and the model agree without conversion.
 */

export interface DeltaOp {
  insert: string | object
  attributes?: Record<string, unknown>
}

const INLINE_KEYS = ['bold', 'italic', 'underline', 'strike', 'color', 'size', 'font', 'link'] as const

function runAttrs(r: Run): Record<string, unknown> | undefined {
  const a: Record<string, unknown> = {}
  if (r.bold) a.bold = true
  if (r.italic) a.italic = true
  if (r.underline) a.underline = true
  if (r.strike) a.strike = true
  if (r.color) a.color = r.color
  if (r.size) a.size = `${r.size}px`
  if (r.font) a.font = r.font
  if (r.link) a.link = r.link
  return Object.keys(a).length ? a : undefined
}

function paraAttrs(p: Paragraph): Record<string, unknown> | undefined {
  const a: Record<string, unknown> = {}
  if (p.align && p.align !== 'left') a.align = p.align
  if (p.list) a.list = p.list
  if (p.indent) a.indent = p.indent
  return Object.keys(a).length ? a : undefined
}

export function paragraphsToDelta(paragraphs: Paragraph[]): DeltaOp[] {
  const ops: DeltaOp[] = []
  const list = paragraphs.length ? paragraphs : [{ runs: [] }]
  for (const p of list) {
    for (const r of p.runs) {
      if (!r.text) continue
      const attributes = runAttrs(r)
      ops.push(attributes ? { insert: r.text, attributes } : { insert: r.text })
    }
    const attributes = paraAttrs(p)
    ops.push(attributes ? { insert: '\n', attributes } : { insert: '\n' })
  }
  return ops
}

function parseSize(v: unknown): number | undefined {
  if (typeof v === 'number') return v
  if (typeof v === 'string') {
    const n = parseFloat(v)
    return Number.isFinite(n) ? n : undefined
  }
  return undefined
}

function toRun(text: string, a: Record<string, unknown> | undefined): Run {
  const r: Run = { text }
  if (!a) return r
  if (a.bold) r.bold = true
  if (a.italic) r.italic = true
  if (a.underline) r.underline = true
  if (a.strike) r.strike = true
  if (typeof a.color === 'string') r.color = a.color
  const size = parseSize(a.size)
  if (size) r.size = size
  if (typeof a.font === 'string') r.font = a.font
  if (typeof a.link === 'string') r.link = a.link
  return r
}

function sameMarks(a: Run, b: Run): boolean {
  return INLINE_KEYS.every((k) => {
    const kk = k as keyof Run
    return (a[kk] ?? undefined) === (b[kk] ?? undefined)
  })
}

export function deltaToParagraphs(delta: DeltaOp[]): Paragraph[] {
  const out: Paragraph[] = []
  let runs: Run[] = []
  const push = (r: Run) => {
    const last = runs[runs.length - 1]
    if (last && sameMarks(last, r)) last.text += r.text
    else runs.push(r)
  }
  for (const op of delta) {
    if (typeof op.insert !== 'string') continue
    const parts = op.insert.split('\n')
    parts.forEach((part, i) => {
      if (part) push(toRun(part, op.attributes))
      if (i < parts.length - 1) {
        const p: Paragraph = { runs }
        const a = op.attributes ?? {}
        if (a.align === 'center' || a.align === 'right' || a.align === 'justify') p.align = a.align as Align
        if (a.list === 'bullet' || a.list === 'ordered') p.list = a.list as ListKind
        if (typeof a.indent === 'number' && a.indent > 0) p.indent = a.indent
        out.push(p)
        runs = []
      }
    })
  }
  if (runs.length) out.push({ runs })
  if (!out.length) out.push({ runs: [] })
  return out
}

export function paragraphsToPlain(paragraphs: Paragraph[] | undefined): string {
  if (!paragraphs) return ''
  return paragraphs.map((p) => p.runs.map((r) => r.text).join('')).join('\n')
}

/**
 * Plain text to paragraphs. Lines starting with "- " or "• " become bullets,
 * "1. " ordered list items. Leading spaces in steps of 2 give the indent.
 */
export function textToParagraphs(text: string, base?: Partial<Paragraph>): Paragraph[] {
  const lines = text.replace(/\r\n?/g, '\n').split('\n')
  return lines.map((line) => {
    const m = /^( *)(?:([-•*])|(\d+)[.)]) (.*)$/.exec(line)
    if (m) {
      const indent = Math.floor(m[1].length / 2)
      const p: Paragraph = { ...base, runs: m[4] ? [{ text: m[4] }] : [], list: m[2] ? 'bullet' : 'ordered' }
      if (indent) p.indent = indent
      return p
    }
    return { ...base, runs: line ? [{ text: line }] : [] }
  })
}

/** Replace the whole content of a Y.Text with paragraphs (one transaction expected outside). */
export function setYText(ytext: Y.Text, paragraphs: Paragraph[]): void {
  if (ytext.length) ytext.delete(0, ytext.length)
  ytext.applyDelta(paragraphsToDelta(paragraphs))
}

export function yTextToParagraphs(ytext: Y.Text): Paragraph[] {
  return deltaToParagraphs(ytext.toDelta() as DeltaOp[])
}

/** Apply a mark to the whole text (e.g. bold on the selected boxes). Toggles off when all have it. */
export function formatAll(ytext: Y.Text, key: string, value: unknown): void {
  const len = ytext.length
  if (!len) return
  ytext.format(0, len, { [key]: value })
}

export function allHaveMark(paragraphs: Paragraph[] | undefined, key: keyof Run): boolean {
  if (!paragraphs) return false
  const runs = paragraphs.flatMap((p) => p.runs).filter((r) => r.text.length)
  return runs.length > 0 && runs.every((r) => Boolean(r[key]))
}

/** Set a paragraph attribute (align, list) on every paragraph. */
export function formatParagraphs(ytext: Y.Text, key: 'align' | 'list' | 'indent', value: unknown): void {
  const s = ytext.toString()
  for (let i = 0; i < s.length; i++) {
    if (s[i] === '\n') ytext.format(i, 1, { [key]: value })
  }
}

const ESC: Record<string, string> = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }
export function escapeHtml(s: string): string {
  return s.replace(/[&<>"]/g, (c) => ESC[c])
}

/*
 * paragraphsToHtml feeds dangerouslySetInnerHTML in SlideView: every value
 * from the Y.Doc (any collaborator) is escaped or checked here (SEC-12).
 */
function runHtml(r: Run): string {
  let h = escapeHtml(r.text)
  if (r.strike) h = `<s>${h}</s>`
  if (r.underline) h = `<u>${h}</u>`
  if (r.italic) h = `<em>${h}</em>`
  if (r.bold) h = `<strong>${h}</strong>`
  const st: string[] = []
  const color = safeCssColor(r.color)
  if (color) st.push(`color: ${color}`)
  const size = Number(r.size)
  if (r.size && Number.isFinite(size) && size > 0 && size < 2000) st.push(`font-size: ${size}px`)
  const font = safeCssFont(r.font)
  if (font) st.push(`font-family: ${font}`)
  if (st.length) h = `<span style="${escapeHtml(st.join('; '))}">${h}</span>`
  const link = safeLinkUrl(r.link)
  if (link) h = `<a href="${escapeHtml(link)}" rel="noopener noreferrer" target="_blank">${h}</a>`
  return h
}

/**
 * HTML in the same structure Quill 2 writes, so the static render and the
 * in-place editor share one stylesheet (quill.core.css + ours).
 */
export function paragraphsToHtml(paragraphs: Paragraph[]): string {
  let html = ''
  let inList = false
  for (const p of paragraphs) {
    const cls: string[] = []
    if (p.align === 'center' || p.align === 'right' || p.align === 'justify') cls.push(`ql-align-${p.align}`)
    const indent = Math.floor(Number(p.indent))
    if (indent > 0 && indent <= 8) cls.push(`ql-indent-${indent}`)
    const inner = p.runs.filter((r) => r.text).map(runHtml).join('') || '<br>'
    const clsAttr = cls.length ? ` class="${cls.join(' ')}"` : ''
    if (p.list) {
      if (!inList) {
        html += '<ol>'
        inList = true
      }
      html += `<li data-list="${p.list === 'ordered' ? 'ordered' : 'bullet'}"${clsAttr}><span class="ql-ui" contenteditable="false"></span>${inner}</li>`
    } else {
      if (inList) {
        html += '</ol>'
        inList = false
      }
      html += `<p${clsAttr}>${inner}</p>`
    }
  }
  if (inList) html += '</ol>'
  return html
}
