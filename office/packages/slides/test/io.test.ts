import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'

import JSZip from 'jszip'
import { animPlan } from '../src/model/anim'
import type { SlideElement } from '../src/model/schema'
import { describe, expect, it } from 'vitest'

import { htmlToParagraphs, htmlToText } from '../src/io/html'
import { buildPdf } from '../src/io/pdf'
import { exportPptxBuffer } from '../src/io/pptxExport'
import { applyImport, importPptx } from '../src/io/pptxImport'
import { SlidesModel } from '../src/model/deck'
import { paragraphsToPlain, textToParagraphs } from '../src/model/richtext'
import { seedRoadmap } from '../demo/sample'
import * as Y from 'yjs'

const FIX = path.resolve(__dirname, '../fixtures')
export const OUT = path.resolve(__dirname, '../../../../_scratch/office/slides/roundtrip')

function load(name: string): ArrayBuffer {
  const b = readFileSync(path.join(FIX, name))
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer
}

function allText(deck: Awaited<ReturnType<typeof importPptx>>) {
  return deck.slides.map((s) => s.elements.map((e) => paragraphsToPlain(e.paragraphs) + (e.cells ? e.cells.flat().join(' ') : '')).join(' | '))
}

describe('html reader', () => {
  it('reads pptxtojson paragraphs with styles and nested lists', () => {
    const html =
      '<ul style="list-style-type: disc;"><li data-pptx-level="0"><p style="text-align: left;"><span style="color: #DC2626;font-size: 32pt;font-weight: bold;">Fett</span></p><ul><li data-pptx-level="1"><p><span style="font-style: italic;">Unter</span></p></li></ul></li></ul><p style="text-align: center;"><span style="font-family: Calibri;">Mitte&nbsp;&amp;</span></p>'
    const p = htmlToParagraphs(html)
    expect(p.length).toBe(3)
    expect(p[0]).toMatchObject({ list: 'bullet', runs: [{ text: 'Fett', bold: true, color: '#dc2626', size: 32 }] })
    expect(p[1]).toMatchObject({ list: 'bullet', indent: 1, runs: [{ text: 'Unter', italic: true }] })
    expect(p[2]).toMatchObject({ align: 'center', runs: [{ text: 'Mitte &', font: 'Calibri' }] })
    expect(htmlToParagraphs('<p><span>&nbsp;</span></p>')).toEqual([{ runs: [] }])
    expect(htmlToText('<p>a</p><p>b</p>')).toBe('a\nb')
    expect(htmlToParagraphs('<p><span style="font-size: 20pt">x</span></p>', 2)[0].runs[0].size).toBe(40)
  })
})

