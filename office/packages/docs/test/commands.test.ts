import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'
import { NodeSelection } from '@tiptap/pm/state'
import { countWords, editorState } from '../src/editor/commands'
import { ANNA, JONAS, docText, linkedDocs, makeEditor, seedMarkdown, selectText, tick } from './helpers'
import { getSettings } from '../src/collab/ydoc'

async function setup(md = 'Hallo Welt und mehr Text.\n\nZweiter Absatz.') {
  const ydoc = new Y.Doc()
  seedMarkdown(ydoc, md)
  const t = await makeEditor(ydoc)
  return t
}

function json(t: Awaited<ReturnType<typeof setup>>) {
  return JSON.stringify(t.editor.getJSON())
}

describe('commands: character formatting', () => {
  it.each([
    ['bold', 'bold'],
    ['italic', 'italic'],
    ['underline', 'underline'],
    ['strike', 'strike'],
    ['code', 'code'],
    ['subscript', 'subscript'],
    ['superscript', 'superscript'],
  ])('%s toggles the %s mark', async (cmd, mark) => {
    const t = await setup()
    selectText(t, 'Welt')
    t.run(cmd)
    expect(t.editor.isActive(mark)).toBe(true)
    t.run(cmd)
    expect(t.editor.isActive(mark)).toBe(false)
  })

  it('highlight, text color, font family and size', async () => {
    const t = await setup()
    selectText(t, 'Welt')
    t.run('highlight', { color: '#fde047' })
    t.run('textColor', { color: '#dc2626' })
    t.run('fontFamily', { family: 'Geist Mono' })
    t.run('fontSize', { size: 14 })
    const s = editorState(t.editor, t.env)
    expect(s.highlight).toBe('#fde047')
    expect(s.color).toBe('#dc2626')
    expect(s.fontFamily).toBe('Geist Mono')
    expect(s.fontSize).toBe('14pt')
    t.run('highlight', { color: null })
    expect(editorState(t.editor, t.env).highlight).toBe(null)
  })

  it('clearFormatting removes marks and paragraph format', async () => {
    const t = await setup()
    selectText(t, 'Welt')
    t.run('bold')
    t.run('textColor', { color: '#dc2626' })
    t.run('align', { value: 'center' })
    t.run('clearFormatting')
    const s = editorState(t.editor, t.env)
    expect(s.bold).toBe(false)
    expect(s.color).toBe(null)
    expect(s.align).toBe('left')
  })
})

describe('commands: styles and paragraphs', () => {
  it.each([
    ['heading1', 'heading1'],
    ['Überschrift 2', 'heading2'],
    ['heading3', 'heading3'],
    ['title', 'title'],
    ['quote', 'quote'],
    ['code', 'code'],
    ['standard', 'standard'],
  ])('setStyle %s', async (style, expected) => {
    const t = await setup()
    selectText(t, 'Welt')
    t.run('setStyle', { style })
    expect(editorState(t.editor, t.env).style).toBe(expected)
  })

  it('unknown style throws', async () => {
    const t = await setup()
    expect(() => t.run('setStyle', { style: 'nope' })).toThrow(/Stil/)
  })

  it('lists: bullet, ordered, task; indent and outdent', async () => {
    const t = await setup('eins\n\nzwei')
    t.editor.commands.selectAll()
    t.run('bulletList')
    expect(editorState(t.editor, t.env).list).toBe('bullet')
    t.run('orderedList')
    expect(editorState(t.editor, t.env).list).toBe('ordered')
    t.run('taskList')
    expect(editorState(t.editor, t.env).list).toBe('task')
    t.run('taskList')
    expect(editorState(t.editor, t.env).list).toBe(null)
    t.run('bulletList')
    selectText(t, 'zwei')
    t.run('indent')
    // "zwei" is now nested in the first item.
    const list = t.editor.state.doc.firstChild!
    expect(list.childCount).toBe(1)
    expect(list.firstChild!.childCount).toBe(2)
    t.run('outdent')
    expect(t.editor.state.doc.firstChild!.childCount).toBe(2)
  })

  it('indent on a paragraph sets the indent attribute', async () => {
    const t = await setup()
    selectText(t, 'Welt')
    t.run('indent')
    t.run('indent')
    expect(editorState(t.editor, t.env).indent).toBe(2)
    t.run('outdent')
    expect(editorState(t.editor, t.env).indent).toBe(1)
  })

  it('alignment, line spacing, paragraph spacing', async () => {
    const t = await setup()
    selectText(t, 'Welt')
    t.run('align', { value: 'justify' })
    t.run('lineSpacing', { value: 1.5 })
    t.run('paragraphSpacing', { before: 6, after: 12 })
    const s = editorState(t.editor, t.env)
    expect(s.align).toBe('justify')
    expect(s.lineHeight).toBe(1.5)
    expect(s.spaceBefore).toBe(6)
    expect(s.spaceAfter).toBe(12)
    expect(() => t.run('align', { value: 'diagonal' })).toThrow()
  })
})

