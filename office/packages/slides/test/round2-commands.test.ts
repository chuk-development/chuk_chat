import { afterEach, describe, expect, it, vi } from 'vitest'
import { Awareness } from 'y-protocols/awareness'
import * as Y from 'yjs'

import { seedRoadmap } from '../demo/sample'
import { ALL_COMMANDS, SlidesController } from '../src/editor/controller'
import { COMMANDS2 } from '../src/editor/commands2'
import { animPlan, visibleAt } from '../src/model/anim'
import { listComments } from '../src/model/comments'
import { MASTER_ID, SlidesModel, layoutSlideId } from '../src/model/deck'
import { designIdeas } from '../src/model/design'
import { paragraphsToPlain, textToParagraphs } from '../src/model/richtext'
import type { SlideElement } from '../src/model/schema'

const made: Awareness[] = []
function make(seed: 'empty' | 'roadmap' = 'empty', doc = new Y.Doc(), user = { id: 'u1', name: 'Anna Berg', color: '#0d9488' }) {
  const m = new SlidesModel(doc)
  if (seed === 'roadmap') seedRoadmap(m)
  else m.init()
  const aw = new Awareness(doc)
  made.push(aw)
  const ctl = new SlidesController(doc, aw, user)
  return { ctl, m: ctl.model, doc, aw }
}
afterEach(() => {
  made.splice(0).forEach((a) => a.destroy())
  vi.useRealTimers()
})

const ids = (els: SlideElement[]) => els.map((e) => e.id)

