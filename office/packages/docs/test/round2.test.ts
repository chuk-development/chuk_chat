import { describe, expect, it, beforeAll } from 'vitest'
import * as Y from 'yjs'
import JSZip from 'jszip'
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { NodeSelection, TextSelection } from '@tiptap/pm/state'
import { getSettings, readDoc, listSources, setSettings, pageGeometry, normalizePage, citationLabel, type DocSettings } from '../src/collab/ydoc'
import { diffDocs, versionDoc } from '../src/collab/compare'
import { collectSuggestions } from '../src/extensions/suggestions'
import { docToTypst } from '../src/convert/typst'
import { latexToText, latexToTypst } from '../src/convert/math'
import { exportDoc, importDoc } from '../src/convert'
import { resolveImages, uploadDataImages } from '../src/convert/blobs'
import { createDocsToolset } from '../src/ai/toolset'
import { documentCounts } from '../src/editor/commands'
import { refTargets, crossRefText, captionLabels } from '../src/extensions/objects'
import { ANNA, makeEditor, schema, seedMarkdown, selectText, tick, useNodeTypst, type TestEditor } from './helpers'
import type { BlobStore } from '../src/extensions/runtime'

const OUT = resolve(__dirname, '../../../../_scratch/office/docs/round2/vitest')
mkdirSync(OUT, { recursive: true })

const PNG = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='

const MD = `# Bericht

## Einleitung

Erster Absatz mit Text.

## Ergebnisse

1. eins
2. zwei

| A | B |
|---|---|
| 1 | 2 |

Ende.`

async function setup(md = MD, opts: { blobs?: BlobStore } = {}) {
  const ydoc = new Y.Doc()
  seedMarkdown(ydoc, md)
  return makeEditor(ydoc, ANNA, 'edit', opts)
}

function caret(t: TestEditor, text: string) {
  selectText(t, text)
  t.editor.view.dispatch(t.editor.state.tr.setSelection(TextSelection.create(t.editor.state.doc, t.editor.state.selection.to)))
}

function bidOf(t: TestEditor, text: string): string {
  let id = ''
  t.editor.state.doc.descendants((n) => {
    if (!id && n.isTextblock && n.textContent === text) id = n.attrs.bid ?? ''
    return !id
  })
  return id
}

function findNode(t: TestEditor, name: string) {
  let out: { node: import('@tiptap/pm/model').Node; pos: number } | null = null
  t.editor.state.doc.descendants((n, pos) => {
    if (!out && n.type.name === name) out = { node: n, pos }
    return !out
  })
  return out as { node: import('@tiptap/pm/model').Node; pos: number } | null
}

function memoryBlobs() {
  const store = new Map<string, Uint8Array>()
  let n = 0
  const blobs: BlobStore & { store: Map<string, Uint8Array> } = {
    store,
    put: async (b) => {
      const ref = `office-blob:1:test-${++n}`
      store.set(ref, b)
      return ref
    },
    get: async (r) => store.get(r) ?? Promise.reject(new Error('fehlt')),
    url: async (r) => `blob:test/${r}`,
  }
  return blobs
}

describe('bug fixes', () => {
  it('table goes after the block with selected text, not over it', async () => {
    const t = await setup('Wichtiger Satz bleibt.\n\nDanach.')
    selectText(t, 'Satz')
    t.run('table', { rows: 2, cols: 3 })
    const types: string[] = []
    t.editor.state.doc.forEach((n) => types.push(n.type.name))
    expect(t.editor.state.doc.textContent).toContain('Wichtiger Satz bleibt.')
    expect(types.slice(0, 3)).toEqual(['paragraph', 'table', 'paragraph'])
    // The caret is in the first cell.
    expect(t.editor.isActive('table')).toBe(true)
  })

  it('table in an empty paragraph replaces that paragraph; at the end a paragraph follows', async () => {
    const t = await setup('Text.')
    caret(t, 'Text.')
    t.editor.commands.splitBlock()
    t.run('table', { rows: 1, cols: 2 })
    const types: string[] = []
    t.editor.state.doc.forEach((n) => types.push(n.type.name))
    expect(types).toEqual(['paragraph', 'table', 'paragraph'])
  })
})

