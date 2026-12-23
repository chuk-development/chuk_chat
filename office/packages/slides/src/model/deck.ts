import { generateKeyBetween } from 'fractional-indexing'
import * as Y from 'yjs'

import { layoutElements } from './layouts'
import { paragraphsToPlain, setYText, yTextToParagraphs } from './richtext'
import type {
  DeckSize,
  DeckSnapshot,
  Paragraph,
  SlideBackground,
  SlideElement,
  SlideSnapshot,
  SlideTransition,
  Theme,
} from './schema'
import { DEFAULT_THEME, themeById } from './themes'

/*
 * Yjs layout of a deck (one Y.Doc per deck):
 *
 *   getMap('deck')    size: DeckSize, theme: Theme, v: 1
 *   getArray('order') slide ids, in order (duplicates from concurrent moves
 *                     are dropped on read: first one wins)
 *   getMap('slides')  id -> Y.Map {
 *                       id, layout, hidden, background, transition,
 *                       notes: Y.Text,
 *                       elements: Y.Map<id, Y.Map>   // one map per element
 *                     }
 *
 * Element Y.Map: flat keys of SlideElement; rich text is a Y.Text under
 * "text" (Quill delta, see richtext.ts), table cells a Y.Map under "cells"
 * with "row:col" keys. Z-order is a fractional index in "z", so concurrent
 * "bring to front" never conflicts. Each key is last-writer-wins, so two
 * users who change x and fill of one element both keep their change.
 */

export const DECK_VERSION = 1

/** Origin of every change the AI toolset makes. Undo managers track the class. */
export class AiOrigin {
  readonly kind = 'ai' as const
  /** Contract extension (@office/ai): the AI run id, when the agent loop passed it. */
  readonly run?: string
  constructor(
    readonly toolCall: string,
    run?: string,
  ) {
    if (run) this.run = run
  }
}

export function newId(prefix = 'e'): string {
  const a = new Uint8Array(6)
  globalThis.crypto.getRandomValues(a)
  return `${prefix}${Array.from(a, (b) => (b % 36).toString(36)).join('')}`
}

export function sizeFor(ratio: '16:9' | '4:3'): DeckSize {
  return ratio === '4:3' ? { w: 720, h: 540, ratio } : { w: 960, h: 540, ratio }
}

type YEl = Y.Map<unknown>
type YSlide = Y.Map<unknown>

const TEXT_TYPES = new Set(['text', 'shape'])

function compareZ(a: { z: string; id: string }, b: { z: string; id: string }): number {
  if (a.z < b.z) return -1
  if (a.z > b.z) return 1
  return a.id < b.id ? -1 : a.id > b.id ? 1 : 0
}

export class SlidesModel {
  readonly doc: Y.Doc
  readonly deck: Y.Map<unknown>
  readonly order: Y.Array<string>
  readonly slides: Y.Map<YSlide>
  /** Origin used for local user changes (tracked by the undo manager). */
  localOrigin: object = { kind: 'user' }

  constructor(doc: Y.Doc) {
    this.doc = doc
    this.deck = doc.getMap('deck')
    this.order = doc.getArray<string>('order')
    this.slides = doc.getMap<YSlide>('slides')
  }

  get isEmpty(): boolean {
    return !this.deck.has('v')
  }

  /** Seed an empty doc (only the creating client should do this). */
  init(opts: { ratio?: '16:9' | '4:3'; theme?: string; firstSlide?: boolean } = {}): void {
    if (!this.isEmpty) return
    this.transact(() => {
      this.deck.set('v', DECK_VERSION)
      this.deck.set('size', sizeFor(opts.ratio ?? '16:9'))
      this.deck.set('theme', themeById(opts.theme ?? 'hell') ?? DEFAULT_THEME)
      if (opts.firstSlide !== false) this.addSlide('titel')
    })
  }

  transact<T>(fn: () => T, origin: unknown = this.localOrigin): T {
    let out!: T
    this.doc.transact(() => {
      out = fn()
    }, origin)
    return out
  }

  // ---------------------------------------------------------------- reads

  get size(): DeckSize {
    return (this.deck.get('size') as DeckSize | undefined) ?? sizeFor('16:9')
  }

  get theme(): Theme {
    return (this.deck.get('theme') as Theme | undefined) ?? DEFAULT_THEME
  }

