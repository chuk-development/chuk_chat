import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'
import { TextSelection, NodeSelection } from '@tiptap/pm/state'
import { collectSuggestions } from '../src/extensions/suggestions'
import { readDoc } from '../src/collab/ydoc'
import { ANNA, JONAS, linkedDocs, makeEditor, schema, seedMarkdown, selectText, tick, type TestEditor } from './helpers'

function caretAfter(t: TestEditor, text: string) {
  selectText(t, text)
  const to = t.editor.state.selection.to
  t.editor.view.dispatch(t.editor.state.tr.setSelection(TextSelection.create(t.editor.state.doc, to)))
}

function enter(t: TestEditor) {
  t.editor.commands.splitBlock()
}

function paras(t: TestEditor) {
  const out: string[] = []
  t.editor.state.doc.forEach((n) => out.push(n.textContent))
  return out
}

async function setup(md = 'Erster Absatz.\n\nZweiter Absatz.', mode: 'suggest' | 'edit' = 'suggest') {
  const ydoc = new Y.Doc()
  seedMarkdown(ydoc, md)
  return makeEditor(ydoc, ANNA, mode)
}

describe('suggestion mode: paragraphs', () => {
  it('Enter splits as a suggestion; reject joins again, accept keeps', async () => {
    const t = await setup('Eins zwei drei.')
    caretAfter(t, 'Eins zwei')
    enter(t)
    expect(paras(t)).toEqual(['Eins zwei', ' drei.'])
    const s = collectSuggestions(t.editor.state.doc)
    expect(s.map((x) => x.type)).toEqual(['split'])
    t.run('rejectAll')
    expect(paras(t)).toEqual(['Eins zwei drei.'])
    caretAfter(t, 'Eins zwei')
    enter(t)
    t.run('acceptAll')
    expect(paras(t)).toEqual(['Eins zwei', ' drei.'])
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
  })

  it('a new paragraph with text: reject removes text and paragraph', async () => {
    const t = await setup('Eins.')
    caretAfter(t, 'Eins.')
    enter(t)
    t.editor.commands.insertContent('Neu')
    expect(paras(t)).toEqual(['Eins.', 'Neu'])
    expect(collectSuggestions(t.editor.state.doc).map((x) => x.type).sort()).toEqual(['insertion', 'split'])
    t.run('rejectAll')
    expect(paras(t)).toEqual(['Eins.'])
  })

  it('Backspace at a paragraph start suggests a join; accept joins, reject keeps both', async () => {
    const t = await setup()
    selectText(t, 'Zweiter')
    const at = t.editor.state.selection.from
    t.editor.view.dispatch(t.editor.state.tr.setSelection(TextSelection.create(t.editor.state.doc, at)))
    t.editor.commands.joinBackward()
    expect(paras(t)).toEqual(['Erster Absatz.', 'Zweiter Absatz.'])
    expect(collectSuggestions(t.editor.state.doc).map((x) => x.type)).toEqual(['join'])
    t.run('rejectAll')
    expect(paras(t)).toEqual(['Erster Absatz.', 'Zweiter Absatz.'])
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
    t.editor.view.dispatch(t.editor.state.tr.setSelection(TextSelection.create(t.editor.state.doc, at)))
    t.editor.commands.joinBackward()
    t.run('acceptAll')
    expect(paras(t)).toEqual(['Erster Absatz.Zweiter Absatz.'])
  })

  it('Backspace right after an own Enter removes the split for real', async () => {
    const t = await setup('Eins zwei.')
    caretAfter(t, 'Eins')
    enter(t)
    t.editor.commands.joinBackward()
    expect(paras(t)).toEqual(['Eins zwei.'])
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
  })

  it('deleting across a paragraph boundary: text and join, accept merges', async () => {
    const t = await setup('Alpha eins.\n\nBeta zwei.')
    selectText(t, 'eins.')
    const from = t.editor.state.selection.from
    selectText(t, 'Beta')
    const to = t.editor.state.selection.to
    t.editor.view.dispatch(t.editor.state.tr.setSelection(TextSelection.create(t.editor.state.doc, from, to)))
    t.editor.commands.deleteSelection()
    expect(paras(t)).toEqual(['Alpha eins.', 'Beta zwei.'])
    const types = collectSuggestions(t.editor.state.doc).map((x) => x.type).sort()
    expect(types).toEqual(['deletion', 'join'])
    t.run('acceptAll')
    expect(paras(t)).toEqual(['Alpha  zwei.'])
  })
})

