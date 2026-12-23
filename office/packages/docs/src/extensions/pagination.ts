import { Extension } from '@tiptap/core'
import type { Node as PMNode } from '@tiptap/pm/model'
import { Plugin, PluginKey, type EditorState } from '@tiptap/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@tiptap/pm/view'

/**
 * Paginated view with page decorations.
 *
 * The document stays one ProseMirror DOM. After a change we measure the
 * top-level blocks and put a spacer widget before every block that does not
 * fit on the current page any more (or that follows a manual page break).
 * The spacer covers the rest of the page, the gap and the top margin of the
 * next page. White page sheets, headers and footers are drawn by React in a
 * layer behind the editor, at the same fixed page grid.
 *
 * Blocks that cross the bottom of a page split there when they can: tables
 * between rows, lists between items, quotes between their blocks, paragraphs
 * between lines (at least two lines stay on each page, like Word's widow and
 * orphan control). The split is a spacer widget inside the block. Headings
 * stay with the next block. Short paragraphs (fewer than four lines) move as
 * a whole.
 *
 * Measuring is incremental: a change re-measures from the changed block on and
 * stops as soon as the layout of a block is the same as before (normally one
 * or two blocks while typing). The spacers live in a mapped DecorationSet, so
 * a key press does not rebuild them.
 *
 * Columns (2 or 3): each column is a "slot" with the height of the text area;
 * blocks move as a whole to the next slot and get a CSS transform to their
 * column. Inside columns blocks do not split.
 */

export interface PageLayout {
  pageW: number
  pageH: number
  margin: { top: number; right: number; bottom: number; left: number }
  gap: number
  /** Text columns, default 1. */
  columns?: number
  /** Space between columns, px. */
  colGap?: number
}

export const A4: PageLayout = { pageW: 794, pageH: 1123, margin: { top: 96, right: 96, bottom: 96, left: 96 }, gap: 24 }

export interface FootnoteSpot {
  page: number
  number: number
  text: string
  top: number
}

export interface EndnoteSpot {
  number: number
  text: string
}

export interface LayoutInfo {
  pages: number
  footnotes: FootnoteSpot[]
  endnotes: EndnoteSpot[]
  /** Where the endnotes start (sheet px), or -1. */
  endnotesTop: number
  contentHeight: number
}

/** Page (0-based) of each top-level block, for "page of position" lookups. */
export interface PageMap {
  starts: number[]
  pages: number[]
}

export const paginationKey = new PluginKey<PState>('pagination')

interface PState {
  decos: DecorationSet
}

export interface PaginationOptions {
  getLayout: () => PageLayout
  getPageless: () => boolean
  onLayout: (info: LayoutInfo, map: PageMap) => void
  /** Measuring statistics for the performance test. */
  onMeasure?: (stats: { ms: number; measured: number; blocks: number; full: boolean }) => void
}

/** Footnote area: 11px text, 15px lines, plus the separator line. */
export const NOTE_LINE = 15
export const NOTE_SEP = 16
let measureCtx: CanvasRenderingContext2D | null | undefined
export function noteHeight(text: string, width: number) {
  if (measureCtx === undefined) {
    try {
      measureCtx = document.createElement('canvas').getContext('2d')
      if (measureCtx) measureCtx.font = "11px 'Geist Variable', Geist, sans-serif"
    } catch {
      measureCtx = null
    }
  }
  const w = measureCtx ? measureCtx.measureText(text + ' 00').width : text.length * 5.6
  return Math.max(1, Math.ceil(w / width)) * NOTE_LINE
}

function spacerEl(h: number, cls: string) {
  const el = document.createElement('div')
  el.className = cls
  el.style.height = `${h}px`
  el.dataset.h = String(h)
  el.contentEditable = 'false'
  return el
}

function rowSpacerEl(h: number, cols: number) {
  const tr = document.createElement('tr')
  tr.className = 'od-split-spacer od-row-spacer'
  tr.dataset.h = String(h)
  tr.contentEditable = 'false'
  const td = document.createElement('td')
  td.colSpan = Math.max(1, cols)
  td.style.height = `${h}px`
  tr.appendChild(td)
  return tr
}

