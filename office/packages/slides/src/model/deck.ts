import { generateKeyBetween } from 'fractional-indexing'
import * as Y from 'yjs'

import { LAYOUTS, MASTER_PLACEHOLDERS, layoutById, layoutElements, placeholderElements } from './layouts'
import { paragraphsToPlain, setYText, yTextToParagraphs } from './richtext'
import type {
  CellStyle,
  DeckRatio,
  DeckSize,
  DeckSnapshot,
  FooterSettings,
  Paragraph,
  Section,
  ShowSettings,
  SlideAdvance,
  SlideBackground,
  SlideElement,
  SlideSnapshot,
  SlideTransition,
  TableMerge,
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

export function sizeFor(ratio: DeckRatio): DeckSize {
  if (ratio === '4:3') return { w: 720, h: 540, ratio }
  if (ratio === '16:10') return { w: 864, h: 540, ratio }
  if (ratio === 'a4') return { w: 763.6, h: 540, ratio }
  return { w: 960, h: 540, ratio: '16:9' }
}

/** Ratio name of a size (custom when it is none of the presets). */
export function ratioOf(w: number, h: number): DeckRatio {
  const r = w / Math.max(1, h)
  const near = (x: number) => Math.abs(r - x) < 0.01
  if (near(16 / 9)) return '16:9'
  if (near(4 / 3)) return '4:3'
  if (near(16 / 10)) return '16:10'
  if (near(297 / 210)) return 'a4'
  return 'custom'
}

export const MASTER_ID = 'master'
export const layoutSlideId = (layout: string) => `layout:${layout}`

/** Style keys a layout placeholder passes on to the slides that did not change them. */
const INHERITED_KEYS = ['x', 'y', 'w', 'h', 'rot', 'fontSize', 'fontFamily', 'color', 'bold', 'valign', 'fill', 'stroke', 'strokeWidth', 'padding', 'autofit', 'lineHeight'] as const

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
  /** Master and layout pseudo slides (master view), same shape as a slide. */
  readonly masters: Y.Map<YSlide>
  /** Sections of the slide list: id -> { id, name, start }. */
  readonly sectionsMap: Y.Map<Section>
  /** Origin used for local user changes (tracked by the undo manager). */
  localOrigin: object = { kind: 'user' }

  constructor(doc: Y.Doc) {
    this.doc = doc
    this.deck = doc.getMap('deck')
    this.order = doc.getArray<string>('order')
    this.slides = doc.getMap<YSlide>('slides')
    this.masters = doc.getMap<YSlide>('masters')
    this.sectionsMap = doc.getMap<Section>('sections')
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
    return this.slides.get(id) ?? this.masters.get(id)
  }

  isMasterSlide(id: string): boolean {
    return this.masters.has(id) && !this.slides.has(id)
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
    for (const [sid, s] of this.masters.entries()) {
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
    const layout = (s.get('layout') as string) ?? 'leer'
    const master = this.isMasterSlide(id)
    const snap: SlideSnapshot = {
      id,
      index: this.slideIndex(id),
      layout,
      hidden: Boolean(s.get('hidden')),
      background: s.get('background') as SlideBackground | undefined,
      transition: s.get('transition') as SlideTransition | undefined,
      notes: (s.get('notes') as Y.Text | undefined)?.toString() ?? '',
      elements: this.elements(id),
    }
    const advance = s.get('advance') as SlideAdvance | undefined
    if (advance) snap.advance = advance
    if (master) {
      snap.masterKind = id === MASTER_ID ? 'master' : 'layout'
      snap.name = (s.get('name') as string) ?? layoutById(layout)?.name ?? layout
      if (id !== MASTER_ID) {
        const art = this.masterArt(MASTER_ID)
        if (art.length) snap.underlay = art
        const bg = this.ySlide(MASTER_ID)?.get('background') as SlideBackground | undefined
        if (bg) snap.baseBackground = bg
      }
      return snap
    }
    if (this.masters.size) {
      const under = [...this.masterArt(MASTER_ID), ...this.masterArt(layoutSlideId(layout))]
      if (under.length) snap.underlay = under
      const bg = (this.ySlide(layoutSlideId(layout))?.get('background') ?? this.ySlide(MASTER_ID)?.get('background')) as SlideBackground | undefined
      if (bg) snap.baseBackground = bg
    }
    const overlay = this.footerElements(snap)
    if (overlay.length) snap.overlay = overlay
    return snap
  }

  /** Non-placeholder elements of a master or layout pseudo slide. */
  private masterArt(id: string): SlideElement[] {
    if (!this.masters.has(id)) return []
    return this.elements(id).filter((e) => !e.placeholder)
  }

  snapshot(): DeckSnapshot {
    const snap: DeckSnapshot = {
      size: this.size,
      theme: this.theme,
      slides: this.slideIds().map((id) => this.slide(id)!),
    }
    const sections = this.sections()
    if (sections.length) snap.sections = sections
    const footer = this.footer
    if (footer) snap.footer = footer
    const show = this.show
    if (show) snap.show = show
    return snap
  }

  // ------------------------------------------------------------ settings

  get footer(): FooterSettings | undefined {
    return this.deck.get('footer') as FooterSettings | undefined
  }

  setFooter(patch: Partial<FooterSettings>): void {
    this.transact(() => this.deck.set('footer', { ...(this.footer ?? {}), ...patch }))
  }

  get show(): ShowSettings | undefined {
    return this.deck.get('show') as ShowSettings | undefined
  }

  setShow(patch: Partial<ShowSettings>): void {
    const next: Record<string, unknown> = { ...(this.show ?? {}) }
    for (const [k, v] of Object.entries(patch)) {
      if (v === undefined || v === null) delete next[k]
      else next[k] = v
    }
    this.transact(() => this.deck.set('show', next))
  }

  /** Footer, date and slide number of a slide as read-only text elements. */
  footerElements(slide: Pick<SlideSnapshot, 'index' | 'layout'>): SlideElement[] {
    const f = this.footer
    if (!f || (!f.number && !f.text && (!f.date || f.date === 'none'))) return []
    if (f.skipTitle && slide.layout === 'titel') return []
    const size = this.size
    const defs = placeholderElements(MASTER_PLACEHOLDERS, size.w, size.h)
    const fromMaster = new Map(this.elements(MASTER_ID).filter((e) => e.placeholder).map((e) => [e.placeholder!, e]))
    const out: SlideElement[] = []
    const add = (role: 'date' | 'footer' | 'number', text: string) => {
      const base = (fromMaster.get(role) ?? { ...defs.find((d) => d.placeholder === role)!, id: '', z: '' }) as SlideElement
      const align = base.paragraphs?.[0]?.align ?? (role === 'footer' ? 'center' : role === 'number' ? 'right' : undefined)
      out.push({ ...base, id: `ft-${role}`, z: `~${role}`, placeholder: undefined, hint: undefined, autofit: 'none', paragraphs: [{ runs: [{ text }], ...(align ? { align } : {}) }] })
    }
    if (f.date === 'auto') add('date', new Date().toLocaleDateString('de-DE'))
    else if (f.date === 'fixed' && f.dateText) add('date', f.dateText)
    if (f.text) add('footer', f.text)
    if (f.number && slide.index >= 0) add('number', String(slide.index + 1))
    return out
  }

  // ------------------------------------------------------------- sections

  /** Sections in slide order (sections whose first slide is gone are left out). */
  sections(): Section[] {
    const ids = this.slideIds()
    const at = new Map(ids.map((id, i) => [id, i]))
    const seen = new Set<string>()
    return [...this.sectionsMap.values()]
      .filter((s) => at.has(s.start))
      .sort((a, b) => at.get(a.start)! - at.get(b.start)! || (a.id < b.id ? -1 : 1))
      .filter((s) => (seen.has(s.start) ? false : (seen.add(s.start), true)))
  }

  /** Section that holds a slide (undefined: before the first section). */
  sectionOf(slideId: string): Section | undefined {
    const ids = this.slideIds()
    const i = ids.indexOf(slideId)
    let found: Section | undefined
    for (const s of this.sections()) if (ids.indexOf(s.start) <= i) found = s
    return found
  }

  /** Slide ids of a section, in order. */
  sectionSlides(sectionId: string): string[] {
    const ids = this.slideIds()
    const list = this.sections()
    const k = list.findIndex((s) => s.id === sectionId)
    if (k < 0) return []
    const from = ids.indexOf(list[k].start)
    const to = k + 1 < list.length ? ids.indexOf(list[k + 1].start) : ids.length
    return ids.slice(from, to)
  }

  addSection(name: string, start: string): string {
    const have = [...this.sectionsMap.values()].find((s) => s.start === start)
    if (have) {
      this.renameSection(have.id, name)
      return have.id
    }
    const id = newId('x')
    this.transact(() => this.sectionsMap.set(id, { id, name, start }))
    return id
  }

  renameSection(id: string, name: string): void {
    const s = this.sectionsMap.get(id)
    if (s) this.transact(() => this.sectionsMap.set(id, { ...s, name }))
  }

  deleteSection(id: string, withSlides = false): void {
    this.transact(() => {
      if (withSlides) {
        const slides = this.sectionSlides(id)
        if (slides.length && slides.length < this.slideCount()) this.deleteSlides(slides)
      }
      this.sectionsMap.delete(id)
    })
  }

  /** Move a whole section one place up (-1) or down (+1). */
  moveSection(id: string, dir: -1 | 1): void {
    const list = this.sections()
    const k = list.findIndex((s) => s.id === id)
    const other = list[k + dir]
    if (k < 0 || !other) return
    const mine = this.sectionSlides(id)
    const theirs = this.sectionSlides(other.id)
    const ids = this.slideIds()
    const to = dir < 0 ? ids.indexOf(theirs[0]) : ids.indexOf(theirs[0]) - mine.length + theirs.length
    this.moveSlides(mine, to, { keepSections: true })
  }

  // --------------------------------------------------------------- masters

  get hasMasters(): boolean {
    return this.masters.size > 0
  }

  /** Master pseudo slide id and the layout ids, in order. */
  masterIds(): string[] {
    if (!this.masters.size) return []
    const layouts = [...this.masters.entries()]
      .filter(([id]) => id !== MASTER_ID)
      .sort((a, b) => Number(a[1].get('pos') ?? 0) - Number(b[1].get('pos') ?? 0) || (a[0] < b[0] ? -1 : 1))
      .map(([id]) => id)
    return [MASTER_ID, ...layouts]
  }

  /** Create master and layout pseudo slides from the built-in layouts (first time in master view). */
  ensureMasters(): void {
    if (this.masters.size) return
    this.transact(() => {
      const make = (id: string, layout: string, name: string, pos: number) => {
        const s = new Y.Map<unknown>()
        s.set('id', id)
        s.set('layout', layout)
        s.set('name', name)
        s.set('pos', pos)
        s.set('hidden', false)
        s.set('notes', new Y.Text())
        s.set('elements', new Y.Map<YEl>())
        this.masters.set(id, s)
      }
      make(MASTER_ID, 'master', 'Folienmaster', 0)
      const size = this.size
      for (const el of placeholderElements(MASTER_PLACEHOLDERS, size.w, size.h)) this.addElement(MASTER_ID, el)
      LAYOUTS.forEach((l, i) => {
        make(layoutSlideId(l.id), l.id, l.name, i + 1)
        for (const el of layoutElements(l.id, size.w, undefined, size.h)) this.addElement(layoutSlideId(l.id), el)
      })
    })
  }

  /** Add a custom layout (copy of an existing one). Returns the layout id. */
  addLayout(name: string, copyOf = 'titel-inhalt'): string {
    this.ensureMasters()
    const lid = newId('l')
    this.transact(() => {
      const s = new Y.Map<unknown>()
      const id = layoutSlideId(lid)
      s.set('id', id)
      s.set('layout', lid)
      s.set('name', name)
      s.set('pos', Math.max(0, ...[...this.masters.values()].map((m) => Number(m.get('pos') ?? 0))) + 1)
      s.set('hidden', false)
      s.set('notes', new Y.Text())
      s.set('elements', new Y.Map<YEl>())
      this.masters.set(id, s)
      for (const el of this.layoutElementsFor(copyOf)) this.addElement(id, el)
    })
    return lid
  }

  renameLayout(layout: string, name: string): void {
    const s = this.masters.get(layoutSlideId(layout))
    if (s) this.transact(() => s.set('name', name))
  }

  deleteLayout(layout: string): void {
    if (layoutById(layout)) throw new Error('Eingebaute Layouts können nicht gelöscht werden')
    this.transact(() => {
      this.masters.delete(layoutSlideId(layout))
      for (const id of this.slideIds()) if (this.ySlide(id)?.get('layout') === layout) this.ySlide(id)!.set('layout', 'leer')
    })
  }

  /** Layouts for menus: built-in ones (with their master names) and custom ones. */
  layouts(): { id: string; name: string }[] {
    const out = LAYOUTS.map((l) => ({ id: l.id, name: (this.masters.get(layoutSlideId(l.id))?.get('name') as string) ?? l.name }))
    for (const id of this.masterIds()) {
      if (id === MASTER_ID) continue
      const lid = this.masters.get(id)!.get('layout') as string
      if (!out.some((l) => l.id === lid)) out.push({ id: lid, name: (this.masters.get(id)!.get('name') as string) ?? lid })
    }
    return out
  }

  /** Placeholder elements a new slide of a layout gets (from the master view when edited there). */
  layoutElementsFor(layout: string, texts?: Parameters<typeof layoutElements>[2]): Omit<SlideElement, 'id' | 'z'>[] {
    const pseudo = this.masters.get(layoutSlideId(layout))
    if (!pseudo) return layoutElements(layout, this.size.w, texts, this.size.h)
    return this.elements(layoutSlideId(layout))
      .filter((e) => e.placeholder)
      .map((e) => {
        const { id: _id, z: _z, mid: _m, ...rest } = e
        if (rest.type !== 'text') return rest
        const first = e.paragraphs?.[0]
        const role = e.placeholder as keyof NonNullable<typeof texts>
        const given = texts?.[role]
        const paragraphs = given
          ? given.map((p) => ({ ...p, ...(first?.align && !p.align ? { align: first.align } : {}) }))
          : [{ runs: [], ...(first?.align ? { align: first.align } : {}), ...(first?.list ? { list: first.list } : {}) }]
        return { ...rest, paragraphs }
      })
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
      for (const el of this.layoutElementsFor(layout, texts)) this.addElement(id, el)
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
  insertSlideSnapshot(snap: Omit<SlideSnapshot, 'id' | 'index'>, index?: number, opts: { morph?: boolean } = {}): string {
    return this.transact(() => {
      const id = newId('s')
      const s = new Y.Map<unknown>()
      s.set('id', id)
      s.set('layout', snap.layout)
      s.set('hidden', snap.hidden)
      if (snap.background) s.set('background', snap.background)
      if (snap.transition) s.set('transition', snap.transition)
      if (snap.advance) s.set('advance', snap.advance)
      s.set('notes', new Y.Text(snap.notes ?? ''))
      s.set('elements', new Y.Map<YEl>())
      this.slides.set(id, s)
      this.insertOrder(id, index)
      const groups = new Map<string, string>()
      for (const el of snap.elements) {
        const { id: _old, ...rest } = el
        // Morph: the copy keeps the identity of the original element.
        if (opts.morph) rest.mid = el.mid ?? el.id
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
    return this.insertSlideSnapshot(snap, snap.index + 1, { morph: true })
  }

  /** Sections whose first slide is about to go (delete or move away): start at the next slide of the section. */
  private shiftSectionStarts(leaving: string[]): void {
    const list = this.sections()
    for (const sec of list) {
      if (!leaving.includes(sec.start)) continue
      const next = this.sectionSlides(sec.id).find((x) => !leaving.includes(x))
      if (next) this.sectionsMap.set(sec.id, { ...sec, start: next })
      else this.sectionsMap.delete(sec.id)
    }
  }

  deleteSlides(ids: string[]): void {
    this.transact(() => {
      if (this.sectionsMap.size) this.shiftSectionStarts(ids)
      for (const id of ids) {
        this.slides.delete(id)
        const raw = this.order.toArray()
        for (let i = raw.length - 1; i >= 0; i--) if (raw[i] === id) this.order.delete(i, 1)
      }
    })
  }

  /** Move slides so that the first of them ends at `toIndex` of the final order. */
  moveSlides(ids: string[], toIndex: number, opts: { keepSections?: boolean } = {}): void {
    const current = this.slideIds()
    const moving = current.filter((id) => ids.includes(id))
    if (!moving.length) return
    const remaining = current.filter((id) => !moving.includes(id))
    const to = Math.max(0, Math.min(toIndex, remaining.length))
    const final = [...remaining.slice(0, to), ...moving, ...remaining.slice(to)]
    if (final.every((id, i) => id === current[i])) return
    this.transact(() => {
      if (this.sectionsMap.size && !opts.keepSections) this.shiftSectionStarts(moving)
      const raw = this.order.toArray()
      for (let i = raw.length - 1; i >= 0; i--) if (moving.includes(raw[i])) this.order.delete(i, 1)
      const after = this.order.toArray()
      const anchor = remaining[to]
      const at = anchor === undefined ? after.length : after.indexOf(anchor)
      this.order.insert(at < 0 ? after.length : at, moving)
    })
  }

  setSlideProps(
    id: string,
    props: { hidden?: boolean; layout?: string; background?: SlideBackground | null; transition?: SlideTransition | null; advance?: SlideAdvance | null },
  ): void {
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
      const defs = this.layoutElementsFor(layout)
      const els = this.elements(id)
      const byRole = new Map(els.filter((e) => e.placeholder).map((e) => [e.placeholder!, e]))
      for (const def of defs) {
        const have = byRole.get(def.placeholder!)
        if (have) {
          this.updateElement(id, have.id, { x: def.x, y: def.y, w: def.w, h: def.h, ...(def.fontSize ? { fontSize: def.fontSize } : {}) })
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
  setRatio(ratio: DeckRatio): void {
    if (ratio === 'custom') return
    if (this.size.ratio === ratio) return
    const next = sizeFor(ratio)
    this.setSize(next.w, next.h)
  }

  /**
   * Any slide size in pt. mode "fit" (default) scales the content down or up so
   * it fits (PowerPoint "Passend skalieren"); "max" scales to fill the larger side.
   */
  setSize(w: number, h: number, mode: 'fit' | 'max' = 'fit'): void {
    const old = this.size
    w = Math.round(Math.max(72, Math.min(4000, w)) * 10) / 10
    h = Math.round(Math.max(72, Math.min(4000, h)) * 10) / 10
    if (old.w === w && old.h === h) return
    const next: DeckSize = { w, h, ratio: ratioOf(w, h) }
    const k = mode === 'max' ? Math.max(next.w / old.w, next.h / old.h) : Math.min(next.w / old.w, next.h / old.h)
    const ox = (next.w - old.w * k) / 2
    const oy = (next.h - old.h * k) / 2
    const r = (n: number) => Math.round(n * 10) / 10
    this.transact(() => {
      this.deck.set('size', next)
      for (const sid of [...this.slideIds(), ...this.masterIds()]) {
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
    const role = y.get('placeholder') as string | undefined
    const layoutPseudo = role && slideId.startsWith('layout:') ? (this.ySlide(slideId)?.get('layout') as string) : undefined
    const before = layoutPseudo ? elementSnapshot(y) : undefined
    this.transact(() => {
      writeProps(y, patch)
      if (!layoutPseudo || !before) return
      // Slides of this layout follow the placeholder where they still have the layout's value.
      for (const sid of this.slideIds()) {
        if (this.ySlide(sid)?.get('layout') !== layoutPseudo) continue
        for (const el of this.elements(sid)) {
          if (el.placeholder !== role) continue
          const p: Record<string, unknown> = {}
          for (const k of INHERITED_KEYS) {
            if (!(k in patch)) continue
            if ((el as unknown as Record<string, unknown>)[k] === (before as unknown as Record<string, unknown>)[k]) p[k] = (patch as Record<string, unknown>)[k]
          }
          if (Object.keys(p).length) writeProps(this.yElement(sid, el.id)!, p as Partial<SlideElement>)
        }
      }
    })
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
    const cells = y?.get('cells') as Y.Map<CellValue> | undefined
    if (!y || !cells) throw new Error(`Element ${id} ist keine Tabelle`)
    const key = cellKey(y, r, c)
    if (!key) throw new Error(`Zelle ${r + 1}/${c + 1} gibt es nicht`)
    this.transact(() => {
      const cur = cells.get(key)
      if (cur instanceof Y.Text) {
        const old = cur.toString()
        if (old === text) return
        let a = 0
        while (a < old.length && a < text.length && old[a] === text[a]) a++
        let b = 0
        while (b < old.length - a && b < text.length - a && old[old.length - 1 - b] === text[text.length - 1 - b]) b++
        if (old.length - a - b) cur.delete(a, old.length - a - b)
        if (text.length - a - b > 0) cur.insert(a, text.slice(a, text.length - b))
      } else cells.set(key, text)
    })
  }

  /** Y.Text of a cell for character-level editing (a plain string cell becomes a Y.Text once). */
  yCellText(slideId: string, id: string, r: number, c: number): Y.Text | undefined {
    const y = this.yElement(slideId, id)
    const cells = y?.get('cells') as Y.Map<CellValue> | undefined
    const key = y && cellKey(y, r, c)
    if (!cells || !key) return undefined
    const cur = cells.get(key)
    if (cur instanceof Y.Text) return cur
    let t!: Y.Text
    this.transact(() => {
      t = new Y.Text(typeof cur === 'string' ? cur : '')
      cells.set(key, t)
    })
    return t
  }

  // --------------------------------------------------------------- tables

  private tableY(slideId: string, id: string): YEl {
    const y = this.yElement(slideId, id)
    if (!y || y.get('type') !== 'table') throw new Error(`Element ${id} ist keine Tabelle`)
    ensureTableIds(y)
    return y
  }

  /** Insert rows at index `at` (0 = top). Formats come from the row next to it. */
  tableInsertRows(slideId: string, id: string, at: number, count = 1): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const rows = y.get('rowIds') as Y.Array<string>
      const cols = (y.get('colIds') as Y.Array<string>).toArray()
      const n = rows.length
      const pos = Math.max(0, Math.min(n, at))
      const src = rows.get(Math.min(n - 1, pos === 0 ? 0 : pos - 1))
      const fresh = Array.from({ length: count }, () => newId('r'))
      rows.insert(pos, fresh)
      const styles = y.get('cellStyle') as Y.Map<CellStyle>
      if (src) for (const r of fresh) for (const c of cols) {
        const st = styles.get(`${src}:${c}`)
        if (st) styles.set(`${r}:${c}`, st)
      }
      y.set('rows', rows.length)
      this.growMergesOver(y, 'r', pos, count)
    })
  }

  tableInsertCols(slideId: string, id: string, at: number, count = 1): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const cols = y.get('colIds') as Y.Array<string>
      const rows = (y.get('rowIds') as Y.Array<string>).toArray()
      const n = cols.length
      const pos = Math.max(0, Math.min(n, at))
      const src = cols.get(Math.min(n - 1, pos === 0 ? 0 : pos - 1))
      const fresh = Array.from({ length: count }, () => newId('c'))
      const widths = y.get('colWidths') as Y.Map<number>
      const avg = n ? cols.toArray().reduce((a, c) => a + (widths.get(c) ?? 1 / n), 0) / n : 1
      cols.insert(pos, fresh)
      const styles = y.get('cellStyle') as Y.Map<CellStyle>
      for (const c of fresh) {
        widths.set(c, avg)
        if (src) for (const r of rows) {
          const st = styles.get(`${r}:${src}`)
          if (st) styles.set(`${r}:${c}`, st)
        }
      }
      y.set('cols', cols.length)
      this.growMergesOver(y, 'c', pos, count)
    })
  }

  /** Merges that span across an inserted row/column grow by it. */
  private growMergesOver(y: YEl, axis: 'r' | 'c', pos: number, count: number) {
    const merges = readMerges(y)
    let changed = false
    for (const m of merges) {
      const start = axis === 'r' ? m.r : m.c
      const span = axis === 'r' ? m.rs : m.cs
      if (start < pos && pos < start + span) {
        if (axis === 'r') m.rs += count
        else m.cs += count
        changed = true
      } else if (start >= pos) {
        if (axis === 'r') m.r += count
        else m.c += count
      }
    }
    if (changed) writeMerges(y, merges)
  }

  tableDeleteRows(slideId: string, id: string, indices: number[]): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const rows = y.get('rowIds') as Y.Array<string>
      const del = [...new Set(indices)].filter((i) => i >= 0 && i < rows.length).sort((a, b) => b - a)
      if (!del.length || del.length >= rows.length) return
      const merges = shrinkMerges(readMerges(y), 'r', del)
      const gone = del.map((i) => rows.get(i))
      for (const i of del) rows.delete(i, 1)
      dropKeys(y, (k) => gone.includes(k.split(':')[0]))
      y.set('rows', rows.length)
      writeMerges(y, merges)
    })
  }

  tableDeleteCols(slideId: string, id: string, indices: number[]): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const cols = y.get('colIds') as Y.Array<string>
      const del = [...new Set(indices)].filter((i) => i >= 0 && i < cols.length).sort((a, b) => b - a)
      if (!del.length || del.length >= cols.length) return
      const merges = shrinkMerges(readMerges(y), 'c', del)
      const gone = del.map((i) => cols.get(i))
      for (const i of del) cols.delete(i, 1)
      dropKeys(y, (k) => gone.includes(k.split(':')[1]))
      const widths = y.get('colWidths') as Y.Map<number>
      for (const c of gone) widths.delete(c)
      y.set('cols', cols.length)
      writeMerges(y, merges)
    })
  }

  /** Merge a cell range. The texts of the covered cells join the first one. */
  tableMerge(slideId: string, id: string, r0: number, c0: number, r1: number, c1: number): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const [ra, rb] = [Math.min(r0, r1), Math.max(r0, r1)]
      const [ca, cb] = [Math.min(c0, c1), Math.max(c0, c1)]
      if (ra === rb && ca === cb) return
      // Grow the range over merges it cuts.
      let box = { ra, rb, ca, cb }
      const merges = readMerges(y)
      for (let grew = true; grew; ) {
        grew = false
        for (const m of merges) {
          const hit = m.r <= box.rb && m.r + m.rs - 1 >= box.ra && m.c <= box.cb && m.c + m.cs - 1 >= box.ca
          if (!hit) continue
          const nb = { ra: Math.min(box.ra, m.r), rb: Math.max(box.rb, m.r + m.rs - 1), ca: Math.min(box.ca, m.c), cb: Math.max(box.cb, m.c + m.cs - 1) }
          if (nb.ra !== box.ra || nb.rb !== box.rb || nb.ca !== box.ca || nb.cb !== box.cb) {
            box = nb
            grew = true
          }
        }
      }
      const keep = merges.filter((m) => !(m.r <= box.rb && m.r + m.rs - 1 >= box.ra && m.c <= box.cb && m.c + m.cs - 1 >= box.ca))
      keep.push({ r: box.ra, c: box.ca, rs: box.rb - box.ra + 1, cs: box.cb - box.ca + 1 })
      const texts: string[] = []
      for (let r = box.ra; r <= box.rb; r++)
        for (let c = box.ca; c <= box.cb; c++) {
          const t = cellText(y, r, c)
          if (t.trim()) texts.push(t)
          if (r !== box.ra || c !== box.ca) {
            const key = cellKey(y, r, c)
            if (key) (y.get('cells') as Y.Map<CellValue>).delete(key)
          }
        }
      const anchor = cellKey(y, box.ra, box.ca)!
      ;(y.get('cells') as Y.Map<CellValue>).set(anchor, texts.join('\n'))
      writeMerges(y, keep)
    })
  }

  /** Split the merge that covers a cell. */
  tableUnmerge(slideId: string, id: string, r: number, c: number): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const merges = readMerges(y)
      const keep = merges.filter((m) => !(r >= m.r && r < m.r + m.rs && c >= m.c && c < m.c + m.cs))
      if (keep.length !== merges.length) writeMerges(y, keep)
    })
  }

  /** Style a cell range. undefined removes a key; fill null = no fill (over the table style). */
  tableCellStyle(slideId: string, id: string, range: { r0: number; c0: number; r1: number; c1: number }, patch: Partial<Record<keyof CellStyle, unknown>>): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const styles = y.get('cellStyle') as Y.Map<CellStyle>
      for (let r = Math.min(range.r0, range.r1); r <= Math.max(range.r0, range.r1); r++)
        for (let c = Math.min(range.c0, range.c1); c <= Math.max(range.c0, range.c1); c++) {
          const key = cellKey(y, r, c)
          if (!key) continue
          const next: Record<string, unknown> = { ...(styles.get(key) ?? {}) }
          for (const [k, v] of Object.entries(patch)) {
            if (v === undefined || (v === null && k !== 'fill')) delete next[k]
            else next[k] = v
          }
          if (Object.keys(next).length) styles.set(key, next as CellStyle)
          else styles.delete(key)
        }
    })
  }

  /** Column widths as fractions (sum 1). */
  setTableColWidths(slideId: string, id: string, fractions: number[]): void {
    this.transact(() => {
      const y = this.tableY(slideId, id)
      const cols = (y.get('colIds') as Y.Array<string>).toArray()
      const widths = y.get('colWidths') as Y.Map<number>
      cols.forEach((c, i) => {
        if (fractions[i] !== undefined) widths.set(c, Math.max(0.02, fractions[i]))
      })
    })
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

type CellValue = string | Y.Text

const SKIP_KEYS = new Set(['rowIds', 'colIds'])

function writeProps(y: YEl, props: Partial<SlideElement>): void {
  const late: [string, unknown][] = []
  for (const [k, v] of Object.entries(props)) {
    if (k === 'id' && y.has('id')) continue
    if (SKIP_KEYS.has(k)) continue
    if (k === 'merges' || k === 'cellStyles' || k === 'colW') {
      late.push([k, v])
      continue
    }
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
      writeCells(y, v as string[][])
      continue
    }
    if (v === undefined || v === null) {
      if (k === 'fill' || k === 'stroke') y.set(k, null)
      else y.delete(k)
    } else if (y.get(k) !== v || typeof v === 'object') y.set(k, v)
  }
  for (const [k, v] of late) {
    if (k === 'colW') {
      const widths = y.get('colWidths') as Y.Map<number> | undefined
      if (widths && Array.isArray(v)) {
        const cols = (y.get('colIds') as Y.Array<string>).toArray()
        cols.forEach((c, i) => (v as number[])[i] !== undefined && widths.set(c, (v as number[])[i]))
      } else if (v === undefined || v === null) y.delete('colW')
      else y.set('colW', v)
    } else if (k === 'merges') {
      if (y.get('type') === 'table') writeMerges(y, (v as TableMerge[] | undefined) ?? [])
    } else if (k === 'cellStyles') {
      if (y.get('type') !== 'table') continue
      const styles = ensureMap<CellStyle>(y, 'cellStyle')
      for (const key of [...styles.keys()]) styles.delete(key)
      for (const [rc, st] of Object.entries((v as Record<string, CellStyle> | undefined) ?? {})) {
        const [r, c] = rc.split(':').map(Number)
        const key = cellKey(y, r, c)
        if (key) styles.set(key, st)
      }
    }
  }
}