describe('page setup and design', () => {
  it('margins, orientation, size, columns and geometry', async () => {
    const t = await setup()
    t.run('margins', { value: 'narrow' })
    t.run('orientation', { value: 'landscape' })
    t.run('pageSize', { value: 'Letter' })
    t.run('columns', { value: 2 })
    const s = getSettings(t.ydoc)
    expect(s.page).toMatchObject({ size: 'Letter', orientation: 'landscape', columns: 2, margins: { top: 1.27, left: 1.27 } })
    const g = pageGeometry(s.page)
    expect(g.pageW).toBeGreaterThan(g.pageH)
    expect(g.pageW).toBe(1056)
    expect(g.margin.left).toBe(48)
    t.run('pageSetup', { size: 'A5', orientation: 'portrait', margins: { top: 2, right: 1.5, bottom: 2, left: 1.5 }, columns: 1 })
    expect(pageGeometry(getSettings(t.ydoc).page)).toMatchObject({ pageW: 559, pageH: 794, columns: 1 })
    expect(() => t.run('pageSize', { value: 'A3' })).toThrow(/Unbekanntes Format/)
    expect(() => t.run('margins', { value: 'riesig' })).toThrow(/Seitenränder/)
    expect(t.run('layout.margins', { value: 'wide' })).toBeUndefined()
    expect(getSettings(t.ydoc).page.margins.left).toBe(5.08)
  })

  it('normalizePage clamps bad values', () => {
    expect(normalizePage({ size: 'X', columns: 9, margins: { top: -3 } })).toMatchObject({ size: 'A4', columns: 3, margins: { top: 0 } })
  })

  it('theme, fonts, page colour, watermark, page border, line numbers', async () => {
    const t = await setup()
    t.run('setTheme', { value: 'klassisch' })
    t.run('setDocFont', { body: 'Georgia', heading: 'Georgia' })
    t.run('pageColor', { color: '#fffdf5' })
    t.run('watermark', { text: 'VERTRAULICH', layout: 'horizontal' })
    t.run('pageBorder', { style: 'double', color: '#71717a', width: 1.5 })
    t.run('lineNumbers')
    const s = getSettings(t.ydoc)
    expect(s).toMatchObject({ theme: 'klassisch', font: 'Georgia', headingFont: 'Georgia', pageColor: '#fffdf5', lineNumbers: true })
    expect(s.watermark).toMatchObject({ text: 'VERTRAULICH', layout: 'horizontal' })
    expect(s.pageBorder).toMatchObject({ style: 'double', width: 1.5 })
    t.run('watermark', { text: '' })
    t.run('pageBorder', { style: 'none' })
    t.run('lineNumbers')
    expect(getSettings(t.ydoc)).toMatchObject({ watermark: null, pageBorder: null, lineNumbers: false })
    expect(() => t.run('setTheme', { value: 'bunt' })).toThrow(/Design/)
    t.run('design.theme', { value: 'modern' })
    expect(getSettings(t.ydoc).theme).toBe('modern')
  })

  it('header and footer: alignment, first page, page numbers', async () => {
    const t = await setup()
    t.run('headerFooter', { header: '{title}', headerAlign: 'right', firstPageDifferent: true, headerFirst: '', footerFirst: 'Deckblatt' })
    t.run('pageNumber', { position: 'footer', align: 'right', format: 'page-n' })
    const s = getSettings(t.ydoc)
    expect(s).toMatchObject({ header: '{title}', headerAlign: 'right', firstPageDifferent: true, footerFirst: 'Deckblatt', footer: 'Seite {page}', footerAlign: 'right' })
    expect(() => t.run('headerFooter', { headerAlign: 'oben' })).toThrow()
  })
})

describe('paragraph, lists, text', () => {
  it('multilevel list, shading, first-line and hanging indent, left indent', async () => {
    const t = await setup()
    selectText(t, 'eins')
    t.run('multilevelList')
    expect(findNode(t, 'orderedList')!.node.attrs.multilevel).toBe(true)
    t.run('paragraph.multilevelList')
    expect(t.editor.isActive('orderedList')).toBe(false)
    selectText(t, 'Erster Absatz')
    t.run('shading', { color: '#fef3c7' })
    t.run('firstLineIndent', { value: 1.25 })
    t.run('indentLeft', { value: 2.5 })
    let p = t.editor.state.selection.$from.parent
    expect(p.attrs).toMatchObject({ shading: '#fef3c7', firstLine: 35.4, indent: 2 })
    t.run('firstLineIndent', { value: -0.63 })
    p = t.editor.state.selection.$from.parent
    expect(p.attrs.firstLine).toBeCloseTo(-17.9, 1)
    t.run('clearFormatting')
    expect(t.editor.state.selection.$from.parent.attrs).toMatchObject({ shading: null, firstLine: null, indent: 0 })
  })

  it('styles: subtitle, heading 4–6, caption', async () => {
    const t = await setup('Eins\n\nZwei\n\nDrei')
    selectText(t, 'Eins')
    t.run('setStyle', { style: 'subtitle' })
    expect(t.editor.state.doc.firstChild!.attrs.subtitle).toBe(true)
    selectText(t, 'Zwei')
    t.run('setStyle', { style: 'Überschrift 5' })
    expect(t.editor.state.doc.child(1).attrs.level).toBe(5)
    selectText(t, 'Drei')
    t.run('setStyle', { style: 'caption' })
    expect(t.editor.state.doc.child(2).attrs.caption).toBe('figure')
  })

  it('change case', async () => {
    const t = await setup('hallo welt. zweiter satz.')
    selectText(t, 'hallo welt. zweiter satz.')
    t.run('changeCase', { value: 'title' })
    expect(t.editor.state.doc.textContent).toBe('Hallo Welt. Zweiter Satz.')
    t.run('changeCase', { value: 'upper' })
    expect(t.editor.state.doc.textContent).toBe('HALLO WELT. ZWEITER SATZ.')
    t.run('changeCase', { value: 'sentence' })
    expect(t.editor.state.doc.textContent).toBe('Hallo welt. Zweiter satz.')
  })

  it('format painter copies marks and paragraph format', async () => {
    const t = await setup('**Fett** und normal.\n\nZiel hier.')
    selectText(t, 'Fett')
    t.run('align', { value: 'center' })
    t.run('format.painter')
    expect(t.env.painter).toBeTruthy()
    selectText(t, 'Ziel')
    t.run('applyFormat')
    expect(t.env.painter).toBe(null)
    let bold = false
    t.editor.state.doc.descendants((n) => {
      if (n.isText && n.text === 'Ziel' && n.marks.some((m) => m.type.name === 'bold')) bold = true
    })
    expect(bold).toBe(true)
    expect(t.editor.state.doc.child(1).attrs.textAlign).toBe('center')
  })

  it('rules, page and column breaks, blank page, cover page, text box', async () => {
    const t = await setup('Eins.')
    caret(t, 'Eins.')
    t.run('horizontalRule', { variant: 'dashed' })
    expect(findNode(t, 'horizontalRule')!.node.attrs.variant).toBe('dashed')
    t.run('columnBreak')
    expect(findNode(t, 'pageBreak')!.node.attrs.kind).toBe('column')
    t.run('coverPage', { title: 'Jahresbericht', subtitle: '2026' })
    expect(t.editor.state.doc.child(1).attrs.isTitle).toBe(true)
    expect(t.editor.state.doc.child(1).textContent).toBe('Jahresbericht')
    caret(t, 'Eins.')
    t.run('textBox', { text: 'Wichtig' })
    expect(findNode(t, 'textBox')!.node.textContent).toBe('Wichtig')
  })
})

