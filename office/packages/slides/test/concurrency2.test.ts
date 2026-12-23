import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { addCommentThread, deleteCommentThread, listComments, replyToComment, setCommentResolved } from '../src/model/comments'
import { SlidesModel } from '../src/model/deck'
import { applyDesignIdea, designIdeas } from '../src/model/design'
import { LAYOUTS } from '../src/model/layouts'
import { textToParagraphs } from '../src/model/richtext'
import type { AnimType } from '../src/model/schema'
import { sync } from './helpers'

/*
 * Round 2 concurrency: random table structure edits (rows, columns, merges,
 * cell styles, cell typing), comments (threads, replies, resolve, delete),
 * sections, animations, transitions, master layouts and design ideas on
 * three peers that sync in random pairs. All peers must end equal, and the
 * tables must stay rectangular with merges inside the table.
 */

function rng(seed: number) {
  let s = seed >>> 0
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0
    return s / 2 ** 32
  }
}

const USERS = [
  { id: 'a', name: 'Anna Berg', color: '#0d9488' },
  { id: 'b', name: 'Jonas Keller', color: '#7c3aed' },
  { id: 'c', name: 'Mia Wolf', color: '#ea580c' },
]

function randomOp(m: SlidesModel, peer: number, rand: () => number) {
  const pick = <T,>(a: T[]) => a[Math.floor(rand() * a.length)]
  const ids = m.slideIds()
  const sid = pick(ids)
  const els = m.elements(sid)
  const tables = els.filter((e) => e.type === 'table')
  const t = tables.length ? pick(tables) : undefined
  const r = (n: number) => Math.floor(rand() * Math.max(1, n))
  switch (Math.floor(rand() * 20)) {
    case 0:
      m.addElement(sid, { type: 'table', x: 40, y: 40, w: 400, h: 120, rot: 0, rows: 3, cols: 3, cells: [['a', 'b', 'c'], ['d', 'e', 'f'], ['g', 'h', 'i']] })
      break
    case 1:
      if (t) m.tableInsertRows(sid, t.id, r((t.rows ?? 1) + 1))
      break
    case 2:
      if (t) m.tableInsertCols(sid, t.id, r((t.cols ?? 1) + 1))
      break
    case 3:
      if (t && (t.rows ?? 0) > 1) m.tableDeleteRows(sid, t.id, [r(t.rows ?? 1)])
      break
    case 4:
      if (t && (t.cols ?? 0) > 1) m.tableDeleteCols(sid, t.id, [r(t.cols ?? 1)])
      break
    case 5:
      if (t) {
        const r0 = r(t.rows ?? 1)
        const c0 = r(t.cols ?? 1)
        m.tableMerge(sid, t.id, r0, c0, Math.min((t.rows ?? 1) - 1, r0 + r(2)), Math.min((t.cols ?? 1) - 1, c0 + r(2)))
      }
      break
    case 6:
      if (t) m.tableUnmerge(sid, t.id, r(t.rows ?? 1), r(t.cols ?? 1))
      break
    case 7:
      if (t) m.tableCellStyle(sid, t.id, { r0: r(t.rows ?? 1), c0: r(t.cols ?? 1), r1: r(t.rows ?? 1), c1: r(t.cols ?? 1) }, { fill: pick(['#ff0000', '#00ff00', null]), bold: rand() < 0.5 })
      break
    case 8:
      if (t) {
        const yt = m.yCellText(sid, t.id, r(t.rows ?? 1), r(t.cols ?? 1))
        if (yt) m.transact(() => yt.insert(r(yt.length + 1), pick(['x', 'Hallo ', '1'])))
      }
      break
    case 9:
      if (t) m.setTableCell(sid, t.id, r(t.rows ?? 1), r(t.cols ?? 1), pick(['neu', '', 'Text']))
      break
    case 10: {
      const el = els.length && rand() < 0.7 ? pick(els) : undefined
      addCommentThread(m.doc, { slideId: sid, elementId: el?.id ?? null, quote: 'q', user: USERS[peer], text: `Kommentar ${r(100)} @${USERS[(peer + 1) % 3].name}`, known: USERS.map((u) => u.name), createdAt: 1000 + r(1000) })
      break
    }
    case 11: {
      const c = listComments(m.doc)
      if (c.length) replyToComment(m.doc, pick(c).id, USERS[peer], `Antwort ${r(100)}`)
      break
    }
    case 12: {
      const c = listComments(m.doc)
      if (c.length) setCommentResolved(m.doc, pick(c).id, rand() < 0.6, USERS[peer])
      break
    }
    case 13: {
      const c = listComments(m.doc)
      if (c.length && rand() < 0.3) deleteCommentThread(m.doc, pick(c).id)
      break
    }
    case 14:
      if (rand() < 0.5) m.addSection(`Abschnitt ${r(10)}`, sid)
      else if (m.sections().length) m.deleteSection(pick(m.sections()).id)
      break
    case 15:
      if (els.length) m.updateElement(sid, pick(els).id, { anim: { type: pick<AnimType>(['fade', 'flyIn', 'zoom', 'pulse', 'fadeOut']), order: 1 + r(4), ...(rand() < 0.5 ? { start: pick(['withPrevious', 'afterPrevious'] as const) } : {}) } })
      break
    case 16:
      m.setSlideProps(sid, { transition: { type: pick(['fade', 'push', 'wipe', 'morph'] as const), duration: 300 + r(800) }, advance: rand() < 0.5 ? { after: 1000 * (1 + r(5)) } : null })
      break
    case 17:
      if (ids.length < 6) m.addSlide(pick(LAYOUTS).id, r(ids.length + 1))
      else if (ids.length > 1) m.deleteSlides([sid])
      break
    case 18: {
      m.ensureMasters()
      const lay = m.masterIds()[1 + r(m.masterIds().length - 1)]
      const ph = lay ? m.elements(lay).find((e) => e.placeholder) : undefined
      if (lay && ph) m.updateElement(lay, ph.id, { y: ph.y + 5, fontSize: (ph.fontSize ?? 20) + 1 })
      break
    }
    case 19: {
      const s = m.slide(sid)!
      const text = s.elements.find((e) => e.type === 'text')
      if (text) m.setText(sid, text.id, textToParagraphs('Titel\n- eins\n- zwei\n- drei'))
      const ideas = designIdeas(m.slide(sid)!, m.size, m.theme)
      if (ideas.length) applyDesignIdea(m, sid, pick(ideas))
      break
    }
  }
}