function ensureMap<T>(y: YEl, key: string): Y.Map<T> {
  let m = y.get(key) as Y.Map<T> | undefined
  if (!(m instanceof Y.Map)) {
    m = new Y.Map<T>()
    y.set(key, m)
  }
  return m
}

/**
 * Stable row/column ids. A table written before round 2 has none: its cells
 * are keyed "row:col" by index, so the ids "0", "1", … keep those keys valid.
 */
function ensureTableIds(y: YEl): void {
  if (y.get('rowIds') instanceof Y.Array && y.get('colIds') instanceof Y.Array) {
    ensureMap(y, 'cellStyle')
    ensureMap(y, 'merges')
    ensureMap(y, 'colWidths')
    ensureMap(y, 'cells')
    return
  }
  const rows = Number(y.get('rows') ?? 0)
  const cols = Number(y.get('cols') ?? 0)
  const ra = new Y.Array<string>()
  const ca = new Y.Array<string>()
  y.set('rowIds', ra)
  y.set('colIds', ca)
  ra.push(Array.from({ length: rows }, (_, i) => String(i)))
  ca.push(Array.from({ length: cols }, (_, i) => String(i)))
  ensureMap(y, 'cells')
  ensureMap(y, 'cellStyle')
  ensureMap(y, 'merges')
  const widths = ensureMap<number>(y, 'colWidths')
  const colW = y.get('colW') as number[] | undefined
  if (Array.isArray(colW) && colW.length === cols) colW.forEach((f, i) => widths.set(String(i), f))
}