describe('references', () => {
  it('footnote and endnote go after the selection; endnotes are their own kind', async () => {
    const t = await setup()
    selectText(t, 'Erster Absatz')
    t.run('footnote', { text: 'F1' })
    t.run('endnote', { text: 'E1' })
    expect(t.editor.state.doc.textContent).toContain('Erster Absatz mit Text.')
    const notes: string[] = []
    t.editor.state.doc.descendants((n) => void (n.type.name === 'footnote' && notes.push(`${n.attrs.kind}:${n.attrs.text}`)))
    expect(notes).toEqual(['footnote:F1', 'endnote:E1'])
  })

  it('captions are numbered by kind; cross references show text, number and page', async () => {
    const t = await setup()
    caret(t, 'Ende.')
    t.run('caption', { kind: 'table', text: 'Werte' })
    t.run('caption', { kind: 'figure', text: 'Bild eins' })
    t.run('caption', { kind: 'table', text: 'Mehr Werte' })
    const labels = [...captionLabels(t.editor.state.doc).values()]
    expect(labels).toEqual(['Tabelle 1', 'Abbildung 1', 'Tabelle 2'])
    const h = bidOf(t, 'Ergebnisse')
    caret(t, 'Ende.')
    t.run('crossReference', { target: h })
    t.run('crossReference', { target: h, show: 'page' })
    const capBid = bidOf(t, 'Mehr Werte')
    t.run('crossReference', { target: capBid, show: 'number' })
    expect(crossRefText(t.editor.state.doc, h, 'text', () => null)).toBe('Ergebnisse')
    expect(crossRefText(t.editor.state.doc, h, 'page', () => 3)).toBe('3')
    expect(crossRefText(t.editor.state.doc, capBid, 'number', () => null)).toBe('Tabelle 2')
    expect(crossRefText(t.editor.state.doc, 'gibtsnicht', 'text', () => null)).toMatch(/nicht gefunden/)
    expect(() => t.run('crossReference', { target: 'xx' })).toThrow(/nicht gefunden/)
  })

  it('bookmarks, internal links and goTo', async () => {
    const t = await setup()
    selectText(t, 'Erster')
    const id = t.run('bookmark', { name: 'Start' })
    expect(refTargets(t.editor.state.doc).find((x) => x.id === id)).toMatchObject({ kind: 'bookmark', label: 'Start' })
    caret(t, 'Ende.')
    t.run('linkToTarget', { target: id, text: ' zum Start' })
    let href = ''
    t.editor.state.doc.descendants((n) => {
      const l = n.marks.find((m) => m.type.name === 'link')
      if (l) href = l.attrs.href
    })
    expect(href).toBe('#' + id)
    t.run('goTo', { target: id })
    expect(t.editor.state.selection.from).toBeLessThan(40)
  })

  it('sources, citations and the bibliography', async () => {
    const t = await setup()
    caret(t, 'Ende.')
    const id = t.run('citation', { author: 'Nielsen, Jakob', title: 'Usability Engineering', year: '1993', publisher: 'Academic Press', page: '12' })
    t.run('bibliography')
    expect(listSources(t.ydoc)).toHaveLength(1)
    expect(citationLabel(listSources(t.ydoc)[0], '12')).toBe('(Nielsen 1993, S. 12)')
    expect(findNode(t, 'citation')!.node.attrs).toMatchObject({ source: id, page: '12' })
    expect(findNode(t, 'bibliography')).toBeTruthy()
    expect(() => t.run('citation', { source: 'nope' })).toThrow(/Quelle/)
  })
})

