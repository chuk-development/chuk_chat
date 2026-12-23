import { describe, expect, it } from 'vitest'

import { checkSlide, contrastRatio, estimateTextHeight } from '../src/ai/check'
import { textToParagraphs } from '../src/model/richtext'
import { newDeck } from './helpers'

function blank() {
  const { model } = newDeck({ firstSlide: false })
  const sid = model.addSlide('leer')
  return { model, sid }
}

describe('slide_check rules', () => {
  it('contrast ratio follows WCAG', () => {
    expect(contrastRatio('#000000', '#ffffff')).toBeCloseTo(21, 0)
    expect(contrastRatio('#777777', '#888888')!).toBeLessThan(1.5)
    expect(contrastRatio('red', '#fff')).toBeUndefined()
  })

  it('overflowing text', () => {
    const { model, sid } = blank()
    const id = model.addElement(sid, { type: 'text', x: 10, y: 10, w: 200, h: 40, rot: 0, fontSize: 24, paragraphs: textToParagraphs('Ein sehr langer Text, der niemals in diese kleine Box passt, egal was man tut.') })
    const issues = checkSlide(model, sid)
    expect(issues.find((i) => i.kind === 'overflow')?.ids).toEqual([id])
    model.updateElement(sid, id, { h: 400 })
    expect(checkSlide(model, sid).some((i) => i.kind === 'overflow')).toBe(false)
  })

  it('shrink autofit only reports strong shrinking', () => {
    const { model, sid } = blank()
    model.addElement(sid, { type: 'text', x: 10, y: 10, w: 400, h: 50, rot: 0, fontSize: 20, autofit: 'shrink', paragraphs: textToParagraphs('Zwei Zeilen\nText') })
    expect(checkSlide(model, sid).some((i) => i.kind === 'overflow')).toBe(false)
    model.addElement(sid, { type: 'text', x: 10, y: 300, w: 100, h: 30, rot: 0, fontSize: 20, autofit: 'shrink', paragraphs: textToParagraphs('a\nb\nc\nd\ne\nf\ng\nh') })
    expect(checkSlide(model, sid).find((i) => i.kind === 'overflow')?.message).toContain('stark verkleinert')
  })

  it('estimate grows with text length and font size', () => {
    const base = { id: 'x', type: 'text' as const, x: 0, y: 0, w: 300, h: 100, rot: 0, z: 'a0' }
    const short = estimateTextHeight({ ...base, fontSize: 20, paragraphs: textToParagraphs('kurz') }, {} as never)
    const long = estimateTextHeight({ ...base, fontSize: 20, paragraphs: textToParagraphs('lang '.repeat(40)) }, {} as never)
    const big = estimateTextHeight({ ...base, fontSize: 40, paragraphs: textToParagraphs('kurz') }, {} as never)
    expect(long).toBeGreaterThan(short)
    expect(big).toBeGreaterThan(short)
  })

  it('overlaps between text boxes, not with decoration shapes or inside a group', () => {
    const { model, sid } = blank()
    const a = model.addElement(sid, { type: 'text', x: 100, y: 100, w: 200, h: 100, rot: 0, paragraphs: textToParagraphs('A') })
    const b = model.addElement(sid, { type: 'text', x: 150, y: 150, w: 200, h: 100, rot: 0, paragraphs: textToParagraphs('B') })
    model.addElement(sid, { type: 'shape', shape: 'rect', x: 0, y: 0, w: 960, h: 540, rot: 0, fill: '#ffffff' })
    let ov = checkSlide(model, sid).filter((i) => i.kind === 'overlap')
    expect(ov.length).toBe(1)
    expect(ov[0].ids.sort()).toEqual([a, b].sort())
    model.group(sid, [a, b])
    ov = checkSlide(model, sid).filter((i) => i.kind === 'overlap')
    expect(ov.length).toBe(0)
  })

  it('outside the slide, also when rotated', () => {
    const { model, sid } = blank()
    const id = model.addElement(sid, { type: 'shape', shape: 'rect', x: 900, y: 10, w: 100, h: 50, rot: 0 })
    expect(checkSlide(model, sid).find((i) => i.kind === 'outside')?.message).toContain('teilweise')
    model.updateElement(sid, id, { x: 2000 })
    expect(checkSlide(model, sid).find((i) => i.kind === 'outside')?.message).toContain('ganz')
    model.updateElement(sid, id, { x: 10, y: 500, w: 200, h: 20, rot: 90 })
    expect(checkSlide(model, sid).some((i) => i.kind === 'outside')).toBe(true)
  })

  it('low contrast: text on background, text on shape fill, run colors', () => {
    const { model, sid } = blank()
    const id = model.addElement(sid, { type: 'text', x: 10, y: 10, w: 300, h: 60, rot: 0, color: '#eeeeee', paragraphs: textToParagraphs('hell') })
    expect(checkSlide(model, sid).find((i) => i.kind === 'contrast')?.ids).toEqual([id])
    model.updateElement(sid, id, { color: '#111111' })
    expect(checkSlide(model, sid).some((i) => i.kind === 'contrast')).toBe(false)
    model.setSlideProps(sid, { background: { color: '#000000' } })
    expect(checkSlide(model, sid).some((i) => i.kind === 'contrast')).toBe(true)
    model.setSlideProps(sid, { background: null })
    model.addElement(sid, { type: 'shape', shape: 'rect', x: 400, y: 10, w: 200, h: 100, rot: 0, fill: '#ffff00', paragraphs: textToParagraphs('Gelb') })
    expect(checkSlide(model, sid).some((i) => i.kind === 'contrast')).toBe(true)
  })

  it('empty placeholders', () => {
    const { model } = newDeck({ firstSlide: false })
    const sid = model.addSlide('bild-beschriftung')
    const kinds = checkSlide(model, sid).filter((i) => i.kind === 'empty').map((i) => i.message)
    expect(kinds.length).toBe(3)
    expect(kinds.join()).toContain('(image)')
  })
})