function tableAxes(y: YEl): { rows: string[]; cols: string[] } {
  const ra = y.get('rowIds')
  const ca = y.get('colIds')
  if (ra instanceof Y.Array && ca instanceof Y.Array) return { rows: ra.toArray() as string[], cols: ca.toArray() as string[] }
  const rows = Number(y.get('rows') ?? 0)
  const cols = Number(y.get('cols') ?? 0)
  return { rows: Array.from({ length: rows }, (_, i) => String(i)), cols: Array.from({ length: cols }, (_, i) => String(i)) }
}

function cellKey(y: YEl, r: number, c: number): string | undefined {
  const { rows, cols } = tableAxes(y)
  const ri = rows[r]
  const ci = cols[c]
  return ri !== undefined && ci !== undefined ? `${ri}:${ci}` : undefined
}

function cellText(y: YEl, r: number, c: number): string {
  const key = cellKey(y, r, c)
  const v = key ? (y.get('cells') as Y.Map<CellValue> | undefined)?.get(key) : undefined
  return v instanceof Y.Text ? v.toString() : typeof v === 'string' ? v : ''
}

/** Whole table text from an array of rows (AI, paste, import). New tables get stable ids. */
function writeCells(y: YEl, rowsIn: string[][]): void {
  const fresh = !(y.get('cells') instanceof Y.Map)
  const cells = ensureMap<CellValue>(y, 'cells')
  const nRows = rowsIn.length
  const nCols = Math.max(0, ...rowsIn.map((r) => r.length))
  if (fresh || y.get('rowIds') instanceof Y.Array) {
    if (fresh) {
      y.set('rowIds', new Y.Array<string>())
      y.set('colIds', new Y.Array<string>())
      ensureMap(y, 'cellStyle')
      ensureMap(y, 'merges')
      ensureMap(y, 'colWidths')
    }
    const ra = y.get('rowIds') as Y.Array<string>
    const ca = y.get('colIds') as Y.Array<string>
    if (ra.length > nRows) ra.delete(nRows, ra.length - nRows)
    if (ra.length < nRows) ra.push(Array.from({ length: nRows - ra.length }, () => newId('r')))
    if (ca.length > nCols) ca.delete(nCols, ca.length - nCols)
    if (ca.length < nCols) ca.push(Array.from({ length: nCols - ca.length }, () => newId('c')))
    y.set('rows', nRows)
    y.set('cols', nCols)
  }
  const { rows, cols } = tableAxes(y)
  const live = new Set<string>()
  rows.forEach((ri, r) =>
    cols.forEach((ci, c) => {
      const key = `${ri}:${ci}`
      live.add(key)
      const text = rowsIn[r]?.[c] ?? ''
      const cur = cells.get(key)
      const now = cur instanceof Y.Text ? cur.toString() : (cur ?? '')
      if (now !== text || cur === undefined) cells.set(key, text)
    }),
  )
  for (const key of [...cells.keys()]) if (!live.has(key)) cells.delete(key)
}