describe('insert objects', () => {
  it('equation, date chip, mention, document chip, date text', async () => {
    const t = await setup('Text.')
    caret(t, 'Text.')
    t.run('equation', { latex: '\\frac{a}{b}' })
    t.run('dateChip', { date: '2027-01-11' })
    t.run('mention', { name: 'Jonas Keller', id: 'jonas' })
    t.run('docChip', { id: 'd1', title: 'Plan', url: 'https://x.example/d1', app: 'sheets' })
    const names: string[] = []
    t.editor.state.doc.descendants((n) => void (n.isInline && !n.isText && names.push(n.type.name)))
    expect(names).toEqual(['equation', 'dateChip', 'mention', 'docChip'])
    expect(t.editor.state.doc.textBetween(0, t.editor.state.doc.content.size, ' ', (l) => (l.type.spec as { leafText?: (n: unknown) => string }).leafText?.(l) ?? '')).toBeDefined()
    t.run('insertDate', { format: 'short' })
    expect(t.editor.state.doc.textContent).toMatch(/\d{1,2}\.\d{1,2}\.\d{4}/)
  })

  it('images: wrap, alt, width; shapes and icons become SVG images', async () => {
    const t = await setup('Text.')
    caret(t, 'Text.')
    t.run('image', { src: PNG, alt: 'Punkt' })
    const img = findNode(t, 'image')!
    t.editor.view.dispatch(t.editor.state.tr.setSelection(NodeSelection.create(t.editor.state.doc, img.pos)))
    t.run('imageWrap', { value: 'right' })
    t.run('imageAlt', { alt: 'Blauer Punkt' })
    t.run('imageWidth', { width: 120 })
    expect(findNode(t, 'image')!.node.attrs).toMatchObject({ wrap: 'right', alt: 'Blauer Punkt', width: 120 })
    t.run('align', { value: 'center' })
    expect(findNode(t, 'image')!.node.attrs.wrap).toBe('center')
    expect(() => t.run('imageWrap', { value: 'oben' })).toThrow()
    await t.run('shape', { shape: 'ellipse' })
    await t.run('icon', { name: 'star' })
    const srcs: string[] = []
    t.editor.state.doc.descendants((n) => void (n.type.name === 'image' && srcs.push(String(n.attrs.src).slice(0, 26))))
    expect(srcs.filter((x) => x.startsWith('data:image/svg+xml'))).toHaveLength(2)
  })

  it('with a blob store, image files, shapes and icons are stored as refs', async () => {
    const blobs = memoryBlobs()
    const t = await setup('Text.', { blobs })
    caret(t, 'Text.')
    await t.run('imageFile', { file: new Blob([Uint8Array.from(atob(PNG.split(',')[1]), (c) => c.charCodeAt(0))], { type: 'image/png' }) })
    await t.run('shape', { shape: 'rect' })
    const srcs: string[] = []
    t.editor.state.doc.descendants((n) => void (n.type.name === 'image' && srcs.push(n.attrs.src)))
    expect(srcs).toHaveLength(2)
    expect(srcs.every((x) => x.startsWith('office-blob:1:test-'))).toBe(true)
    expect(blobs.store.size).toBe(2)
    // Export resolves refs back to data (docx contains the PNG).
    const resolved = await resolveImages(t.editor.state.doc, blobs)
    const out: string[] = []
    resolved.descendants((n) => void (n.type.name === 'image' && out.push(n.attrs.src.slice(0, 22))))
    expect(out).toEqual(['data:image/png;base64,', 'data:image/svg+xml;bas'])
    const bytes = await exportDoc(resolved, 'docx')
    const zip = await JSZip.loadAsync(bytes)
    expect(Object.keys(zip.files).filter((f) => f.startsWith('word/media/')).length).toBeGreaterThanOrEqual(2)
  })

  it('uploadDataImages moves data URLs into the store', async () => {
    const blobs = memoryBlobs()
    const ydoc = new Y.Doc()
    const doc = seedMarkdown(ydoc, `![a](${PNG})\n\n![b](${PNG})`)
    const map = await uploadDataImages(doc, blobs)
    expect(map.size).toBe(1)
    expect([...map.values()][0]).toMatch(/^office-blob:/)
  })
})