describe('round 2 commands', () => {
  it('every app "Folgt" id is a package command now', () => {
    const folgt = [
      'format.painter', 'format.clear', 'insert.symbol', 'review.spelling', 'slide.section', 'arrange.quickStyle', 'insert.footer', 'insert.slideNumber', 'insert.video', 'insert.icon',
      'design.variant', 'transition.preview', 'transition.onClick', 'animation.preview', 'animation.pane', 'animation.start', 'animation.duration', 'animation.delay', 'show.setup', 'show.rehearse',
      'view.ruler', 'view.gridlines', 'transition.set', 'transition.duration', 'transition.applyAll', 'animation.set', 'design.slideSize', 'design.background', 'design.theme',
    ]
    for (const c of folgt) expect(ALL_COMMANDS, c).toContain(c)
    expect(COMMANDS2.length).toBeGreaterThan(90)
  })

  it('transitions: every type, direction, duration, click and timing, apply to all', () => {
    const { ctl, m } = make('roadmap')
    ctl.run('slide.goto', { index: 1 })
    for (const t of ['fade', 'push', 'wipe', 'zoom', 'cover', 'morph']) {
      ctl.run('transition.set', { value: t, dir: 'left' })
      expect(m.slide(ctl.slideId)!.transition).toMatchObject({ type: t, dir: 'left' })
    }
    expect(() => ctl.run('transition.set', { value: 'spiral' })).toThrow('Unbekannter Übergang')
    ctl.run('transition.set', { value: 'wipe' })
    ctl.run('transition.duration', { value: '1,5' })
    expect(m.slide(ctl.slideId)!.transition).toMatchObject({ type: 'wipe', duration: 1500 })
    expect(ctl.getState().transitionDuration).toBe(1.5)
    ctl.run('transition.onClick')
    expect(m.slide(ctl.slideId)!.advance).toEqual({ onClick: false })
    expect(ctl.getState().advanceOnClick).toBe(false)
    ctl.run('transition.after', { value: 4 })
    expect(m.slide(ctl.slideId)!.advance).toEqual({ onClick: false, after: 4000 })
    ctl.run('transition.applyAll')
    for (const id of m.slideIds()) expect(m.slide(id)!.transition?.type).toBe('wipe')
    ctl.run('transition.set', { value: 'none' })
    expect(m.slide(ctl.slideId)!.transition).toBeUndefined()
    // Undo takes back one step.
    ctl.run('edit.undo')
    expect(m.slide(ctl.slideId)!.transition?.type).toBe('wipe')
  })

  it('transition and animation preview are view state only', () => {
    const { ctl } = make('roadmap')
    ctl.readOnly = true
    ctl.run('transition.preview')
    expect(ctl.preview?.kind).toBe('transition')
    ctl.run('animation.preview')
    expect(ctl.preview?.kind).toBe('animation')
    ctl.run('preview.stop')
    expect(ctl.preview).toBeUndefined()
  })

  it('animations: effects, start, duration, delay, direction, pane order', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'leer' })
    const shapes = ['a', 'b', 'c'].map(() => {
      ctl.run('insert.shape', { shape: 'rect' })
      return ctl.selection[0]
    })
    ctl.run('edit.select', { ids: [shapes[0]] })
    ctl.run('animation.set', { value: 'flyIn', dir: 'left' })
    ctl.run('edit.select', { ids: [shapes[1]] })
    ctl.run('animation.set', { value: 'zoom' })
    ctl.run('animation.start', { value: 'afterPrevious' })
    ctl.run('animation.duration', { value: '0,8' })
    ctl.run('animation.delay', { value: 0.2 })
    ctl.run('edit.select', { ids: [shapes[2]] })
    ctl.run('animation.set', { value: 'fadeOut' })
    expect(() => ctl.run('animation.set', { value: 'explode' })).toThrow('Unbekannte Animation')
    const els = m.elements(ctl.slideId)
    const a = (id: string) => els.find((e) => e.id === id)!.anim!
    expect(a(shapes[0])).toEqual({ type: 'flyIn', order: 1, dir: 'left' })
    expect(a(shapes[1])).toMatchObject({ type: 'zoom', order: 2, start: 'afterPrevious', duration: 800, delay: 200 })
    expect(a(shapes[2])).toMatchObject({ type: 'fadeOut', order: 3 })
    const plan = animPlan(els)
    expect(plan.steps).toBe(2)
    expect(plan.effects.get(shapes[1])).toMatchObject({ step: 1, begin: 700, dur: 800 })
    expect(visibleAt(plan, shapes[0], 0)).toBe(false)
    expect(visibleAt(plan, shapes[2], 1)).toBe(true)
    expect(visibleAt(plan, shapes[2], 2)).toBe(false)
    expect(ctl.getState()).toMatchObject({ animation: 'fadeOut', animationStart: 'onClick' })
    // Pane order: move the exit effect to the top.
    ctl.run('animation.move', { id: shapes[2], to: 1 })
    const seq = m.elements(ctl.slideId).filter((e) => e.anim).sort((x, y) => x.anim!.order - y.anim!.order)
    expect(ids(seq)).toEqual([shapes[2], shapes[0], shapes[1]])
    ctl.run('animation.down', { id: shapes[2] })
    expect(m.element(ctl.slideId, shapes[2])!.anim!.order).toBe(2)
    ctl.run('animation.remove', { id: shapes[2] })
    expect(m.element(ctl.slideId, shapes[2])!.anim).toBeUndefined()
    ctl.run('animation.pane')
    expect(ctl.getState().animationPane).toBe(true)
  })

  it('present mode follows the plan: with/after previous play on the same click; timings and loop', () => {
    const { ctl, m } = make()
    const sid = m.slideIds()[0]
    const t = m.elements(sid)
    m.updateElement(sid, t[0].id, { anim: { type: 'fade', order: 1 } })
    m.updateElement(sid, t[1].id, { anim: { type: 'fade', order: 2, start: 'withPrevious' } })
    ctl.run('slide.add', { layout: 'leer' })
    ctl.run('show.set', { loop: true })
    ctl.run('present.start', { from: 0 })
    ctl.run('present.next')
    expect(ctl.present).toMatchObject({ index: 0, step: 1 })
    ctl.run('present.next')
    expect(ctl.present).toMatchObject({ index: 1, step: 0 })
    ctl.run('present.next')
    expect(ctl.present).toMatchObject({ index: 0, step: 0 })
    ctl.run('present.stop')
    ctl.run('show.set', { noAnimations: true, loop: false })
    ctl.run('present.start', { from: 0 })
    ctl.run('present.next')
    expect(ctl.present!.index).toBe(1)
    ctl.run('present.stop')
    ctl.run('show.set', { from: 2, to: 2 })
    expect(ctl.showSlideIds()).toEqual([m.slideIds()[1]])
  })

  it('rehearse timings: times per slide, save as slide timings', () => {
    vi.useFakeTimers()
    vi.setSystemTime(1_000_000)
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'leer' })
    ctl.run('show.rehearse')
    expect(ctl.present?.rehearse).toBeDefined()
    vi.setSystemTime(1_004_200)
    ctl.run('present.next')
    vi.setSystemTime(1_007_000)
    ctl.run('present.stop')
    expect(ctl.dialog?.kind).toBe('rehearsal')
    expect(ctl.rehearsal!.total).toBe(7000)
    ctl.run('show.saveTimings')
    const [a, b] = m.slideIds()
    expect(m.slide(a)!.advance?.after).toBe(4000)
    expect(m.slide(b)!.advance?.after).toBe(3000)
    expect(m.show?.useTimings).toBe(true)
    expect(ctl.dialog).toBeUndefined()
  })

  it('pen, highlighter, eraser, clear, black/white, thumbnails in present mode', () => {
    const { ctl } = make('roadmap')
    ctl.run('present.start', { from: 0 })
    ctl.run('present.pen', { tool: 'pen', color: '#2563eb' })
    expect(ctl.present).toMatchObject({ ink: 'pen', inkColor: '#2563eb', laser: false })
    ctl.run('present.pen', { tool: 'highlighter' })
    expect(ctl.present!.ink).toBe('highlighter')
    ctl.run('present.pen', { tool: 'highlighter' })
    expect(ctl.present!.ink).toBeUndefined()
    ctl.run('present.clearInk')
    expect(ctl.present!.inkReset).toBeGreaterThan(0)
    ctl.run('present.black')
    expect(ctl.present!.blank).toBe('black')
    ctl.run('present.white')
    expect(ctl.present!.blank).toBe('white')
    ctl.run('present.thumbs', { on: false })
    expect(ctl.present!.thumbs).toBe(false)
  })

  it('slide size: presets, custom size in pt, fit and max', () => {
    const { ctl, m } = make()
    const el = m.elements(m.slideIds()[0])[0]
    ctl.run('design.slideSize', { value: '16:10' })
    expect(m.size).toEqual({ w: 864, h: 540, ratio: '16:10' })
    ctl.run('design.slideSize', { value: 'a4' })
    expect(m.size.ratio).toBe('a4')
    ctl.run('design.slideSize', { w: 1000, h: 1000 })
    expect(m.size).toMatchObject({ w: 1000, h: 1000, ratio: 'custom' })
    const fit = m.element(m.slideIds()[0], el.id)!
    expect(fit.x + fit.w).toBeLessThanOrEqual(1000)
    ctl.run('design.slideSize', { w: 960, h: 540, mode: 'max' })
    expect(m.size.ratio).toBe('16:9')
    expect(() => ctl.run('design.slideSize', { value: '5:4' })).toThrow('Unbekannte Foliengröße')
    ctl.run('design.slideSize')
    expect(ctl.dialog?.kind).toBe('slideSize')
  })

  it('design ideas: 6 to 8 suggestions from the content, apply keeps ids, decorations are replaced', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'titel-inhalt' })
    const sid = ctl.slideId
    const [title, body] = m.elements(sid)
    m.setText(sid, title.id, textToParagraphs('Ziele 2027'))
    m.setText(sid, body.id, textToParagraphs('- Umsatz verdoppeln\n- Zwei neue Märkte\n- Team auf 20\n- Neue App'))
    const ideas = designIdeas(m.slide(sid)!, m.size, m.theme)
    expect(ideas.length).toBeGreaterThanOrEqual(6)
    expect(ideas.length).toBeLessThanOrEqual(8)
    expect(ideas.map((i) => i.id)).toContain('karten')
    ctl.run('design.apply', { id: 'geteilt' })
    let els = m.elements(sid)
    expect(els.some((e) => e.id === title.id)).toBe(true)
    expect(els.filter((e) => e.deco).length).toBeGreaterThan(0)
    // Cards: one text box per point, then back to one body box.
    ctl.run('design.apply', { id: 'karten' })
    els = m.elements(sid)
    expect(els.filter((e) => e.name?.startsWith('Punkt ')).length).toBe(4)
    ctl.run('design.apply', { id: 'klassisch' })
    els = m.elements(sid)
    expect(els.filter((e) => e.name?.startsWith('Punkt ')).length).toBe(0)
    const text = els.filter((e) => e.type === 'text').map((e) => paragraphsToPlain(e.paragraphs)).join('\n')
    for (const w of ['Ziele 2027', 'Umsatz verdoppeln', 'Neue App']) expect(text).toContain(w)
    expect(els.filter((e) => e.deco).length).toBe(1)
    expect(() => ctl.run('design.apply', { id: 'nichts' })).toThrow('Designvorschlag')
    ctl.run('design.ideas')
    expect(ctl.getState().designerOpen).toBe(true)
  })

  it('theme editor and variants', () => {
    const { ctl, m } = make()
    ctl.run('theme.set', { accent: '#16a34a', headingFont: 'Georgia' })
    expect(m.theme).toMatchObject({ id: 'eigen', accent: '#16a34a', headingFont: 'Georgia', name: 'Eigenes Design' })
    ctl.run('design.variant', { index: 1 })
    expect(m.theme.id).toMatch(/-v1$/)
    ctl.run('design.variant')
    expect(ctl.dialog).toEqual({ kind: 'theme', args: { tab: 'variants' } })
    ctl.run('design.themeEditor')
    expect(ctl.dialog?.args?.tab).toBe('editor')
    ctl.run('dialog.close')
    expect(ctl.dialog).toBeUndefined()
  })

  it('master view: layouts as pseudo slides, placeholder changes follow on slides, art under every slide', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'titel-inhalt' })
    ctl.run('slide.add', { layout: 'titel-inhalt' })
    const [, s2, s3] = m.slideIds()
    // One slide moved its title by hand.
    const t3 = m.elements(s3).find((e) => e.placeholder === 'title')!
    m.updateElement(s3, t3.id, { y: 300 })
    ctl.run('view.master')
    expect(ctl.view).toBe('master')
    expect(ctl.slideId).toBe(layoutSlideId('titel-inhalt'))
    expect(m.masterIds()[0]).toBe(MASTER_ID)
    const lt = m.elements(ctl.slideId).find((e) => e.placeholder === 'title')!
    ctl.run('element.set', { ids: [lt.id], props: { y: 20, fontSize: 40 } })
    expect(m.elements(s2).find((e) => e.placeholder === 'title')).toMatchObject({ y: 20, fontSize: 40 })
    expect(m.elements(s3).find((e) => e.placeholder === 'title')).toMatchObject({ y: 300, fontSize: 40 })
    // Art on the master shows under all slides.
    ctl.run('slide.goto', { id: MASTER_ID })
    ctl.run('insert.shape', { shape: 'rect', x: 0, y: 0, props: { w: 960, h: 8 } })
    ctl.run('master.close')
    expect(ctl.view).toBe('normal')
    expect(m.slide(s2)!.underlay?.length).toBe(1)
    // A new layout and a slide with it.
    ctl.run('master.addLayout', { name: 'Zitat', copyOf: 'nur-titel' })
    const lay = m.layouts().find((l) => l.name === 'Zitat')!
    ctl.run('slide.add', { layout: lay.id })
    expect(m.elements(ctl.slideId).some((e) => e.placeholder === 'title')).toBe(true)
    ctl.run('master.renameLayout', { id: lay.id, name: 'Zitatfolie' })
    expect(m.layouts().find((l) => l.id === lay.id)!.name).toBe('Zitatfolie')
    expect(() => ctl.run('master.deleteLayout', { id: 'titel' })).toThrow('Eingebaute Layouts')
    ctl.run('master.deleteLayout', { id: lay.id })
    expect(m.slide(ctl.slideId)!.layout).toBe('leer')
  })

  it('sections: add, rename, move, collapse, delete; a deleted first slide moves the section start', () => {
    const { ctl, m } = make()
    for (let i = 0; i < 4; i++) ctl.run('slide.add', { layout: 'leer' })
    const s = m.slideIds()
    ctl.run('slide.goto', { index: 2 })
    ctl.run('slide.section', { name: 'Teil B' })
    ctl.run('slide.goto', { index: 0 })
    ctl.run('slide.section', { name: 'Teil A' })
    let secs = m.sections()
    expect(secs.map((x) => x.name)).toEqual(['Teil A', 'Teil B'])
    expect(m.sectionSlides(secs[1].id)).toEqual(s.slice(2))
    ctl.run('section.rename', { id: secs[1].id, name: 'Ausblick' })
    expect(ctl.getState().sections).toEqual([
      { id: secs[0].id, name: 'Teil A', start: s[0], slides: 2 },
      { id: secs[1].id, name: 'Ausblick', start: s[2], slides: 3 },
    ])
    ctl.run('section.move', { id: secs[1].id, dir: -1 })
    expect(m.slideIds()).toEqual([s[2], s[3], s[4], s[0], s[1]])
    m.deleteSlides([s[2]])
    secs = m.sections()
    expect(secs[0]).toMatchObject({ name: 'Ausblick', start: s[3] })
    ctl.run('section.collapse', { id: secs[0].id })
    expect(ctl.collapsedSections.has(secs[0].id)).toBe(true)
    ctl.run('section.delete', { id: secs[0].id, withSlides: true })
    expect(m.slideIds()).toEqual([s[0], s[1]])
    ctl.run('slide.section')
    expect(ctl.dialog).toEqual({ kind: 'section', args: { mode: 'add' } })
  })

  it('footer, date and slide numbers as overlay; not on the title slide when asked', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'titel-inhalt' })
    ctl.run('insert.slideNumber')
    const [s1, s2] = m.slideIds()
    expect(m.slide(s2)!.overlay!.map((e) => paragraphsToPlain(e.paragraphs))).toEqual(['2'])
    ctl.run('footer.set', { text: 'Vertraulich', date: 'fixed', dateText: '23.12.2026', skipTitle: true })
    expect(m.slide(s1)!.overlay).toBeUndefined()
    expect(m.slide(s2)!.overlay!.map((e) => paragraphsToPlain(e.paragraphs))).toEqual(['23.12.2026', 'Vertraulich', '2'])
    ctl.run('insert.footer')
    expect(ctl.dialog?.kind).toBe('footer')
    // The master's footer placeholders set the place.
    ctl.run('view.master')
    ctl.run('slide.goto', { id: MASTER_ID })
    const num = m.elements(MASTER_ID).find((e) => e.placeholder === 'number')!
    ctl.run('element.set', { ids: [num.id], props: { y: 20 } })
    ctl.run('master.close')
    expect(m.slide(s2)!.overlay!.find((e) => e.id === 'ft-number')!.y).toBe(20)
  })

  it('format painter, clear formatting, quick styles, symbols, spelling', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'leer' })
    ctl.run('insert.shape', { shape: 'rect' })
    const a = ctl.selection[0]
    ctl.run('shape.fill', { color: '#2563eb' })
    ctl.run('shape.stroke', { color: '#09090b', width: 3 })
    ctl.run('insert.shape', { shape: 'ellipse' })
    const b = ctl.selection[0]
    ctl.run('edit.select', { ids: [a] })
    ctl.run('format.painter')
    expect(ctl.getState().painter).toBe(true)
    ctl.run('format.painter', { apply: [b] })
    expect(m.element(ctl.slideId, b)).toMatchObject({ fill: '#2563eb', stroke: '#09090b', strokeWidth: 3 })
    expect(ctl.painter).toBeUndefined()
    ctl.run('edit.select', { ids: [b] })
    ctl.run('arrange.quickStyle', { style: 'akzent-kontur' })
    expect(m.element(ctl.slideId, b)).toMatchObject({ fill: null, stroke: '$accent', strokeWidth: 2 })
    expect(() => ctl.run('arrange.quickStyle', { style: 'neon' })).toThrow('Unbekanntes Schnellformat')
    ctl.run('insert.text', { text: 'Hallo', noEdit: true })
    const t = ctl.selection[0]
    ctl.run('text.bold')
    ctl.run('text.color', { color: '#ff0000' })
    ctl.run('insert.symbol', { char: '€' })
    expect(paragraphsToPlain(m.element(ctl.slideId, t)!.paragraphs)).toBe('Hallo€')
    ctl.run('format.clear')
    const el = m.element(ctl.slideId, t)!
    expect(el.color).toBeUndefined()
    expect(el.paragraphs![0].runs.every((r) => !r.bold)).toBe(true)
    ctl.run('review.spelling')
    expect(ctl.getState().spellcheck).toBe(true)
    ctl.run('insert.symbol')
    expect(ctl.dialog?.kind).toBe('symbol')
  })

  it('comments on elements: thread, reply with mention, resolve, reopen by reply, delete, navigation', () => {
    const { ctl, m, doc } = make('roadmap')
    ctl.run('slide.goto', { index: 1 })
    const title = m.elements(ctl.slideId).find((e) => paragraphsToPlain(e.paragraphs) === 'Roadmap 2027')!
    ctl.run('edit.select', { ids: [title.id] })
    ctl.run('insert.comment')
    expect(ctl.commentDraft).toEqual({ slideId: ctl.slideId, elementId: title.id })
    ctl.run('addComment', { text: 'Bitte @Jonas Keller prüfen' })
    const [t] = listComments(doc)
    expect(t).toMatchObject({ slideId: ctl.slideId, elementId: title.id, author: 'Anna Berg', text: 'Bitte @Jonas Keller prüfen', resolved: false })
    expect(t.quote).toContain('Roadmap 2027')
    ctl.run('replyComment', { id: t.id, text: 'Erledigt @Anna Berg' })
    expect(listComments(doc)[0].replies[0]).toMatchObject({ text: 'Erledigt @Anna Berg', mentions: ['Anna Berg'] })
    ctl.run('resolveComment', { id: t.id })
    expect(listComments(doc)[0]).toMatchObject({ resolved: true, resolvedBy: 'Anna Berg' })
    ctl.run('replyComment', { id: t.id, text: 'Doch noch nicht' })
    expect(listComments(doc)[0].resolved).toBe(false)
    // The element moves: the thread stays attached to it.
    m.updateElement(ctl.slideId, title.id, { x: 300 })
    expect(ctl.getState().comments).toEqual([expect.objectContaining({ id: t.id, elementId: title.id, anchored: true, replies: 2 })])
    ctl.run('slide.goto', { index: 0 })
    ctl.run('review.nextComment')
    expect(ctl.slideId).toBe(m.slideIds()[1])
    expect(ctl.selection).toEqual([title.id])
    expect(ctl.activeComment).toBe(t.id)
    ctl.run('deleteComment', { id: t.id })
    expect(listComments(doc)).toEqual([])
    expect(() => ctl.run('review.nextComment')).toThrow('Keine offenen Kommentare')
    expect(() => ctl.run('addComment', { text: ' ' })).toThrow('leer')
  })

  it('comments are not undone by Strg+Z', () => {
    const { ctl, doc } = make()
    ctl.run('addComment', { text: 'Hallo' })
    ctl.run('edit.undo')
    expect(listComments(doc).length).toBe(1)
  })
})

