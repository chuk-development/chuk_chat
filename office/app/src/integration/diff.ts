/*
 * Compare two versions of a document (version history, "Vergleichen").
 *
 *   Docs    word diff of the text, paragraph by paragraph
 *   Sheets  changed, added and removed cells per sheet (input values: numbers, text, formulas)
 *   Slides  added, removed and changed elements per slide (by element id)
 *
 * The pure parts (diffTokens, diffCells, diffDecks) are tested on plain
 * data; the extract* functions read a Y.Doc with the editor package's own
 * model (each loads its package on demand).
 */
import type * as Y from 'yjs'

/* Text: Myers diff over tokens */

export type Op = 'eq' | 'ins' | 'del'
export interface Seg {
  op: Op
  text: string
}

/** Words, spaces and punctuation as separate tokens; "\n" ends a paragraph. */
export function tokenize(s: string): string[] {
  return s.match(/\n|[\p{L}\p{N}_]+|[^\S\n]+|[^\p{L}\p{N}_\s]/gu) ?? []
}

/** Myers O((N+M)D) diff of two token lists, merged into runs. */
export function diffTokens(a: string[], b: string[]): Seg[] {
  const n = a.length
  const m = b.length
  const max = n + m
  const v = new Int32Array(2 * max + 2)
  const trace: Int32Array[] = []
  let found = false
  for (let d = 0; d <= max && !found; d++) {
    trace.push(v.slice())
    for (let k = -d; k <= d; k += 2) {
      let x = k === -d || (k !== d && v[max + k - 1] < v[max + k + 1]) ? v[max + k + 1] : v[max + k - 1] + 1
      let y = x - k
      while (x < n && y < m && a[x] === b[y]) {
        x++
        y++
      }
      v[max + k] = x
      if (x >= n && y >= m) {
        found = true
        break
      }
    }
  }
  // Walk back through the trace.
  const ops: { op: Op; tok: string }[] = []
  let x = n
  let y = m
  for (let d = trace.length - 1; d >= 0 && (x > 0 || y > 0); d--) {
    const vv = trace[d]
    const k = x - y
    const prevK = k === -d || (k !== d && vv[max + k - 1] < vv[max + k + 1]) ? k + 1 : k - 1
    const prevX = vv[max + prevK]
    const prevY = prevX - prevK
    while (x > prevX && y > prevY) {
      ops.push({ op: 'eq', tok: a[x - 1] })
      x--
      y--
    }
    if (d === 0) break
    if (x === prevX) ops.push({ op: 'ins', tok: b[y - 1] })
    else ops.push({ op: 'del', tok: a[x - 1] })
    x = prevX
    y = prevY
  }
  while (x > 0 && y > 0) {
    ops.push({ op: 'eq', tok: a[x - 1] })
    x--
    y--
  }
  ops.reverse()
  const out: Seg[] = []
  for (const o of ops) {
    const last = out[out.length - 1]
    if (last && last.op === o.op) last.text += o.tok
    else out.push({ op: o.op, text: o.tok })
  }
  return out
}

/** Word diff of two texts. */
export function diffText(a: string, b: string): Seg[] {
  return diffTokens(tokenize(a), tokenize(b))
}

/** Split runs into paragraphs at "\n" (a paragraph keeps its runs). */
export function paragraphs(segs: Seg[]): Seg[][] {
  const out: Seg[][] = [[]]
  for (const s of segs) {
    const parts = s.text.split('\n')
    parts.forEach((p, i) => {
      if (i > 0) out.push([])
      if (p) out[out.length - 1].push({ op: s.op, text: p })
    })
  }
  return out.filter((p, i) => p.length > 0 || (i > 0 && i < out.length - 1))
}

export function countChanges(segs: Seg[]): { ins: number; del: number } {
  let ins = 0
  let del = 0
  for (const s of segs) {
    const words = (s.text.match(/[\p{L}\p{N}_]+/gu) ?? []).length
    if (s.op === 'ins') ins += words
    else if (s.op === 'del') del += words
  }
  return { ins, del }
}

/* Sheets: cells */

export type CellMap = Record<string, string>
export interface SheetCells {
  name: string
  cells: CellMap
}

export type CellChange = { ref: string; kind: 'added' | 'removed' | 'changed'; before?: string; after?: string }