describe('pptx import', () => {
  it('python-pptx basic: title, bullets with formatting, shapes, line, notes', async () => {
    const d = await importPptx(load('basic.pptx'))
    expect(d.size).toEqual({ w: 960, h: 540, ratio: '16:9' })
    expect(d.slides.length).toBe(3)
    expect(allText(d)[0]).toContain('Quartalsbericht 2027')
    expect(d.slides[0].notes).toBe('Begrüßung und Agenda')
    const body = d.slides[1].elements[1]
    expect(body.paragraphs!.map((p) => p.list)).toEqual(['bullet', 'bullet', 'bullet', 'bullet'])
    expect(body.paragraphs![1].runs[0]).toMatchObject({ text: 'Fett und rot', bold: true, color: '#dc2626' })
    expect(body.paragraphs![2]).toMatchObject({ indent: 1 })
    expect(body.paragraphs![2].runs[0].italic).toBe(true)
    expect(body.paragraphs![3].align).toBe('center')
    const shapes = d.slides[2].elements.filter((e) => e.type === 'shape').map((e) => e.shape)
    expect(shapes).toEqual(['rect', 'roundRect', 'ellipse', 'triangle', 'arrow', 'star', 'callout', 'line'])
    const rr = d.slides[2].elements.find((e) => e.shape === 'roundRect')!
    expect(rr.rot).toBe(15)
    expect(rr.fill).toBe('#2563eb')
    const line = d.slides[2].elements.find((e) => e.shape === 'line')!
    expect(line).toMatchObject({ x: 40, y: 400, w: 860, h: 0, stroke: '#09090b', strokeWidth: 2 })
    expect(d.theme.accent).toBe('#4f81bd')
    expect(d.theme.headingFont).toBe('Calibri')
  })

  it('python-pptx images, tables and charts', async () => {
    const d = await importPptx(load('images_tables.pptx'))
    const img = d.slides[0].elements.find((e) => e.type === 'image')!
    expect(img.src!.startsWith('data:image/png;base64,')).toBe(true)
    expect(img).toMatchObject({ x: 40, y: 130, w: 400, h: 250 })
    const t = d.slides[0].elements.find((e) => e.type === 'table')!
    expect(t.cells).toEqual([
      ['Monat', 'Umsatz', 'Kosten'],
      ['Januar', '34.500', '21.000'],
      ['Februar', '36.200', '22.400'],
      ['März', '41.000', '23.900'],
    ])
    const charts = d.slides[1].elements.filter((e) => e.type === 'chart').map((e) => e.chart!)
    expect(charts[0]).toMatchObject({ kind: 'bar', labels: ['Q1', 'Q2', 'Q3', 'Q4'] })
    expect(charts[0].series.map((s) => s.name)).toEqual(['Umsatz', 'Kosten'])
    expect(charts[1].kind).toBe('pie')
    expect(d.slides[2].elements[0]).toMatchObject({ type: 'image', w: 960, h: 540 })
  })

  it('LibreOffice export: background, text, shapes', async () => {
    const d = await importPptx(load('libreoffice.pptx'))
    expect(d.slides.length).toBe(2)
    expect(d.slides[0].background?.color).toBe('#faf7f2')
    const text = allText(d)[0]
    expect(text).toContain('Aus LibreOffice')
    expect(text).toContain('Zweiter Absatz mit Umlauten: äöü ß')
    expect(d.slides[0].elements.filter((e) => e.type === 'shape').map((e) => [e.shape, e.fill])).toEqual([
      ['rect', '#ea580c'],
      ['ellipse', '#2563eb'],
    ])
  })

  it('applyImport replaces the deck in one transaction', async () => {
    const doc = new Y.Doc()
    const m = new SlidesModel(doc)
    m.init()
    let n = 0
    doc.on('afterTransaction', () => n++)
    applyImport(m, await importPptx(load('basic.pptx')))
    expect(n).toBe(1)
    expect(m.slideCount()).toBe(3)
    expect(m.theme.id).toBe('import')
  })
})