describe('morph and design details', () => {
  it('duplicating a slide keeps the morph identity; morph frames pair the elements', async () => {
    const { morphFrames } = await import('../src/editor/Present')
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'leer' })
    ctl.run('insert.shape', { shape: 'ellipse', x: 100, y: 100 })
    const orig = ctl.selection[0]
    ctl.run('slide.duplicate')
    const copy = m.elements(ctl.slideId)[0]
    expect(copy.mid).toBe(orig)
    m.updateElement(ctl.slideId, copy.id, { x: 600 })
    const [from, to] = [m.slide(m.slideIds()[1])!, m.slide(ctl.slideId)!]
    const f = morphFrames(from, to)
    expect(f.start.elements.find((e) => e.id === copy.id)!.x).toBe(100)
    expect(f.end.elements.find((e) => e.id === copy.id)!.x).toBe(600)
    expect(f.start.elements.some((e) => e.id.startsWith('morph-old-'))).toBe(false)
  })

  it('design ideas use an icon as the picture and replace small decoration shapes', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'nur-titel' })
    const sid = ctl.slideId
    m.setText(sid, m.elements(sid)[0].id, textToParagraphs('Nächste Schritte'))
    for (const [i, t] of ['Budget', 'Team', 'Start'].entries()) {
      m.addElement(sid, { type: 'shape', shape: 'ellipse', x: 60, y: 150 + i * 70, w: 36, h: 36, rot: 0, paragraphs: textToParagraphs(String(i + 1)) })
      m.addElement(sid, { type: 'text', x: 120, y: 150 + i * 70, w: 400, h: 36, rot: 0, paragraphs: textToParagraphs(t) })
    }
    ctl.run('insert.icon', { name: 'rocket', x: 800, y: 200 })
    const ideas = designIdeas(m.slide(sid)!, m.size, m.theme)
    expect(ideas.find((i) => i.id === 'bild-links')!.name).toBe('Symbol links')
    // 3 numbered circles and the 2 text boxes whose lines join the body.
    expect(ideas[0].remove?.length).toBe(5)
    ctl.run('design.apply', { id: 'klassisch' })
    const els = m.elements(sid)
    expect(els.filter((e) => e.type === 'shape' && !e.deco).length).toBe(0)
    expect(els.some((e) => e.type === 'icon')).toBe(true)
  })
})

