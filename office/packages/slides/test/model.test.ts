import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { AiOrigin, SlidesModel } from '../src/model/deck'
import { LAYOUTS } from '../src/model/layouts'
import { paragraphsToPlain, textToParagraphs } from '../src/model/richtext'
import { linkedPair, newDeck } from './helpers'

describe('SlidesModel', () => {
  it('seeds an empty doc with one title slide, 16:9 and the default theme', () => {
    const { model } = newDeck()
    expect(model.size).toEqual({ w: 960, h: 540, ratio: '16:9' })
    expect(model.theme.id).toBe('hell')
    expect(model.slideCount()).toBe(1)
    const s = model.slide(model.slideIds()[0])!
    expect(s.layout).toBe('titel')
    expect(s.elements.map((e) => e.placeholder)).toEqual(['title', 'subtitle'])
  })

  it('does not seed twice', () => {
    const { model } = newDeck()
    model.init()
    expect(model.slideCount()).toBe(1)
  })

  it('supports 4:3 and scales x when the ratio changes', () => {
    const { model } = newDeck({ ratio: '4:3' })
    expect(model.size.w).toBe(720)
    const sid = model.slideIds()[0]
    const title = model.elements(sid)[0]
    expect(title.x + title.w).toBeLessThanOrEqual(720)
    model.setRatio('16:9')
    const t2 = model.element(sid, title.id)!
    // Ensure fit: 720x540 -> 960x540 keeps the scale (1) and centres horizontally.
    expect(t2.w).toBe(title.w)
    expect(t2.x).toBe(title.x + 120)
    model.setRatio('4:3')
    const t3 = model.element(sid, title.id)!
    expect(t3.w).toBeCloseTo(title.w * 0.75, 0)
    expect(t3.fontSize).toBeCloseTo(48 * 0.75, 1)
    expect(t3.y).toBeCloseTo(title.y * 0.75 + 67.5, 0)
  })

  it.each(LAYOUTS.map((l) => l.id))('creates layout %s with its placeholders', (id) => {
    const { model } = newDeck()
    const sid = model.addSlide(id)
    const layout = LAYOUTS.find((l) => l.id === id)!
    expect(model.elements(sid).map((e) => e.placeholder).sort()).toEqual(layout.placeholders.map((p) => p.role).sort())
  })

  it('adds, moves, duplicates and deletes slides', () => {
    const { model } = newDeck()
    const a = model.slideIds()[0]
    const b = model.addSlide('titel-inhalt')
    const c = model.addSlide('leer')
    expect(model.slideIds()).toEqual([a, b, c])
    model.moveSlides([c], 0)
    expect(model.slideIds()).toEqual([c, a, b])
    model.moveSlides([c, a], 1)
    expect(model.slideIds()).toEqual([b, c, a])
    const d = model.duplicateSlide(b)!
    expect(model.slideIds()).toEqual([b, d, c, a])
    expect(model.elements(d).length).toBe(model.elements(b).length)
    expect(model.elements(d)[0].id).not.toBe(model.elements(b)[0].id)
    model.deleteSlides([b, c])
    expect(model.slideIds()).toEqual([d, a])
  })

  it('inserts a slide at an index', () => {
    const { model } = newDeck()
    const a = model.slideIds()[0]
    const b = model.addSlide('leer')
    const c = model.addSlide('leer', 1)
    expect(model.slideIds()).toEqual([a, c, b])
  })

  it('stores elements with geometry, style, text, table and chart', () => {
    const { model } = newDeck()
    const sid = model.slideIds()[0]
    const t = model.addElement(sid, { type: 'text', x: 10, y: 20, w: 300, h: 50, rot: 15, paragraphs: textToParagraphs('Hallo\n- Punkt'), color: '#ff0000', link: 'https://chuk.chat' })
    const tab = model.addElement(sid, { type: 'table', x: 0, y: 0, w: 300, h: 100, rot: 0, rows: 2, cols: 2, cells: [['A', 'B'], ['1', '2']] })
    const ch = model.addElement(sid, { type: 'chart', x: 0, y: 0, w: 300, h: 100, rot: 0, chart: { kind: 'pie', labels: ['a', 'b'], series: [{ name: 's', values: [1, 2] }] } })
    const el = model.element(sid, t)!
    expect(el).toMatchObject({ x: 10, y: 20, w: 300, h: 50, rot: 15, color: '#ff0000', link: 'https://chuk.chat' })
    expect(paragraphsToPlain(el.paragraphs)).toBe('Hallo\nPunkt')
    expect(el.paragraphs![1].list).toBe('bullet')
    expect(model.element(sid, tab)!.cells).toEqual([['A', 'B'], ['1', '2']])
    model.setTableCell(sid, tab, 1, 1, 'x')
    expect(model.element(sid, tab)!.cells![1][1]).toBe('x')
    expect(model.element(sid, ch)!.chart!.kind).toBe('pie')
    model.updateElement(sid, t, { fill: null, x: 99 })
    expect(model.element(sid, t)!.x).toBe(99)
    expect(model.element(sid, t)!.fill).toBeNull()
    expect(model.slideOfElement(t)).toBe(sid)
  })

  it('orders elements with fractional z and moves them forward/back', () => {
    const { model } = newDeck({ firstSlide: false })
    const sid = model.addSlide('leer')
    const ids = ['a', 'b', 'c', 'd'].map((n) => model.addElement(sid, { type: 'shape', shape: 'rect', x: 0, y: 0, w: 10, h: 10, rot: 0, name: n }))
    const names = () => model.elements(sid).map((e) => e.name).join('')
    expect(names()).toBe('abcd')
    model.bringToFront(sid, [ids[0]])
    expect(names()).toBe('bcda')
    model.sendToBack(sid, [ids[3]])
    expect(names()).toBe('dbca')
    model.bringForward(sid, [ids[1]])
    expect(names()).toBe('dcba')
    model.sendBackward(sid, [ids[0]])
    expect(names()).toBe('dcab')
    model.sendBackward(sid, [ids[3]])
    expect(names()).toBe('dcab')
  })

  it('groups and ungroups', () => {
    const { model } = newDeck()
    const sid = model.slideIds()[0]
    const [a, b] = model.elements(sid).map((e) => e.id)
    const g = model.group(sid, [a, b])!
    expect(model.elements(sid).every((e) => e.group === g)).toBe(true)
    model.ungroup(sid, [a, b])
    expect(model.elements(sid).every((e) => !e.group)).toBe(true)
  })

  it('applies a layout to an existing slide and keeps text', () => {
    const { model } = newDeck()
    const sid = model.addSlide('titel-inhalt', undefined, { title: textToParagraphs('T') })
    model.applyLayout(sid, 'zwei-spalten')
    const els = model.elements(sid)
    expect(els.map((e) => e.placeholder).sort()).toEqual(['body', 'body2', 'title'])
    expect(paragraphsToPlain(els.find((e) => e.placeholder === 'title')!.paragraphs)).toBe('T')
    model.applyLayout(sid, 'nur-titel')
    expect(model.elements(sid).map((e) => e.placeholder)).toEqual(['title'])
  })

  it('notes, hidden, background, transition, theme', () => {
    const { model } = newDeck()
    const sid = model.slideIds()[0]
    model.setNotes(sid, 'Sprechen Sie langsam.')
    model.setSlideProps(sid, { hidden: true, background: { color: '#000000' }, transition: { type: 'push', duration: 400 } })
    const s = model.slide(sid)!
    expect(s.notes).toBe('Sprechen Sie langsam.')
    expect(s.hidden).toBe(true)
    expect(s.background).toEqual({ color: '#000000' })
    expect(s.transition).toEqual({ type: 'push', duration: 400 })
    model.applyTheme('dunkel')
    expect(model.theme.background).toBe('#18181b')
    expect(() => model.applyTheme('gibtsnicht')).toThrow()
  })

  it('undo per user: one user undoes only their own change', () => {
    const { a, b } = linkedPair()
    const ma = new SlidesModel(a)
    ma.localOrigin = { u: 'a' }
    ma.init()
    const mb = new SlidesModel(b)
    mb.localOrigin = { u: 'b' }
    const ua = new Y.UndoManager([ma.deck, ma.order, ma.slides], { trackedOrigins: new Set([ma.localOrigin, AiOrigin]) })
    const sid = ma.slideIds()[0]
    const el = ma.elements(sid)[0].id
    ma.updateElement(sid, el, { x: 500 })
    ua.stopCapturing()
    mb.updateElement(sid, el, { y: 300 })
    ma.transact(() => ma.updateElement(sid, el, { w: 100 }), new AiOrigin('t1'))
    ua.undo()
    expect(mb.element(sid, el)).toMatchObject({ x: 500, y: 300 })
    expect(mb.element(sid, el)!.w).not.toBe(100)
    ua.undo()
    expect(mb.element(sid, el)!.x).not.toBe(500)
    expect(mb.element(sid, el)!.y).toBe(300)
  })
})