function lineSpacerEl(h: number) {
  const s = document.createElement('span')
  s.className = 'od-split-spacer od-line-spacer'
  s.style.height = `${h}px`
  s.dataset.h = String(h)
  s.contentEditable = 'false'
  return s
}

// ---------------------------------------------------------------------------
// Per-node caches (nodes are immutable; unchanged blocks keep their object)

interface Notes {
  foot: string[]
  end: string[]
}
const notesCache = new WeakMap<PMNode, Notes>()
function notesOf(node: PMNode): Notes {
  let n = notesCache.get(node)
  if (!n) {
    n = { foot: [], end: [] }
    if (node.type.name !== 'paragraph' || node.textContent.length > 0 || node.childCount > 0) {
      node.descendants((c) => {
        if (c.type.name === 'footnote') (c.attrs.kind === 'endnote' ? n!.end : n!.foot).push(String(c.attrs.text ?? ''))
        return !c.isText
      })
    }
    notesCache.set(node, n)
  }
  return n
}

// ---------------------------------------------------------------------------

interface Block {
  node: PMNode
  offset: number
  dom: HTMLElement | null
  /** Height of the outer spacer before the block now in the DOM. */
  oldOuter: number
}

interface Inner {
  /** Document position of the widget. */
  pos: number
  h: number
  kind: 'row' | 'item' | 'line' | 'child'
  cols: number
}

interface Rec {
  node: PMNode
  offset: number
  /** Flow top of the block (after its outer spacer). */
  top: number
  /** Height without its inner spacers. */
  h: number
  /** Height with its inner spacers. */
  hh: number
  outer: number
  inner: Inner[]
  /** Slot of the block start and end. */
  slot: number
  endSlot: number
  heading: boolean
  pageBreak: 'page' | 'column' | null
}

/** Blocks with their DOM and the spacer widget before each, from the view's desc tree. */
function collectBlocks(view: EditorView): Block[] {
  const out: Block[] = []
  const children = (view as unknown as { docView?: { children: { node?: PMNode; dom: Node; widget?: unknown }[] } }).docView?.children ?? []
  let pending = 0
  let offset = 0
  for (const d of children) {
    if (d.widget) {
      const el = d.dom as HTMLElement
      if (el.classList?.contains('od-page-spacer')) pending += Number(el.dataset.h ?? 0)
      continue
    }
    if (!d.node) continue
    out.push({ node: d.node, offset, dom: d.dom instanceof HTMLElement ? d.dom : null, oldOuter: pending })
    offset += d.node.nodeSize
    pending = 0
  }
  return out
}

function sameInner(a: Inner[], b: Inner[]) {
  if (a.length !== b.length) return false
  for (let i = 0; i < a.length; i++) if (a[i].pos !== b[i].pos || Math.abs(a[i].h - b[i].h) > 0.5) return false
  return true
}

/** Same inner spacers, positions relative to the block (text before the block may have changed). */
function sameInnerRel(a: Rec, b: Rec) {
  if (a.inner.length !== b.inner.length) return false
  for (let i = 0; i < a.inner.length; i++) if (a.inner[i].pos - a.offset !== b.inner[i].pos - b.offset || Math.abs(a.inner[i].h - b.inner[i].h) > 0.5) return false
  return true
}

interface Candidate {
  /** Natural offset from the block top. */
  off: number
  pos: number
  kind: Inner['kind']
  cols: number
  /** Lines: find the position when needed (posAtCoords is slow on long paragraphs). */
  resolve?: () => number
}

