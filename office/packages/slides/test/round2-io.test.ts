import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'

import JSZip from 'jszip'
import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { exportPptxBuffer, timingXml, transitionXml } from '../src/io/pptxExport'
import { applyImport, importPptx, parseTiming, parseTransition } from '../src/io/pptxImport'
import { animPlan } from '../src/model/anim'
import { SlidesModel } from '../src/model/deck'
import { paragraphsToPlain, textToParagraphs } from '../src/model/richtext'
import type { SlideElement } from '../src/model/schema'

const FIX = path.join(__dirname, '..', 'fixtures')
const OUT = path.join(__dirname, '..', '..', '..', '..', '_scratch', 'office', 'slides', 'round2')
const PNG = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP4z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg=='

function buf(file: string) {
  const b = readFileSync(path.join(FIX, file))
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength)
}

describe('pptx import, round 2', () => {
  it('reads hidden slides, layouts with their art, merged and coloured cells, crop, timed effects, transition, sections', async () => {
    const deck = await importPptx(buf('round2.pptx'))
    expect(deck.slides.map((s) => s.hidden)).toEqual([false, true, false])
    expect(deck.layouts?.length).toBe(1)
    expect(deck.layouts![0].elements.length).toBe(2)
    expect(deck.layouts![0].name).toBe('Title Only')
    expect(deck.slides.every((s) => s.layout === deck.layouts![0].id)).toBe(true)
    // The art is no longer copied onto every slide.
    expect(deck.slides[0].elements.filter((e) => e.type === 'shape').length).toBe(0)
    const table = deck.slides[0].elements.find((e) => e.type === 'table')!
    expect(table.merges).toEqual([{ r: 1, c: 0, rs: 2, cs: 2 }])
    expect(table.cells![1][0]).toBe('Verbunden')
    expect(table.cellStyles!['0:2'].fill).toBe('#16a34a')
    const pic = deck.slides[1].elements.find((e) => e.type === 'image')!
    expect(pic.crop!.l).toBeCloseTo(0.25, 3)
    expect(pic.crop!.r).toBeCloseTo(0.1, 3)
    const anims = deck.slides[2].elements.filter((e) => e.anim).map((e) => e.anim)
    expect(anims).toEqual([
      { type: 'flyIn', order: 1, duration: 750, dir: 'left' },
      { type: 'fade', order: 2, start: 'afterPrevious', duration: 500, delay: 300 },
    ])
    expect(deck.slides[2].transition).toMatchObject({ type: 'wipe', duration: 1000, dir: 'left' })
    expect(deck.slides[2].advance).toEqual({ onClick: false, after: 4000 })
    expect(deck.sections).toEqual([
      { name: 'Einleitung', start: 0 },
      { name: 'Hauptteil', start: 2 },
    ])
    // Into a model: layout pseudo slide with the art under the slides, sections.
    const m = new SlidesModel(new Y.Doc())
    m.init()
    applyImport(m, deck)
    expect(m.slideCount()).toBe(3)
    const s1 = m.slide(m.slideIds()[0])!
    expect(s1.underlay?.length).toBe(2)
    expect(m.sections().map((s) => s.name)).toEqual(['Einleitung', 'Hauptteil'])
    expect(m.layouts().some((l) => l.name === 'Title Only')).toBe(true)
  })

  it('parses timing and transition XML of PowerPoint', () => {
    const anims = parseTiming(
      '<p:timing><p:cTn id="5" presetID="26" presetClass="emph" presetSubtype="0" fill="hold" nodeType="clickEffect"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst><p:animScale><p:cBhvr><p:cTn id="6" dur="400"/><p:tgtEl><p:spTgt spid="7"/></p:tgtEl></p:cBhvr></p:animScale></p:childTnLst></p:cTn><p:cTn id="9" presetID="2" presetClass="exit" presetSubtype="4" nodeType="withEffect"><p:childTnLst><p:anim><p:cBhvr><p:cTn id="10" dur="600"/><p:tgtEl><p:spTgt spid="8"/></p:tgtEl></p:cBhvr></p:anim></p:childTnLst></p:cTn></p:timing>',
    )
    expect(anims.get('7')).toEqual({ type: 'pulse', order: 1, duration: 400 })
    expect(anims.get('8')).toEqual({ type: 'flyOut', order: 2, start: 'withPrevious', duration: 600, dir: 'bottom' })
    expect(parseTransition('<p:transition spd="fast"><p:push dir="u"/></p:transition>')).toEqual({ transition: { type: 'push', duration: 300, dir: 'bottom' } })
    expect(parseTransition('<mc:AlternateContent><mc:Choice Requires="p159"><p:transition p14:dur="2000"><p159:morph option="byObject"/></p:transition></mc:Choice></mc:AlternateContent>').transition).toEqual({ type: 'morph', duration: 2000 })
    expect(parseTransition('<p:transition advTm="2500"/>')).toEqual({ advance: { after: 2500 } })
  })
})