  slideIds(): string[] {
    const seen = new Set<string>()
    const out: string[] = []
    for (const id of this.order.toArray()) {
      if (seen.has(id) || !this.slides.has(id)) continue
      seen.add(id)
      out.push(id)
    }
    // Slides that lost their order entry are never dropped.
    const orphans = [...this.slides.keys()].filter((id) => !seen.has(id)).sort()
    return out.concat(orphans)
  }

  slideCount(): number {
    return this.slideIds().length
  }

  slideIndex(id: string): number {
    return this.slideIds().indexOf(id)
  }

  ySlide(id: string): YSlide | undefined {
    return this.slides.get(id)
  }

  yElements(slideId: string): Y.Map<YEl> | undefined {
    return this.ySlide(slideId)?.get('elements') as Y.Map<YEl> | undefined
  }

  yElement(slideId: string, id: string): YEl | undefined {
    return this.yElements(slideId)?.get(id)
  }

  /** Slide id that holds an element, or undefined. */
  slideOfElement(elementId: string): string | undefined {
    for (const [sid, s] of this.slides.entries()) {
      if ((s.get('elements') as Y.Map<YEl>).has(elementId)) return sid
    }
    return undefined
  }

  yText(slideId: string, id: string): Y.Text | undefined {
    return this.yElement(slideId, id)?.get('text') as Y.Text | undefined
  }

  yNotes(slideId: string): Y.Text | undefined {
    return this.ySlide(slideId)?.get('notes') as Y.Text | undefined
  }

  element(slideId: string, id: string): SlideElement | undefined {
    const y = this.yElement(slideId, id)
    return y ? elementSnapshot(y) : undefined
  }

  elements(slideId: string): SlideElement[] {
    const els = this.yElements(slideId)
    if (!els) return []
    return [...els.values()].map(elementSnapshot).sort(compareZ)
  }

  slide(id: string): SlideSnapshot | undefined {
    const s = this.ySlide(id)
    if (!s) return undefined
    return {
      id,
      index: this.slideIndex(id),
      layout: (s.get('layout') as string) ?? 'leer',
      hidden: Boolean(s.get('hidden')),
      background: s.get('background') as SlideBackground | undefined,
      transition: s.get('transition') as SlideTransition | undefined,
      notes: (s.get('notes') as Y.Text | undefined)?.toString() ?? '',
      elements: this.elements(id),
    }
  }

  snapshot(): DeckSnapshot {
    return {
      size: this.size,
      theme: this.theme,
      slides: this.slideIds().map((id) => this.slide(id)!),
    }
  }

  // --------------------------------------------------------------- slides

  /** Add a slide with a layout. index = position (default: end). Returns its id. */
  addSlide(layout: string, index?: number, texts?: Parameters<typeof layoutElements>[2]): string {
    return this.transact(() => {
      const id = newId('s')
      const s = new Y.Map<unknown>()
      s.set('id', id)
      s.set('layout', layout)
      s.set('hidden', false)
      s.set('notes', new Y.Text())
      s.set('elements', new Y.Map<YEl>())
      this.slides.set(id, s)
      this.insertOrder(id, index)
      for (const el of layoutElements(layout, this.size.w, texts)) this.addElement(id, el)
      return id
    })
  }

  private insertOrder(id: string, index?: number): void {
    const ids = this.slideIds()
    const raw = this.order.toArray()
    if (index === undefined || index >= ids.length) {
      this.order.push([id])
      return
    }
    const target = ids[Math.max(0, index)]
    const rawIndex = raw.indexOf(target)
    this.order.insert(rawIndex < 0 ? raw.length : rawIndex, [id])
  }

  /** Insert a slide from a snapshot (new ids). Used by duplicate, paste and import. */
  insertSlideSnapshot(snap: Omit<SlideSnapshot, 'id' | 'index'>, index?: number): string {
    return this.transact(() => {
      const id = newId('s')
      const s = new Y.Map<unknown>()
      s.set('id', id)
      s.set('layout', snap.layout)
      s.set('hidden', snap.hidden)
      if (snap.background) s.set('background', snap.background)
      if (snap.transition) s.set('transition', snap.transition)
      s.set('notes', new Y.Text(snap.notes ?? ''))
      s.set('elements', new Y.Map<YEl>())
      this.slides.set(id, s)
      this.insertOrder(id, index)
      const groups = new Map<string, string>()
      for (const el of snap.elements) {
        const { id: _old, ...rest } = el
        if (rest.group) {
          if (!groups.has(rest.group)) groups.set(rest.group, newId('g'))
          rest.group = groups.get(rest.group)
        }
        this.addElement(id, rest, { keepZ: true })
      }
      return id
    })
  }

