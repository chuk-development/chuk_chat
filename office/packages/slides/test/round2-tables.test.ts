import { afterEach, describe, expect, it } from 'vitest'
import { Awareness } from 'y-protocols/awareness'
import * as Y from 'yjs'

import { createSlidesToolset } from '../src/ai/toolset'
import { SlidesController } from '../src/editor/controller'
import { snapResize } from '../src/editor/geometry'
import { importShellComments, listComments } from '../src/model/comments'
import { SlidesModel } from '../src/model/deck'
import { resolveCell } from '../src/model/design'
import { paragraphsToPlain } from '../src/model/richtext'
import type { SlideElement } from '../src/model/schema'
import { isBlobRef, resolveDeckRefs } from '../src/render/blobs'

const made: Awareness[] = []
function make(doc = new Y.Doc()) {
  const m = new SlidesModel(doc)
  m.init()
  const aw = new Awareness(doc)
  made.push(aw)
  const ctl = new SlidesController(doc, aw, { id: 'u1', name: 'Anna Berg', color: '#0d9488' })
  ctl.run('slide.add', { layout: 'leer' })
  return { ctl, m, doc }
}
afterEach(() => made.splice(0).forEach((a) => a.destroy()))

function table(ctl: SlidesController) {
  ctl.run('insert.table', { rows: 3, cols: 3, cells: [['A', 'B', 'C'], ['1', '2', '3'], ['4', '5', '6']] })
  const id = ctl.selection[0]
  return { id, el: () => ctl.model.element(ctl.slideId, id)! }
}