describe('commands: insert', () => {
  it('link and unlink', async () => {
    const t = await setup()
    selectText(t, 'Welt')
    t.run('link', { href: 'https://chuk.chat' })
    expect(editorState(t.editor, t.env).link).toBe('https://chuk.chat')
    t.run('unlink')
    expect(editorState(t.editor, t.env).link).toBe(null)
  })

  it('image with data URL and size limit', async () => {
    const t = await setup()
    const png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
    t.run('image', { src: png, alt: 'Punkt', width: 100 })
    let img: { attrs: Record<string, unknown> } | null = null
    t.editor.state.doc.descendants((n) => {
      if (n.type.name === 'image') img = n
    })
    expect(img!.attrs.src).toBe(png)
    expect(img!.attrs.width).toBe(100)
    const huge = 'data:image/png;base64,' + 'A'.repeat(7_000_000)
    expect(() => t.run('image', { src: huge })).toThrow(/5 MB/)
  })

  it('tables: insert, add/remove rows and columns, merge, header row', async () => {
    const t = await setup('x')
    t.editor.commands.setTextSelection(1)
    t.run('table', { rows: 2, cols: 2 })
    const table = () => {
      let tb: import('@tiptap/pm/model').Node | null = null
      t.editor.state.doc.descendants((n) => {
        if (n.type.name === 'table') tb = n
        return !tb
      })
      return tb!
    }
    expect(table().childCount).toBe(2)
    expect(table().firstChild!.firstChild!.type.name).toBe('tableHeader')
    t.run('addRowAfter')
    expect(table().childCount).toBe(3)
    t.run('addColumnAfter')
    expect(table().firstChild!.childCount).toBe(3)
    t.run('deleteColumn')
    expect(table().firstChild!.childCount).toBe(2)
    t.run('deleteRow')
    expect(table().childCount).toBe(2)
    let cellPos = -1
    t.editor.state.doc.descendants((n, p) => void (cellPos < 0 && (n.type.name === 'tableHeader' || n.type.name === 'tableCell') && (cellPos = p)))
    t.editor.commands.setTextSelection(cellPos + 2)
    const before = table().firstChild!.firstChild!.type.name
    t.run('toggleHeaderRow')
    expect(table().firstChild!.firstChild!.type.name).not.toBe(before)
    t.run('toggleHeaderRow')
    expect(table().firstChild!.firstChild!.type.name).toBe(before)
    if (before === 'tableHeader') t.run('toggleHeaderRow')
    // Merge the two cells of the first row.
    const { state } = t.editor
    let first = -1
    let second = -1
    state.doc.descendants((n, pos) => {
      if (n.type.name === 'tableCell') {
        if (first < 0) first = pos
        else if (second < 0) second = pos
      }
    })
    t.editor.commands.setCellSelection({ anchorCell: first, headCell: second })
    t.run('mergeCells')
    expect(table().firstChild!.childCount).toBe(1)
    expect(table().firstChild!.firstChild!.attrs.colspan).toBe(2)
    t.run('splitCell')
    expect(table().firstChild!.childCount).toBe(2)
    t.run('deleteTable')
    let has = false
    t.editor.state.doc.descendants((n) => void (n.type.name === 'table' && (has = true)))
    expect(has).toBe(false)
  })

  it('horizontal rule, page break, footnote, table of contents, special chars', async () => {
    const t = await setup('# Kapitel\n\nText hier.')
    selectText(t, 'hier')
    t.editor.commands.setTextSelection(t.editor.state.selection.to)
    t.run('footnote', { text: 'Quelle: Archiv' })
    t.run('specialChar', { char: '€' })
    t.run('insertText', { text: ' „Zitat“' })
    t.editor.commands.setTextSelection(t.editor.state.doc.content.size - 1)
    t.run('pageBreak')
    t.run('horizontalRule')
    t.run('tableOfContents')
    const names: string[] = []
    t.editor.state.doc.descendants((n) => void names.push(n.type.name))
    expect(names).toEqual(expect.arrayContaining(['footnote', 'pageBreak', 'horizontalRule', 'tableOfContents']))
    expect(t.editor.state.doc.textContent).toContain('€ „Zitat“')
    // Edit footnote text via a node selection.
    let fpos = -1
    t.editor.state.doc.descendants((n, p) => void (n.type.name === 'footnote' && (fpos = p)))
    t.editor.view.dispatch(t.editor.state.tr.setSelection(NodeSelection.create(t.editor.state.doc, fpos)))
    expect((t.editor.state.selection as NodeSelection).node.attrs.text).toBe('Quelle: Archiv')
  })

  it('smart quotes for German', async () => {
    const t = await setup('')
    t.editor.commands.focus('end')
    for (const ch of '"Hallo" sagte sie \'leise\'') {
      const { from, to } = t.editor.state.selection
      const handled = t.editor.view.someProp('handleTextInput', (f) => f(t.editor.view, from, to, ch, () => t.editor.state.tr.insertText(ch, from, to)))
      if (!handled) t.editor.view.dispatch(t.editor.state.tr.insertText(ch, from, to))
    }
    expect(t.editor.state.doc.textContent).toBe('„Hallo“ sagte sie ‚leise‘')
  })
})

