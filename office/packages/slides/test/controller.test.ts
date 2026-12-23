import { afterEach, describe, expect, it } from 'vitest'
import { Awareness } from 'y-protocols/awareness'
import * as Y from 'yjs'

import { niceStep } from '../src/render/Chart'
import { COMMANDS, SlidesController } from '../src/editor/controller'
import { paragraphsToPlain } from '../src/model/richtext'
import { seedRoadmap } from '../demo/sample'
import { SlidesModel } from '../src/model/deck'

const made: Awareness[] = []
function make(seed: 'empty' | 'roadmap' = 'empty', doc = new Y.Doc()) {
  const m = new SlidesModel(doc)
  if (seed === 'roadmap') seedRoadmap(m)
  else m.init()
  const aw = new Awareness(doc)
  made.push(aw)
  const ctl = new SlidesController(doc, aw, { id: 'u1', name: 'Anna Berg', color: '#0d9488' })
  return { ctl, m: ctl.model, doc, aw }
}
afterEach(() => made.splice(0).forEach((a) => a.destroy()))

describe('controller commands', () => {
  it('unknown command throws; every listed command is known', () => {
    const { ctl } = make()
    expect(() => ctl.run('fly.away')).toThrow('Unbekannter Befehl')
    expect(COMMANDS.length).toBeGreaterThan(80)
  })

  it('slide commands: add, duplicate, hide, layout, delete keeps one slide, navigation', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'zwei-spalten' })
    expect(m.slideCount()).toBe(2)
    expect(ctl.getState().slideIndex).toBe(1)
    ctl.run('slide.duplicate')
    expect(m.slideCount()).toBe(3)
    ctl.run('slide.hide')
    expect(m.slide(ctl.slideId)!.hidden).toBe(true)
    ctl.run('slide.layout', { layout: 'nur-titel' })
    expect(m.slide(ctl.slideId)!.layout).toBe('nur-titel')
    ctl.run('slide.prev')
    expect(ctl.getState().slideIndex).toBe(1)
    ctl.run('slide.goto', { index: 0 })
    expect(ctl.getState().slideIndex).toBe(0)
    ctl.selectedSlides = m.slideIds()
    ctl.run('slide.delete')
    expect(m.slideCount()).toBe(1)
  })

  it('insert every element type at the slide centre and select it', () => {
    const { ctl, m } = make()
    for (const [cmd, args] of [
      ['insert.text', { text: 'Hallo', noEdit: true }],
      ['insert.shape', { shape: 'star' }],
      ['insert.image', { src: 'data:image/png;base64,AA', width: 800, height: 400 }],
      ['insert.table', { rows: 2, cols: 4 }],
      ['insert.chart', { kind: 'line' }],
      ['insert.icon', { name: 'rocket' }],
    ] as const) {
      ctl.run(cmd, args)
      const el = ctl.selectedElements()[0]
      expect(el, cmd).toBeTruthy()
      expect(el.x + el.w / 2).toBeCloseTo(480, -1)
    }
    const types = m.elements(ctl.slideId).map((e) => e.type)
    expect(types).toEqual(['text', 'text', 'text', 'shape', 'image', 'table', 'chart', 'icon'])
  })

  it('image goes into an empty image placeholder', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'bild-beschriftung' })
    ctl.run('insert.image', { src: 'data:image/png;base64,AA' })
    const ph = m.elements(ctl.slideId).find((e) => e.placeholder === 'image')!
    expect(ph.src).toBe('data:image/png;base64,AA')
  })

  it('edit text while not editing; bold toggles; size and color go on the element', () => {
    const { ctl, m } = make()
    const title = m.elements(ctl.slideId)[0]
    ctl.run('edit.text', { id: title.id, text: 'Neu' })
    ctl.select([title.id])
    ctl.run('text.italic')
    expect(m.element(ctl.slideId, title.id)!.paragraphs![0].runs[0].italic).toBe(true)
    expect(ctl.getState().italic).toBe(true)
    ctl.run('text.italic')
    expect(m.element(ctl.slideId, title.id)!.paragraphs![0].runs[0].italic).toBeUndefined()
    ctl.run('text.bold')
    expect(m.element(ctl.slideId, title.id)!.bold).toBe(false)
    ctl.run('text.size', { size: 60 })
    ctl.run('text.color', { color: '#ff0000' })
    ctl.run('text.align', { align: 'right' })
    ctl.run('text.list', { list: 'ordered' })
    const el = m.element(ctl.slideId, title.id)!
    expect(el).toMatchObject({ fontSize: 60, color: '#ff0000' })
    expect(el.paragraphs![0]).toMatchObject({ align: 'right', list: 'ordered' })
    ctl.run('text.grow')
    expect(m.element(ctl.slideId, title.id)!.fontSize).toBe(66)
  })

  it('arrange, group, align, distribute, nudge, delete', () => {
    const { ctl, m } = make()
    const ids: string[] = []
    for (const x of [10, 100, 400]) {
      ctl.run('insert.shape', { shape: 'rect', x, y: x })
      ids.push(ctl.selection[0])
    }
    ctl.select(ids)
    ctl.run('align.top')
    expect(new Set(m.elements(ctl.slideId).filter((e) => ids.includes(e.id)).map((e) => e.y))).toEqual(new Set([10]))
    ctl.run('distribute.h')
    ctl.run('arrange.group')
    ctl.select([ids[0]])
    expect(ctl.selection.length).toBe(3)
    ctl.run('edit.nudge', { dx: 5, dy: 0 })
    expect(m.element(ctl.slideId, ids[2])!.x).toBe(405)
    ctl.run('arrange.ungroup')
    ctl.select([ids[0]])
    ctl.run('arrange.front')
    const order = m.elements(ctl.slideId).map((e) => e.id)
    expect(order[order.length - 1]).toBe(ids[0])
    ctl.run('edit.delete')
    expect(m.element(ctl.slideId, ids[0])).toBeUndefined()
  })

  it('copy/paste elements with offset and new group ids; slides too', () => {
    const { ctl, m } = make()
    ctl.run('edit.selectAll')
    ctl.run('arrange.group')
    ctl.run('edit.copy')
    ctl.run('edit.paste')
    const els = m.elements(ctl.slideId)
    expect(els.length).toBe(4)
    expect(new Set(els.map((e) => e.group)).size).toBe(2)
    expect(els[2].x).toBe(els[0].x + 16)
    ctl.select([])
    ctl.run('edit.copy')
    ctl.run('edit.paste')
    expect(m.slideCount()).toBe(2)
    expect(ctl.clipboardText().startsWith('chuk-office-slides:')).toBe(true)
  })

  it('animation order, transition, background, theme, ratio, link', () => {
    const { ctl, m } = make()
    const [a, b] = m.elements(ctl.slideId).map((e) => e.id)
    ctl.select([a])
    ctl.run('element.animation', { type: 'fade' })
    ctl.select([b])
    ctl.run('element.animation', { type: 'appear' })
    ctl.run('element.link', { url: 'https://chuk.chat' })
    expect(m.element(ctl.slideId, a)!.anim).toEqual({ type: 'fade', order: 1 })
    expect(m.element(ctl.slideId, b)!.anim).toEqual({ type: 'appear', order: 2 })
    expect(m.element(ctl.slideId, b)!.link).toBe('https://chuk.chat')
    ctl.run('slide.transition', { type: 'push', all: true })
    ctl.run('slide.background', { color: '#000000' })
    ctl.run('theme.apply', { id: 'blau' })
    ctl.run('deck.ratio', { ratio: '4:3' })
    const s = m.slide(ctl.slideId)!
    expect(s.transition).toEqual({ type: 'push', duration: 500 })
    expect(s.background).toEqual({ color: '#000000' })
    expect(m.theme.id).toBe('blau')
    expect(m.size.w).toBe(720)
  })

  it('find and replace across text boxes and tables, keeping formatting', () => {
    const { ctl, m } = make('roadmap')
    expect(ctl.findMatches('Team').length).toBe(4)
    const n = ctl.replaceAll('Team', 'Gruppe')
    expect(n).toBe(4)
    const d = JSON.stringify(m.snapshot())
    expect(d).not.toContain('Team')
    ctl.run('find.open')
    ctl.run('find.set', { query: 'Q1' })
    ctl.run('find.next')
    expect(ctl.selection.length).toBeGreaterThan(0)
    ctl.run('find.set', { replace: 'Quartal 1' })
    ctl.run('find.replace')
    const roadmap = m.slide(m.slideIds()[1])!
    const q = roadmap.elements.find((e) => paragraphsToPlain(e.paragraphs) === 'Quartal 1')
    expect(q?.bold).toBe(true)
    // Table cell replacement.
    expect(ctl.replaceAll('Marketing', 'Werbung')).toBe(1)
    expect(m.slide(m.slideIds()[4])!.elements.find((e) => e.type === 'table')!.cells![2][0]).toBe('Werbung')
  })

  it('present mode steps through animations and skips hidden slides', () => {
    const { ctl, m } = make('roadmap')
    m.setSlideProps(m.slideIds()[1], { hidden: true })
    ctl.run('present.start', { from: 0 })
    expect(ctl.visibleSlideIds().length).toBe(5)
    ctl.run('present.next')
    expect(ctl.present).toMatchObject({ index: 1, step: 0 })
    ctl.run('present.next')
    ctl.run('present.next')
    ctl.run('present.next')
    expect(ctl.present).toMatchObject({ index: 1, step: 3 })
    ctl.run('present.next')
    expect(ctl.present).toMatchObject({ index: 2, step: 0 })
    ctl.run('present.prev')
    expect(ctl.present).toMatchObject({ index: 1, step: 3 })
    ctl.run('present.goto', { index: 99 })
    expect(ctl.present!.index).toBe(4)
    ctl.run('present.next')
    expect(ctl.present!.index).toBe(4)
    ctl.setBlank('black')
    expect(ctl.present!.blank).toBe('black')
    ctl.run('present.next')
    expect(ctl.present!.blank).toBeUndefined()
    ctl.run('present.laser')
    ctl.run('present.presenter')
    expect(ctl.present).toMatchObject({ laser: true, presenter: true })
    ctl.run('present.stop')
    expect(ctl.present).toBeUndefined()
  })

  it('undo and redo of own changes', () => {
    const { ctl, m } = make()
    ctl.run('insert.shape', { shape: 'rect' })
    ctl.undo.stopCapturing()
    expect(m.elements(ctl.slideId).length).toBe(3)
    ctl.run('edit.undo')
    expect(m.elements(ctl.slideId).length).toBe(2)
    ctl.run('edit.redo')
    expect(m.elements(ctl.slideId).length).toBe(3)
  })

  it('read-only ignores writes but allows navigation', () => {
    const doc = new Y.Doc()
    new SlidesModel(doc).init()
    const aw = new Awareness(doc)
    made.push(aw)
    const ctl = new SlidesController(doc, aw, { id: 'v', name: 'Gast', color: '#000' }, true)
    ctl.run('slide.add')
    ctl.run('insert.shape')
    expect(ctl.model.slideCount()).toBe(1)
    expect(ctl.model.elements(ctl.slideId).length).toBe(2)
    ctl.run('view.sorter')
    expect(ctl.view).toBe('sorter')
  })

  it('publishes slide and selection to the awareness; sees peers', () => {
    const doc = new Y.Doc()
    const { ctl, aw } = make('empty', doc)
    const el = ctl.model.elements(ctl.slideId)[0].id
    ctl.select([el])
    expect(aw.getLocalState()).toMatchObject({ user: { name: 'Anna Berg' }, slides: { slide: ctl.slideId, sel: [el] } })
    // A second client on the same awareness map.
    const other = new Awareness(new Y.Doc())
    made.push(other)
    other.setLocalState({ user: { id: 'j', name: 'Jonas', color: '#7c3aed' }, slides: { slide: ctl.slideId, sel: [el], editing: el } })
    aw.states.set(other.clientID, other.getLocalState()!)
    expect(ctl.peers()).toEqual([{ clientId: other.clientID, user: { id: 'j', name: 'Jonas', color: '#7c3aed' }, slide: ctl.slideId, sel: [el], editing: el }])
  })

  it('status and state', () => {
    const { ctl } = make('roadmap')
    expect(ctl.getStatus()).toMatchObject({ slide: 1, slides: 6, text: 'Folie 1 von 6' })
    expect(ctl.getState()).toMatchObject({ slideCount: 6, view: 'normal', theme: 'hell', ratio: '16:9', presenting: false })
  })

  it('chart axis steps are round numbers', () => {
    expect(niceStep(30.5)).toBe(50)
    expect(niceStep(0.7)).toBe(1)
    expect(niceStep(18)).toBe(20)
    expect(niceStep(2400)).toBe(2500)
  })
})