function readMerges(y: YEl): TableMerge[] {
  const m = y.get('merges')
  if (!(m instanceof Y.Map)) return []
  const { rows, cols } = tableAxes(y)
  const ri = new Map(rows.map((id, i) => [id, i]))
  const ci = new Map(cols.map((id, i) => [id, i]))
  const out: TableMerge[] = []
  for (const [key, v] of m.entries() as IterableIterator<[string, { rs: number; cs: number }]>) {
    const [a, b] = key.split(':')
    const r = ri.get(a)
    const c = ci.get(b)
    if (r === undefined || c === undefined) continue
    const rs = Math.max(1, Math.min(v.rs, rows.length - r))
    const cs = Math.max(1, Math.min(v.cs, cols.length - c))
    if (rs > 1 || cs > 1) out.push({ r, c, rs, cs })
  }
  // Overlapping merges (concurrent merges): the earlier anchor wins.
  out.sort((x, y2) => x.r - y2.r || x.c - y2.c)
  const taken: TableMerge[] = []
  for (const mm of out) {
    const clash = taken.some((t) => mm.r < t.r + t.rs && mm.r + mm.rs > t.r && mm.c < t.c + t.cs && mm.c + mm.cs > t.c)
    if (!clash) taken.push(mm)
  }
  return taken
}