export function diffCells(a: CellMap, b: CellMap): CellChange[] {
  const out: CellChange[] = []
  for (const ref of new Set([...Object.keys(a), ...Object.keys(b)])) {
    const x = a[ref]
    const y = b[ref]
    if (x === y) continue
    if (x === undefined) out.push({ ref, kind: 'added', after: y })
    else if (y === undefined) out.push({ ref, kind: 'removed', before: x })
    else out.push({ ref, kind: 'changed', before: x, after: y })
  }
  return out.sort((p, q) => refOrder(p.ref) - refOrder(q.ref))
}

/** "B12" -> [row 11, col 1] */
export function parseRef(ref: string): [number, number] {
  const m = /^([A-Z]+)(\d+)$/.exec(ref)
  if (!m) return [0, 0]
  let col = 0
  for (const ch of m[1]) col = col * 26 + (ch.charCodeAt(0) - 64)
  return [Number(m[2]) - 1, col - 1]
}

export function colLetters(col: number): string {
  let s = ''
  let n = col + 1
  while (n > 0) {
    const r = (n - 1) % 26
    s = String.fromCharCode(65 + r) + s
    n = Math.floor((n - 1) / 26)
  }
  return s
}

function refOrder(ref: string): number {
  const [r, c] = parseRef(ref)
  return r * 100000 + c
}

/** Sheets of two versions matched by name (renamed sheets count as removed + added). */
export function diffSheets(a: SheetCells[], b: SheetCells[]): { name: string; status: 'same' | 'added' | 'removed' | 'changed'; changes: CellChange[]; cells: CellMap; before: CellMap }[] {
  const names = [...new Set([...b.map((s) => s.name), ...a.map((s) => s.name)])]
  return names.map((name) => {
    const x = a.find((s) => s.name === name)
    const y = b.find((s) => s.name === name)
    const changes = diffCells(x?.cells ?? {}, y?.cells ?? {})
    const status = !x ? 'added' : !y ? 'removed' : changes.length ? 'changed' : 'same'
    return { name, status, changes, cells: y?.cells ?? {}, before: x?.cells ?? {} }
  })
}

/* Slides: elements */

export interface ElementLike {
  id: string
  x: number
  y: number
  w: number
  h: number
  [k: string]: unknown
}
export interface SlideLike {
  id: string
  elements: ElementLike[]
  [k: string]: unknown
}

export type ElementChange = { id: string; kind: 'added' | 'removed' | 'changed'; box: { x: number; y: number; w: number; h: number } }

export interface SlideDiff {
  id: string
  /** Index in the newer version (or in the older one for removed slides). */
  index: number
  status: 'same' | 'added' | 'removed' | 'changed'
  changes: ElementChange[]
  /** Something other than elements changed (layout, background, notes, transition). */
  slideChanged: boolean
}

const stable = (o: unknown): string => JSON.stringify(o, (_k, v) => (v && typeof v === 'object' && !Array.isArray(v) ? Object.fromEntries(Object.entries(v).sort(([p], [q]) => p.localeCompare(q))) : v))

export function diffDecks(a: SlideLike[], b: SlideLike[]): SlideDiff[] {
  const out: SlideDiff[] = []
  b.forEach((s, index) => {
    const old = a.find((x) => x.id === s.id)
    if (!old) return out.push({ id: s.id, index, status: 'added', changes: s.elements.map((e) => ({ id: e.id, kind: 'added' as const, box: box(e) })), slideChanged: false })
    const changes: ElementChange[] = []
    for (const e of s.elements) {
      const o = old.elements.find((x) => x.id === e.id)
      if (!o) changes.push({ id: e.id, kind: 'added', box: box(e) })
      else if (stable(o) !== stable(e)) changes.push({ id: e.id, kind: 'changed', box: box(e) })
    }
    for (const o of old.elements) if (!s.elements.some((e) => e.id === o.id)) changes.push({ id: o.id, kind: 'removed', box: box(o) })
    const rest = (x: SlideLike) => stable({ ...x, elements: undefined, index: undefined })
    const slideChanged = rest(old) !== rest(s)
    out.push({ id: s.id, index, status: changes.length || slideChanged ? 'changed' : 'same', changes, slideChanged })
  })
  a.forEach((s, index) => {
    if (!b.some((x) => x.id === s.id)) out.push({ id: s.id, index, status: 'removed', changes: [], slideChanged: false })
  })
  return out
}

const box = (e: ElementLike) => ({ x: e.x, y: e.y, w: e.w, h: e.h })