  duplicateSlide(id: string): string | undefined {
    const snap = this.slide(id)
    if (!snap) return undefined
    return this.insertSlideSnapshot(snap, snap.index + 1)
  }

  deleteSlides(ids: string[]): void {
    this.transact(() => {
      for (const id of ids) {
        this.slides.delete(id)
        const raw = this.order.toArray()
        for (let i = raw.length - 1; i >= 0; i--) if (raw[i] === id) this.order.delete(i, 1)
      }
    })
  }

  /** Move slides so that the first of them ends at `toIndex` of the final order. */
  moveSlides(ids: string[], toIndex: number): void {
    const current = this.slideIds()
    const moving = current.filter((id) => ids.includes(id))
    if (!moving.length) return
    const remaining = current.filter((id) => !moving.includes(id))
    const to = Math.max(0, Math.min(toIndex, remaining.length))
    const final = [...remaining.slice(0, to), ...moving, ...remaining.slice(to)]
    if (final.every((id, i) => id === current[i])) return
    this.transact(() => {
      const raw = this.order.toArray()
      for (let i = raw.length - 1; i >= 0; i--) if (moving.includes(raw[i])) this.order.delete(i, 1)
      const after = this.order.toArray()
      const anchor = remaining[to]
      const at = anchor === undefined ? after.length : after.indexOf(anchor)
      this.order.insert(at < 0 ? after.length : at, moving)
    })
  }

  setSlideProps(id: string, props: { hidden?: boolean; layout?: string; background?: SlideBackground | null; transition?: SlideTransition | null }): void {
    const s = this.ySlide(id)
    if (!s) return
    this.transact(() => {
      for (const [k, v] of Object.entries(props)) {
        if (v === undefined) continue
        if (v === null) s.delete(k)
        else s.set(k, v)
      }
    })
  }

  /** Apply a layout to an existing slide: keep filled placeholders, add missing ones. */
  applyLayout(id: string, layout: string): void {
    const s = this.ySlide(id)
    if (!s) return
    this.transact(() => {
      s.set('layout', layout)
      const defs = layoutElements(layout, this.size.w)
      const els = this.elements(id)
      const byRole = new Map(els.filter((e) => e.placeholder).map((e) => [e.placeholder!, e]))
      for (const def of defs) {
        const have = byRole.get(def.placeholder!)
        if (have) {
          this.updateElement(id, have.id, { x: def.x, y: def.y, w: def.w, h: def.h })
          byRole.delete(def.placeholder!)
        } else this.addElement(id, def)
      }
      // Empty placeholders the new layout does not have go away.
      for (const el of byRole.values()) {
        const empty = el.type === 'image' ? !el.src : !paragraphsToPlain(el.paragraphs).trim()
        if (empty) this.deleteElements(id, [el.id])
      }
    })
  }

  setNotes(id: string, text: string): void {
    const t = this.yNotes(id)
    if (!t) return
    this.transact(() => {
      t.delete(0, t.length)
      t.insert(0, text)
    })
  }

  applyTheme(theme: Theme | string): void {
    const t = typeof theme === 'string' ? themeById(theme) : theme
    if (!t) throw new Error(`Unbekanntes Design: ${String(theme)}`)
    this.transact(() => this.deck.set('theme', t))
  }