/** Places where a block may split, with natural offsets (without old inner spacers). */
function candidates(view: EditorView, b: Block, oldInner: Inner[]): Candidate[] {
  const el = b.dom!
  const node = b.node
  const r0 = el.getBoundingClientRect()
  const scale = el.offsetHeight > 0 ? r0.height / el.offsetHeight : 1
  if (!scale) return []
  const rel = (t: number) => (t - r0.top) / scale
  // Old inner spacers inside the block, measured.
  const spacers: { top: number; h: number }[] = []
  if (oldInner.length) el.querySelectorAll<HTMLElement>('.od-split-spacer').forEach((s) => spacers.push({ top: rel(s.getBoundingClientRect().top), h: Number(s.dataset.h ?? 0) }))
  const natural = (off: number) => {
    let n = off
    for (const s of spacers) if (s.top < off - 0.5) n -= s.h
    return n
  }
  const out: Candidate[] = []
  const name = node.type.name
  if (name === 'table') {
    let cols = 0
    node.firstChild?.forEach((c) => (cols += c.attrs.colspan ?? 1))
    const header = node.firstChild ? (() => {
      let all = true
      node.firstChild!.forEach((c) => (all = all && c.type.name === 'tableHeader'))
      return all
    })() : false
    let p = b.offset + 1
    node.forEach((row, _o, i) => {
      const dom = view.nodeDOM(p) as HTMLElement | null
      if (i > 0 && !(header && i === 1) && dom?.getBoundingClientRect) out.push({ off: natural(rel(dom.getBoundingClientRect().top)), pos: p, kind: 'row', cols })
      p += row.nodeSize
    })
    return out
  }
  if (name === 'bulletList' || name === 'orderedList' || name === 'taskList') {
    // Every list item at any depth, except the very first.
    node.descendants((n, p) => {
      if (n.type.name === 'listItem' || n.type.name === 'taskItem') {
        const pos = b.offset + 1 + p
        if (pos > b.offset + 1) {
          const dom = view.nodeDOM(pos) as HTMLElement | null
          if (dom?.getBoundingClientRect) out.push({ off: natural(rel(dom.getBoundingClientRect().top)), pos, kind: 'item', cols: 0 })
        }
        return true
      }
      return n.type.name === 'bulletList' || n.type.name === 'orderedList' || n.type.name === 'taskList'
    })
    return out
  }
  if (name === 'blockquote' || name === 'textBox') {
    let p = b.offset + 1
    node.forEach((c, _o, i) => {
      const dom = view.nodeDOM(p) as HTMLElement | null
      if (i > 0 && dom?.getBoundingClientRect) out.push({ off: natural(rel(dom.getBoundingClientRect().top)), pos: p, kind: 'child', cols: 0 })
      p += c.nodeSize
    })
    return out
  }
  if (node.isTextblock) {
    // Lines: client rects of the text nodes, grouped by top.
    const lines: { top: number; bottom: number; x: number; y: number }[] = []
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
    const range = document.createRange()
    for (let t = walker.nextNode(); t; t = walker.nextNode()) {
      if ((t.parentElement as HTMLElement | null)?.closest('.collaboration-carets__caret, .od-split-spacer')) continue
      range.selectNodeContents(t)
      for (const r of range.getClientRects()) {
        if (r.height <= 0) continue
        const last = lines[lines.length - 1]
        const mid = r.top + r.height / 2
        if (last && mid < last.bottom) {
          last.bottom = Math.max(last.bottom, r.bottom)
          last.top = Math.min(last.top, r.top)
        } else if (!last || r.top > last.top) lines.push({ top: r.top, bottom: r.bottom, x: r.left, y: r.top + r.height / 2 })
      }
    }
    if (lines.length < 4) return out
    for (let i = 2; i <= lines.length - 2; i++) {
      const l = lines[i]
      // The document position is looked up only for a line where the block really splits.
      out.push({
        off: natural(rel(l.top)),
        pos: -1,
        kind: 'line',
        cols: 0,
        resolve: () => {
          const hit = view.posAtCoords({ left: l.x + 1, top: l.y })
          if (!hit) return -1
          let pos = hit.pos
          try {
            if (view.coordsAtPos(pos).top < l.top - 2 * scale) pos++
          } catch {
            return -1
          }
          return pos <= b.offset + 1 || pos >= b.offset + node.nodeSize - 1 ? -1 : pos
        },
      })
    }
  }
  return out
}

export interface Geometry {
  stride: number
  n: number
  contentH: number
  contentW: number
  colW: number
  slotTop: (v: number) => number
  slotBottom: (v: number, extra?: number) => number
}