describe('suggestion mode: formatting', () => {
  it('bold as a suggestion; reject restores, accept keeps', async () => {
    const t = await setup('Ein wichtiger Satz.')
    selectText(t, 'wichtiger')
    t.run('bold')
    const s = collectSuggestions(t.editor.state.doc)
    expect(s).toHaveLength(1)
    expect(s[0]).toMatchObject({ type: 'format', detail: 'Fett', text: 'wichtiger' })
    t.run('rejectAll')
    let bold = false
    t.editor.state.doc.descendants((n) => {
      if (n.isText && n.marks.some((m) => m.type.name === 'bold')) bold = true
    })
    expect(bold).toBe(false)
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
    selectText(t, 'wichtiger')
    t.run('bold')
    t.run('italic')
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(1)
    t.run('acceptAll')
    const marks: string[] = []
    t.editor.state.doc.descendants((n) => {
      if (n.isText && n.text === 'wichtiger') marks.push(...n.marks.map((m) => m.type.name))
    })
    expect(marks.sort()).toEqual(['bold', 'italic'])
  })

  it('removing formatting is tracked too and reject puts it back', async () => {
    const t = await setup('Ein **fetter** Satz.')
    selectText(t, 'fetter')
    t.run('bold')
    expect(collectSuggestions(t.editor.state.doc)[0]).toMatchObject({ type: 'format', detail: 'nicht Fett' })
    t.run('rejectAll')
    let bold = false
    t.editor.state.doc.descendants((n) => {
      if (n.isText && n.text === 'fetter' && n.marks.some((m) => m.type.name === 'bold')) bold = true
    })
    expect(bold).toBe(true)
  })

  it('paragraph style and alignment as a suggestion; reject restores', async () => {
    const t = await setup('Ein Absatz.')
    selectText(t, 'Absatz')
    t.run('setStyle', { style: 'heading2' })
    const s = collectSuggestions(t.editor.state.doc)
    expect(s).toHaveLength(1)
    expect(s[0]).toMatchObject({ type: 'format', detail: 'Überschrift 2' })
    t.run('rejectAll')
    expect(t.editor.state.doc.firstChild!.type.name).toBe('paragraph')
    selectText(t, 'Absatz')
    t.run('align', { value: 'center' })
    expect(collectSuggestions(t.editor.state.doc)[0]).toMatchObject({ type: 'format', detail: 'Ausrichtung' })
    t.run('acceptAll')
    expect(t.editor.state.doc.firstChild!.attrs.textAlign).toBe('center')
    expect(t.editor.state.doc.firstChild!.attrs.sug).toBe(null)
  })

  it('formatting own inserted text is not a separate suggestion', async () => {
    const t = await setup('Satz.')
    caretAfter(t, 'Satz.')
    t.editor.commands.insertContent(' Neu')
    selectText(t, 'Neu')
    t.run('bold')
    expect(collectSuggestions(t.editor.state.doc).map((x) => x.type)).toEqual(['insertion'])
  })
})