describe('design ideas with several text boxes', () => {
  it('lines of several text boxes become one body; the old boxes go and are not repeated', () => {
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'nur-titel' })
    const sid = ctl.slideId
    m.setText(sid, m.elements(sid)[0].id, textToParagraphs('Plan'))
    for (const [i, t] of ['Eins', 'Zwei', 'Drei'].entries()) m.addElement(sid, { type: 'text', x: 100, y: 150 + i * 60, w: 400, h: 40, rot: 0, paragraphs: textToParagraphs(t) })
    ctl.run('design.apply', { id: 'geteilt' })
    let texts = m.elements(sid).filter((e) => e.type === 'text')
    expect(texts.length).toBe(2)
    ctl.run('design.apply', { id: 'klassisch' })
    texts = m.elements(sid).filter((e) => e.type === 'text')
    const body = texts.map((e) => paragraphsToPlain(e.paragraphs)).join('|')
    expect(body).toBe('Plan|Eins\nZwei\nDrei')
  })
})

describe('more round 2 commands', () => {
  it('slide.reset puts placeholders back; insert.video; comments API of the editor', async () => {
    const { commentsApi } = await import('../src/editor/commentsApi')
    const { ctl, m } = make()
    ctl.run('slide.add', { layout: 'titel-inhalt' })
    const title = m.elements(ctl.slideId).find((e) => e.placeholder === 'title')!
    m.updateElement(ctl.slideId, title.id, { x: 300, y: 300 })
    ctl.run('slide.reset')
    expect(m.element(ctl.slideId, title.id)).toMatchObject({ x: 64, y: 40 })
    ctl.run('insert.video', { src: 'office-blob:1:film', width: 1280, height: 720 })
    expect(m.element(ctl.slideId, ctl.selection[0])).toMatchObject({ type: 'video', src: 'office-blob:1:film', natural: { w: 1280, h: 720 } })
    const api = { comments: commentsApi(ctl) }
    let calls = 0
    api.comments.subscribe(() => calls++)
    ctl.run('edit.select', { ids: [title.id] })
    const id = api.comments.add('', 'Neu')
    api.comments.reply(id, 'Antwort')
    api.comments.setResolved(id, true)
    const [t] = api.comments.list()
    expect(t).toMatchObject({ id, text: 'Neu', resolved: true, elementId: title.id, author: { id: 'u1', name: 'Anna Berg' } })
    expect(t.replies[0].text).toBe('Antwort')
    expect(calls).toBeGreaterThanOrEqual(3)
    api.comments.focus(id)
    expect(ctl.activeComment).toBe(id)
    api.comments.remove(id)
    expect(api.comments.list()).toEqual([])
  })

  it('view mode: comments, effects and design changes are refused; previews still work', () => {
    const { ctl, m, doc } = make('roadmap')
    ctl.readOnly = true
    const before = JSON.stringify(m.snapshot())
    ctl.run('transition.set', { value: 'wipe' })
    ctl.run('addComment', { text: 'x' })
    ctl.run('design.apply', { index: 0 })
    ctl.run('table.insertRow')
    ctl.run('format.painter', { apply: ['x'] })
    expect(JSON.stringify(m.snapshot())).toBe(before)
    expect(listComments(doc)).toEqual([])
    ctl.run('animation.pane')
    expect(ctl.panel).toBe('animations')
  })
})