/* Extraction from a Y.Doc (package models) */

/** Plain text of a Docs document: one line per block (tables: cells with tabs). */
export async function extractDocsText(doc: Y.Doc): Promise<string> {
  const { readDoc, getDocsSchema } = await import('@office/docs')
  const root = readDoc(doc, getDocsSchema())
  const lines: string[] = []
  root.forEach((block) => {
    if (block.type.name === 'table') {
      block.forEach((row) => {
        const cells: string[] = []
        row.forEach((cell) => cells.push(cell.textContent))
        lines.push(cells.join('\t'))
      })
    } else if (block.type.name === 'bulletList' || block.type.name === 'orderedList' || block.type.name === 'taskList') {
      block.forEach((item) => lines.push(`• ${item.textContent}`))
    } else lines.push(block.textContent)
  })
  return lines.join('\n')
}

/** Id context of a sheet (the part of the package's IdContext used here). */
interface RefCtx {
  colIndex(sid: string, id: string): number | undefined
  rowIndex(sid: string, id: string): number | undefined
  sheetNameById(sid: string): string | undefined
}

/** Stored formulas keep row/column ids (⟦col,row⟧); show them as A1 text again. */
export function decodeFormulaRefs(f: string, sid: string, ctx: RefCtx): string {
  return f.replace(/\u27E6([^\u27E7]*)\u27E7/g, (_m, body: string) => {
    let sheet = sid
    let pre = ''
    const bang = body.indexOf('!')
    if (bang >= 0) {
      sheet = body.slice(0, bang)
      body = body.slice(bang + 1)
      const name = ctx.sheetNameById(sheet)
      if (name === undefined) return '#REF!'
      pre = (/^[\p{L}_][\p{L}\p{N}_]*$/u.test(name) ? name : `'${name.replace(/'/g, "''")}'`) + '!'
    }
    const [cp, rp] = body.split(',')
    const part = (p: string, resolve: (id: string) => number | undefined) => {
      const abs = p.startsWith('$')
      const b = abs ? p.slice(1) : p
      return { abs, idx: b.startsWith('#') ? parseInt(b.slice(1), 10) : resolve(b) }
    }
    const c = part(cp ?? '', (id) => ctx.colIndex(sheet, id))
    const r = part(rp ?? '', (id) => ctx.rowIndex(sheet, id))
    if (c.idx === undefined || r.idx === undefined || Number.isNaN(c.idx) || Number.isNaN(r.idx)) return '#REF!'
    return `${pre}${c.abs ? '$' : ''}${colLetters(c.idx)}${r.abs ? '$' : ''}${r.idx + 1}`
  })
}

function cellText(v: unknown, decode: (f: string) => string = (f) => f): string {
  if (v === null || v === undefined) return ''
  if (typeof v === 'object') {
    const o = v as { f?: string; e?: string }
    if (o.f !== undefined) {
      const f = decode(o.f)
      return f.startsWith('=') ? f : `=${f}`
    }
    if (o.e !== undefined) return o.e
    return JSON.stringify(v)
  }
  // 0.17300000000000001 -> 0.173 (float noise of stored numbers)
  if (typeof v === 'number') return String(Number(v.toPrecision(12)))
  return String(v)
}

/** Input values of every sheet (formulas as text), by A1 reference. */
export async function extractSheetCells(doc: Y.Doc): Promise<SheetCells[]> {
  const { Workbook } = await import('@office/sheets')
  const wb = new Workbook(doc)
  try {
    return wb.sheetIds().map((sid) => {
      const cells: CellMap = {}
      const used = wb.usedRange(sid)
      const ctx = wb.idContext(sid) as unknown as RefCtx
      const decode = (f: string) => decodeFormulaRefs(f, sid, ctx)
      if (used)
        for (let r = used.r0; r <= used.r1; r++)
          for (let c = used.c0; c <= used.c1; c++) {
            const t = cellText(wb.getCell(sid, r, c), decode)
            if (t !== '') cells[`${colLetters(c)}${r + 1}`] = t
          }
      return { name: wb.sheetName(sid), cells }
    })
  } finally {
    wb.destroy()
  }
}

/** Deck snapshot of a Slides document (slides with their elements, size and theme). */
export async function extractDeck(doc: Y.Doc) {
  const { SlidesModel } = await import('@office/slides')
  const m = new SlidesModel(doc)
  return m.snapshot()
}
