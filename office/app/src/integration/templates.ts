/*
 * Real content for "Neu aus Vorlage". The creator writes the template into
 * the (empty, synced) Y.Doc once, before the editor mounts, so it is not an
 * undo step and every collaborator gets the same content.
 * Each writer imports only its own package (separate chunks).
 */
import type * as Y from 'yjs'

import { findTemplate, type DocBlock, type SheetPreview, type Template } from '@/lib/templates'

import type { AppId } from './types'

const ORIGIN = { kind: 'template' }

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')

export function docBlocksToHtml(blocks: DocBlock[]): string {
  const out: string[] = []
  let list: string[] = []
  const flush = () => {
    if (list.length) out.push(`<ul>${list.map((t) => `<li><p>${esc(t)}</p></li>`).join('')}</ul>`)
    list = []
  }
  for (const b of blocks) {
    if (b.t === 'li') {
      list.push(b.text)
      continue
    }
    flush()
    switch (b.t) {
      case 'h1':
        out.push(`<h1>${esc(b.text)}</h1>`)
        break
      case 'h2':
        out.push(`<h2>${esc(b.text)}</h2>`)
        break
      case 'meta':
        out.push(`<p><em>${esc(b.text)}</em></p>`)
        break
      case 'small':
        out.push(`<p><span style="font-size: 9pt">${esc(b.text)}</span></p>`)
        break
      case 'right':
        out.push(`<p style="text-align: right">${esc(b.text)}</p>`)
        break
      case 'quote':
        out.push(`<blockquote><p>${esc(b.text)}</p></blockquote>`)
        break
      case 'p':
        out.push(`<p>${esc(b.text)}</p>`)
        break
      case 'gap':
        out.push('<p></p>')
        break
      case 'rule':
        out.push('<hr>')
        break
      case 'table': {
        const [head, ...rest] = b.rows
        out.push(`<table><tr>${head.map((c) => `<th><p>${esc(c)}</p></th>`).join('')}</tr>${rest.map((r) => `<tr>${r.map((c) => `<td><p>${esc(c)}</p></td>`).join('')}</tr>`).join('')}</table>`)
        break
      }
    }
  }
  flush()
  return out.join('\n')
}

/** "28.400 €" -> 28400 (currency), "15,1 %" -> 0.151 (percent), "7,75" -> 7.75; else text. */
export function parseGermanCell(t: string): { v: number | string; fmt?: 'currency' | 'percent' | 'number' } {
  const s = t.trim()
  const m = /^(-?[\d.]+(?:,\d+)?)\s*(€|%)?$/.exec(s)
  if (!m || !/\d/.test(m[1])) return { v: t }
  if (/^\d{1,2}\.\d{1,2}\.$/.test(s)) return { v: t }
  const n = Number(m[1].replace(/\./g, '').replace(',', '.'))
  if (!Number.isFinite(n)) return { v: t }
  if (m[2] === '€') return { v: n, fmt: 'currency' }
  if (m[2] === '%') return { v: n / 100, fmt: 'percent' }
  return { v: n, fmt: m[1].includes(',') ? 'number' : undefined }
}

const COL = (c: number) => String.fromCharCode(65 + c)

async function writeDocs(doc: Y.Doc, t: Template) {
  const { getDocsSchema, importDoc, writeDoc, setSetting } = await import('@office/docs')
  const html = docBlocksToHtml(t.doc ?? [])
  const res = await importDoc(new TextEncoder().encode(html), 'html', getDocsSchema())
  writeDoc(doc, res.doc, ORIGIN)
  setSetting(doc, 'title', t.name)
}

