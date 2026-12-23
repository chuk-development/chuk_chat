import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { createSlidesToolset } from '../src/ai/toolset'
import { AiOrigin } from '../src/model/deck'
import { paragraphsToPlain } from '../src/model/richtext'
import { newDeck } from './helpers'

function setup() {
  const { doc, model } = newDeck()
  const origins: unknown[] = []
  doc.on('afterTransaction', (tr: Y.Transaction) => {
    if (tr.changed.size) origins.push(tr.origin)
  })
  const tools = createSlidesToolset(model, { render: async (id) => `data:image/png;base64,${id}` })
  const run = async (name: string, args: unknown = {}) => {
    origins.length = 0
    const r = await tools.execute(name, args)
    return r
  }
  return { doc, model, tools, run, origins }
}

describe('Slides toolset', () => {
  it('declares every tool with a JSON schema', () => {
    const { tools } = setup()
    expect(tools.app).toBe('slides')
    expect(tools.tools.map((t) => t.name).sort()).toEqual(
      [
        'slide_add', 'slide_add_element', 'slide_apply_theme', 'slide_check', 'slide_delete', 'slide_delete_element', 'slide_list', 'slide_move', 'slide_read', 'slide_render', 'slide_set_element', 'slide_set_notes',
        'slide_generate_from_outline', 'slide_designer', 'slide_add_chart', 'slide_add_table', 'slide_set_transition', 'slide_add_comment',
      ].sort(),
    )
    for (const t of tools.tools) expect((t.parameters as { type: string }).type).toBe('object')
  })

  it('readView lists slides and elements with ids, geometry and text', async () => {
    const { tools, model, run } = setup()
    await run('slide_add', { layout: 'titel-inhalt', title: 'Roadmap 2027', body: 'Q1\nQ2' })
    const v = tools.readView()
    expect(v).toContain('2 Folien, 960x540 pt (16:9)')
    expect(v).toMatch(/Folie 2 \[s\w+\] Layout titel-inhalt/)
    const title = model.elements(model.slideIds()[1]).find((e) => e.placeholder === 'title')!
    expect(v).toContain(`${title.id} text x=64 y=40 w=832 h=76 placeholder=title`)
    expect(v).toContain('"Roadmap 2027"')
    expect(tools.readView({ slide: 2 })).not.toContain('Folie 1 [')
    expect(tools.readView({ range: '1-1' })).not.toContain('Folie 2 [')
  })

  it('slide_list', async () => {
    const { run } = setup()
    await run('slide_add', { layout: 'nur-titel', title: 'Ziele' })
    const r = await run('slide_list')
    expect(r.ok).toBe(true)
    expect(r.result).toMatch(/^1\. \[s\w+\] titel/)
    expect(r.result).toContain('2. [')
    expect(r.result).toContain('"Ziele"')
  })

  it('slide_read and error on a missing slide', async () => {
    const { run } = setup()
    const r = await run('slide_read', { slide: 1 })
    expect(r.ok).toBe(true)
    expect(r.result).toContain('placeholder=title')
    const bad = await run('slide_read', { slide: 9 })
    expect(bad.ok).toBe(false)
    expect(bad.result).toContain('Folie 9 gibt es nicht')
  })

  it('slide_add with layout, index and texts; one AI transaction', async () => {
    const { run, model, origins } = setup()
    const r = await run('slide_add', { layout: 'zwei-spalten', index: 1, title: 'Vergleich', body: '- A\n- B', body2: 'C' })
    expect(r.ok).toBe(true)
    expect(origins.length).toBe(1)
    expect(origins[0]).toBeInstanceOf(AiOrigin)
    expect((origins[0] as AiOrigin).kind).toBe('ai')
    const s = model.slide(model.slideIds()[0])!
    expect(s.layout).toBe('zwei-spalten')
    expect(paragraphsToPlain(s.elements.find((e) => e.placeholder === 'body')!.paragraphs)).toBe('A\nB')
    const bad = await run('slide_add', { layout: 'gibtsnicht' })
    expect(bad.ok).toBe(false)
  })

  it('slide_delete keeps at least one slide', async () => {
    const { run, model } = setup()
    expect((await run('slide_delete', { slide: 1 })).ok).toBe(false)
    await run('slide_add', { layout: 'leer' })
    const r = await run('slide_delete', { slide: 1 })
    expect(r.ok).toBe(true)
    expect(model.slideCount()).toBe(1)
    expect(model.slide(model.slideIds()[0])!.layout).toBe('leer')
  })

  it('slide_move', async () => {
    const { run, model } = setup()
    await run('slide_add', { layout: 'leer' })
    await run('slide_add', { layout: 'nur-titel' })
    const ids = model.slideIds()
    const r = await run('slide_move', { slide: 3, to: 1 })
    expect(r.result).toContain('jetzt Folie 1')
    expect(model.slideIds()).toEqual([ids[2], ids[0], ids[1]])
  })

  it('slide_set_element changes text, geometry and style', async () => {
    const { run, model, origins } = setup()
    const sid = model.slideIds()[0]
    const title = model.elements(sid)[0]
    const r = await run('slide_set_element', { id: title.id, text: 'Roadmap 2027', props: { x: 40, fill: '#ffffff', color: '$accent' } })
    expect(r.ok).toBe(true)
    expect(origins.length).toBe(1)
    const el = model.element(sid, title.id)!
    expect(paragraphsToPlain(el.paragraphs)).toBe('Roadmap 2027')
    expect(el).toMatchObject({ x: 40, fill: '#ffffff', color: '$accent' })
    expect(el.paragraphs![0].align).toBe('center')
    expect((await run('slide_set_element', { id: 'nope', text: 'x' })).ok).toBe(false)
    expect((await run('slide_set_element', { id: title.id, props: { shape: 'blob' } })).ok).toBe(false)
  })

  it('slide_set_element updates table cells and chart data', async () => {
    const { run, model } = setup()
    await run('slide_add_element', { slide: 1, type: 'table', cells: [['A', 'B'], ['1', '2']] })
    await run('slide_add_element', { slide: 1, type: 'chart', chart: { kind: 'line', labels: ['a'], series: [{ name: 's', values: [1] }] } })
    const sid = model.slideIds()[0]
    const els = model.elements(sid)
    const table = els.find((e) => e.type === 'table')!
    const chart = els.find((e) => e.type === 'chart')!
    await run('slide_set_element', { id: table.id, cells: [['X', 'Y', 'Z'], ['1', '2', '3'], ['4']] })
    expect(model.element(sid, table.id)!.cells).toEqual([['X', 'Y', 'Z'], ['1', '2', '3'], ['4', '', '']])
    await run('slide_set_element', { id: chart.id, chart: { kind: 'pie', labels: ['a', 'b'], series: [{ name: 's', values: [3, 4] }] } })
    expect(model.element(sid, chart.id)!.chart!.kind).toBe('pie')
    expect((await run('slide_set_element', { id: chart.id, cells: [['a']] })).ok).toBe(false)
    expect((await run('slide_set_element', { id: table.id, text: 'x' })).ok).toBe(false)
  })

  it('slide_add_element for every type', async () => {
    const { run, model } = setup()
    for (const args of [
      { type: 'text', text: 'Hallo', x: 10, y: 10 },
      { type: 'shape', shape: 'star' },
      { type: 'shape', shape: 'line', w: 300 },
      { type: 'image', src: 'data:image/png;base64,AAAA' },
      { type: 'table', cells: [['a']] },
      { type: 'chart' },
      { type: 'icon', icon: 'rocket' },
    ]) {
      const r = await run('slide_add_element', { slide: 1, ...args })
      expect(r.ok, r.result).toBe(true)
    }
    const els = model.elements(model.slideIds()[0])
    expect(els.map((e) => e.type)).toEqual(['text', 'text', 'text', 'shape', 'shape', 'image', 'table', 'chart', 'icon'])
    const line = els.find((e) => e.shape === 'line')!
    expect(line.h).toBe(0)
    expect(line.stroke).toBe('$text')
    const star = els.find((e) => e.shape === 'star')!
    expect(star.x).toBe((960 - star.w) / 2)
    expect((await run('slide_add_element', { slide: 1, type: 'icon', icon: 'gibtsnicht' })).ok).toBe(false)
    expect((await run('slide_add_element', { slide: 1, type: 'video' })).ok).toBe(false)
  })

  it('slide_delete_element', async () => {
    const { run, model } = setup()
    const sid = model.slideIds()[0]
    const id = model.elements(sid)[0].id
    expect((await run('slide_delete_element', { id })).ok).toBe(true)
    expect(model.element(sid, id)).toBeUndefined()
    expect((await run('slide_delete_element', { id })).ok).toBe(false)
  })

  it('slide_set_notes', async () => {
    const { run, model } = setup()
    await run('slide_set_notes', { slide: 1, notes: 'Begrüßung' })
    expect(model.slide(model.slideIds()[0])!.notes).toBe('Begrüßung')
  })

  it('slide_apply_theme with a built-in and a custom design', async () => {
    const { run, model } = setup()
    await run('slide_apply_theme', { theme: 'papier' })
    expect(model.theme.id).toBe('papier')
    await run('slide_apply_theme', { accent: '#0000ff' })
    expect(model.theme).toMatchObject({ id: 'eigen', accent: '#0000ff', background: '#faf7f2' })
    expect((await run('slide_apply_theme', { theme: 'neon' })).ok).toBe(false)
  })

  it('slide_render returns an image', async () => {
    const { run, model } = setup()
    const r = await run('slide_render', { slide: 1 })
    expect(r.ok).toBe(true)
    expect(r.image).toBe(`data:image/png;base64,${model.slideIds()[0]}`)
    const { model: m2 } = newDeck()
    const noRender = createSlidesToolset(m2)
    expect((await noRender.execute('slide_render', { slide: 1 })).ok).toBe(false)
  })

  it('slide_check reports problems and "keine Probleme" when clean', async () => {
    const { run, model } = setup()
    const sid = model.slideIds()[0]
    const [title, sub] = model.elements(sid)
    let r = await run('slide_check', { slide: 1 })
    expect(r.result).toContain('[empty]')
    await run('slide_set_element', { id: title.id, text: 'Titel' })
    await run('slide_set_element', { id: sub.id, text: 'Untertitel' })
    r = await run('slide_check', { slide: 1 })
    expect(r.result).toBe('Folie 1: keine Probleme.')
    await run('slide_add_element', { slide: 1, type: 'text', text: 'Weg', x: 1000, y: 10 })
    r = await run('slide_check')
    expect(r.result).toContain('[outside]')
  })

  it('unknown tool and bad input give ok=false, never throw', async () => {
    const { tools } = setup()
    expect((await tools.execute('slide_fly', {})).ok).toBe(false)
    expect((await tools.execute('slide_read', null)).ok).toBe(false)
  })

  it('one undo removes one AI step', async () => {
    const { model, run } = setup()
    const um = new Y.UndoManager([model.deck, model.order, model.slides], { trackedOrigins: new Set([AiOrigin]) })
    const tools = createSlidesToolset(model, { onBeforeChange: () => um.stopCapturing() })
    await tools.execute('slide_add', { layout: 'leer' })
    await tools.execute('slide_add', { layout: 'leer' })
    expect(model.slideCount()).toBe(3)
    um.undo()
    expect(model.slideCount()).toBe(2)
    um.undo()
    expect(model.slideCount()).toBe(1)
    void run
  })
})