describe('pptx export', () => {
  async function roadmapDeck() {
    const m = new SlidesModel(new Y.Doc())
    seedRoadmap(m)
    return m
  }

  it('writes a valid pptx with notes, hidden slides, transitions and click animations', async () => {
    const m = await roadmapDeck()
    const ids = m.slideIds()
    m.setSlideProps(ids[3], { hidden: true })
    const buf = await exportPptxBuffer(m.snapshot())
    const zip = await JSZip.loadAsync(buf)
    const slides = Object.keys(zip.files).filter((f) => /^ppt\/slides\/slide\d+\.xml$/.test(f))
    expect(slides.length).toBe(6)
    const s2 = await zip.file('ppt/slides/slide2.xml')!.async('string')
    expect(s2).toContain('<p:transition spd="med"><p:fade/></p:transition>')
    expect(s2).toContain('Roadmap 2027')
    const s3 = await zip.file('ppt/slides/slide3.xml')!.async('string')
    expect(s3).toContain('<p:push dir="l"/>')
    // Three clicks with two effects each: the first of a click is a click effect, the second plays with it.
    expect((s3.match(/nodeType="clickEffect"/g) ?? []).length).toBe(3)
    expect((s3.match(/nodeType="withEffect"/g) ?? []).length).toBe(3)
    expect(s3.indexOf('<p:transition')).toBeLessThan(s3.indexOf('<p:timing>'))
    const s4 = await zip.file('ppt/slides/slide4.xml')!.async('string')
    expect(s4).toMatch(/<p:sld[^>]*show="0"/)
    const notes = Object.keys(zip.files).filter((f) => /notesSlide\d+\.xml$/.test(f))
    expect(notes.length).toBeGreaterThan(0)
    mkdirSync(OUT, { recursive: true })
    writeFileSync(path.join(OUT, 'roadmap.pptx'), Buffer.from(buf))
  })

  it('round trip: export then import keeps text, shapes, table, chart, notes and animations', async () => {
    const m = await roadmapDeck()
    const snap = m.snapshot()
    const back = await importPptx(await exportPptxBuffer(snap))
    expect(back.slides.length).toBe(snap.slides.length)
    const t = allText(back).join('\n')
    for (const word of ['Roadmap 2027', 'Neue Website live', 'Partnerprogramm', '40 %', 'Personal', 'Kick-off im Januar']) expect(t).toContain(word)
    expect(back.slides[1].notes).toContain('Drei Phasen')
    expect(back.slides[1].transition?.type).toBe('fade')
    const chart = back.slides[4].elements.find((e) => e.type === 'chart')!
    expect(chart.chart!.series[0].values).toEqual([84, 96, 110, 122])
    const anims = back.slides[2].elements.filter((e) => e.anim)
    expect(anims.length).toBe(6)
    expect(anims.map((e) => e.anim!.type)).toEqual(Array(6).fill('fade'))
    // Same clicks after the round trip: 3 steps with 2 effects each.
    const plan = animPlan(back.slides[2].elements as SlideElement[])
    expect(plan.steps).toBe(3)
    expect(plan.byStep.slice(1).map((x) => x.length)).toEqual([2, 2, 2])
    // Geometry survives within a point.
    const title = back.slides[1].elements.find((e) => paragraphsToPlain(e.paragraphs) === 'Roadmap 2027')!
    expect(title.x).toBeCloseTo(64, 0)
    expect(title.w).toBeCloseTo(832, 0)
  })

  it('4:3 deck and every shape kind', async () => {
    const m = new SlidesModel(new Y.Doc())
    m.init({ ratio: '4:3', firstSlide: false })
    const s = m.addSlide('leer')
    const kinds = ['rect', 'roundRect', 'ellipse', 'triangle', 'line', 'arrow', 'star', 'callout'] as const
    kinds.forEach((k, i) => m.addElement(s, { type: 'shape', shape: k, x: 20 + (i % 4) * 170, y: 60 + Math.floor(i / 4) * 200, w: 150, h: k === 'line' ? 0 : 120, rot: i === 1 ? 20 : 0, paragraphs: textToParagraphs(k) }))
    const back = await importPptx(await exportPptxBuffer(m.snapshot()))
    expect(back.size.ratio).toBe('4:3')
    expect(back.slides[0].elements.map((e) => e.shape)).toEqual([...kinds])
    expect(back.slides[0].elements[1].rot).toBe(20)
  })

  it('PDF writer makes a valid file', () => {
    // 1x1 white JPEG.
    const jpeg = Uint8Array.from(
      atob(
        '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=',
      ),
      (c) => c.charCodeAt(0),
    )
    const pdf = buildPdf([
      { jpeg, px: { w: 1, h: 1 }, pt: { w: 960, h: 540 } },
      { jpeg, px: { w: 1, h: 1 }, pt: { w: 960, h: 540 } },
    ])
    const s = new TextDecoder('latin1').decode(pdf)
    expect(s.startsWith('%PDF-1.4')).toBe(true)
    expect(s).toContain('/Count 2')
    expect(s).toContain('/MediaBox [0 0 960 540]')
    const xref = Number(/startxref\n(\d+)/.exec(s)![1])
    expect(s.slice(xref, xref + 4)).toBe('xref')
  })
})

describe.runIf(existsSync('/usr/bin/soffice'))('LibreOffice opens our pptx', () => {
  it('converts the exported deck to PDF with one page per slide', async () => {
    const m = new SlidesModel(new Y.Doc())
    seedRoadmap(m)
    mkdirSync(OUT, { recursive: true })
    const file = path.join(OUT, 'roadmap.pptx')
    writeFileSync(file, Buffer.from(await exportPptxBuffer(m.snapshot())))
    const profile = path.resolve(OUT, '../lo-profile')
    mkdirSync(profile, { recursive: true })
    const env = { ...process.env }
    delete env.DISPLAY
    delete env.WAYLAND_DISPLAY
    execFileSync('soffice', [`-env:UserInstallation=file://${profile}`, '--headless', '--convert-to', 'pdf', '--outdir', OUT, file], { env, stdio: 'ignore', timeout: 120000 })
    const pdf = path.join(OUT, 'roadmap.pdf')
    expect(existsSync(pdf)).toBe(true)
    const info = execFileSync('pdfinfo', [pdf]).toString()
    expect(/Pages:\s+(\d+)/.exec(info)![1]).toBe('6')
    execFileSync('pdftoppm', ['-png', '-r', '60', pdf, path.join(OUT, 'lo')])
    expect(existsSync(path.join(OUT, 'lo-1.png'))).toBe(true)
  }, 180000)
})