  /**
   * Change 16:9 <-> 4:3 like PowerPoint's "ensure fit": everything scales by
   * the same factor (geometry, font sizes, line widths) and is centred.
   */
  setRatio(ratio: '16:9' | '4:3'): void {
    const old = this.size
    const next = sizeFor(ratio)
    if (old.ratio === ratio) return
    const k = Math.min(next.w / old.w, next.h / old.h)
    const ox = (next.w - old.w * k) / 2
    const oy = (next.h - old.h * k) / 2
    const r = (n: number) => Math.round(n * 10) / 10
    this.transact(() => {
      this.deck.set('size', next)
      for (const sid of this.slideIds()) {
        for (const el of this.elements(sid)) {
          const patch: Partial<SlideElement> = { x: r(ox + el.x * k), y: r(oy + el.y * k), w: r(el.w * k), h: r(el.h * k) }
          if (el.fontSize) patch.fontSize = r(el.fontSize * k)
          else if (el.type === 'text' || el.type === 'shape' || el.type === 'table') patch.fontSize = r((el.type === 'table' ? 14 : 18) * k)
          if (el.strokeWidth) patch.strokeWidth = r(el.strokeWidth * k)
          if (el.padding !== undefined) patch.padding = r(el.padding * k)
          this.updateElement(sid, el.id, patch)
          const t = this.yText(sid, el.id)
          if (t) scaleRunSizes(t, k)
        }
      }
    })
  }

  // ------------------------------------------------------------- elements

  /** Add an element. Returns its id. New elements go on top unless keepZ. */
  addElement(slideId: string, props: Omit<SlideElement, 'id' | 'z'> & { z?: string; id?: string }, opts: { keepZ?: boolean } = {}): string {
    const els = this.yElements(slideId)
    if (!els) throw new Error(`Folie ${slideId} gibt es nicht`)
    return this.transact(() => {
      const id = props.id && !els.has(props.id) ? props.id : newId('e')
      const y = new Y.Map<unknown>()
      const all = this.elements(slideId)
      const top = all.length ? all[all.length - 1].z : null
      const z = opts.keepZ && props.z && (top === null || props.z > top) ? props.z : generateKeyBetween(top, null)
      y.set('id', id)
      y.set('z', z)
      // Integrate first: nested Y types written into a prelim map lose pending edits.
      els.set(id, y)
      writeProps(y, { ...props, rot: props.rot ?? 0, id, z })
      if (TEXT_TYPES.has(props.type) && !y.has('text')) y.set('text', new Y.Text())
      return id
    })
  }

  updateElement(slideId: string, id: string, patch: Partial<SlideElement>): void {
    const y = this.yElement(slideId, id)
    if (!y) throw new Error(`Element ${id} gibt es nicht`)
    this.transact(() => writeProps(y, patch))
  }

  setText(slideId: string, id: string, paragraphs: Paragraph[]): void {
    const y = this.yElement(slideId, id)
    if (!y) throw new Error(`Element ${id} gibt es nicht`)
    this.transact(() => {
      let t = y.get('text') as Y.Text | undefined
      if (!t) {
        t = new Y.Text()
        y.set('text', t)
      }
      setYText(t, paragraphs)
    })
  }

  deleteElements(slideId: string, ids: string[]): void {
    const els = this.yElements(slideId)
    if (!els) return
    this.transact(() => {
      for (const id of ids) els.delete(id)
    })
  }

  setTableCell(slideId: string, id: string, r: number, c: number, text: string): void {
    const y = this.yElement(slideId, id)
    const cells = y?.get('cells') as Y.Map<string> | undefined
    if (!cells) throw new Error(`Element ${id} ist keine Tabelle`)
    this.transact(() => cells.set(`${r}:${c}`, text))
  }

  // ---------------------------------------------------------------- order

  bringToFront(slideId: string, ids: string[]): void {
    const all = this.elements(slideId)
    const moving = all.filter((e) => ids.includes(e.id))
    let top = all.length ? all[all.length - 1].z : null
    this.transact(() => {
      for (const e of moving) {
        top = generateKeyBetween(top, null)
        this.yElement(slideId, e.id)!.set('z', top)
      }
    })
  }

  sendToBack(slideId: string, ids: string[]): void {
    const all = this.elements(slideId)
    const moving = all.filter((e) => ids.includes(e.id)).reverse()
    let bottom = all.length ? all[0].z : null
    this.transact(() => {
      for (const e of moving) {
        bottom = generateKeyBetween(null, bottom)
        this.yElement(slideId, e.id)!.set('z', bottom)
      }
    })
  }

