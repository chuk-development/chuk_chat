import { beforeAll, describe, expect, it } from 'vitest'
import { execFileSync } from 'node:child_process'
import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { EditorState } from '@tiptap/pm/state'
import type { Node as PMNode } from '@tiptap/pm/model'
import { createPandocInstance } from 'pandoc-wasm/core'
import { docToMarkdown, markdownToDoc } from '../src/convert/markdown'
import { docToHtml, docToText, htmlStringToDoc, textToDoc } from '../src/convert/html'
import { docToDocx } from '../src/convert/docx-export'
import { docxToDoc } from '../src/convert/docx-import'
import { docToTypst, escapeTypst } from '../src/convert/typst'
import { compileTypstPdf, pdfPageCount, setTypstEnv } from '../src/convert/pdf'
import { exportDoc, importDoc } from '../src/convert'
import { setPandocLoader } from '../src/convert/odt'
import { collectSuggestions } from '../src/extensions/suggestions'
import { ensureBlockIds } from '../src/extensions/blockIds'
import { schema } from './helpers'

const here = dirname(fileURLToPath(import.meta.url))
const FIX = join(here, 'fixtures')
const OUT = resolve(here, '../../../../_scratch/office/docs/export')
const FONTS = resolve(here, '../src/fonts')
mkdirSync(OUT, { recursive: true })

const PNG =
  'data:image/png;base64,' +
  readFileSync(join(FIX, 'blue.png')).toString('base64')

const RICH_MD = `# Bericht

Ein Absatz mit **fett**, *kursiv*, <u>unterstrichen</u>, ~~durch~~ und [Link](https://example.org).

## Liste

- eins
- zwei
  - zwei a
- drei

1. erstens
2. zweitens

- [ ] offen
- [x] erledigt

> Ein Zitat.

\`\`\`js
const x = 1
\`\`\`

| Name | Wert |
|---|---|
| Alpha | 1 |
| Beta | 2 |

Fußnote hier^[Die Quelle.].

---

<!-- pagebreak -->

## Zweite Seite

![Blau](${PNG})
`

function md(s: string) {
  let st = EditorState.create({ schema, doc: markdownToDoc(s, schema) })
  const tr = ensureBlockIds(st)
  if (tr) st = st.apply(tr)
  return st.doc
}

function types(doc: PMNode) {
  const out = new Set<string>()
  doc.descendants((n) => {
    out.add(n.type.name)
    for (const m of n.marks) out.add('mark:' + m.type.name)
  })
  return out
}

function find(doc: PMNode, text: string) {
  let hit: { node: PMNode; parent: PMNode } | null = null
  doc.descendants((n, _p, parent) => {
    if (!hit && n.isText && n.text?.includes(text)) hit = { node: n, parent: parent! }
  })
  return hit as { node: PMNode; parent: PMNode } | null
}

function hasMark(doc: PMNode, text: string, mark: string, attrs?: Record<string, unknown>) {
  const h = find(doc, text)
  const m = h?.node.marks.find((x) => x.type.name === mark)
  if (!m) return false
  return !attrs || Object.entries(attrs).every(([k, v]) => m.attrs[k] === v)
}

describe('Markdown', () => {
  it('round trip keeps structure and marks', () => {
    const doc = md(RICH_MD)
    const back = docToMarkdown(doc)
    expect(back).toContain('# Bericht')
    expect(back).toContain('**fett**')
    expect(back).toContain('*kursiv*')
    expect(back).toContain('<u>unterstrichen</u>')
    expect(back).toContain('~~durch~~')
    expect(back).toContain('[Link](https://example.org)')
    expect(back).toContain('  - zwei a')
    expect(back).toContain('1. erstens')
    expect(back).toContain('- [x] erledigt')
    expect(back).toContain('> Ein Zitat.')
    expect(back).toContain('```js\nconst x = 1\n```')
    expect(back).toContain('| Alpha | 1 |')
    expect(back).toContain('[^1]')
    expect(back).toContain('[^1]: Die Quelle.')
    expect(back).toContain('<!-- pagebreak -->')
    const again = md(back)
    expect([...types(again)].sort()).toEqual([...types(doc)].sort())
    expect(again.textContent).toBe(doc.textContent)
  })
})