describe('tables', () => {
  it('stable row and column ids; insert and delete rows and columns keep the cell texts', () => {
    const { ctl } = make()
    const { id, el } = table(ctl)
    expect(el().rowIds?.length).toBe(3)
    ctl.run('table.selectCells', { id, r0: 1, c0: 1 })
    ctl.run('table.insertRow', { where: 'above' })
    expect(el().cells).toEqual([['A', 'B', 'C'], ['', '', ''], ['1', '2', '3'], ['4', '5', '6']])
    ctl.run('table.selectCells', { id, r0: 0, c0: 0 })
    ctl.run('table.insertCol', { where: 'right' })
    expect(el().cells![0]).toEqual(['A', '', 'B', 'C'])
    expect(el().colW!.length).toBe(4)
    ctl.run('table.selectCells', { id, r0: 1, c0: 0 })
    ctl.run('table.deleteRow')
    ctl.run('table.selectCells', { id, r0: 0, c0: 1 })
    ctl.run('table.deleteCol')
    expect(el().cells).toEqual([['A', 'B', 'C'], ['1', '2', '3'], ['4', '5', '6']])
  })

  it('merge joins the texts, unmerge splits; row inserts inside a merge grow it', () => {
    const { ctl } = make()
    const { id, el } = table(ctl)
    ctl.run('table.selectCells', { id, r0: 1, c0: 0, r1: 2, c1: 1 })
    ctl.run('table.merge')
    expect(el().merges).toEqual([{ r: 1, c: 0, rs: 2, cs: 2 }])
    expect(el().cells![1][0]).toBe('1\n2\n4\n5')
    expect(el().cells![2][1]).toBe('')
    ctl.run('table.insertRow', { id, at: 2 })
    expect(el().merges).toEqual([{ r: 1, c: 0, rs: 3, cs: 2 }])
    ctl.run('table.unmerge', { id, r0: 2, c0: 1 })
    expect(el().merges).toBeUndefined()
    // Editing a covered cell edits the first cell of the merge.
    ctl.run('table.selectCells', { id, r0: 0, c0: 0, r1: 0, c1: 2 })
    ctl.run('table.merge')
    ctl.run('table.editCell', { id, r: 0, c: 2 })
    expect(ctl.cellEdit).toEqual({ id, r: 0, c: 0 })
  })

  it('cell styles and table styles', () => {
    const { ctl, m } = make()
    const { id, el } = table(ctl)
    ctl.run('table.selectCells', { id, r0: 1, c0: 1, r1: 2, c1: 2 })
    ctl.run('table.cellStyle', { fill: '#fde68a', bold: true, align: 'right' })
    expect(el().cellStyles).toMatchObject({ '1:1': { fill: '#fde68a', bold: true, align: 'right' }, '2:2': { fill: '#fde68a' } })
    ctl.run('table.cellStyle', { fill: 'none' })
    expect(el().cellStyles!['1:1'].fill).toBeNull()
    ctl.run('table.style', { style: 'streifen', bandRows: false, firstCol: true })
    expect(el()).toMatchObject({ tableStyle: 'streifen', bandRows: false, firstCol: true })
    const head = resolveCell(el(), m.theme, 0, 0)
    expect(head.fill).toBe(m.theme.accent2)
    expect(resolveCell(el(), m.theme, 2, 0).bold).toBe(true)
    expect(resolveCell(el(), m.theme, 1, 1).fill).toBeUndefined()
  })

  it('a cell edited as Y.Text merges two people typing', () => {
    const a = new Y.Doc()
    const b = new Y.Doc()
    a.on('update', (u: Uint8Array, o: unknown) => o !== 'r' && Y.applyUpdate(b, u, 'r'))
    b.on('update', (u: Uint8Array, o: unknown) => o !== 'r' && Y.applyUpdate(a, u, 'r'))
    const A = make(a)
    const { id } = table(A.ctl)
    const mb = new SlidesModel(b)
    const sid = A.ctl.slideId
    const ta = A.m.yCellText(sid, id, 1, 1)!
    const tb = mb.yCellText(sid, id, 1, 1)!
    expect(tb).toBeInstanceOf(Y.Text)
    ta.insert(0, 'x')
    tb.insert(tb.length, 'y')
    expect(A.m.element(sid, id)!.cells![1][1]).toBe(mb.element(sid, id)!.cells![1][1])
    expect(A.m.element(sid, id)!.cells![1][1]).toMatch(/^x2y$/)
    A.m.setTableCell(sid, id, 1, 1, 'x22y')
    expect(mb.element(sid, id)!.cells![1][1]).toBe('x22y')
  })

  it('a table from round 1 (index keys, no ids) works and gets ids on the first row insert', () => {
    const { ctl, m } = make()
    const sid = ctl.slideId
    // Old shape: rows/cols numbers and a cells map with "r:c" keys.
    const id = 'eold'
    m.transact(() => {
      const els = m.yElements(sid)!
      const y = new Y.Map<unknown>()
      els.set(id, y)
      const cells = new Y.Map<string>()
      for (const [k, v] of Object.entries({ '0:0': 'a', '0:1': 'b', '1:0': 'c', '1:1': 'd' })) cells.set(k, v)
      for (const [k, v] of Object.entries({ id, type: 'table', x: 0, y: 0, w: 200, h: 80, rot: 0, z: 'a5', rows: 2, cols: 2, colW: [0.3, 0.7] })) y.set(k, v)
      y.set('cells', cells)
    })
    expect(m.element(sid, id)!.cells).toEqual([['a', 'b'], ['c', 'd']])
    m.tableInsertRows(sid, id, 1)
    const el = m.element(sid, id)!
    expect(el.cells).toEqual([['a', 'b'], ['', ''], ['c', 'd']])
    expect(el.rowIds!.slice(0, 1)).toEqual(['0'])
    expect(el.colW!.map((x) => Math.round(x * 10) / 10)).toEqual([0.3, 0.7])
  })
})

