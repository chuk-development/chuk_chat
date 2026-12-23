import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'
import { commentRanges, listComments, parseMentions } from '../src/collab/comments'
import { ANNA, JONAS, linkedDocs, makeEditor, seedMarkdown, selectText, tick } from './helpers'

describe('comments', () => {
  it('parses mentions, known names with spaces win', () => {
    expect(parseMentions('Bitte @Anna Berg und @jonas prüfen', ['Anna Berg', 'Jonas Keller'])).toEqual(['Anna Berg', 'jonas'])
    expect(parseMentions('keine')).toEqual([])
  })

  it('add on a selection, anchor follows edits before it', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, 'Der Rabatt ist zu klein.')
    const t = await makeEditor(ydoc)
    selectText(t, 'Rabatt')
    t.run('addComment', { text: 'Rabatt prüfen? @Jonas Keller' })
    await tick(5)
    const [c] = listComments(ydoc)
    expect(c).toMatchObject({ text: 'Rabatt prüfen? @Jonas Keller', author: 'Anna Berg', quote: 'Rabatt', resolved: false, mentions: ['Jonas Keller'] })
    expect(t.env.active).toBe(c.id)
    // Insert text in front: the anchor moves with the word.
    t.editor.commands.insertContentAt(1, 'Achtung: ')
    await tick(5)
    const r = commentRanges(t.editor.state).get(c.id)!
    expect(t.editor.state.doc.textBetween(r.from, r.to)).toBe('Rabatt')
  })

  it('empty selection throws, empty text opens the draft', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, 'Text')
    const t = await makeEditor(ydoc)
    t.editor.commands.setTextSelection(2)
    expect(() => t.run('addComment', { text: 'x' })).toThrow(/markieren/)
    selectText(t, 'Text')
    t.run('addComment', {})
    expect(t.env.draft).toBe(true)
  })

  it('reply, resolve, reopen, delete; synced to the other user', async () => {
    const { a, b } = linkedDocs()
    seedMarkdown(a, 'Der Preis steht fest.')
    const ea = await makeEditor(a, ANNA)
    const eb = await makeEditor(b, JONAS)
    await tick(10)
    selectText(ea, 'Preis')
    ea.run('addComment', { text: 'Stimmt das?' })
    await tick(10)
    const id = listComments(b)[0].id
    // Jonas sees the anchor in his editor.
    const r = commentRanges(eb.editor.state).get(id)!
    expect(eb.editor.state.doc.textBetween(r.from, r.to)).toBe('Preis')
    eb.run('replyComment', { id, text: 'Ja, @Anna Berg' })
    await tick(5)
    expect(listComments(a)[0].replies).toMatchObject([{ author: 'Jonas Keller', text: 'Ja, @Anna Berg', mentions: ['Anna Berg'] }])
    ea.run('resolveComment', { id })
    await tick(5)
    expect(listComments(b)[0]).toMatchObject({ resolved: true, resolvedBy: 'Anna Berg' })
    expect(commentRanges(eb.editor.state).has(id)).toBe(false)
    eb.run('reopenComment', { id })
    await tick(5)
    expect(listComments(a)[0].resolved).toBe(false)
    ea.run('deleteComment', { id })
    await tick(5)
    expect(listComments(b)).toHaveLength(0)
  })

  it('a comment survives deleting the text around it (collapsed anchor)', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, 'Eins zwei drei')
    const t = await makeEditor(ydoc)
    selectText(t, 'zwei')
    t.run('addComment', { text: 'weg?' })
    selectText(t, 'zwei')
    t.editor.commands.deleteSelection()
    await tick(5)
    expect(listComments(ydoc)).toHaveLength(1)
  })
})
