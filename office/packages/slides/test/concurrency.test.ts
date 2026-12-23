import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { SlidesModel } from '../src/model/deck'
import { LAYOUTS } from '../src/model/layouts'
import { textToParagraphs } from '../src/model/richtext'
import { sync } from './helpers'

/** Small seeded PRNG so failures can be replayed. */
function rng(seed: number) {
  let s = seed >>> 0
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0
    return s / 2 ** 32
  }
}

function randomOp(m: SlidesModel, rand: () => number) {
  const pick = <T,>(a: T[]) => a[Math.floor(rand() * a.length)]
  const ids = m.slideIds()
  const sid = ids.length ? pick(ids) : undefined
  const els = sid ? m.elements(sid) : []
  const op = Math.floor(rand() * 14)
  switch (op) {
    case 0:
      m.addSlide(pick(LAYOUTS).id, Math.floor(rand() * (ids.length + 1)))
      break
    case 1:
      if (ids.length > 1 && sid) m.deleteSlides([sid])
      break
    case 2:
      if (sid) m.moveSlides([sid], Math.floor(rand() * ids.length))
      break
    case 3:
      if (sid) m.addElement(sid, { type: 'shape', shape: 'rect', x: rand() * 900, y: rand() * 500, w: 50, h: 50, rot: 0 })
      break
    case 4:
      if (sid && els.length) m.updateElement(sid, pick(els).id, { x: Math.round(rand() * 900), fill: pick(['#ff0000', '#00ff00', null]) })
      break
    case 5:
      if (sid && els.length) m.deleteElements(sid, [pick(els).id])
      break
    case 6:
      if (sid && els.length) m.bringToFront(sid, [pick(els).id])
      break
    case 7:
      if (sid && els.length) m.sendToBack(sid, [pick(els).id])
      break
    case 8:
      if (sid && els.length) m.bringForward(sid, [pick(els).id])
      break
    case 9: {
      const t = sid && els.find((e) => e.type === 'text')
      if (sid && t) {
        const yt = m.yText(sid, t.id)!
        m.transact(() => yt.insert(Math.floor(rand() * (yt.length + 1)), pick(['a', 'b', 'Hallo ', '\n'])))
      }
      break
    }
    case 10:
      if (sid) m.setNotes(sid, `Notiz ${Math.floor(rand() * 100)}`)
      break
    case 11:
      if (sid && els.length > 1) m.group(sid, [els[0].id, els[1].id])
      break
    case 12:
      if (sid) m.duplicateSlide(sid)
      break
    case 13:
      if (sid && els.length) {
        const t = els.find((e) => e.type === 'text')
        if (t) m.setText(sid, t.id, textToParagraphs(pick(['Eins', '- a\n- b', 'Zwei Drei'])))
      }
      break
  }
}

/** Canonical JSON (Y.Map key order differs between peers; values must not). */
function canon(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(canon)
  if (v && typeof v === 'object') return Object.fromEntries(Object.keys(v).sort().map((k) => [k, canon((v as Record<string, unknown>)[k])]))
  return v
}

function state(m: SlidesModel) {
  return JSON.stringify(canon(m.snapshot()))
}

describe('concurrency', () => {
  for (const seed of [1, 2, 3, 7, 42, 99, 1234, 2027]) {
    it(`random concurrent ops converge (seed ${seed})`, () => {
      const rand = rng(seed)
      const docs = [new Y.Doc(), new Y.Doc(), new Y.Doc()]
      const models = docs.map((d) => new SlidesModel(d))
      models[0].init()
      sync(...docs)
      for (let round = 0; round < 25; round++) {
        for (const m of models) {
          const n = 1 + Math.floor(rand() * 4)
          for (let i = 0; i < n; i++) randomOp(m, rand)
        }
        // Sometimes only a pair syncs, so states diverge for a while.
        if (rand() < 0.4) sync(docs[0], docs[1])
        else sync(...docs)
      }
      sync(...docs)
      const s0 = state(models[0])
      expect(state(models[1])).toBe(s0)
      expect(state(models[2])).toBe(s0)
      // Invariants: unique slide ids, every slide resolvable, z keys sortable.
      const ids = models[0].slideIds()
      expect(new Set(ids).size).toBe(ids.length)
      for (const id of ids) {
        const els = models[0].elements(id)
        const sorted = [...els].sort((a, b) => (a.z < b.z ? -1 : a.z > b.z ? 1 : a.id < b.id ? -1 : 1))
        expect(els.map((e) => e.id)).toEqual(sorted.map((e) => e.id))
      }
    })
  }

  it('concurrent moves of the same slide keep it once', () => {
    const a = new Y.Doc()
    const b = new Y.Doc()
    const ma = new SlidesModel(a)
    const mb = new SlidesModel(b)
    ma.init()
    ma.addSlide('leer')
    ma.addSlide('leer')
    sync(a, b)
    const [s1] = ma.slideIds()
    ma.moveSlides([s1], 2)
    mb.moveSlides([s1], 1)
    sync(a, b)
    expect(ma.slideIds()).toEqual(mb.slideIds())
    expect(ma.slideIds().filter((x) => x === s1).length).toBe(1)
    expect(ma.slideCount()).toBe(3)
  })

  it('concurrent edits of different properties of one element both survive', () => {
    const a = new Y.Doc()
    const b = new Y.Doc()
    const ma = new SlidesModel(a)
    const mb = new SlidesModel(b)
    ma.init()
    sync(a, b)
    const sid = ma.slideIds()[0]
    const el = ma.elements(sid)[0].id
    ma.updateElement(sid, el, { x: 11 })
    mb.updateElement(sid, el, { fill: '#123456' })
    sync(a, b)
    expect(mb.element(sid, el)).toMatchObject({ x: 11, fill: '#123456' })
  })

  it('concurrent typing in one text box merges', () => {
    const a = new Y.Doc()
    const b = new Y.Doc()
    const ma = new SlidesModel(a)
    const mb = new SlidesModel(b)
    ma.init()
    const sid = ma.slideIds()[0]
    const el = ma.elements(sid)[0].id
    ma.setText(sid, el, textToParagraphs('Roadmap'))
    sync(a, b)
    ma.yText(sid, el)!.insert(0, 'Neue ')
    mb.yText(sid, el)!.insert(7, ' 2027')
    sync(a, b)
    expect(ma.yText(sid, el)!.toString()).toBe('Neue Roadmap 2027\n')
    expect(mb.yText(sid, el)!.toString()).toBe('Neue Roadmap 2027\n')
  })

  it('element deleted while another user moves it stays deleted', () => {
    const a = new Y.Doc()
    const b = new Y.Doc()
    const ma = new SlidesModel(a)
    const mb = new SlidesModel(b)
    ma.init()
    sync(a, b)
    const sid = ma.slideIds()[0]
    const el = ma.elements(sid)[0].id
    ma.deleteElements(sid, [el])
    mb.updateElement(sid, el, { x: 5 })
    sync(a, b)
    expect(ma.element(sid, el)).toBeUndefined()
    expect(mb.element(sid, el)).toBeUndefined()
  })
})
