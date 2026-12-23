import { describe, expect, it } from 'vitest'

import { alignBoxes, bounds, distributeBoxes, resizeBox, snapMove, union } from '../src/editor/geometry'

const slide = { w: 960, h: 540 }

describe('geometry', () => {
  it('bounds of a rotated box', () => {
    const b = bounds({ x: 0, y: 0, w: 100, h: 50, rot: 90 })
    expect(b.w).toBeCloseTo(50)
    expect(b.h).toBeCloseTo(100)
    expect(b.x).toBeCloseTo(25)
  })

  it('snaps to the slide centre', () => {
    const r = snapMove({ x: 377, y: 10, w: 200, h: 50 }, [], slide, 6)
    expect(r.dx).toBe(3)
    expect(r.guides.some((g) => g.axis === 'v' && g.pos === 480)).toBe(true)
  })

  it('snaps edges to another element', () => {
    const r = snapMove({ x: 203, y: 300, w: 100, h: 50 }, [{ x: 100, y: 100, w: 100, h: 50 }], slide, 6)
    expect(r.dx).toBe(-3)
    expect(r.dy).toBe(0)
  })

  it('no snap beyond the threshold', () => {
    const r = snapMove({ x: 300, y: 300, w: 100, h: 50 }, [], slide, 4)
    expect(r).toMatchObject({ dx: 0, dy: 0 })
  })

  it('equal spacing between two neighbours', () => {
    const a = { x: 100, y: 200, w: 100, h: 50 }
    const b = { x: 500, y: 200, w: 100, h: 50 }
    const r = snapMove({ x: 298, y: 213, w: 100, h: 50 }, [a, b], slide, 5)
    expect(r.dx).toBe(2)
    expect(r.guides.find((g) => g.gaps)?.gaps).toEqual([
      [200, 300],
      [400, 500],
    ])
  })

  it('align left / middle and distribute', () => {
    const items = [
      { id: 'a', box: { x: 10, y: 0, w: 10, h: 10 } },
      { id: 'b', box: { x: 50, y: 40, w: 20, h: 20 } },
      { id: 'c', box: { x: 200, y: 100, w: 10, h: 10 } },
    ]
    expect(alignBoxes(items, 'left', slide).get('c')).toEqual({ dx: -190, dy: 0 })
    expect(alignBoxes(items, 'middle', slide).get('a')!.dy).toBe(50)
    expect(alignBoxes([items[0]], 'center', slide).get('a')!.dx).toBe(465)
    const d = distributeBoxes(items, 'h')
    // span 10..210 = 200, used 40, 2 gaps of 80
    expect(d.get('b')!.dx).toBe(100 - 50)
    expect(distributeBoxes(items.slice(0, 2), 'h').size).toBe(0)
  })

  it('resize from the right edge keeps the left edge', () => {
    expect(resizeBox({ x: 10, y: 10, w: 100, h: 50, rot: 0 }, 1, 0, 30, 999)).toEqual({ x: 10, y: 10, w: 130, h: 50 })
  })

  it('resize from the top-left corner with ratio', () => {
    const r = resizeBox({ x: 100, y: 100, w: 200, h: 100, rot: 0 }, -1, -1, -100, -10, { keepRatio: true })
    expect(r.w).toBeCloseTo(300)
    expect(r.h).toBeCloseTo(150)
    expect(r.x + r.w).toBeCloseTo(300)
    expect(r.y + r.h).toBeCloseTo(200)
  })

  it('resize a rotated box keeps the opposite corner on screen', () => {
    const start = { x: 0, y: 0, w: 100, h: 100, rot: 90 }
    // Bottom-right handle; local +x points down on screen at 90 degrees.
    const r = resizeBox(start, 1, 1, 0, 50)
    expect(r.w).toBeCloseTo(150)
    expect(r.h).toBeCloseTo(100)
    // Top-left local corner of the rotated box: centre + R(90)*(-w/2,-h/2)
    const cornerBefore = { x: 50 + 50, y: 50 - 50 }
    const cx = r.x + r.w / 2
    const cy = r.y + r.h / 2
    const cornerAfter = { x: cx + r.h / 2, y: cy - r.w / 2 }
    expect(cornerAfter.x).toBeCloseTo(cornerBefore.x)
    expect(cornerAfter.y).toBeCloseTo(cornerBefore.y)
  })

  it('union', () => {
    expect(union([{ x: 0, y: 0, w: 10, h: 10 }, { x: 20, y: 5, w: 10, h: 10 }])).toEqual({ x: 0, y: 0, w: 30, h: 15 })
  })
})
