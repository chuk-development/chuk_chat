import { SlidesModel } from '../src/model/deck'
import { textToParagraphs } from '../src/model/richtext'
import type { Paragraph } from '../src/model/schema'

/* The "Roadmap 2027" deck of the mockup (office/mockup/web/.../slides-content.tsx), built with the model API. */

const p = (t: string, extra: Partial<Paragraph> = {}): Paragraph[] => textToParagraphs(t).map((x) => ({ ...x, ...extra }))

export function seedRoadmap(model: SlidesModel) {
  model.transact(() => {
    model.init({ firstSlide: false })
    const W = 960

    // 1 Cover
    let s = model.addSlide('leer')
    model.addElement(s, { type: 'shape', shape: 'rect', x: 76, y: 76, w: 56, h: 6, rot: 0, fill: '$accent' })
    model.addElement(s, { type: 'text', x: 66, y: 186, w: 640, h: 84, rot: 0, fontSize: 64, bold: true, fontFamily: '$heading', paragraphs: p('Roadmap 2027'), padding: 6, lineHeight: 1.05 })
    model.addElement(s, { type: 'text', x: 70, y: 284, w: 600, h: 40, rot: 0, fontSize: 24, color: '$muted', paragraphs: p('Was wir im nächsten Jahr bauen') })
    model.addElement(s, { type: 'text', x: 70, y: 458, w: 600, h: 30, rot: 0, fontSize: 15, color: '$muted', paragraphs: p('Chuk Development · Dezember 2026') })
    model.addElement(s, { type: 'shape', shape: 'ellipse', x: W - 300, y: 120, w: 420, h: 420, rot: 0, fill: null, stroke: '#e4e4e7', strokeWidth: 2 })
    model.addElement(s, { type: 'shape', shape: 'ellipse', x: W - 88, y: 300, w: 28, h: 28, rot: 0, fill: '$accent' })
    model.setNotes(s, 'Begrüßung. Kurz sagen, worum es geht.')

    // 2 Roadmap
    s = model.addSlide('leer')
    model.addElement(s, { type: 'text', x: 70, y: 24, w: 400, h: 28, rot: 0, fontSize: 15, color: '$muted', paragraphs: p('Chuk Development · 2027') })
    model.addElement(s, { type: 'text', x: 64, y: 64, w: 832, h: 76, rot: 0, fontSize: 44, bold: true, fontFamily: '$heading', valign: 'middle', padding: 12, placeholder: 'title', hint: 'Titel hinzufügen', paragraphs: p('Roadmap 2027') })
    model.addElement(s, { type: 'shape', shape: 'rect', x: 76, y: 184, w: 808, h: 2, rot: 0, fill: '#e4e4e7' })
    const cols = [
      ['Q1', 'Neue Website live\nKundenportal Beta\nTeam auf 12 Personen'],
      ['Q2', 'App für iOS und Android\nZahlung per Rechnung'],
      ['Q3/Q4', 'Ausbau Österreich\nPartnerprogramm\nVersion 2.0'],
    ]
    cols.forEach(([q, lines], i) => {
      const x = 76 + i * 280
      const g = `gcol${i}`
      model.addElement(s, { type: 'shape', shape: 'ellipse', x, y: 176, w: 18, h: 18, rot: 0, fill: '$accent', group: g })
      model.addElement(s, { type: 'text', x: x - 6, y: 214, w: 220, h: 40, rot: 0, fontSize: 28, bold: true, paragraphs: p(q), group: g })
      model.addElement(s, { type: 'shape', shape: 'rect', x, y: 262, w: 40, h: 3, rot: 0, fill: '$accent', group: g })
      model.addElement(s, { type: 'text', x: x - 6, y: 282, w: 256, h: 130, rot: 0, fontSize: 19, lineHeight: 1.55, paragraphs: textToParagraphs(lines).map((x) => ({ ...x, list: 'bullet' as const })), group: g })
    })
    model.addElement(s, { type: 'text', x: 70, y: 490, w: 300, h: 24, rot: 0, fontSize: 13, color: '$muted', paragraphs: p('Stand Dezember 2026') })
    model.setNotes(s, 'Drei Phasen. Q1 ist fest geplant, Q2 und Q3/Q4 hängen vom Budget ab.')
    model.setSlideProps(s, { transition: { type: 'fade', duration: 400 } })

    // 3 Ziele
    s = model.addSlide('nur-titel', undefined, { title: p('Ziele') })
    const goals = [
      ['3', 'neue Produkte'],
      ['40 %', 'mehr Umsatz'],
      ['12', 'Personen im Team'],
    ]
    goals.forEach(([n, l], i) => {
      model.addElement(s, { type: 'text', x: 70 + i * 280, y: 200, w: 240, h: 84, rot: 0, fontSize: 72, bold: true, color: i === 1 ? '$accent' : '$text', paragraphs: p(n), lineHeight: 1, anim: { type: 'fade', order: i + 1 } })
      model.addElement(s, { type: 'text', x: 70 + i * 280, y: 296, w: 240, h: 36, rot: 0, fontSize: 22, color: '$muted', paragraphs: p(l), anim: { type: 'fade', order: i + 1 } })
    })
    model.setSlideProps(s, { transition: { type: 'push', duration: 500 } })

    // 4 Team
    s = model.addSlide('nur-titel', undefined, { title: p('Team') })
    const people = [
      ['Anna Berg', 'Design'],
      ['Jonas Keller', 'Entwicklung'],
      ['Mia Wolf', 'Vertrieb'],
      ['Ben Roth', 'Support'],
    ]
    people.forEach(([n, r], i) => {
      const x = 96 + i * 200
      model.addElement(s, { type: 'shape', shape: 'ellipse', x: x + 32, y: 180, w: 96, h: 96, rot: 0, fill: '#f4f4f5', stroke: '#e4e4e7', strokeWidth: 2 })
      model.addElement(s, { type: 'icon', icon: 'user', x: x + 56, y: 204, w: 48, h: 48, rot: 0, color: '$muted', strokeWidth: 1.5 })
      model.addElement(s, { type: 'text', x, y: 292, w: 160, h: 32, rot: 0, fontSize: 18, bold: true, paragraphs: p(n, { align: 'center' }) })
      model.addElement(s, { type: 'text', x, y: 324, w: 160, h: 28, rot: 0, fontSize: 15, color: '$muted', paragraphs: p(r, { align: 'center' }) })
    })

    // 5 Budget
    s = model.addSlide('nur-titel', undefined, { title: p('Budget') })
    model.addElement(s, { type: 'chart', x: 64, y: 140, w: 560, h: 340, rot: 0, chart: { kind: 'bar', labels: ['Q1', 'Q2', 'Q3', 'Q4'], series: [{ name: 'Umsatz (Tsd. €)', values: [84, 96, 110, 122] }] } })
    model.addElement(s, { type: 'text', x: 680, y: 200, w: 240, h: 44, rot: 0, fontSize: 32, bold: true, paragraphs: p('412.300 €') })
    model.addElement(s, { type: 'text', x: 680, y: 248, w: 240, h: 30, rot: 0, fontSize: 16, color: '$muted', paragraphs: p('Umsatzziel 2027') })
    model.addElement(s, {
      type: 'table',
      x: 680,
      y: 310,
      w: 216,
      h: 120,
      rot: 0,
      rows: 4,
      cols: 2,
      cells: [
        ['Posten', 'Tsd. €'],
        ['Personal', '210'],
        ['Marketing', '60'],
        ['Technik', '45'],
      ],
      fontSize: 13,
    })

    // 6 Nächste Schritte
    s = model.addSlide('nur-titel', undefined, { title: p('Nächste Schritte') })
    ;['Budget freigeben', 'Team einstellen', 'Kick-off im Januar'].forEach((t, i) => {
      model.addElement(s, { type: 'shape', shape: 'ellipse', x: 88, y: 180 + i * 80, w: 40, h: 40, rot: 0, fill: i === 0 ? '$accent' : '$accent2', fontSize: 18, bold: true, paragraphs: p(String(i + 1)), padding: 0 })
      model.addElement(s, { type: 'text', x: 148, y: 180 + i * 80, w: 600, h: 40, rot: 0, fontSize: 26, valign: 'middle', paragraphs: p(t) })
    })
    model.addElement(s, { type: 'icon', icon: 'rocket', x: 760, y: 220, w: 120, h: 120, rot: 0, color: '$accent', strokeWidth: 1.5 })
  })
}
