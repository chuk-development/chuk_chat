import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'
import { createDocsToolset, parseRange } from '../src/ai/toolset'
import { collectSuggestions } from '../src/extensions/suggestions'
import { listComments } from '../src/collab/comments'
import { readDoc } from '../src/collab/ydoc'
import { AiOrigin } from '../src/types'
import { makeEditor, schema, seedMarkdown, tick, useNodeTypst } from './helpers'

const MD = `# Angebot

Die Abrechnung erfolgt monatlich nach Aufwand.

## Leistungen

- Konzept
- Design

| A | B |
|---|---|
| 1 | 2 |
`

function setup(opts: { suggest?: boolean } = {}) {
  const ydoc = new Y.Doc()
  seedMarkdown(ydoc, MD)
  const ts = createDocsToolset({ doc: ydoc, schema, asSuggestion: () => !!opts.suggest })
  const origins: unknown[] = []
  ydoc.on('afterTransaction', (tr: Y.Transaction) => {
    if (tr.changed.size) origins.push(tr.origin)
  })
  const id = (text: string) => {
    const line = ts.readView().split('\n').find((l) => l.includes(text))
    const m = line && /^\[(\w+)\]/.exec(line)
    if (!m) throw new Error('no id for ' + text)
    return m[1]
  }
  return { ydoc, ts, origins, id, text: () => readDoc(ydoc, schema).textContent }
}