export function geometry(layout: PageLayout, reserve: number[] = []): Geometry {
  const stride = layout.pageH + layout.gap
  const n = Math.max(1, layout.columns ?? 1)
  const contentH = layout.pageH - layout.margin.top - layout.margin.bottom
  const contentW = layout.pageW - layout.margin.left - layout.margin.right
  const colGap = layout.colGap ?? 47
  const colW = n > 1 ? (contentW - (n - 1) * colGap) / n : contentW
  return {
    stride,
    n,
    contentH,
    contentW,
    colW,
    slotTop: (v) => v * stride + layout.margin.top,
    slotBottom: (v, extra = 0) => {
      const r = (reserve[Math.floor(v / n)] ?? 0) + extra
      return v * stride + layout.pageH - layout.margin.bottom - (r > 0 ? r + NOTE_SEP : 0)
    },
  }
}

interface RunState {
  recs: Rec[]
  byNode: Map<PMNode, Rec>
  layoutKey: string
}

/**
 * Measure and compute the spacers, starting at block `from` (earlier blocks
 * keep their records). Pure measurement: no DOM writes.
 */
function compute(view: EditorView, layout: PageLayout, blocks: Block[], prev: RunState | null, from: number, oldInnerOf: (b: Block) => Inner[], allowConverge: boolean) {
  const reserve: number[] = []
  const g = geometry(layout, reserve)
  const { stride, n: N, contentH, contentW } = g
  const recs: Rec[] = []
  let measured = 0
  // Records before `from` come from the previous run.
  for (let i = 0; i < from; i++) {
    const r = { ...prev!.recs[i], offset: blocks[i].offset }
    recs.push(r)
    const notes = notesOf(r.node)
    if (notes.foot.length) {
      const page = Math.floor(r.slot / N)
      reserve[page] = (reserve[page] ?? 0) + notes.foot.reduce((a, t) => a + noteHeight(t, contentW), 0)
    }
  }
  let shift = 0
  let converged = -1
  for (let i = from; i < blocks.length; i++) {
    const b = blocks[i]
    const node = b.node
    const el = b.dom
    const before = recs[i - 1]
    const pageBreak: Rec['pageBreak'] = node.type.name === 'pageBreak' ? (node.attrs.kind === 'column' ? 'column' : 'page') : null
    if (!el) {
      recs.push({ node, offset: b.offset, top: before ? before.top + before.hh : layout.margin.top, h: 0, hh: 0, outer: 0, inner: [], slot: before?.endSlot ?? 0, endSlot: before?.endSlot ?? 0, heading: false, pageBreak })
      shift -= b.oldOuter
      continue
    }
    measured++
    const oldInner = oldInnerOf(b)
    const oldInnerH = oldInner.reduce((a, x) => a + x.h, 0)
    const top = el.offsetTop - b.oldOuter + shift
    // A block that is split now: measure it without its spacers. A line spacer that the
    // last edit moved off a line start re-wraps the text after it, so subtracting is not exact.
    let hidden: HTMLElement[] = []
    // An unchanged block keeps its spacers where they were computed: subtracting is exact there.
    if (oldInner.length && !prev?.byNode.has(node)) {
      hidden = [...el.querySelectorAll<HTMLElement>('.od-split-spacer')]
      for (const sp of hidden) sp.style.display = 'none'
    }
    const h = hidden.length ? el.offsetHeight : el.offsetHeight - oldInnerH
    const notes = notesOf(node)
    const notesH = notes.foot.reduce((a, t) => a + noteHeight(t, contentW), 0)
    let sp = 0
    if (before?.pageBreak) {
      // A page break (or column break) before this block.
      const kb = Math.max(0, Math.floor((top - 1) / stride))
      const next = before.pageBreak === 'column' ? kb + 1 : (Math.floor(kb / N) + 1) * N
      sp = Math.max(0, g.slotTop(next) - top)
    } else {
      const v0 = Math.max(0, Math.floor(top / stride))
      if (top >= g.slotBottom(v0) - 1) sp = g.slotTop(v0 + 1) - top
    }
    let place = top + sp
    let v = Math.max(0, Math.floor(place / stride))
    const crossesAt = (y: number, slot: number) => y + h > g.slotBottom(slot, notesH) + 0.5
    let cands: Candidate[] | null = null
    // An unchanged block that was split at the same place before: keep its split
    // (finding line positions again is the slow part of measuring).
    const before0 = prev?.byNode.get(node)
    const reuse = N === 1 && sp === 0 && !!before0 && before0.inner.length > 0 && before0.outer === 0 && Math.abs(before0.top - place) < 0.5 && Math.abs(before0.h - h) < 0.5
    if (!reuse && crossesAt(place, v)) {
      // Splitting is possible in one column only.
      cands = N === 1 ? candidates(view, b, hidden.length ? [] : oldInner) : []
      const fitsFirst = cands.length > 0 && place + cands[0].off <= g.slotBottom(v, notesH) + 0.5
      if (!fitsFirst && place > g.slotTop(v) + 1 && (h <= contentH || cands.length > 0)) {
        // Move the block to the next page (or column).
        const heading = before && before.heading && !before.inner.length && before.outer >= 0 && before.endSlot === v && before.top > g.slotTop(v) + 1 && before.hh < contentH / 2 && i - 1 >= 0
        if (heading) {
          // Keep a heading with the block that follows it: move both.
          const d = g.slotTop(v + 1) - before!.top
          before!.outer += d
          before!.top += d
          before!.slot = before!.endSlot = v + 1
          shift += d
          // The heading's spacer moves this block too; it needs no spacer of its own.
          place = before!.top + before!.hh
          sp = 0
        } else {
          sp = g.slotTop(v + 1) - top
          place = top + sp
        }
        v = Math.floor(place / stride)
      }
      if (!(cands.length && crossesAt(place, v))) cands = null
    }
    sp = Math.max(0, Math.round(sp))
    for (const sp of hidden) sp.style.display = ''
    // Inner spacers for a block that splits.
    const inner: Inner[] = []
    let S = 0
    if (reuse) {
      const delta = b.offset - before0!.offset
      for (const x of before0!.inner) {
        inner.push({ ...x, pos: x.pos + delta })
        S += x.h
      }
    } else if (cands && cands.length && N === 1) {
      const offs = [...cands.map((c) => c.off), h]
      for (let j = 0; j < cands.length; j++) {
        const ys = place + cands[j].off + S
        const ye = place + offs[j + 1] + S
        const k = Math.floor((ys - 0.5) / stride)
        if ((ye > g.slotBottom(k) + 0.5 && ys > g.slotTop(k) + 1) || ys >= g.slotBottom(k) - 1) {
          const gap = Math.max(0, Math.round(g.slotTop(k + 1) - ys))
          const pos = cands[j].resolve ? cands[j].resolve!() : cands[j].pos
          if (gap > 0 && pos > 0) {
            inner.push({ pos, h: gap, kind: cands[j].kind, cols: cands[j].cols })
            S += gap
          }
        }
      }
    }
    const hh = h + S
    const slot = Math.floor((place + 0.5) / stride)
    const endSlot = Math.floor((place + Math.max(0, hh - 1)) / stride)
    const rec: Rec = { node, offset: b.offset, top: place, h, hh, outer: sp, inner, slot, endSlot, heading: node.type.name === 'heading', pageBreak }
    recs.push(rec)
    shift += sp - b.oldOuter + S - oldInnerH
    if (notes.foot.length) {
      const page = Math.floor(slot / N)
      reserve[page] = (reserve[page] ?? 0) + notesH
    }
    // Same layout as before for an unchanged block: the rest is unchanged too.
    if (allowConverge && prev) {
      const old = prev.byNode.get(node)
      if (old && Math.abs(old.top - rec.top) < 0.5 && old.outer === rec.outer && sameInnerRel(old, rec) && !notes.foot.length) {
        const oi = prev.recs.indexOf(old)
        // The following blocks must be the same nodes in the same order.
        if (oi >= 0 && prev.recs.length - oi === blocks.length - i) {
          let same = true
          for (let j = 1; i + j < blocks.length && j < 4; j++) if (prev.recs[oi + j].node !== blocks[i + j].node) same = false
          if (same) {
            for (let j = i + 1; j < blocks.length; j++) {
              const r = { ...prev.recs[oi + (j - i)], offset: blocks[j].offset }
              // Inner widget positions move with the block.
              const delta = r.offset - prev.recs[oi + (j - i)].offset
              if (delta && r.inner.length) r.inner = r.inner.map((x) => ({ ...x, pos: x.pos + delta }))
              recs.push(r)
            }
            converged = i
            break
          }
        }
      }
    }
  }
  return { recs, reserve, measured, converged, g }
}