function writeMerges(y: YEl, merges: TableMerge[]): void {
  const m = ensureMap<{ rs: number; cs: number }>(y, 'merges')
  const want = new Map<string, { rs: number; cs: number }>()
  for (const x of merges) {
    if (x.rs <= 1 && x.cs <= 1) continue
    const key = cellKey(y, x.r, x.c)
    if (key) want.set(key, { rs: x.rs, cs: x.cs })
  }
  for (const key of [...m.keys()]) if (!want.has(key)) m.delete(key)
  for (const [key, v] of want) {
    const cur = m.get(key)
    if (!cur || cur.rs !== v.rs || cur.cs !== v.cs) m.set(key, v)
  }
}

/** Merges after deleting rows/cols (indices sorted high to low). */
function shrinkMerges(merges: TableMerge[], axis: 'r' | 'c', del: number[]): TableMerge[] {
  const out: TableMerge[] = []
  for (const m of merges) {
    let start = axis === 'r' ? m.r : m.c
    let span = axis === 'r' ? m.rs : m.cs
    for (const d of del) {
      if (d < start) start--
      else if (d < start + span) span--
    }
    if (span < 1) continue
    out.push(axis === 'r' ? { ...m, r: start, rs: span } : { ...m, c: start, cs: span })
  }
  return out
}