  /** One step up: above the next element that is not selected. */
  bringForward(slideId: string, ids: string[]): void {
    const all = this.elements(slideId)
    const sel = all.filter((e) => ids.includes(e.id))
    if (!sel.length) return
    const maxIdx = Math.max(...sel.map((e) => all.indexOf(e)))
    const next = all.slice(maxIdx + 1).find((e) => !ids.includes(e.id))
    if (!next) return
    const after = all[all.indexOf(next) + 1]
    let lo: string | null = next.z
    const hi = after && after.z > next.z ? after.z : null
    this.transact(() => {
      for (const e of sel) {
        lo = generateKeyBetween(lo, hi)
        this.yElement(slideId, e.id)!.set('z', lo)
      }
    })
  }

  sendBackward(slideId: string, ids: string[]): void {
    const all = this.elements(slideId)
    const sel = all.filter((e) => ids.includes(e.id))
    if (!sel.length) return
    const minIdx = Math.min(...sel.map((e) => all.indexOf(e)))
    const prevs = all.slice(0, minIdx).filter((e) => !ids.includes(e.id))
    const prev = prevs[prevs.length - 1]
    if (!prev) return
    const before = all[all.indexOf(prev) - 1]
    let hi: string | null = prev.z
    const lo = before && before.z < prev.z ? before.z : null
    this.transact(() => {
      for (const e of [...sel].reverse()) {
        hi = generateKeyBetween(lo, hi)
        this.yElement(slideId, e.id)!.set('z', hi)
      }
    })
  }

  group(slideId: string, ids: string[]): string | undefined {
    if (ids.length < 2) return undefined
    const g = newId('g')
    this.transact(() => {
      for (const id of ids) this.yElement(slideId, id)?.set('group', g)
    })
    return g
  }

  ungroup(slideId: string, ids: string[]): void {
    this.transact(() => {
      for (const id of ids) this.yElement(slideId, id)?.delete('group')
    })
  }
}

function writeProps(y: YEl, props: Partial<SlideElement>): void {
  for (const [k, v] of Object.entries(props)) {
    if (k === 'id' && y.has('id')) continue
    if (k === 'paragraphs') {
      if (!v) continue
      let t = y.get('text') as Y.Text | undefined
      if (!t) {
        t = new Y.Text()
        y.set('text', t)
      }
      setYText(t, v as Paragraph[])
      continue
    }
    if (k === 'cells') {
      let cells = y.get('cells') as Y.Map<string> | undefined
      if (!cells) {
        cells = new Y.Map<string>()
        y.set('cells', cells)
      }
      const rows = v as string[][]
      for (const key of [...cells.keys()]) {
        const [r, c] = key.split(':').map(Number)
        if (r >= rows.length || c >= (rows[r]?.length ?? 0)) cells.delete(key)
      }
      rows.forEach((row, r) =>
        row.forEach((text, c) => {
          if (cells!.get(`${r}:${c}`) !== text) cells!.set(`${r}:${c}`, text)
        }),
      )
      continue
    }
    if (v === undefined || v === null) {
      if (k === 'fill' || k === 'stroke') y.set(k, null)
      else y.delete(k)
    } else if (y.get(k) !== v || typeof v === 'object') y.set(k, v)
  }
}

export function elementSnapshot(y: YEl): SlideElement {
  const out: Record<string, unknown> = {}
  for (const [k, v] of y.entries()) {
    if (k === 'text' && v instanceof Y.Text) out.paragraphs = yTextToParagraphs(v)
    else if (k === 'cells' && v instanceof Y.Map) {
      const rows = (y.get('rows') as number) ?? 0
      const cols = (y.get('cols') as number) ?? 0
      out.cells = Array.from({ length: rows }, (_, r) => Array.from({ length: cols }, (_, c) => (v.get(`${r}:${c}`) as string) ?? ''))
    } else out[k] = v
  }
  const el = out as unknown as SlideElement
  if (TEXT_TYPES.has(el.type) && !el.paragraphs && el.type === 'text') el.paragraphs = [{ runs: [] }]
  return el
}

/** Multiply every explicit run size ("24px") of a Y.Text by k. */
function scaleRunSizes(t: Y.Text, k: number): void {
  let pos = 0
  for (const op of t.toDelta() as { insert: string | object; attributes?: Record<string, unknown> }[]) {
    const len = typeof op.insert === 'string' ? op.insert.length : 1
    const size = op.attributes?.size
    if (size !== undefined) {
      const n = parseFloat(String(size))
      if (Number.isFinite(n)) t.format(pos, len, { size: `${Math.round(n * k * 10) / 10}px` })
    }
    pos += len
  }
}