describe('review', () => {
  it('track changes toggle, next/previous change, accept and move on', async () => {
    const t = await setup('Eins zwei drei vier.')
    t.run('trackChanges')
    expect(t.env.mode).toBe('suggest')
    selectText(t, 'zwei')
    t.editor.commands.deleteSelection()
    selectText(t, 'vier')
    t.editor.commands.insertContent('fünf')
    t.run('trackChanges')
    expect(t.env.mode).toBe('edit')
    const all = collectSuggestions(t.editor.state.doc)
    expect(all.length).toBe(3)
    t.editor.commands.setTextSelection(1)
    const first = t.run('nextChange')
    expect(first).toEqual([all[0].id])
    t.run('acceptAndNext')
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(2)
    expect(t.editor.state.doc.textContent).not.toContain('zwei')
    t.run('review.reject')
    expect(collectSuggestions(t.editor.state.doc)).toHaveLength(0)
    expect(t.editor.state.doc.textContent).toBe('Eins  drei vier.')
    expect(() => t.run('acceptAndNext')).toThrow(/Keine Änderungen/)
  })

  it('compare two versions: word diff, moved blocks by id, objects', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, MD)
    const old = new Y.Doc()
    Y.applyUpdate(old, Y.encodeStateAsUpdate(ydoc))
    const t = await makeEditor(ydoc)
    selectText(t, 'Erster Absatz mit Text.')
    t.editor.commands.insertContent('Erster Absatz mit neuem Text.')
    caret(t, 'Ende.')
    t.editor.commands.insertContent(' Neu am Ende.')
    selectText(t, 'zwei')
    t.editor.commands.deleteSelection()
    const { doc, stats } = diffDocs(versionDoc(old, schema), t.editor.state.doc)
    const s = collectSuggestions(doc)
    expect(stats.insertions).toBeGreaterThanOrEqual(2)
    expect(stats.deletions).toBeGreaterThanOrEqual(1)
    expect(s.filter((x) => x.type === 'insertion').map((x) => x.text).join('|')).toContain('neuem')
    expect(s.filter((x) => x.type === 'deletion').map((x) => x.text).join('|')).toContain('zwei')
    // Unchanged blocks stay as they are.
    expect(doc.child(0).eq(t.editor.state.doc.child(0))).toBe(true)
    // Through the command (component opens the view).
    t.run('compareVersions', { doc: Y.encodeStateAsUpdate(old), label: 'Version 1' })
    expect(t.env.compare).toBeInstanceOf(Uint8Array)
    expect(versionDoc(t.env.compare as Uint8Array, schema).textContent).toContain('Erster Absatz mit Text.')
  })

  it('protection and language are document settings', async () => {
    const t = await setup()
    t.run('protect', { value: 'comment' })
    t.run('setLanguage', { lang: 'en-GB' })
    expect(getSettings(t.ydoc)).toMatchObject({ restrict: 'comment', language: 'en-GB' })
    expect(() => t.run('protect', { value: 'alles' })).toThrow()
    expect(() => t.run('setLanguage', { lang: 'deutsch' })).toThrow()
  })

  it('view toggles and spell check are per person', async () => {
    const t = await setup()
    for (const c of ['ruler', 'navigation', 'focusMode', 'gridlines', 'darkPaper', 'showMarks', 'spellcheck']) t.run(c)
    expect(t.env.view).toEqual({ ruler: false, navigation: true, focus: true, gridlines: true, darkPaper: true, showMarks: true, spellcheck: false })
    t.run('view.ruler', { value: true })
    expect(t.env.view.ruler).toBe(true)
  })

  it('state lists the new keys; every app id of COMMANDS.md for Docs is known', async () => {
    const t = await setup()
    const ids = [
      'format.painter', 'paragraph.multilevelList', 'paragraph.showMarks', 'paragraph.shading', 'insert.shape', 'insert.icon', 'insert.textbox', 'insert.coverPage',
      'design.theme', 'design.fonts', 'design.pageColor', 'design.watermark', 'design.pageBorders', 'layout.margins', 'layout.orientation', 'layout.size', 'layout.columns',
      'layout.lineNumbers', 'layout.position', 'layout.wrap', 'references.updateToc', 'references.endnote', 'references.citation', 'references.bibliography',
      'references.caption', 'review.protect', 'review.spelling', 'view.ruler', 'view.gridlines', 'view.navigation', 'view.focus',
    ]
    for (const id of ids) {
      try {
        t.run(id, {})
      } catch (e) {
        // Allowed: a German message about missing input; not "Unbekannter Befehl".
        expect((e as Error).message).not.toMatch(/Unbekannter Befehl/)
      }
    }
    expect(documentCounts(t.editor.state.doc).words).toBeGreaterThan(5)
  })
})