function decorationsFor(recs: Rec[], layout: PageLayout, doc: PMNode): Decoration[] {
  const decos: Decoration[] = []
  const g = geometry(layout)
  for (const r of recs) {
    if (r.outer > 0) decos.push(Decoration.widget(r.offset, () => spacerEl(r.outer, 'od-page-spacer'), { side: -1, key: `sp${r.outer}`, ignoreSelection: true, outer: true }))
    for (const x of r.inner) {
      const h = x.h
      const make = x.kind === 'row' ? () => rowSpacerEl(h, x.cols) : x.kind === 'line' ? () => lineSpacerEl(h) : () => spacerEl(h, 'od-split-spacer')
      if (x.pos > 0 && x.pos < doc.content.size) decos.push(Decoration.widget(x.pos, make, { side: -1, key: `in${x.kind}${h}`, ignoreSelection: true, inner: true }))
    }
    if (g.n > 1) {
      const c = r.slot % g.n
      const k = Math.floor(r.slot / g.n)
      const dx = c * (g.colW + (layout.colGap ?? 47))
      const dy = (k - r.slot) * g.stride
      if (dx || dy) decos.push(Decoration.node(r.offset, r.offset + r.node.nodeSize, { style: `transform:translate(${dx}px,${dy}px)` }, { column: true }))
    }
  }
  return decos
}