function dropKeys(y: YEl, gone: (key: string) => boolean) {
  for (const name of ['cells', 'cellStyle', 'merges']) {
    const m = y.get(name)
    if (m instanceof Y.Map) for (const k of [...m.keys()]) if (gone(k)) m.delete(k)
  }
}

export function elementSnapshot(y: YEl): SlideElement {
  const out: Record<string, unknown> = {}
  const table = y.get('type') === 'table'
  for (const [k, v] of y.entries()) {
    if (k === 'text' && v instanceof Y.Text) out.paragraphs = yTextToParagraphs(v)
    else if (table && (k === 'cells' || k === 'cellStyle' || k === 'merges' || k === 'colWidths' || k === 'rowIds' || k === 'colIds')) continue
    else out[k] = v
  }
  if (table) {
    const { rows, cols } = tableAxes(y)
    const cells = y.get('cells') as Y.Map<CellValue> | undefined
    out.rows = rows.length
    out.cols = cols.length
    out.cells = rows.map((ri) =>
      cols.map((ci) => {
        const v = cells?.get(`${ri}:${ci}`)
        return v instanceof Y.Text ? v.toString() : typeof v === 'string' ? v : ''
      }),
    )
    if (y.get('rowIds') instanceof Y.Array) {
      out.rowIds = rows
      out.colIds = cols
    }
    const merges = readMerges(y)
    if (merges.length) out.merges = merges
    const st = y.get('cellStyle')
    if (st instanceof Y.Map && st.size) {
      const styles: Record<string, CellStyle> = {}
      rows.forEach((ri, r) =>
        cols.forEach((ci, c) => {
          const s2 = st.get(`${ri}:${ci}`) as CellStyle | undefined
          if (s2) styles[`${r}:${c}`] = s2
        }),
      )
      if (Object.keys(styles).length) out.cellStyles = styles
    }
    const widths = y.get('colWidths')
    if (widths instanceof Y.Map && widths.size && cols.length) {
      const known = cols.map((c) => widths.get(c) as number | undefined)
      const have = known.filter((x): x is number => typeof x === 'number')
      const avg = have.length ? have.reduce((a, b) => a + b, 0) / have.length : 1
      const raw = known.map((x) => x ?? avg)
      const sum = raw.reduce((a, b) => a + b, 0) || 1
      out.colW = raw.map((x) => x / sum)
    }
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