describe('math', () => {
  it('LaTeX to Typst and to Unicode text', () => {
    expect(latexToTypst('\\frac{a^2}{b}')).toBe('frac(a^(2), b)')
    expect(latexToTypst('E = mc^2')).toBe('E = m c^(2)')
    expect(latexToTypst('\\sqrt[3]{x} + \\alpha \\cdot \\pi')).toBe('root(3, x) + alpha dot.op pi')
    expect(latexToTypst('\\sum_{i=1}^{n} i')).toBe('sum_(i = 1)^(n) i')
    expect(latexToTypst('\\text{Preis} \\le 10')).toBe('"Preis" <= 10')
    expect(latexToText('\\frac{a}{b} \\le \\alpha^2')).toBe('(a)/(b) ≤ α^2')
  })
})

describe('Typst and docx with the new features', () => {
  async function richDoc() {
    const t = await setup()
    selectText(t, 'Erster Absatz')
    t.run('footnote', { text: 'Fußnote eins.' })
    t.run('endnote', { text: 'Endnote eins.' })
    caret(t, 'Ende.')
    t.run('equation', { latex: '\\frac{a}{b} + \\sqrt{x}' })
    t.run('mention', { name: 'Jonas Keller' })
    t.run('dateChip', { date: '2027-01-11' })
    t.run('citation', { author: 'Müller, Hans', title: 'Ein Buch', year: '2020' })
    const h = bidOf(t, 'Ergebnisse')
    t.run('crossReference', { target: h })
    t.run('crossReference', { target: h, show: 'page' })
    t.run('caption', { kind: 'table', text: 'Werte' })
    caret(t, 'Ende.')
    t.run('bibliography')
    t.run('textBox', { text: 'Kasten' })
    selectText(t, 'eins')
    t.run('multilevelList')
    selectText(t, 'Einleitung')
    t.editor.commands.setTextSelection(1)
    t.run('tableOfContents')
    selectText(t, 'Erster Absatz')
    t.run('shading', { color: '#fef3c7' })
    t.run('firstLineIndent', { value: 1 })
    t.run('lineSpacing', { value: 1.5 })
    t.run('paragraphSpacing', { before: 6, after: 12 })
    setSettings(t.ydoc, {
      page: { size: 'Letter', orientation: 'landscape', margins: { top: 2, right: 2.5, bottom: 2, left: 2.5 }, columns: 2, columnGap: 1 },
      header: 'Kopf {title}',
      headerAlign: 'right',
      footer: 'Seite {page} von {pages}',
      firstPageDifferent: true,
      headerFirst: 'Erste Seite',
      footerFirst: '',
      watermark: { text: 'ENTWURF', color: '#a1a1aa', opacity: 0.3, layout: 'diagonal' },
      pageBorder: { style: 'single', color: '#71717a', width: 1 },
      pageColor: '#fffdf5',
      lineNumbers: true,
      theme: 'modern',
      title: 'Bericht',
    })
    return t
  }

  it('Typst source compiles (CLI) with page setup, header/footer, watermark, line numbers, notes, refs, math', async () => {
    const t = await richDoc()
    const s = getSettings(t.ydoc)
    const src = docToTypst(t.editor.state.doc, { settings: s, sources: listSources(t.ydoc), title: s.title })
    expect(src.source).toContain('paper: "us-letter"')
    expect(src.source).toContain('flipped: true')
    expect(src.source).toContain('columns: 2')
    expect(src.source).toContain('par.line(numbering')
    expect(src.source).toContain('rotate(-45deg')
    expect(src.source).toContain('#footnote[')
    expect(src.source).toContain('Endnoten')
    expect(src.source).toContain('frac(a, b)')
    expect(src.source).toContain('Literaturverzeichnis')
    const dir = mkdtempSync(join(OUT, 'typ-'))
    writeFileSync(join(dir, 'main.typ'), src.source)
    execFileSync('typst', ['compile', '--font-path', resolve(__dirname, '../src/fonts'), join(dir, 'main.typ'), join(dir, 'main.pdf')], { stdio: 'pipe' })
    const info = execFileSync('pdfinfo', [join(dir, 'main.pdf')]).toString()
    expect(info).toMatch(/Page size:\s+792 x 612/)
    const text = execFileSync('pdftotext', [join(dir, 'main.pdf'), '-']).toString().replace(/\s+/g, ' ')
    expect(text).toContain('Erste Seite')
    expect(text).toContain('Ergebnisse')
    expect(text).toContain('Tabelle 1')
    expect(text).toMatch(/\(Müller[^)]*2020\)/)
  })

  it('docx: page setup, columns, line numbers, borders, colour, watermark, first page, endnotes, TOC field, bookmarks', async () => {
    const t = await richDoc()
    const s = getSettings(t.ydoc)
    const bytes = await exportDoc(t.editor.state.doc, 'docx', { settings: s, sources: listSources(t.ydoc), title: s.title, header: s.header, footer: s.footer, pageOf: () => 1 })
    writeFileSync(join(OUT, 'rich.docx'), bytes)
    const zip = await JSZip.loadAsync(bytes)
    const xml = await zip.file('word/document.xml')!.async('string')
    expect(xml).toMatch(/<w:pgSz[^>]*w:orient="landscape"/)
    expect(xml).toMatch(/<w:cols[^>]*w:num="2"/)
    expect(xml).toMatch(/<w:lnNumType/)
    expect(xml).toMatch(/<w:pgBorders/)
    expect(xml).toContain('<w:titlePg')
    expect(xml).toMatch(/TOC [^<]*\\o &quot;1-3&quot;/)
    expect(xml).toContain('<w:bookmarkStart')
    expect(xml).toContain('PAGEREF')
    expect(xml).toContain('<m:oMath')
    expect(xml).toMatch(/<w:shd [^>]*w:fill="FEF3C7"/)
    expect(xml).toMatch(/<w:ind [^>]*w:firstLine="56[67]"/)
    expect(await zip.file('word/endnotes.xml')?.async('string')).toContain('Endnote eins.')
    expect(await zip.file('word/settings.xml')?.async('string')).toBeTruthy()
    const headers = await Promise.all(Object.keys(zip.files).filter((f) => /word\/header\d+\.xml/.test(f)).map((f) => zip.file(f)!.async('string')))
    expect(headers.join('')).toContain('ENTWURF')
    expect(headers.join('')).toContain('Erste Seite')
    // LibreOffice opens it, landscape Letter.
    const profile = mkdtempSync(join(OUT, 'lo-'))
    execFileSync('soffice', [`-env:UserInstallation=file://${profile}`, '--headless', '--norestore', '--convert-to', 'pdf', '--outdir', OUT, join(OUT, 'rich.docx')], { stdio: 'pipe', timeout: 120_000 })
    const info = execFileSync('pdfinfo', [join(OUT, 'rich.pdf')]).toString()
    expect(info).toMatch(/Page size:\s+792 x 612/)
  }, 180_000)

  it('docx round trip: tracked changes, header/footer, page setup, indents and spacing come back', async () => {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, 'Der Preis ist hoch.\n\nZweiter Absatz.')
    const t = await makeEditor(ydoc, ANNA, 'suggest')
    caret(t, 'Preis')
    t.editor.commands.insertContent(' sehr')
    selectText(t, 'hoch')
    t.editor.commands.deleteSelection()
    t.run('setMode', { mode: 'edit' })
    selectText(t, 'Zweiter')
    t.run('indentLeft', { value: 2.5 })
    t.run('firstLineIndent', { value: -0.5 })
    t.run('paragraphSpacing', { before: 6, after: 18 })
    t.run('lineSpacing', { value: 1.5 })
    setSettings(ydoc, { page: { size: 'A5', orientation: 'landscape', margins: { top: 1.5, right: 2, bottom: 1.5, left: 2 }, columns: 1, columnGap: 1.25 }, header: 'Kopfzeile', headerAlign: 'right', footer: 'Seite {page} von {pages}', firstPageDifferent: true, headerFirst: 'Deckblatt' })
    const s = getSettings(ydoc)
    const bytes = await exportDoc(t.editor.state.doc, 'docx', { settings: s, header: s.header, footer: s.footer })
    const res = await importDoc(bytes, 'docx', schema)
    const sug = collectSuggestions(res.doc)
    expect(sug.find((x) => x.type === 'insertion')).toMatchObject({ text: ' sehr', author: 'Anna Berg' })
    expect(sug.find((x) => x.type === 'deletion')).toMatchObject({ text: 'hoch', author: 'Anna Berg' })
    expect(res.settings!.page).toMatchObject({ size: 'A5', orientation: 'landscape', margins: { top: 1.5, left: 2 } })
    expect(res.settings).toMatchObject({ header: 'Kopfzeile', headerAlign: 'right', footer: 'Seite {page} von {pages}', firstPageDifferent: true, headerFirst: 'Deckblatt' })
    let p2: import('@tiptap/pm/model').Node | null = null
    res.doc.forEach((n) => void (n.textContent === 'Zweiter Absatz.' && (p2 = n)))
    expect(p2!.attrs).toMatchObject({ indent: 2, firstLine: expect.closeTo(-14.2, 0), spaceBefore: 6, spaceAfter: 18, lineHeight: 1.5 })
  })
})