function infoFor(recs: Rec[], reserve: number[], layout: PageLayout): { info: LayoutInfo; map: PageMap } {
  const g = geometry(layout, reserve)
  const N = g.n
  const footnotes: FootnoteSpot[] = []
  const endnotes: EndnoteSpot[] = []
  let fn = 0
  let en = 0
  let lastBottom = layout.margin.top
  let lastSlot = 0
  const starts: number[] = []
  const pages: number[] = []
  for (const r of recs) {
    starts.push(r.offset)
    pages.push(Math.floor(r.slot / N))
    const notes = notesOf(r.node)
    for (const t of notes.foot) footnotes.push({ page: Math.floor(r.slot / N), number: ++fn, text: t, top: r.top })
    for (const t of notes.end) endnotes.push({ number: ++en, text: t })
    if (r.hh > 0 || r.pageBreak) {
      lastSlot = r.endSlot
      lastBottom = r.top + r.hh
    }
  }
  const last = recs[recs.length - 1]
  if (last?.pageBreak) {
    const next = last.pageBreak === 'column' ? lastSlot + 1 : (Math.floor(lastSlot / N) + 1) * N
    lastSlot = next
    lastBottom = g.slotTop(next) + 1
  }
  let endnotesTop = -1
  if (endnotes.length) {
    const h = 28 + endnotes.reduce((a, e) => a + noteHeight(e.text, g.contentW), 0)
    let top = lastBottom + 24
    let slot = Math.floor(top / g.stride)
    if (top + h > g.slotBottom(slot) && top > g.slotTop(slot) + 1) {
      slot = (Math.floor(slot / N) + 1) * N
      top = g.slotTop(slot)
    }
    // Endnotes span the page width; in columns put them on the page of the last slot.
    const page = Math.floor(slot / N)
    endnotesTop = N > 1 ? page * g.stride + (top - slot * g.stride) : top
    lastSlot = Math.max(lastSlot, slot)
    lastBottom = top + h
  }
  const pageCount = Math.max(1, Math.floor(lastSlot / N) + 1, N === 1 ? Math.floor(Math.max(0, lastBottom - 1) / g.stride) + 1 : 1)
  return { info: { pages: pageCount, footnotes, endnotes, endnotesTop, contentHeight: lastBottom }, map: { starts, pages } }
}

/** First changed document position between two docs (null = same). */
function diffStart(a: PMNode, b: PMNode): number | null {
  return a.content.findDiffStart(b.content)
}