function richDeck() {
  const m = new SlidesModel(new Y.Doc())
  m.init()
  const s1 = m.slideIds()[0]
  m.setText(s1, m.elements(s1)[0].id, textToParagraphs('Runde 2'))
  const s2 = m.addSlide('leer')
  const a = m.addElement(s2, { type: 'shape', shape: 'rect', x: 40, y: 40, w: 200, h: 100, rot: 0, anim: { type: 'flyIn', order: 1, dir: 'left', duration: 700 } })
  m.addElement(s2, { type: 'shape', shape: 'ellipse', x: 300, y: 40, w: 120, h: 120, rot: 0, anim: { type: 'zoom', order: 2, start: 'afterPrevious', delay: 250 } })
  m.addElement(s2, { type: 'shape', shape: 'star', x: 500, y: 40, w: 120, h: 120, rot: 0, anim: { type: 'pulse', order: 3, start: 'withPrevious' } })
  m.addElement(s2, { type: 'shape', shape: 'triangle', x: 700, y: 40, w: 120, h: 120, rot: 0, anim: { type: 'fadeOut', order: 4 } })
  m.addElement(s2, { type: 'image', x: 40, y: 200, w: 300, h: 200, rot: 0, src: PNG, crop: { l: 0.2, t: 0.1, r: 0, b: 0 }, filter: { grayscale: 1, brightness: 1.2 } })
  const tbl = m.addElement(s2, { type: 'table', x: 400, y: 200, w: 400, h: 150, rot: 0, fontSize: 14, headerRow: true, rows: 3, cols: 3, cells: [['A', 'B', 'C'], ['1', '2', '3'], ['4', '5', '6']] })
  m.tableMerge(s2, tbl, 1, 0, 2, 0)
  m.tableCellStyle(s2, tbl, { r0: 0, c0: 2, r1: 0, c1: 2 }, { fill: '#16a34a', color: '#ffffff' })
  m.setSlideProps(s2, { transition: { type: 'push', duration: 700, dir: 'bottom' }, advance: { onClick: false, after: 3000 } })
  const s3 = m.duplicateSlide(s2)!
  m.setSlideProps(s3, { transition: { type: 'morph', duration: 1500 }, hidden: true })
  m.updateElement(s3, m.elements(s3).find((e) => e.mid === a)!.id, { x: 600, y: 300 })
  const s4 = m.addSlide('leer')
  for (const [i, kind] of (['barH', 'stacked', 'area', 'doughnut'] as const).entries())
    m.addElement(s4, { type: 'chart', x: (i % 2) * 480, y: Math.floor(i / 2) * 270, w: 460, h: 250, rot: 0, chart: { kind, labels: ['Q1', 'Q2', 'Q3'], series: [{ name: 'A', values: [3, 5, 4] }, { name: 'B', values: [2, 1, 3] }] } })
  m.addSection('Start', s1)
  m.addSection('Mitte', s3)
  m.setFooter({ number: true, text: 'Vertraulich' })
  return { m, s2, s3 }
}