describe('charts, pictures, blobs, snapping', () => {
  it('chart data and type', () => {
    const { ctl, m } = make()
    ctl.run('insert.chart', { kind: 'bar' })
    const id = ctl.selection[0]
    ctl.run('chart.data', { chart: { kind: 'doughnut', labels: ['a', 'b'], series: [{ name: 'S', values: ['1', 2] }] } })
    expect(m.element(ctl.slideId, id)!.chart).toEqual({ kind: 'doughnut', labels: ['a', 'b'], series: [{ name: 'S', values: [1, 2] }] })
    for (const k of ['barH', 'stacked', 'area', 'scatter', 'line', 'pie']) {
      ctl.run('chart.type', { kind: k })
      expect(m.element(ctl.slideId, id)!.chart!.kind).toBe(k)
    }
    expect(() => ctl.run('chart.data', { chart: { kind: 'radar', labels: [], series: [] } })).toThrow('chart braucht kind')
    ctl.run('chart.edit')
    expect(ctl.dialog).toEqual({ kind: 'chartData', args: { id } })
  })

  it('crop, crop mode, replace, reset, filters', () => {
    const { ctl, m } = make()
    ctl.run('insert.image', { src: 'data:image/png;base64,AA', width: 800, height: 400, x: 10 })
    const id = ctl.selection[0]
    ctl.run('image.crop', { crop: { l: 0.1, t: 0, r: 0.95, b: 0.2 } })
    const c = m.element(ctl.slideId, id)!.crop!
    expect(c.l).toBe(0.1)
    expect(c.l + c.r).toBeLessThanOrEqual(0.95)
    ctl.run('image.crop')
    expect(ctl.getState().cropping).toBe(id)
    ctl.run('image.crop')
    expect(ctl.cropId).toBeUndefined()
    ctl.run('image.filter', { preset: 'grayscale' })
    expect(m.element(ctl.slideId, id)!.filter).toEqual({ grayscale: 1 })
    ctl.run('image.filter', { brightness: 1.2, grayscale: 0 })
    expect(m.element(ctl.slideId, id)!.filter).toEqual({ brightness: 1.2 })
    const before = m.element(ctl.slideId, id)!
    ctl.run('image.replace', { src: 'office-blob:1:abc', width: 100, height: 100 })
    expect(m.element(ctl.slideId, id)).toMatchObject({ src: 'office-blob:1:abc', x: before.x, w: before.w, natural: { w: 100, h: 100 } })
    expect(m.element(ctl.slideId, id)!.crop).toBeUndefined()
    ctl.run('image.reset')
    const after = m.element(ctl.slideId, id)!
    expect(after.filter).toBeUndefined()
    expect(after.h).toBe(after.w)
  })

  it('blob refs: recognised and resolved to data URLs for export', async () => {
    expect(isBlobRef('office-blob:1:x')).toBe(true)
    expect(isBlobRef('data:image/png;base64,AA')).toBe(false)
    expect(isBlobRef('https://x/y.png')).toBe(false)
    const { ctl } = make()
    ctl.run('insert.image', { src: 'office-blob:1:pic', width: 10, height: 10, x: 1 })
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 1, 2, 3])
    const store = { put: async () => 'office-blob:1:new', url: async () => 'blob:x', get: async () => png }
    const deck = await resolveDeckRefs(ctl.deck(), store)
    const img = deck.slides[1].elements.find((e) => e.type === 'image')!
    expect(img.src!.startsWith('data:image/png;base64,')).toBe(true)
    expect(ctl.deck().slides[1].elements.find((e) => e.type === 'image')!.src).toBe('office-blob:1:pic')
  })

  it('resize snapping: the moving edge snaps to other edges and the slide centre', () => {
    const others = [{ x: 500, y: 100, w: 100, h: 100 }]
    const r = snapResize({ x: 100, y: 100, w: 377, h: 50 }, 1, 0, others, { w: 960, h: 540 }, 6)
    expect(r.box.w).toBe(380)
    expect(r.guides[0]).toMatchObject({ axis: 'v', pos: 480 })
    const r2 = snapResize({ x: 100, y: 100, w: 300, h: 98 }, 0, 1, others, { w: 960, h: 540 }, 6)
    expect(r2.box.h).toBe(100)
    const r3 = snapResize({ x: 100, y: 100, w: 403, h: 100 }, 1, 1, others, { w: 960, h: 540 }, 6, true)
    expect(r3.box.w).toBe(400)
    expect(r3.box.h).toBeCloseTo(99.25, 1)
  })

  it('gridlines snap and rulers are view state', () => {
    const { ctl } = make()
    ctl.run('view.gridlines')
    ctl.run('view.ruler')
    expect(ctl.getState()).toMatchObject({ gridlines: true, ruler: true, snapToGrid: true })
    ctl.run('view.snapToGrid', { on: false })
    expect(ctl.snapToGrid).toBe(false)
  })
})