function canon(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(canon)
  if (v && typeof v === 'object') return Object.fromEntries(Object.keys(v).sort().map((k) => [k, canon((v as Record<string, unknown>)[k])]))
  return v
}

function state(m: SlidesModel) {
  const snap = m.snapshot()
  return JSON.stringify(
    canon({
      // Footers carry today's date; everything else is compared.
      snap: { ...snap, slides: snap.slides.map((s) => ({ ...s, overlay: undefined })) },
      masters: m.masterIds().map((id) => m.slide(id)),
      comments: listComments(m.doc),
    }),
  )
}

describe('concurrency, round 2', () => {
  for (const seed of [3, 11, 42, 77, 123, 2026, 31337, 99991]) {
    it(`tables, comments, sections, effects, masters and design ideas converge (seed ${seed})`, () => {
      const rand = rng(seed)
      const docs = [new Y.Doc(), new Y.Doc(), new Y.Doc()]
      const models = docs.map((d) => new SlidesModel(d))
      models[0].init()
      models[0].addSlide('titel-inhalt')
      sync(...docs)
      for (let round = 0; round < 30; round++) {
        models.forEach((m, peer) => {
          const n = 1 + Math.floor(rand() * 4)
          for (let i = 0; i < n; i++) randomOp(m, peer, rand)
        })
        if (rand() < 0.4) sync(docs[Math.floor(rand() * 3)], docs[Math.floor(rand() * 3)])
        else sync(...docs)
      }
      sync(...docs)
      const s0 = state(models[0])
      expect(state(models[1])).toBe(s0)
      expect(state(models[2])).toBe(s0)
      // Invariants: rectangular tables, merges inside, no overlapping merges; comments well formed.
      for (const id of models[0].slideIds()) {
        for (const t of models[0].elements(id).filter((e) => e.type === 'table')) {
          expect(t.cells!.length).toBe(t.rows)
          for (const row of t.cells!) expect(row.length).toBe(t.cols)
          for (const mm of t.merges ?? []) {
            expect(mm.r + mm.rs).toBeLessThanOrEqual(t.rows!)
            expect(mm.c + mm.cs).toBeLessThanOrEqual(t.cols!)
          }
          const cover = new Set<string>()
          for (const mm of t.merges ?? [])
            for (let r = mm.r; r < mm.r + mm.rs; r++)
              for (let c = mm.c; c < mm.c + mm.cs; c++) {
                expect(cover.has(`${r}:${c}`)).toBe(false)
                cover.add(`${r}:${c}`)
              }
        }
      }
      for (const c of listComments(docs[0])) {
        expect(typeof c.text).toBe('string')
        expect(c.replies.every((r) => typeof r.text === 'string')).toBe(true)
      }
    })
  }

  it('two people merge overlapping cells (and insert a row at once): peers agree, overlaps resolve to one merge', () => {
    const a = new Y.Doc()
    const b = new Y.Doc()
    const ma = new SlidesModel(a)
    const mb = new SlidesModel(b)
    ma.init()
    const sid = ma.slideIds()[0]
    const id = ma.addElement(sid, { type: 'table', x: 0, y: 0, w: 300, h: 100, rot: 0, rows: 3, cols: 3, cells: [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']] })
    sync(a, b)
    ma.tableMerge(sid, id, 0, 0, 1, 1)
    mb.tableMerge(sid, id, 1, 1, 2, 2)
    sync(a, b)
    expect(ma.element(sid, id)).toEqual(mb.element(sid, id))
    // Overlapping merges: the first anchor wins on every peer.
    expect(ma.element(sid, id)!.merges).toEqual([{ r: 0, c: 0, rs: 2, cs: 2 }])
    // A row inserted between them by one side while the other merges: both stay, no overlap.
    ma.tableUnmerge(sid, id, 0, 0)
    sync(a, b)
    ma.tableMerge(sid, id, 0, 0, 1, 1)
    mb.tableInsertRows(sid, id, 1)
    sync(a, b)
    expect(ma.element(sid, id)).toEqual(mb.element(sid, id))
    const t = ma.element(sid, id)!
    expect(t.rows).toBe(4)
    expect(t.merges!.length).toBeGreaterThanOrEqual(1)
  })

  it('a comment on an element survives a concurrent move of the element', () => {
    const a = new Y.Doc()
    const b = new Y.Doc()
    const ma = new SlidesModel(a)
    const mb = new SlidesModel(b)
    ma.init()
    sync(a, b)
    const sid = ma.slideIds()[0]
    const el = ma.elements(sid)[0].id
    addCommentThread(a, { slideId: sid, elementId: el, quote: 'Titel', user: USERS[0], text: 'Hier' })
    mb.updateElement(sid, el, { x: 500 })
    sync(a, b)
    expect(listComments(b)[0]).toMatchObject({ elementId: el, text: 'Hier' })
    expect(mb.element(sid, el)!.x).toBe(500)
  })
})
