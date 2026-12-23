import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { deltaToParagraphs, formatAll, formatParagraphs, paragraphsToDelta, paragraphsToHtml, setYText, textToParagraphs, yTextToParagraphs } from '../src/model/richtext'
import type { Paragraph } from '../src/model/schema'

describe('rich text', () => {
  const paras: Paragraph[] = [
    { runs: [{ text: 'Fett', bold: true }, { text: ' und ' }, { text: 'rot', color: '#ff0000', size: 30 }], align: 'center' },
    { runs: [{ text: 'Punkt' }], list: 'bullet', indent: 1 },
    { runs: [] },
  ]

  it('delta round trip', () => {
    const d = paragraphsToDelta(paras)
    expect(d[d.length - 1]).toEqual({ insert: '\n' })
    expect(deltaToParagraphs(d)).toEqual(paras)
  })

  it('Y.Text round trip and formatting', () => {
    const doc = new Y.Doc()
    const t = doc.getText('t')
    setYText(t, paras)
    expect(yTextToParagraphs(t)).toEqual(paras)
    formatAll(t, 'italic', true)
    expect(yTextToParagraphs(t)[0].runs.every((r) => r.italic)).toBe(true)
    formatParagraphs(t, 'align', 'right')
    expect(yTextToParagraphs(t).every((p) => p.align === 'right')).toBe(true)
  })

  it('plain text with list markers', () => {
    const p = textToParagraphs('Titel\n- a\n  - b\n1. c')
    expect(p.map((x) => x.list)).toEqual([undefined, 'bullet', 'bullet', 'ordered'])
    expect(p[2].indent).toBe(1)
    expect(p[3].runs[0].text).toBe('c')
  })

  it('HTML in Quill structure, escaped', () => {
    const html = paragraphsToHtml([...paras, { runs: [{ text: '<b>&' }] }])
    expect(html).toContain('<p class="ql-align-center"><strong>Fett</strong> und <span style="color: #ff0000; font-size: 30px">rot</span></p>')
    expect(html).toContain('<ol><li data-list="bullet" class="ql-indent-1"><span class="ql-ui" contenteditable="false"></span>Punkt</li></ol>')
    expect(html).toContain('<p><br></p>')
    expect(html).toContain('&lt;b&gt;&amp;')
  })
})