describe('HTML and text', () => {
  it('HTML round trip', () => {
    const doc = md(RICH_MD)
    const html = docToHtml(doc, 'Bericht')
    expect(html).toMatch(/^<!doctype html>/)
    expect(html).toContain('<ol class="footnotes"><li>Die Quelle.</li></ol>')
    const back = htmlStringToDoc(html, schema)
    for (const t of ['heading', 'bulletList', 'orderedList', 'taskList', 'table', 'image', 'footnote', 'pageBreak', 'blockquote', 'codeBlock', 'mark:bold', 'mark:link']) {
      expect(types(back), t).toContain(t)
    }
    expect(back.textContent).toBe(doc.textContent)
  })

  it('plain text export and import', () => {
    const doc = md(RICH_MD)
    const txt = docToText(doc)
    expect(txt).toContain('• eins\n• zwei\n  • zwei a')
    expect(txt).toContain('1. erstens')
    expect(txt).toContain('[x] erledigt')
    expect(txt).toContain('Alpha\t1')
    const back = textToDoc('Zeile eins\nZeile zwei\n\n\nDrei', schema)
    expect(back.childCount).toBe(4)
    expect(back.textContent).toBe('Zeile einsZeile zweiDrei')
  })
})

async function roundTripDocx(doc: PMNode, comments: NonNullable<Parameters<typeof docToDocx>[1]>['comments'] = []) {
  const bytes = await docToDocx(doc, { comments, header: 'Kopf', footer: 'Seite {page} von {pages}', title: 'Test' })
  return { bytes, back: await docxToDoc(bytes, schema) }
}