describe('AI toolset (round 2)', () => {
  function ts(md = MD, suggest = false) {
    const ydoc = new Y.Doc()
    seedMarkdown(ydoc, md)
    const toolset = createDocsToolset({ doc: ydoc, schema, asSuggestion: () => suggest })
    const id = (text: string) => /^\s*\[(\w+)\]/.exec(toolset.readView().split('\n').find((l) => l.includes(text))!)![1]
    return { ydoc, toolset, id }
  }

  it('doc_outline lists title and headings with ids and the page setup', async () => {
    const { toolset } = ts('# Titel\n\n## Eins\n\n### Eins a\n\n## Zwei')
    const r = await toolset.execute('doc_outline', {})
    expect(r.ok).toBe(true)
    expect(r.result).toMatch(/Seite: A4, hoch, 1 Spalte/)
    expect(r.result).toMatch(/\[b\w+\] H2 Eins/)
    expect(r.result).toMatch(/ {2}\[b\w+\] H3 Eins a/)
    expect(toolset.tools.find((x) => x.name === 'doc_outline')!.readOnly).toBe(true)
  })

  it('doc_set_style on a range, also as suggestion, and on list items', async () => {
    const { ydoc, toolset, id } = ts('Eins\n\nZwei\n\nDrei\n\n- Punkt')
    const r = await toolset.execute('doc_set_style', { ids: `${id('Eins')}-${id('Zwei')}`, style: 'heading2' })
    expect(r.ok).toBe(true)
    const d = readDoc(ydoc, schema)
    expect([d.child(0).type.name, d.child(0).attrs.level, d.child(1).attrs.level]).toEqual(['heading', 2, 2])
    expect((await toolset.execute('doc_set_style', { ids: [id('Drei')], style: 'subtitle' })).ok).toBe(true)
    expect(readDoc(ydoc, schema).child(2).attrs.subtitle).toBe(true)
    expect((await toolset.execute('doc_set_style', { ids: id('Punkt'), style: 'heading3' })).result).toMatch(/Listenpunkt/)
    expect((await toolset.execute('doc_set_style', { ids: 'bnope', style: 'heading2' })).ok).toBe(false)
    expect((await toolset.execute('doc_set_style', { ids: id('Drei'), style: 'fett' })).ok).toBe(false)
    const s = ts('Eins', true)
    const r2 = await s.toolset.execute('doc_set_style', { ids: s.id('Eins'), style: 'title' })
    expect(r2.change?.suggestionId).toBeTruthy()
    expect(collectSuggestions(readDoc(s.ydoc, schema))[0]).toMatchObject({ type: 'format', kind: 'ai', detail: 'Titel' })
  })

  it('doc_insert_image from a blob ref, with caption', async () => {
    const { ydoc, toolset, id } = ts()
    const r = await toolset.execute('doc_insert_image', { after: id('Erster Absatz'), ref: 'office-blob:1:abc', alt: 'Diagramm', width: 300, wrap: 'center', caption: 'Umsatz' })
    expect(r.ok).toBe(true)
    let img: Record<string, unknown> | null = null
    readDoc(ydoc, schema).descendants((n) => void (n.type.name === 'image' && (img = n.attrs)))
    expect(img).toMatchObject({ src: 'office-blob:1:abc', alt: 'Diagramm', width: 300, wrap: 'center' })
    expect([...captionLabels(readDoc(ydoc, schema)).values()]).toEqual(['Abbildung 1'])
    expect((await toolset.execute('doc_insert_image', { after: 'end', ref: '' })).ok).toBe(false)
    expect((await toolset.execute('doc_insert_image', { after: 'end', ref: 'x', wrap: 'oben' })).ok).toBe(false)
    const noAlt = await toolset.execute('doc_insert_image', { after: 'end', ref: 'office-blob:1:x' })
    expect(noAlt.result).toMatch(/Alternativtext fehlt/)
  })

  it('doc_page_setup shows and changes the page, with AI origin', async () => {
    const { ydoc, toolset } = ts()
    const origins: unknown[] = []
    ydoc.on('afterTransaction', (tr: Y.Transaction) => tr.changed.size && origins.push(tr.origin))
    expect((await toolset.execute('doc_page_setup', {})).result).toMatch(/Format A4, Hochformat/)
    const r = await toolset.execute('doc_page_setup', { size: 'Letter', orientation: 'landscape', margins: 'narrow', columns: 2 }, { runId: 'r1', toolCallId: 'c1' })
    expect(r.ok).toBe(true)
    expect(getSettings(ydoc).page).toMatchObject({ size: 'Letter', orientation: 'landscape', columns: 2, margins: { top: 1.27 } })
    expect(origins.at(-1)).toMatchObject({ kind: 'ai', toolCall: 'c1', run: 'r1' })
    expect((await toolset.execute('doc_page_setup', { size: 'B5' })).ok).toBe(false)
    expect((await toolset.execute('doc_page_setup', { margins: 'riesig' })).ok).toBe(false)
  })

  it('doc_render without a view: Typst page image of the print layout', async () => {
    useNodeTypst()
    const { toolset } = ts()
    const r = await toolset.execute('doc_render', { page: 1, print: true })
    expect(r.ok).toBe(true)
    expect(r.image).toMatch(/^data:image\/svg\+xml;base64,/)
  }, 60_000)
})

describe('settings round trip through Y', () => {
  it('object settings survive Yjs updates', async () => {
    const a = new Y.Doc()
    const patch: Partial<DocSettings> = { page: normalizePage({ size: 'Legal', columns: 3 }), watermark: { text: 'X', color: '#000000', opacity: 0.5, layout: 'diagonal' } }
    setSettings(a, patch)
    const b = new Y.Doc()
    Y.applyUpdate(b, Y.encodeStateAsUpdate(a))
    expect(getSettings(b)).toMatchObject(patch)
    await tick(1)
  })
})