describe('AI toolset', () => {
  it('lists the tools with JSON schemas', () => {
    const { ts } = setup()
    expect(ts.app).toBe('docs')
    expect(ts.tools.map((t) => t.name)).toEqual([
      'doc_read',
      'doc_replace_block',
      'doc_insert_after',
      'doc_delete_block',
      'doc_find_replace',
      'doc_format',
      'doc_insert_table',
      'doc_comment',
      'doc_render',
      'doc_outline',
      'doc_set_style',
      'doc_insert_image',
      'doc_page_setup',
      'doc_check',
    ])
    for (const t of ts.tools) expect(t.parameters).toHaveProperty('type', 'object')
  })

  it('readView: Markdown with block ids for blocks and list items', () => {
    const { ts } = setup()
    const v = ts.readView()
    expect(v).toMatch(/^\[b\w+\] # Angebot$/m)
    expect(v).toMatch(/^\[b\w+\] Die Abrechnung erfolgt monatlich nach Aufwand\.$/m)
    expect(v).toMatch(/^\[b\w+\] - Konzept$/m)
    expect(v).toMatch(/^\[b\w+\] \| A \| B \|$/m)
  })

  it('doc_read with a range', async () => {
    const { ts, id } = setup()
    const r = await ts.execute('doc_read', { range: `${id('## Leistungen')}-${id('- Design')}` })
    expect(r.ok).toBe(true)
    expect(r.result).toContain('Konzept')
    expect(r.result).not.toContain('Angebot')
    expect((await ts.execute('doc_read', { range: 'bnope' })).ok).toBe(false)
  })

  it('doc_replace_block keeps unchanged words, one transaction with AI origin', async () => {
    const { ts, id, text, origins } = setup()
    const r = await ts.execute('doc_replace_block', { id: id('Die Abrechnung'), markdown: 'Die Abrechnung erfolgt pauschal.' })
    expect(r).toMatchObject({ ok: true })
    expect(text()).toContain('Die Abrechnung erfolgt pauschal.')
    const ai = origins.filter((o) => o instanceof AiOrigin)
    expect(ai).toHaveLength(1)
    expect((ai[0] as AiOrigin).kind).toBe('ai')
    expect((ai[0] as AiOrigin).toolCall).toMatch(/^doc_replace_block#/)
  })

  it('doc_replace_block as suggestion: inline deletion + insertion by the AI', async () => {
    const { ts, id, ydoc } = setup({ suggest: true })
    await ts.execute('doc_replace_block', { id: id('Die Abrechnung'), markdown: 'Die Abrechnung erfolgt pauschal.' })
    const s = collectSuggestions(readDoc(ydoc, schema))
    expect(s.map((x) => [x.type, x.text, x.kind])).toEqual([
      ['deletion', 'monatlich nach Aufwand.', 'ai'],
      ['insertion', 'pauschal.', 'ai'],
    ])
    expect(ts.readView()).toContain('{--monatlich nach Aufwand.--}{++pauschal.++}')
  })

  it('doc_replace_block on a heading changes the level; on a list item', async () => {
    const { ts, id, ydoc } = setup()
    await ts.execute('doc_replace_block', { id: id('## Leistungen'), markdown: '### Unsere Leistungen' })
    expect(ts.readView()).toMatch(/^\[b\w+\] ### Unsere Leistungen$/m)
    await ts.execute('doc_replace_block', { id: id('- Design'), markdown: '- Design und UX' })
    expect(ts.readView()).toMatch(/^\[b\w+\] - Design und UX$/m)
    expect(readDoc(ydoc, schema).toString()).toContain('bulletList')
  })

  it('doc_insert_after: block, list items, start and end', async () => {
    const { ts, id } = setup()
    await ts.execute('doc_insert_after', { id: id('Die Abrechnung'), markdown: 'Neuer Absatz.\n\nNoch einer.' })
    await ts.execute('doc_insert_after', { id: id('- Konzept'), markdown: '- Texte' })
    await ts.execute('doc_insert_after', { id: 'start', markdown: 'Vertraulich' })
    await ts.execute('doc_insert_after', { id: 'end', markdown: 'Ende.' })
    const v = ts.readView()
    const lines = v.split('\n').map((l) => l.replace(/^\[\w+\] /, ''))
    expect(lines[0]).toBe('Vertraulich')
    expect(lines.indexOf('Neuer Absatz.')).toBe(lines.indexOf('Die Abrechnung erfolgt monatlich nach Aufwand.') + 1)
    expect(lines.indexOf('- Texte')).toBe(lines.indexOf('- Konzept') + 1)
    expect(lines.filter(Boolean).at(-1)).toBe('Ende.')
    // New blocks got fresh unique ids.
    const ids = v.match(/^\[(\w+)\]/gm)!
    expect(new Set(ids).size).toBe(ids.length)
  })

  it('doc_delete_block: block and list item; suggestion mode marks deletion', async () => {
    const { ts, id, text } = setup()
    await ts.execute('doc_delete_block', { id: id('- Konzept') })
    expect(text()).not.toContain('Konzept')
    await ts.execute('doc_delete_block', { id: id('# Angebot') })
    expect(text()).not.toContain('Angebot')
    expect((await ts.execute('doc_delete_block', { id: 'bnope' })).ok).toBe(false)
    const s = setup({ suggest: true })
    await s.ts.execute('doc_delete_block', { id: s.id('Die Abrechnung') })
    expect(collectSuggestions(readDoc(s.ydoc, schema))).toMatchObject([{ type: 'deletion', text: 'Die Abrechnung erfolgt monatlich nach Aufwand.' }])
  })

  it('doc_find_replace: all and first only, keeps marks', async () => {
    const { ts, text } = setup()
    await ts.execute('doc_insert_after', { id: 'end', markdown: '**Design** ist wichtig.' })
    const r = await ts.execute('doc_find_replace', { find: 'Design', replace: 'Gestaltung' })
    expect(r.result).toContain('2 Treffer')
    expect(text()).not.toContain('Design')
    expect(ts.readView()).toContain('**Gestaltung** ist wichtig.')
    await ts.execute('doc_find_replace', { find: 'Gestaltung', replace: 'X', all: false })
    expect(text().match(/Gestaltung/g)).toHaveLength(1)
    expect((await ts.execute('doc_find_replace', { find: 'gibtsnicht', replace: 'y' })).ok).toBe(false)
  })

  it('doc_format: marks, color, size, align and style on found text', async () => {
    const { ts } = setup()
    await ts.execute('doc_format', { text: 'monatlich', marks: { bold: true, color: '#dc2626', fontSize: '14pt' } })
    expect(ts.readView()).toContain('**monatlich**')
    await ts.execute('doc_format', { text: 'Die Abrechnung', align: 'center', style: 'heading2' })
    expect(ts.readView()).toMatch(/^\[\w+\] ## Die Abrechnung/m)
    await ts.execute('doc_format', { text: 'Konzept', marks: { link: 'https://chuk.chat' } })
    expect(ts.readView()).toContain('[Konzept](https://chuk.chat)')
    expect((await ts.execute('doc_format', { text: 'Konzept', marks: { blink: true } })).ok).toBe(false)
  })

  it('doc_insert_table', async () => {
    const { ts, id } = setup()
    const r = await ts.execute('doc_insert_table', { after: id('Die Abrechnung'), rows: [['Posten', 'Preis'], ['Design', '7.200 €']] })
    expect(r.result).toContain('2×2')
    expect(ts.readView()).toContain('| Posten | Preis |\n|---|---|\n| Design | 7.200 € |')
  })

  it('doc_comment adds a comment by the AI', async () => {
    const { ts, ydoc } = setup()
    const r = await ts.execute('doc_comment', { text: 'monatlich', comment: 'Pauschal wäre einfacher.' })
    expect(r.ok).toBe(true)
    expect(listComments(ydoc)).toMatchObject([{ author: 'KI', quote: 'monatlich', text: 'Pauschal wäre einfacher.' }])
    expect(ts.readView()).toContain('Kommentare:')
  })

  it('doc_render without a view uses the Typst layout; doc_check finds problems', async () => {
    useNodeTypst()
    const { ts } = setup()
    const img = await ts.execute('doc_render', { page: 1 })
    expect(img.ok).toBe(true)
    expect(img.result).toMatch(/Drucklayout/)
    expect(img.image).toMatch(/^data:image\/svg\+xml;base64,/)
    expect(atob(img.image!.split(',')[1])).toContain('Angebot'.length ? '<svg' : '')
    expect((await ts.execute('doc_render', { page: 9 })).ok).toBe(false)
    await ts.execute('doc_insert_after', { id: 'end', markdown: '#### \n\n- \n\n1. erstens ohne Liste' })
    // A link without a scheme is dropped on the way in (one URL check, SEC-12): the words stay, the link goes.
    await ts.execute('doc_insert_after', { id: 'end', markdown: '[kaputt](www-ohne-schema) [weg](javascript:alert(1))' })
    expect(ts.readView()).toContain('kaputt')
    expect(ts.readView()).not.toContain('www-ohne-schema')
    expect(ts.readView()).not.toContain('javascript:')
    const r = await ts.execute('doc_check', {})
    expect(r.result).toMatch(/Leere Überschrift/)
    expect(r.result).toMatch(/springt von Ebene 2 auf 4/)
    expect(r.result).toMatch(/Leerer Listenpunkt/)
  })

  it('unknown tool and bad id give an error result, not an exception', async () => {
    const { ts } = setup()
    expect(await ts.execute('doc_fly', {})).toMatchObject({ ok: false })
    expect(await ts.execute('doc_replace_block', { id: 'bx', markdown: 'y' })).toMatchObject({ ok: false })
  })

  it('parseRange', () => {
    const { ydoc, id } = setup()
    const d = readDoc(ydoc, schema)
    expect(parseRange(d, `${id('# Angebot')}..${id('## Leistungen')}`)!.size).toBe(3)
    expect(parseRange(d, 'b0') ).toBe(null)
  })

  it('with a live editor: AI change is one undo step for that user', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, 'Erster Satz.')
    const t = await makeEditor(ydoc)
    const ts = createDocsToolset({ doc: ydoc, schema: t.editor.schema, getView: () => t.editor.view, asSuggestion: () => false })
    const id = /^\[(\w+)\]/.exec(ts.readView())![1]
    await ts.execute('doc_insert_after', { id, markdown: 'Von der KI.' })
    await tick(5)
    expect(t.editor.state.doc.textContent).toBe('Erster Satz.Von der KI.')
    t.run('undo')
    await tick(5)
    expect(t.editor.state.doc.textContent).toBe('Erster Satz.')
    t.run('redo')
    await tick(5)
    expect(t.editor.state.doc.textContent).toBe('Erster Satz.Von der KI.')
  })
})
