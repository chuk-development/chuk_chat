import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'
import { TextSelection } from '@tiptap/pm/state'
import { collectSuggestions } from '../src/extensions/suggestions'
import { ANNA, JONAS, docText, linkedDocs, makeEditor, seedMarkdown, selectText, tick, type TestEditor } from './helpers'

function type(t: TestEditor, text: string) {
  for (const ch of text) {
    const { from, to } = t.editor.state.selection
    t.editor.view.dispatch(t.editor.state.tr.insertText(ch, from, to))
  }
}

function backspace(t: TestEditor, n = 1) {
  for (let i = 0; i < n; i++) {
    const { from, empty } = t.editor.state.selection
    const tr = empty ? t.editor.state.tr.delete(from - 1, from) : t.editor.state.tr.deleteSelection()
    t.editor.view.dispatch(tr)
  }
}

function caretAfter(t: TestEditor, text: string) {
  selectText(t, text)
  const to = t.editor.state.selection.to
  t.editor.view.dispatch(t.editor.state.tr.setSelection(TextSelection.create(t.editor.state.doc, to)))
}

async function setup(md = 'Der Preis ist hoch.') {
  const ydoc = new Y.Doc()
  seedMarkdown(ydoc, md)
  return makeEditor(ydoc, ANNA, 'suggest')
}

describe('suggestion mode', () => {
  it('typed text becomes one insertion with author and time', async () => {
    const t = await setup()
    caretAfter(t, 'Preis')
    type(t, ' sehr')
    const s = collectSuggestions(t.editor.state.doc)
    expect(s).toHaveLength(1)
    expect(s[0]).toMatchObject({ type: 'insertion', text: ' sehr', author: 'Anna Berg', authorId: 'anna', kind: 'user' })
    expect(s[0].time).toBeGreaterThan(Date.now() - 10_000)
    expect(t.editor.state.doc.textContent).toBe('Der Preis sehr ist hoch.')
  })

  it('backspace marks text as deleted and moves the caret before it', async () => {
    const t = await setup()
    caretAfter(t, 'hoch')
    backspace(t, 4)
    expect(t.editor.state.doc.textContent).toBe('Der Preis ist hoch.')
    const s = collectSuggestions(t.editor.state.doc)
    expect(s).toHaveLength(1)
    expect(s[0]).toMatchObject({ type: 'deletion', text: 'hoch' })
  })

  it('deleting own suggested text deletes it for real', async () => {
    const t = await setup()
    caretAfter(t, 'Preis')
    type(t, ' xy')
    backspace(t, 3)
    expect(t.editor.state.doc.textContent).toBe('Der Preis ist hoch.')
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
  })

  it('typing over a selection = deletion + insertion', async () => {
    const t = await setup()
    selectText(t, 'hoch')
    type(t, 'fair')
    expect(t.editor.state.doc.textContent).toBe('Der Preis ist hochfair.')
    const s = collectSuggestions(t.editor.state.doc)
    expect(s.map((x) => [x.type, x.text])).toEqual([
      ['deletion', 'hoch'],
      ['insertion', 'fair'],
    ])
  })

  it('accept and reject one suggestion', async () => {
    const t = await setup()
    selectText(t, 'hoch')
    type(t, 'fair')
    const [del, ins] = collectSuggestions(t.editor.state.doc)
    t.run('acceptSuggestion', { id: del.id })
    expect(t.editor.state.doc.textContent).toBe('Der Preis ist fair.')
    t.run('rejectSuggestion', { id: ins.id })
    expect(t.editor.state.doc.textContent).toBe('Der Preis ist .')
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
  })

  it('accept all and reject all', async () => {
    const t = await setup('Eins zwei drei.')
    selectText(t, 'zwei')
    type(t, 'ZWEI')
    caretAfter(t, 'drei')
    type(t, ' vier')
    const snapshot = t.editor.state.doc
    t.run('acceptAll')
    expect(t.editor.state.doc.textContent).toBe('Eins ZWEI drei vier.')
    t.editor.view.dispatch(t.editor.state.tr.replaceWith(0, t.editor.state.doc.content.size, snapshot.content).setMeta('skipSuggestion', true))
    expect(collectSuggestions(t.editor.state.doc).length).toBe(3)
    t.run('rejectAll')
    expect(t.editor.state.doc.textContent).toBe('Eins zwei drei.')
  })

  it('rejecting an inserted paragraph removes the empty block', async () => {
    const t = await setup('Erster.\n\nZweiter.')
    const end = t.editor.state.doc.firstChild!.nodeSize
    t.editor.view.dispatch(t.editor.state.tr.insert(end, t.editor.schema.nodes.paragraph.create(null, t.editor.schema.text('Neu.'))))
    expect(t.editor.state.doc.childCount).toBe(3)
    t.run('rejectAll')
    expect(t.editor.state.doc.childCount).toBe(2)
    expect(t.editor.state.doc.textContent).toBe('Erster.Zweiter.')
  })

  it('edit mode does not track', async () => {
    const t = await setup()
    t.env.mode = 'edit'
    caretAfter(t, 'Preis')
    type(t, ' x')
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
  })

  it('suggestions of one user reach the other and can be accepted there', async () => {
    const { a, b } = linkedDocs()
    seedMarkdown(a, 'Hallo Welt.')
    const ea = await makeEditor(a, ANNA, 'suggest')
    const eb = await makeEditor(b, JONAS, 'edit')
    await tick(10)
    caretAfter(ea, 'Hallo')
    type(ea, ' schöne')
    await tick(10)
    const s = collectSuggestions(eb.editor.state.doc)
    expect(s).toHaveLength(1)
    expect(s[0].author).toBe('Anna Berg')
    eb.run('acceptAll')
    await tick(10)
    expect(docText(a)).toBe('Hallo schöne Welt.')
    expect(collectSuggestions(ea.editor.state.doc)).toHaveLength(0)
  })
})