describe('docx', () => {
  it('export -> import keeps headings, lists, tables, images, marks, footnotes, page breaks', async () => {
    const doc = md(RICH_MD + '\nZentriert\n')
    // Formatting Markdown cannot express.
    let st = EditorState.create({ schema, doc })
    const tr = st.tr
    const hit = (t: string) => {
      let r = { from: 0, to: 0 }
      st.doc.descendants((n, p) => {
        if (n.isText && n.text?.includes(t) && !r.to) {
          const i = n.text.indexOf(t)
          r = { from: p + i, to: p + i + t.length }
        }
      })
      return r
    }
    const k = hit('kursiv')
    tr.addMark(k.from, k.to, schema.marks.textStyle.create({ color: '#dc2626', fontSize: '16pt' }))
    const f = hit('fett')
    tr.addMark(f.from, f.to, schema.marks.highlight.create({ color: '#ffff00' }))
    const z = hit('Zentriert')
    const $z = tr.doc.resolve(z.from)
    tr.setNodeMarkup($z.before(), undefined, { ...$z.parent.attrs, textAlign: 'center' })
    st = st.apply(tr)
    const { bytes, back } = await roundTripDocx(st.doc)
    writeFileSync(join(OUT, 'roundtrip.docx'), bytes)
    const ty = types(back.doc)
    for (const t of ['heading', 'bulletList', 'orderedList', 'table', 'tableHeader', 'image', 'footnote', 'pageBreak', 'blockquote', 'codeBlock', 'horizontalRule', 'mark:bold', 'mark:italic', 'mark:underline', 'mark:strike', 'mark:link', 'mark:textStyle', 'mark:highlight']) {
      expect(ty, t).toContain(t)
    }
    expect(hasMark(back.doc, 'kursiv', 'textStyle', { color: '#dc2626', fontSize: '16pt' })).toBe(true)
    expect(hasMark(back.doc, 'fett', 'highlight', { color: '#ffff00' })).toBe(true)
    expect(find(back.doc, 'Zentriert')!.parent.attrs.textAlign).toBe('center')
    // Nested list survives.
    expect(docToMarkdown(back.doc)).toContain('  - zwei a')
    let fn = ''
    back.doc.descendants((n) => void (n.type.name === 'footnote' && (fn = n.attrs.text)))
    expect(fn).toBe('Die Quelle.')
    expect(back.doc.textContent).toContain('Zweite Seite')
  })

  it('merged cells, sub- and superscript survive the round trip', async () => {
    const doc = htmlStringToDoc(
      '<p>H<sub>2</sub>O und m<sup>2</sup></p><table><tr><th colspan="2">Kopf</th></tr><tr><td rowspan="2">A</td><td>B</td></tr><tr><td>C</td></tr></table>',
      schema,
    )
    const { back } = await roundTripDocx(doc)
    expect(hasMark(back.doc, '2', 'subscript')).toBe(true)
    let sup = false
    back.doc.descendants((n) => void (n.isText && n.text === '2' && n.marks.some((m) => m.type.name === 'superscript') && (sup = true)))
    expect(sup).toBe(true)
    const spans: string[] = []
    back.doc.descendants((n) => void ((n.attrs.colspan > 1 || n.attrs.rowspan > 1) && spans.push(`${n.textContent}:${n.attrs.colspan}x${n.attrs.rowspan}`)))
    expect(spans).toEqual(['Kopf:2x1', 'A:1x2'])
  })

  it('comments with replies and resolved state survive the round trip', async () => {
    const doc = md('Der Preis ist zu hoch.\n\nZweiter Absatz.')
    let from = 0
    doc.descendants((n, p) => void (n.isText && n.text?.includes('Preis') && (from = p + n.text.indexOf('Preis'))))
    const comments = [
      { id: 'c1', author: 'Anna Berg', date: Date.parse('2026-12-20T10:00:00Z'), text: 'Rabatt prüfen?', from, to: from + 5, resolved: false, replies: [{ author: 'Jonas Keller', date: Date.parse('2026-12-20T11:00:00Z'), text: 'Mache ich.' }] },
      { id: 'c2', author: 'KI', date: Date.now(), text: 'Erledigt.', from: from + 10, to: from + 13, resolved: true, replies: [] },
    ]
    const { back } = await roundTripDocx(doc, comments)
    expect(back.comments).toHaveLength(2)
    const [a, b] = back.comments
    expect(a).toMatchObject({ author: 'Anna Berg', text: 'Rabatt prüfen?', resolved: false, replies: [{ author: 'Jonas Keller', text: 'Mache ich.' }] })
    expect(back.doc.textBetween(a.from, a.to)).toBe('Preis')
    expect(b.resolved).toBe(true)
  })

  it('suggestions become tracked changes (w:ins / w:del)', async () => {
    const doc = md('Alt neu.')
    const st = EditorState.create({ schema, doc })
    const tr = st.tr
    const attrs = { id: 's1', authorId: 'ai', author: 'KI', color: null, time: Date.now(), kind: 'ai' }
    tr.addMark(1, 4, schema.marks.deletion.create(attrs))
    tr.addMark(5, 8, schema.marks.insertion.create({ ...attrs, id: 's2' }))
    const bytes = await docToDocx(st.apply(tr).doc)
    const JSZip = (await import('jszip')).default
    const xml = await (await JSZip.loadAsync(bytes)).file('word/document.xml')!.async('string')
    expect(xml).toMatch(/<w:del [^>]*w:author="KI"/)
    expect(xml).toMatch(/<w:ins [^>]*w:author="KI"/)
    expect(xml).toContain('<w:delText')
  })

  it('imports the python-docx fixture (Word-style file)', async () => {
    const r = await docxToDoc(readFileSync(join(FIX, 'pydocx_full.docx')), schema)
    const d = r.doc
    const mdv = docToMarkdown(d)
    expect(mdv).toContain('# Projektbericht 2027')
    let title = false
    d.forEach((n) => void (n.type.name === 'heading' && n.attrs.isTitle && (title = true)))
    expect(title).toBe(true)
    expect(mdv).toMatch(/^# 1\. Einleitung$/m)
    expect(mdv).toMatch(/^## 2\. Aufgaben$/m)
    expect(mdv).toMatch(/^### 3\. Ablauf$/m)
    expect(hasMark(d, 'fetten', 'bold')).toBe(true)
    expect(hasMark(d, 'kursiven', 'italic')).toBe(true)
    expect(hasMark(d, 'unterstrichenen', 'underline')).toBe(true)
    expect(hasMark(d, 'Rot markiert', 'textStyle', { color: '#dc2626' })).toBe(true)
    expect(hasMark(d, 'gelb hinterlegt', 'highlight', { color: '#ffff00' })).toBe(true)
    expect(hasMark(d, 'example.org', 'link', { href: 'https://example.org/bericht' })).toBe(true)
    expect(hasMark(d, 'Großer Text', 'textStyle', { fontSize: '16pt' })).toBe(true)
    expect(find(d, 'zentriert')!.parent.attrs.textAlign).toBe('center')
    expect(mdv).toContain('- Konzept schreiben')
    expect(mdv).toContain('1. Start')
    expect(mdv).toContain('| Posten | Tage | Preis |')
    let img: PMNode | null = null
    d.descendants((n) => void (n.type.name === 'image' && (img = n)))
    expect(img!.attrs.src).toMatch(/^data:image\/png;base64,/)
    expect(Math.round(img!.attrs.width)).toBe(151) // 4 cm
    expect(mdv).toContain('> Ein Zitat aus dem Vertrag.')
    expect(r.comments).toHaveLength(1)
    expect(r.comments[0]).toMatchObject({ author: 'Anna Berg', text: 'Bitte prüfen.' })
    expect(d.textBetween(r.comments[0].from, r.comments[0].to)).toBe('Dieser Satz hat einen Kommentar.')
    expect(types(d)).toContain('pageBreak')
    // The break comes before "4. Anhang".
    const names: string[] = []
    d.forEach((n) => void names.push(n.type.name === 'heading' ? 'h:' + n.textContent : n.type.name))
    expect(names.indexOf('pageBreak')).toBeLessThan(names.indexOf('h:4. Anhang'))
    expect(d.textContent).not.toContain('⟦')
  })

  it('imports the LibreOffice docx from HTML', async () => {
    const r = await docxToDoc(readFileSync(join(FIX, 'lo_from_html.docx')), schema)
    const mdv = docToMarkdown(r.doc)
    expect(mdv).toContain('# Handbuch')
    expect(mdv).toContain('## Liste')
    expect(hasMark(r.doc, 'fett', 'bold')).toBe(true)
    expect(hasMark(r.doc, 'kursiv', 'italic')).toBe(true)
    expect(hasMark(r.doc, 'Link', 'link', { href: 'https://example.org/handbuch' })).toBe(true)
    expect(mdv).toContain('- Erster Punkt')
    expect(mdv).toContain('  - Unterpunkt')
    expect(mdv).toContain('1. Schritt eins')
    expect(mdv).toContain('| Name | Wert |')
    expect(types(r.doc)).toContain('image')
    expect(find(r.doc, 'Rechtsbündig')!.parent.attrs.textAlign).toBe('right')
  })

  it('imports the LibreOffice docx with footnote, comment and page break', async () => {
    const r = await docxToDoc(readFileSync(join(FIX, 'lo_notes.docx')), schema)
    let fn = ''
    r.doc.descendants((n) => void (n.type.name === 'footnote' && (fn = n.attrs.text)))
    expect(fn).toBe('Die Quelle ist das Archiv.')
    expect(r.comments).toHaveLength(1)
    expect(r.comments[0]).toMatchObject({ author: 'Jonas Keller', text: 'Ist das richtig?' })
    expect(r.doc.textBetween(r.comments[0].from, r.comments[0].to)).toBe('Kommentierter Text')
    expect(types(r.doc)).toContain('pageBreak')
  })
})

describe('LibreOffice opens our docx (Word-compatible output)', () => {
  it('converts our export to PDF without error', async () => {
    const doc = md(RICH_MD + '\n<!-- pagebreak -->\n\n## Dritte Seite\n\nEnde.')
    let from = 0
    doc.descendants((n, p) => void (n.isText && n.text?.includes('fett') && (from = p)))
    const bytes = await docToDocx(doc, {
      header: 'Bericht 2027',
      comments: [{ id: 'c', author: 'Anna Berg', date: Date.now(), text: 'Prüfen', from, to: from + 4, resolved: false, replies: [{ author: 'Jonas Keller', date: Date.now(), text: 'Ok' }] }],
    })
    const file = join(OUT, 'export_check.docx')
    writeFileSync(file, bytes)
    const profile = resolve(OUT, '../lo-profile')
    execFileSync('soffice', [`-env:UserInstallation=file://${profile}`, '--headless', '--norestore', '--convert-to', 'pdf', '--outdir', OUT, file], {
      env: { ...process.env, WAYLAND_DISPLAY: '' },
      stdio: 'pipe',
      timeout: 120_000,
    })
    const pdf = join(OUT, 'export_check.pdf')
    expect(existsSync(pdf)).toBe(true)
    const info = execFileSync('pdfinfo', [pdf]).toString()
    expect(Number(/Pages:\s+(\d+)/.exec(info)![1])).toBe(3)
    execFileSync('pdftoppm', ['-png', '-r', '60', pdf, join(OUT, 'export_check')])
  }, 180_000)
})

describe('Typst and PDF', () => {
  it('escapes markup symbols', () => {
    expect(escapeTypst('#1 *a* _b_ $5 @x [y] <z> - = + / "q" 1.')).toBe('\\#1 \\*a\\* \\_b\\_ \\$5 \\@x \\[y\\] \\<z\\> \\- \\= \\+ \\/ \\"q\\" 1\\.')
  })

  it('Typst source compiles (typst CLI) with the right page count', () => {
    const doc = md(RICH_MD + '\n<!-- pagebreak -->\n\n## Dritte Seite\n\n[TOC]\n')
    const src = docToTypst(doc, { header: 'Kopf #1', footer: 'Seite {page} von {pages}', title: 'Test' })
    expect(src.source).toContain('#pagebreak()')
    expect(src.source).toContain('#outline(')
    expect(Object.keys(src.files)).toEqual(['img-1.png'])
    const dir = join(OUT, 'typst')
    mkdirSync(dir, { recursive: true })
    writeFileSync(join(dir, 'main.typ'), src.source)
    for (const [n, b] of Object.entries(src.files)) writeFileSync(join(dir, n), b)
    execFileSync('typst', ['compile', '--font-path', FONTS, join(dir, 'main.typ'), join(dir, 'main.pdf')], { stdio: 'pipe' })
    const info = execFileSync('pdfinfo', [join(dir, 'main.pdf')]).toString()
    expect(Number(/Pages:\s+(\d+)/.exec(info)![1])).toBe(3)
    const text = execFileSync('pdftotext', [join(dir, 'main.pdf'), '-']).toString()
    expect(text).toContain('Seite 1 von 3')
    expect(text).toContain('Kopf #1')
    expect(text).toContain('Die Quelle.')
  })

  describe('typst.ts (WASM) in Node', () => {
    beforeAll(() => {
      const wasm = readFileSync(resolve(here, '../node_modules/@myriaddreamin/typst-ts-web-compiler/pkg/typst_ts_web_compiler_bg.wasm'))
      const fonts = ['Geist-Regular', 'Geist-Italic', 'Geist-SemiBold', 'Geist-Bold', 'Geist-BoldItalic', 'GeistMono-Regular'].map((f) => new Uint8Array(readFileSync(join(FONTS, f + '.ttf'))))
      setTypstEnv({ wasm: async () => new Uint8Array(wasm), fonts: async () => fonts })
    })
    it('compiles to a valid PDF with the right page count', async () => {
      const doc = md('# Eins\n\nText.\n\n<!-- pagebreak -->\n\n# Zwei\n\n<!-- pagebreak -->\n\n# Drei')
      const pdf = await compileTypstPdf(docToTypst(doc))
      expect(new TextDecoder().decode(pdf.slice(0, 5))).toBe('%PDF-')
      writeFileSync(join(OUT, 'typst_wasm.pdf'), pdf)
      expect(pdfPageCount(pdf)).toBe(3)
      const info = execFileSync('pdfinfo', [join(OUT, 'typst_wasm.pdf')]).toString()
      expect(Number(/Pages:\s+(\d+)/.exec(info)![1])).toBe(3)
    }, 120_000)
  })
})

describe('odt (pandoc-wasm)', () => {
  beforeAll(() => {
    const wasm = readFileSync(resolve(here, '../node_modules/pandoc-wasm/src/pandoc.wasm'))
    setPandocLoader(async () => (await createPandocInstance(wasm)) as never)
  })

  it('exports odt and imports it back', async () => {
    const doc = md('# Titel\n\nAbsatz mit **fett**.\n\n- a\n- b\n\n| x | y |\n|---|---|\n| 1 | 2 |\n')
    const odt = await exportDoc(doc, 'odt')
    expect(new TextDecoder().decode(odt.slice(30, 38))).toBe('mimetype')
    writeFileSync(join(OUT, 'export.odt'), odt)
    const back = await importDoc(odt, 'odt', schema)
    const mdv = docToMarkdown(back.doc)
    expect(mdv).toContain('# Titel')
    expect(mdv).toContain('**fett**')
    expect(mdv).toContain('- a')
    // Table cells survive (pandoc may add bold to the cells).
    expect(types(back.doc)).toContain('table')
    expect(mdv).toMatch(/\|\s*(\*\*)?x(\*\*)?\s*\|/)
    expect(mdv).toMatch(/\|\s*(\*\*)?1(\*\*)?\s*\|\s*(\*\*)?2(\*\*)?\s*\|/)
    // The odt itself has the full table.
    const JSZip = (await import('jszip')).default
    const content = await (await JSZip.loadAsync(odt)).file('content.xml')!.async('string')
    expect(content).toContain('<table:table ')
    expect(content).toContain('>x<')
  }, 120_000)

  it('imports the LibreOffice odt fixture (footnote, heading)', async () => {
    const r = await importDoc(readFileSync(join(FIX, 'lo_notes.odt')), 'odt', schema)
    const mdv = docToMarkdown(r.doc)
    expect(mdv).toContain('# Notizen')
    expect(mdv).toContain('Die Quelle ist das Archiv.')
  }, 120_000)
})

describe('suggestion marks in exports', () => {
  it('Markdown shows CriticMarkup, import drops deletions', () => {
    const doc = md('A B')
    const st = EditorState.create({ schema, doc })
    const tr = st.tr.addMark(1, 2, schema.marks.deletion.create({ id: 'x' }))
    const d2 = st.apply(tr).doc
    expect(collectSuggestions(d2)).toHaveLength(1)
    const m = docToMarkdown(d2)
    expect(m).toContain('{--A--}')
    expect(md(m).textContent.trim()).toBe('B')
  })
})