describe('suggestion mode: objects', () => {
  const png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='

  it('an inserted image is a block suggestion; reject removes it', async () => {
    const t = await setup('Text.')
    caretAfter(t, 'Text.')
    t.run('image', { src: png, alt: 'Punkt' })
    const s = collectSuggestions(t.editor.state.doc)
    // The image, and the empty paragraph after it (to write on) as a new paragraph.
    expect(s.map((x) => [x.type, x.node ?? null])).toContainEqual(['insertion', 'image'])
    t.run('rejectAll')
    let img = 0
    t.editor.state.doc.descendants((n) => void (n.type.name === 'image' && img++))
    expect(img).toBe(0)
    expect(t.editor.state.doc.textContent).toBe('Text.')
    expect(t.editor.state.doc.childCount).toBe(1)
  })

  it('an inserted table is one suggestion; accept keeps it', async () => {
    const t = await setup('Text.')
    caretAfter(t, 'Text.')
    t.run('table', { rows: 2, cols: 2 })
    const s = collectSuggestions(t.editor.state.doc)
    expect(s.filter((x) => x.node === 'table')).toHaveLength(1)
    t.run('acceptAll')
    expect(t.editor.state.doc.child(1).type.name).toBe('table')
    expect(t.editor.state.doc.child(1).attrs.sug).toBe(null)
  })

  it('deleting an image suggests the deletion; accept removes, reject keeps', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, `Vorher.\n\n![Bild](${png})\n\nNachher.`)
    const t = await makeEditor(ydoc, ANNA, 'suggest')
    let pos = -1
    t.editor.state.doc.forEach((n, p) => void (n.type.name === 'image' && (pos = p)))
    t.editor.view.dispatch(t.editor.state.tr.setSelection(NodeSelection.create(t.editor.state.doc, pos)))
    t.editor.commands.deleteSelection()
    const s = collectSuggestions(t.editor.state.doc)
    expect(s.map((x) => [x.type, x.node])).toEqual([['deletion', 'image']])
    const images = () => {
      let n = 0
      t.editor.state.doc.descendants((x) => void (x.type.name === 'image' && n++))
      return n
    }
    t.run('rejectAll')
    expect(images()).toBe(1)
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
    t.editor.view.dispatch(t.editor.state.tr.setSelection(NodeSelection.create(t.editor.state.doc, pos)))
    t.editor.commands.deleteSelection()
    t.run('acceptAll')
    expect(images()).toBe(0)
    expect(paras(t).filter(Boolean)).toEqual(['Vorher.', 'Nachher.'])
  })

  it('a table row added while suggesting is marked; reject removes the row', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, '| A | B |\n|---|---|\n| 1 | 2 |')
    const t = await makeEditor(ydoc, ANNA, 'suggest')
    selectText(t, '1')
    t.run('addRowAfter')
    const s = collectSuggestions(t.editor.state.doc)
    expect(s.map((x) => x.node)).toContain('tableRow')
    expect(t.editor.state.doc.firstChild!.childCount).toBe(3)
    t.run('rejectAll')
    expect(t.editor.state.doc.firstChild!.childCount).toBe(2)
  })
})

describe('suggestions across two users and Yjs', () => {
  it('block suggestions survive the Y doc and are accepted by the other user', async () => {
    const { a, b } = linkedDocs()
    seedMarkdown(a, 'Eins zwei.')
    const ta = await makeEditor(a, ANNA, 'suggest')
    const tb = await makeEditor(b, JONAS, 'edit')
    caretAfter(ta, 'Eins')
    enter(ta)
    selectText(ta, 'zwei')
    ta.run('bold')
    await tick(20)
    const sb = collectSuggestions(tb.editor.state.doc)
    expect(sb.map((x) => x.type).sort()).toEqual(['format', 'split'])
    expect(sb.every((x) => x.author === 'Anna Berg')).toBe(true)
    tb.run('rejectAll')
    await tick(20)
    expect(readDoc(a, schema).textContent).toBe('Eins zwei.')
    expect(readDoc(a, schema).childCount).toBe(1)
    expect(collectSuggestions(ta.editor.state.doc)).toHaveLength(0)
  })
})

describe('comment mode', () => {
  it('cannot edit or suggest, but can comment', async () => {
    const t = await setup('Ein Satz zum Kommentieren.', 'edit')
    t.run('setMode', { mode: 'comment' })
    expect(t.env.mode).toBe('comment')
    selectText(t, 'Satz')
    t.run('addComment', { text: 'Passt.' })
    expect(t.env.active).toBeTruthy()
  })
})