export const Pagination = Extension.create<PaginationOptions>({
  name: 'pagination',
  addOptions() {
    return { getLayout: () => A4, getPageless: () => false, onLayout: () => {}, onMeasure: undefined }
  },
  addProseMirrorPlugins() {
    const opts = this.options
    return [
      new Plugin<PState>({
        key: paginationKey,
        state: {
          init: () => ({ decos: DecorationSet.empty }),
          apply(tr, value) {
            const meta = tr.getMeta(paginationKey) as { decos?: DecorationSet; relayout?: boolean } | undefined
            if (meta?.decos) return { decos: meta.decos }
            if (tr.docChanged) return { decos: value.decos.map(tr.mapping, tr.doc) }
            return value
          },
        },
        props: {
          decorations(state) {
            return paginationKey.getState(state)?.decos ?? null
          },
        },
        view(view) {
          let frame = 0
          let lastInfo = ''
          let rounds = 0
          let run: RunState | null = null
          /** Lowest changed position since the last run; -1 = full run. */
          let dirty: number | null = -1

          const innerOf = (state: EditorState) => (b: Block): Inner[] => {
            const ps = paginationKey.getState(state)
            if (!ps) return []
            const found = ps.decos.find(b.offset + 1, b.offset + b.node.nodeSize - 1, (spec) => !!spec.inner)
            return found.map((d) => ({ pos: d.from, h: Number((d.spec.key as string).replace(/^\D+/, '')) || 0, kind: 'child' as const, cols: 0 }))
          }

          const measure = () => {
            frame = 0
            if (view.isDestroyed) return
            const state = view.state
            const ps = paginationKey.getState(state)!
            const layout = opts.getLayout()
            if (opts.getPageless()) {
              if (ps.decos !== DecorationSet.empty && ps.decos.find().length) view.dispatch(state.tr.setMeta(paginationKey, { decos: DecorationSet.empty }).setMeta('addToHistory', false))
              run = null
              dirty = -1
              view.dom.style.minHeight = `${layout.pageH}px`
              const info: LayoutInfo = { pages: 1, footnotes: [], endnotes: [], endnotesTop: -1, contentHeight: view.dom.offsetHeight }
              const key = JSON.stringify(info)
              if (key !== lastInfo) {
                lastInfo = key
                opts.onLayout(info, { starts: [], pages: [] })
              }
              return
            }
            if (!view.dom.isConnected || view.dom.offsetParent === null) return
            const t0 = performance.now()
            const blocks = collectBlocks(view)
            const layoutKey = JSON.stringify(layout)
            let from = 0
            let full = true
            if (run && dirty !== -1 && run.layoutKey === layoutKey) {
              if (dirty == null) {
                from = blocks.length
              } else {
                // Index of the block that holds the change; start one block earlier (a heading kept with it).
                let i = 0
                while (i < blocks.length - 1 && blocks[i + 1].offset <= dirty) i++
                from = Math.max(0, i - 1)
              }
              full = false
              for (let i = 0; i < from; i++) {
                if (!run.recs[i] || run.recs[i].node !== blocks[i].node) {
                  from = 0
                  full = true
                  break
                }
              }
              if (from >= blocks.length && blocks.length !== run.recs.length) {
                from = 0
                full = true
              }
            }
            const res = from >= blocks.length && !full
              ? { recs: run!.recs.map((r, i) => ({ ...r, offset: blocks[i].offset })), reserve: [] as number[], measured: 0, converged: -1, g: geometry(layout) }
              : compute(view, layout, blocks, run, from, innerOf(state), !full)
            // Reserve for footnotes: recompute over all records (cheap, no DOM).
            if (res.converged >= 0 || from >= blocks.length) {
              res.reserve.length = 0
              const g = geometry(layout)
              for (const r of res.recs) {
                const notes = notesOf(r.node)
                if (notes.foot.length) {
                  const page = Math.floor(r.slot / g.n)
                  res.reserve[page] = (res.reserve[page] ?? 0) + notes.foot.reduce((a, t) => a + noteHeight(t, g.contentW), 0)
                }
              }
            }
            const prevRun = run
            run = { recs: res.recs, byNode: new Map(res.recs.map((r) => [r.node, r])), layoutKey }
            dirty = null
            // Decorations: rebuild only what changed.
            let changed = !prevRun || full
            if (!changed) {
              const sameCount = prevRun!.recs.length === res.recs.length
              for (let i = from; i < res.recs.length; i++) {
                const a = res.recs[i]
                // Same index when the block count did not change (an edited block is a new node).
                const o = prevRun!.byNode.get(a.node) ?? (sameCount ? prevRun!.recs[i] : undefined)
                if (!o || o.outer !== a.outer || !sameInner(o.inner.map((x) => ({ ...x, pos: x.pos - o.offset })), a.inner.map((x) => ({ ...x, pos: x.pos - a.offset }))) || (o.slot !== a.slot && geometry(layout).n > 1)) {
                  changed = true
                  break
                }
                if (res.converged >= 0 && i > res.converged) break
              }
              // Spacers on the old DOM that no block claims any more (block deleted).
              if (!changed) {
                const now = ps.decos.find(undefined, undefined, (s) => !!s.outer).length
                const want = res.recs.filter((r) => r.outer > 0).length
                if (now !== want) changed = true
              }
            }
            const { info, map } = infoFor(res.recs, res.reserve, layout)
            const minH = info.pages * (layout.pageH + layout.gap) - layout.gap
            if (view.dom.style.minHeight !== `${minH}px`) view.dom.style.minHeight = `${minH}px`
            if (changed) {
              const decos = DecorationSet.create(state.doc, decorationsFor(res.recs, layout, state.doc))
              rounds++
              view.dispatch(state.tr.setMeta(paginationKey, { decos }).setMeta('addToHistory', false))
              // Measure again after the DOM changed (fonts, images, splits); stop if it does not settle.
              if (rounds < 4) {
                dirty = full ? -1 : blocks[Math.min(from, blocks.length - 1)]?.offset ?? -1
                schedule()
              }
            } else rounds = 0
            opts.onMeasure?.({ ms: performance.now() - t0, measured: res.measured, blocks: blocks.length, full, from, converged: res.converged } as never)
            const key = JSON.stringify(info)
            opts.onLayout(info, map)
            if (key !== lastInfo) lastInfo = key
          }
          const schedule = () => {
            if (!frame) frame = requestAnimationFrame(measure)
          }
          const fullRun = () => {
            dirty = -1
            schedule()
          }
          // Images and fonts change heights after load.
          view.dom.addEventListener('load', fullRun, true)
          document.fonts?.addEventListener?.('loadingdone', fullRun)
          let lastW = 0
          const ro = typeof ResizeObserver !== 'undefined'
            ? new ResizeObserver((entries) => {
                // Width changes re-wrap everything; height changes come from our own spacers or edits.
                const w = entries[0]?.contentRect.width ?? 0
                if (Math.abs(w - lastW) > 0.5) {
                  lastW = w
                  fullRun()
                } else schedule()
              })
            : null
          ro?.observe(view.dom)
          schedule()
          return {
            update(v, prev) {
              const meta = v.state.doc !== prev.doc
              if (meta) {
                rounds = 0
                const d = diffStart(prev.doc, v.state.doc)
                if (d != null && dirty !== -1) dirty = dirty == null ? d : Math.min(dirty, d)
                schedule()
              } else if (paginationKey.getState(v.state) !== paginationKey.getState(prev)) {
                // Our own decorations changed: check once more.
                if (dirty == null) dirty = null
                schedule()
              }
            },
            destroy() {
              if (frame) cancelAnimationFrame(frame)
              view.dom.removeEventListener('load', fullRun, true)
              document.fonts?.removeEventListener?.('loadingdone', fullRun)
              ro?.disconnect()
            },
          }
        },
      }),
    ]
  },
})

/** Ask the pagination to measure again (zoom, pageless switch, page setup, font load). */
export function relayout(view: EditorView) {
  view.dom.dispatchEvent(new Event('load'))
}

/** Page (1-based) of a document position, from a page map. */
export function pageOfPos(map: PageMap, pos: number): number | null {
  const { starts, pages } = map
  if (!starts.length) return null
  let lo = 0
  let hi = starts.length - 1
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1
    if (starts[mid] <= pos) lo = mid
    else hi = mid - 1
  }
  return pages[lo] + 1
}