describe('commands: find and replace', () => {
  it('find, next, prev, replace, replace all', async () => {
    const t = await setup('Apfel und Birne. Apfel und Apfel.')
    t.run('find', { query: 'apfel' })
    let s = editorState(t.editor, t.env)
    expect(s.find).toEqual({ query: 'apfel', count: 3, index: 0 })
    expect(s.selectedText).toBe('Apfel')
    t.run('findNext')
    expect(editorState(t.editor, t.env).find).toMatchObject({ index: 1 })
    t.run('findPrev')
    t.run('findPrev')
    expect(editorState(t.editor, t.env).find).toMatchObject({ index: 2 })
    t.run('replace', { replacement: 'Kirsche' })
    expect(t.editor.state.doc.textContent).toBe('Apfel und Birne. Apfel und Kirsche.')
    t.run('find', { query: 'Apfel', caseSensitive: true })
    t.run('replaceAll', { replacement: 'Pflaume' })
    expect(t.editor.state.doc.textContent).toBe('Pflaume und Birne. Pflaume und Kirsche.')
    t.run('clearFind')
    expect(editorState(t.editor, t.env).find).toMatchObject({ count: 0 })
  })
})

describe('commands: undo per user', () => {
  it('undo only undoes own changes', async () => {
    const { a, b } = linkedDocs()
    seedMarkdown(a, 'Start')
    const ea = await makeEditor(a, ANNA)
    const eb = await makeEditor(b, JONAS)
    await tick(20)
    ea.editor.commands.setTextSelection(ea.editor.state.doc.content.size - 1)
    ea.editor.commands.insertContent(' Anna')
    await tick(600)
    eb.editor.commands.setTextSelection(eb.editor.state.doc.content.size - 1)
    eb.editor.commands.insertContent(' Jonas')
    await tick(20)
    expect(docText(a)).toBe('Start Anna Jonas')
    ea.run('undo')
    await tick(20)
    expect(docText(a)).toBe('Start Jonas')
    expect(docText(b)).toBe('Start Jonas')
    ea.run('redo')
    await tick(20)
    expect(docText(b)).toBe('Start Anna Jonas')
  })
})

describe('commands: view and settings', () => {
  it('zoom limits, pageless, header/footer, mode, unknown command', async () => {
    const t = await setup()
    t.run('zoom', { value: 300 })
    expect(t.env.zoom).toBe(200)
    t.run('zoom', { value: 10 })
    expect(t.env.zoom).toBe(50)
    t.run('zoomIn')
    expect(t.env.zoom).toBe(60)
    t.run('zoomOut')
    expect(t.env.zoom).toBe(50)
    t.run('togglePageless')
    expect(t.env.pageless).toBe(true)
    t.run('setHeader', { text: 'Angebot' })
    t.run('setFooter', { text: '{page}/{pages}' })
    expect(getSettings(t.ydoc)).toMatchObject({ header: 'Angebot', footer: '{page}/{pages}' })
    t.run('setMode', { mode: 'suggest' })
    expect(t.env.mode).toBe('suggest')
    expect(() => t.run('nope')).toThrow(/Unbekannter Befehl/)
  })

  it('word count via text', async () => {
    const t = await setup('Eins zwei drei.\n\nVier fünf.')
    const d = t.editor.state.doc
    expect(countWords(d.textBetween(0, d.content.size, ' ', ' '))).toBe(5)
    expect(countWords('Das ist’s, z.B. E-Mail 3.5 km')).toBe(6)
    expect(json(t)).toContain('Vier')
  })
})