describe('AI tools (round 2)', () => {
  function tools() {
    const doc = new Y.Doc()
    const m = new SlidesModel(doc)
    m.init()
    return { m, doc, t: createSlidesToolset(m) }
  }

  it('slide_generate_from_outline makes several slides with fitting layouts in one step', async () => {
    const { m, t } = tools()
    const r = await t.execute(
      'slide_generate_from_outline',
      {
        slides: [
          { title: 'Strategie 2027', subtitle: 'Vorstand' },
          { title: 'Ziele', bullets: ['Umsatz +40 %', 'Zwei Märkte'], notes: 'Kurz halten' },
          { title: 'Vergleich', bullets: ['Heute'], right: ['Morgen'] },
          { title: 'Zahlen', chart: { kind: 'barH', labels: ['A', 'B'], series: [{ name: 'X', values: [1, 2] }] } },
          { title: 'Teil 2', section: true },
          { title: 'Plan', table: [['Wer', 'Was'], ['Anna', 'Web']] },
        ],
      },
      { runId: 'run1', toolCallId: 'call1' },
    )
    expect(r.ok).toBe(true)
    const layouts = m.slideIds().map((id) => m.slide(id)!.layout)
    expect(layouts.slice(1)).toEqual(['titel', 'titel-inhalt', 'zwei-spalten', 'nur-titel', 'abschnitt', 'nur-titel'])
    expect(m.slide(m.slideIds()[2])!.notes).toBe('Kurz halten')
    expect(m.elements(m.slideIds()[4]).some((e) => e.type === 'chart' && e.chart!.kind === 'barH')).toBe(true)
    expect(m.elements(m.slideIds()[6]).find((e) => e.type === 'table')!.cells).toEqual([['Wer', 'Was'], ['Anna', 'Web']])
  })

  it('slide_designer lists and applies; chart, table, transition, comment tools', async () => {
    const { m, t, doc } = tools()
    await t.execute('slide_add', { layout: 'titel-inhalt', title: 'Ziele', body: '- a\n- b\n- c' })
    const list = await t.execute('slide_designer', { slide: 2 })
    expect(list.result).toMatch(/1\. klassisch/)
    const ap = await t.execute('slide_designer', { slide: 2, idea: 'schritte' })
    expect(ap.ok).toBe(true)
    expect(m.elements(m.slideIds()[1]).filter((e) => e.deco).length).toBeGreaterThan(2)
    const bad = await t.execute('slide_designer', { slide: 2, idea: 'xyz' })
    expect(bad.ok).toBe(false)
    const ch = await t.execute('slide_add_chart', { slide: 2, kind: 'stacked', labels: ['Q1'], series: [{ name: 'A', values: [1] }, { name: 'B', values: [2] }] })
    expect(ch.result).toContain('chart(stacked)')
    const tb = await t.execute('slide_add_table', { slide: 2, cells: [['A', 'B'], ['1', '2'], ['3', '4']], style: 'hell', merges: [{ r: 1, c: 0, rs: 2, cs: 1 }] })
    expect(tb.result).toContain('merges=[{"r":1,"c":0,"rs":2,"cs":1}]')
    expect(tb.result).toContain('style=hell')
    const tr = await t.execute('slide_set_transition', { all: true, type: 'morph', duration: 1.2, after: 5 })
    expect(tr.ok).toBe(true)
    for (const id of m.slideIds()) expect(m.slide(id)).toMatchObject({ transition: { type: 'morph', duration: 1200 }, advance: { after: 5000 } })
    const el = m.elements(m.slideIds()[1])[0].id
    const cm = await t.execute('slide_add_comment', { slide: 2, elementId: el, text: 'Bitte prüfen @Anna' })
    expect(cm.ok).toBe(true)
    expect(listComments(doc)[0]).toMatchObject({ author: 'KI', authorId: 'ai', elementId: el, mentions: ['Anna'] })
    expect(t.readView()).toContain('Übergang morph')
  })
})

describe('comments model', () => {
  it('moves the shell comments of the app (map "officeComments") into the model', () => {
    const doc = new Y.Doc()
    const m = new SlidesModel(doc)
    m.init()
    m.addSlide('leer')
    const old = doc.getMap('officeComments')
    old.set('c1', { id: 'c1', anchor: 'Folie 2', author: { id: 'jk', name: 'Jonas Keller', color: '#7c3aed' }, text: 'Alt', createdAt: 5, resolved: true, replies: [{ id: 'r1', author: { id: 'ab', name: 'Anna', color: '#000' }, text: 'Ok', createdAt: 6 }] })
    expect(importShellComments(doc, m.slideIds())).toBe(1)
    const [t] = listComments(doc)
    expect(t).toMatchObject({ id: 'c1', slideId: m.slideIds()[1], elementId: null, author: 'Jonas Keller', resolved: true })
    expect(t.replies[0].text).toBe('Ok')
    expect(old.size).toBe(0)
  })
})

void paragraphsToPlain
void ({} as SlideElement)