describe('pptx export, round 2', () => {
  it('writes effects with start/delay/direction, transitions with direction, morph, timings, crop, filters, merges, cell styles, sections, footers', async () => {
    const { m } = richDeck()
    const out = await exportPptxBuffer(m.snapshot())
    mkdirSync(OUT, { recursive: true })
    writeFileSync(path.join(OUT, 'round2_export.pptx'), Buffer.from(out))
    const zip = await JSZip.loadAsync(out)
    const s2 = await zip.file('ppt/slides/slide2.xml')!.async('string')
    expect(s2).toContain('<p:transition spd="med" advClick="0" advTm="3000"><p:push dir="u"/></p:transition>')
    expect(s2).toMatch(/presetID="2" presetClass="entr" presetSubtype="8"[^>]*nodeType="clickEffect"/)
    expect(s2).toMatch(/presetID="53" presetClass="entr"[^>]*nodeType="afterEffect"/)
    expect(s2).toMatch(/presetID="26" presetClass="emph"[^>]*nodeType="withEffect"/)
    expect(s2).toMatch(/presetClass="exit"/)
    expect(s2).toContain('<a:srcRect l="20000" t="10000" r="0" b="0"/>')
    expect(s2).toContain('<a:grayscl/><a:lum bright="20000"/>')
    expect(s2).toMatch(/rowSpan="2"/)
    expect(s2).toContain('16A34A')
    expect(s2.indexOf('<p:transition')).toBeLessThan(s2.indexOf('<p:timing>'))
    const s3 = await zip.file('ppt/slides/slide3.xml')!.async('string')
    expect(s3).toContain('<p159:morph option="byObject"/>')
    expect(s3).toMatch(/<p:sld[^>]*show="0"/)
    // Shapes that morph share a "!!" name so PowerPoint pairs them.
    expect(s2).toMatch(/name="!!/)
    const pres = await zip.file('ppt/presentation.xml')!.async('string')
    expect(pres).toContain('<p14:section name="Start"')
    expect(pres).toContain('<p14:section name="Mitte"')
    expect(s2).toContain('Vertraulich')
  })

  it('round trip keeps the round 2 features', async () => {
    const { m } = richDeck()
    const back = await importPptx(await exportPptxBuffer(m.snapshot()))
    expect(back.slides.map((s) => s.hidden)).toEqual([false, false, true, false])
    const s2 = back.slides[1]
    expect(s2.transition).toMatchObject({ type: 'push', dir: 'bottom' })
    expect(s2.advance).toEqual({ onClick: false, after: 3000 })
    expect(back.slides[2].transition?.type).toBe('morph')
    const fx = s2.elements.filter((e) => e.anim).map((e) => e.anim!)
    expect(fx.map((a) => a.type)).toEqual(['flyIn', 'zoom', 'pulse', 'fadeOut'])
    expect(fx.map((a) => a.start ?? 'onClick')).toEqual(['onClick', 'afterPrevious', 'withPrevious', 'onClick'])
    expect(fx[0]).toMatchObject({ dir: 'left', duration: 700 })
    expect(fx[1].delay).toBe(250)
    expect(animPlan(s2.elements as SlideElement[]).steps).toBe(2)
    const img = s2.elements.find((e) => e.type === 'image')!
    expect(img.crop).toMatchObject({ l: 0.2, t: 0.1 })
    const tbl = s2.elements.find((e) => e.type === 'table')!
    expect(tbl.merges).toEqual([{ r: 1, c: 0, rs: 2, cs: 1 }])
    expect(tbl.cellStyles!['0:2'].fill).toBe('#16a34a')
    expect(back.slides[3].elements.filter((e) => e.type === 'chart').map((e) => e.chart!.kind)).toEqual(['barH', 'stacked', 'area', 'doughnut'])
    expect(back.sections).toEqual([
      { name: 'Start', start: 0 },
      { name: 'Mitte', start: 2 },
    ])
    expect(back.slides[1].elements.some((e) => paragraphsToPlain(e.paragraphs) === 'Vertraulich')).toBe(true)
  })

  it('the round 2 export opens in LibreOffice (headless) with every slide', async () => {
    const file = path.join(OUT, 'round2_export.pptx')
    if (!existsSync(file)) {
      const { m } = richDeck()
      writeFileSync(file, Buffer.from(await exportPptxBuffer(m.snapshot())))
    }
    let soffice = ''
    try {
      soffice = execFileSync('which', ['soffice']).toString().trim()
    } catch {
      return
    }
    const profile = path.join(OUT, 'lo-profile')
    mkdirSync(profile, { recursive: true })
    const env = { ...process.env }
    delete env.WAYLAND_DISPLAY
    delete env.DISPLAY
    execFileSync(soffice, [`-env:UserInstallation=file://${profile}`, '--headless', '--convert-to', 'pdf', '--outdir', OUT, file], { env, timeout: 120000 })
    const info = execFileSync('pdfinfo', [path.join(OUT, 'round2_export.pdf')]).toString()
    // LibreOffice leaves hidden slides out of the PDF.
    expect(Number(/Pages:\s+(\d+)/.exec(info)![1])).toBeGreaterThanOrEqual(3)
  }, 150000)

  it('timing and transition XML helpers', () => {
    expect(transitionXml(undefined, { after: 2000 })).toBe('<p:transition advTm="2000"/>')
    expect(transitionXml({ type: 'cover', duration: 300, dir: 'left' }, undefined)).toBe('<p:transition spd="fast"><p:cover dir="r"/></p:transition>')
    const els: SlideElement[] = [{ id: 'a', type: 'shape', x: 0, y: 0, w: 1, h: 1, rot: 0, z: 'a', anim: { type: 'wipe', order: 1, dir: 'top' } }]
    expect(timingXml(els, () => '4')).toContain('filter="wipe(down)"')
    expect(timingXml(els, () => undefined)).toBe('')
  })
})