async function writeSheets(doc: Y.Doc, t: Template) {
  const { Workbook, loadWorkbookData, NUMBER_FORMATS } = await import('@office/sheets')
  const p: SheetPreview = t.sheet!
  const cells: { row: number; col: number; v?: number | string | { f: string }; style?: Record<string, unknown> }[] = []
  let row = 0
  if (p.title) {
    cells.push({ row, col: 0, v: p.title, style: { font: { b: true, sz: 14 } } })
    row += 2
  }
  const head = row
  p.header.forEach((h, c) => cells.push({ row, col: c, v: h, style: { font: { b: true }, fill: '#f4f4f5', border: { b: { style: 'thin', color: '#a1a1aa' } }, ...(p.numCols?.includes(c) ? { align: { h: 'right' } } : {}) } }))
  row++
  const first = row
  p.rows.forEach((r, i) => {
    const total = p.totalRow && i === p.rows.length - 1 && /^(Summe|Gesamt|Woche)$/.test(r[0] || r[1])
    r.forEach((text, c) => {
      if (text === '') return
      const parsed = parseGermanCell(text)
      const fmt = parsed.fmt === 'currency' && Number.isInteger(parsed.v) ? NUMBER_FORMATS.currency0 : parsed.fmt ? NUMBER_FORMATS[parsed.fmt] : undefined
      const style: Record<string, unknown> = { ...(fmt ? { numFmt: fmt } : {}), ...(total ? { font: { b: true }, border: { t: { style: 'thin', color: '#a1a1aa' } } } : {}) }
      // Totals as real formulas over the rows above (only where a simple sum fits).
      const sumCol = total && typeof parsed.v === 'number' && parsed.fmt !== 'percent' && p.rows.slice(0, -1).every((x) => x[c] === '' || typeof parseGermanCell(x[c]).v === 'number')
      const v = sumCol ? { f: `=SUM(${COL(c)}${first + 1}:${COL(c)}${row})` } : parsed.v
      cells.push({ row, col: c, v, style: Object.keys(style).length ? style : undefined })
    })
    row++
  })
  void head
  const widths = new Map<number, number>(p.header.map((h, c) => [c, Math.max(100, Math.min(240, 24 + 8 * Math.max(h.length, ...p.rows.map((r) => (r[c] ?? '').length))))]))
  const wb = new Workbook(doc)
  loadWorkbookData(
    wb,
    {
      sheets: [{ name: 'Tabelle1', frozenRows: head + 1, cells: cells as never, colWidths: widths, rowHeights: new Map(), hiddenRows: [], hiddenCols: [], merges: [], cf: [], validations: [], charts: [] }],
      names: [],
    },
    ORIGIN,
  )
  wb.destroy()
}

async function writeSlides(doc: Y.Doc, t: Template) {
  const { SlidesModel, textToParagraphs } = await import('@office/slides')
  const s = t.slide!
  const m = new SlidesModel(doc)
  m.localOrigin = ORIGIN
  m.init({ theme: s.dark ? 'dunkel' : 'hell', firstSlide: false })
  const P = (text: string, list = false) => textToParagraphs(list ? text.split('\n').map((l) => `- ${l}`).join('\n') : text)
  const items = s.items ?? []
  m.transact(() => {
    let i = 0
    m.addSlide('titel', i++, { title: P(s.title), subtitle: P(s.subtitle ?? t.description) })
    if (s.layout === 'columns' && items.length) m.addSlide('zwei-spalten', i++, { title: P(s.title), body: P(items.slice(0, 2).join('\n'), true), body2: P(items.slice(2).join('\n') || ' ', true) })
    else if (s.layout === 'stats' && items.length) m.addSlide('titel-inhalt', i++, { title: P(s.title), body: P(items.map((x) => x.split('|').reverse().join(': ')).join('\n'), true) })
    else if (items.length) m.addSlide('titel-inhalt', i++, { title: P(s.title), body: P(items.join('\n'), true) })
    else if (s.layout === 'split') m.addSlide('titel-inhalt', i++, { title: P(s.title), body: P(s.subtitle ?? '') })
    m.addSlide('abschnitt', i, { title: P('Vielen Dank'), subtitle: P('Fragen und nächste Schritte') })
  })
}

/** Write a template into an empty document. Unknown or blank template: nothing. */
export async function applyTemplate(app: AppId, doc: Y.Doc, templateId: string): Promise<boolean> {
  const t = findTemplate(templateId)
  if (!t || t.app !== app) return false
  if (app === 'docs' && t.doc) await writeDocs(doc, t)
  else if (app === 'sheets' && t.sheet) await writeSheets(doc, t)
  else if (app === 'slides' && t.slide) await writeSlides(doc, t)
  else return false
  return true
}

/** True when the Y.Doc has no content of the given editor yet. */
export function isEmptyDoc(app: AppId, doc: Y.Doc): boolean {
  if (app === 'docs') return doc.getXmlFragment('default').length === 0
  if (app === 'sheets') return doc.getArray('sheets').length === 0
  return !doc.getMap('deck').has('v')
}
