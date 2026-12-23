import type { SlideElement } from '../model/schema'

/* Pure geometry: bounding boxes, snapping with smart guides, align and distribute. */

export interface Box {
  x: number
  y: number
  w: number
  h: number
}

/** Axis-aligned bounds of a possibly rotated element. */
export function bounds(el: Pick<SlideElement, 'x' | 'y' | 'w' | 'h' | 'rot'>): Box {
  if (!el.rot) return { x: el.x, y: el.y, w: el.w, h: el.h }
  const a = (el.rot * Math.PI) / 180
  const c = Math.abs(Math.cos(a))
  const s = Math.abs(Math.sin(a))
  const w = el.w * c + el.h * s
  const h = el.w * s + el.h * c
  const cx = el.x + el.w / 2
  const cy = el.y + el.h / 2
  return { x: cx - w / 2, y: cy - h / 2, w, h }
}

export function union(boxes: Box[]): Box | undefined {
  if (!boxes.length) return undefined
  const x0 = Math.min(...boxes.map((b) => b.x))
  const y0 = Math.min(...boxes.map((b) => b.y))
  const x1 = Math.max(...boxes.map((b) => b.x + b.w))
  const y1 = Math.max(...boxes.map((b) => b.y + b.h))
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
}

export function intersects(a: Box, b: Box): boolean {
  return a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y
}

export function overlapArea(a: Box, b: Box): number {
  const w = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x)
  const h = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y)
  return w > 0 && h > 0 ? w * h : 0
}

export function contains(outer: Box, inner: Box): boolean {
  return inner.x >= outer.x && inner.y >= outer.y && inner.x + inner.w <= outer.x + outer.w && inner.y + inner.h <= outer.y + outer.h
}

export interface Guide {
  /** 'v' = vertical line at x = pos; 'h' = horizontal line at y = pos. */
  axis: 'v' | 'h'
  pos: number
  from: number
  to: number
  /** Equal-spacing marker: gaps drawn between these ranges. */
  gaps?: [number, number][]
}

export interface SnapResult {
  dx: number
  dy: number
  guides: Guide[]
}

/**
 * Snap a moving box (already offset by the raw drag) to slide edges and
 * centre, to edges and centres of other boxes, and to equal spacing
 * between two neighbours. Returns the correction and the guides to draw.
 */
export function snapMove(moving: Box, others: Box[], slide: { w: number; h: number }, threshold: number): SnapResult {
  const targetsX: { pos: number; box?: Box }[] = [{ pos: 0 }, { pos: slide.w / 2 }, { pos: slide.w }]
  const targetsY: { pos: number; box?: Box }[] = [{ pos: 0 }, { pos: slide.h / 2 }, { pos: slide.h }]
  for (const o of others) {
    targetsX.push({ pos: o.x, box: o }, { pos: o.x + o.w / 2, box: o }, { pos: o.x + o.w, box: o })
    targetsY.push({ pos: o.y, box: o }, { pos: o.y + o.h / 2, box: o }, { pos: o.y + o.h, box: o })
  }
  const mx = [moving.x, moving.x + moving.w / 2, moving.x + moving.w]
  const my = [moving.y, moving.y + moving.h / 2, moving.y + moving.h]

  let bestX: { d: number; pos: number } | undefined
  for (const t of targetsX) for (const m of mx) {
    const d = t.pos - m
    if (Math.abs(d) <= threshold && (!bestX || Math.abs(d) < Math.abs(bestX.d))) bestX = { d, pos: t.pos }
  }
  let bestY: { d: number; pos: number } | undefined
  for (const t of targetsY) for (const m of my) {
    const d = t.pos - m
    if (Math.abs(d) <= threshold && (!bestY || Math.abs(d) < Math.abs(bestY.d))) bestY = { d, pos: t.pos }
  }

  // Equal spacing between the nearest neighbours left/right (above/below).
  const eqX = equalSpacing(moving, others, 'x', threshold)
  const eqY = equalSpacing(moving, others, 'y', threshold)
  let dx = bestX?.d ?? 0
  let dy = bestY?.d ?? 0
  const guides: Guide[] = []
  if (eqX && (!bestX || Math.abs(eqX.d) < Math.abs(bestX.d))) {
    dx = eqX.d
    bestX = undefined
  }
  if (eqY && (!bestY || Math.abs(eqY.d) < Math.abs(bestY.d))) {
    dy = eqY.d
    bestY = undefined
  }
  const snapped = { x: moving.x + dx, y: moving.y + dy, w: moving.w, h: moving.h }
  if (bestX) guides.push(lineGuide('v', bestX.pos, snapped, others, slide))
  if (bestY) guides.push(lineGuide('h', bestY.pos, snapped, others, slide))
  if (eqX && dx === eqX.d) guides.push({ axis: 'h', pos: snapped.y + snapped.h / 2, from: eqX.a, to: eqX.b, gaps: eqX.gaps(snapped) })
  if (eqY && dy === eqY.d) guides.push({ axis: 'v', pos: snapped.x + snapped.w / 2, from: eqY.a, to: eqY.b, gaps: eqY.gaps(snapped) })
  return { dx, dy, guides }
}

function lineGuide(axis: 'v' | 'h', pos: number, moving: Box, others: Box[], slide: { w: number; h: number }): Guide {
  const on = (b: Box) => (axis === 'v' ? [b.x, b.x + b.w / 2, b.x + b.w] : [b.y, b.y + b.h / 2, b.y + b.h]).some((p) => Math.abs(p - pos) < 0.5)
  const hits = others.filter(on).concat([moving])
  const lo = Math.min(...hits.map((b) => (axis === 'v' ? b.y : b.x)))
  const hi = Math.max(...hits.map((b) => (axis === 'v' ? b.y + b.h : b.x + b.w)))
  const full = hits.length === 1
  return { axis, pos, from: full ? 0 : lo, to: full ? (axis === 'v' ? slide.h : slide.w) : hi }
}

function equalSpacing(moving: Box, others: Box[], axis: 'x' | 'y', threshold: number) {
  const pos = (b: Box) => (axis === 'x' ? b.x : b.y)
  const size = (b: Box) => (axis === 'x' ? b.w : b.h)
  const cross = (b: Box) => (axis === 'x' ? [b.y, b.y + b.h] : [b.x, b.x + b.w])
  const [c0, c1] = cross(moving)
  const lane = others.filter((o) => {
    const [o0, o1] = cross(o)
    return o0 < c1 && o1 > c0
  })
  const before = lane.filter((o) => pos(o) + size(o) <= pos(moving) + threshold).sort((a, b) => pos(b) + size(b) - (pos(a) + size(a)))[0]
  const after = lane.filter((o) => pos(o) >= pos(moving) + size(moving) - threshold).sort((a, b) => pos(a) - pos(b))[0]
  if (!before || !after) return undefined
  const space = pos(after) - (pos(before) + size(before)) - size(moving)
  if (space <= 0) return undefined
  const ideal = pos(before) + size(before) + space / 2
  const d = ideal - pos(moving)
  if (Math.abs(d) > threshold) return undefined
  return {
    d,
    a: pos(before) + size(before),
    b: pos(after),
    gaps: (m: Box): [number, number][] => [
      [pos(before) + size(before), pos(m)],
      [pos(m) + size(m), pos(after)],
    ],
  }
}

export type AlignMode = 'left' | 'center' | 'right' | 'top' | 'middle' | 'bottom'

/** New x/y per element id. Aligns to the selection bounds, or to the slide for one element. */
export function alignBoxes(items: { id: string; box: Box }[], mode: AlignMode, slide: { w: number; h: number }): Map<string, { dx: number; dy: number }> {
  const ref = items.length > 1 ? union(items.map((i) => i.box))! : { x: 0, y: 0, w: slide.w, h: slide.h }
  const out = new Map<string, { dx: number; dy: number }>()
  for (const { id, box } of items) {
    let dx = 0
    let dy = 0
    if (mode === 'left') dx = ref.x - box.x
    if (mode === 'center') dx = ref.x + ref.w / 2 - (box.x + box.w / 2)
    if (mode === 'right') dx = ref.x + ref.w - (box.x + box.w)
    if (mode === 'top') dy = ref.y - box.y
    if (mode === 'middle') dy = ref.y + ref.h / 2 - (box.y + box.h / 2)
    if (mode === 'bottom') dy = ref.y + ref.h - (box.y + box.h)
    out.set(id, { dx, dy })
  }
  return out
}

/** Even gaps between the boxes along an axis (needs 3 or more). */
export function distributeBoxes(items: { id: string; box: Box }[], axis: 'h' | 'v'): Map<string, { dx: number; dy: number }> {
  const out = new Map<string, { dx: number; dy: number }>()
  if (items.length < 3) return out
  const p = (b: Box) => (axis === 'h' ? b.x : b.y)
  const s = (b: Box) => (axis === 'h' ? b.w : b.h)
  const sorted = [...items].sort((a, b) => p(a.box) - p(b.box))
  const first = sorted[0].box
  const last = sorted[sorted.length - 1].box
  const total = p(last) + s(last) - p(first)
  const used = sorted.reduce((a, i) => a + s(i.box), 0)
  const gap = (total - used) / (sorted.length - 1)
  let cur = p(first)
  for (const i of sorted) {
    const d = cur - p(i.box)
    out.set(i.id, axis === 'h' ? { dx: d, dy: 0 } : { dx: 0, dy: d })
    cur += s(i.box) + gap
  }
  return out
}

/**
 * Resize a (possibly rotated) box by dragging a handle. `hx`/`hy` say which
 * edges move (-1 left/top, 1 right/bottom, 0 none). dx/dy is the pointer
 * delta in slide coordinates. The opposite edge stays fixed on screen.
 */
export function resizeBox(
  start: { x: number; y: number; w: number; h: number; rot: number },
  hx: -1 | 0 | 1,
  hy: -1 | 0 | 1,
  dx: number,
  dy: number,
  opts: { keepRatio?: boolean; min?: number } = {},
): { x: number; y: number; w: number; h: number } {
  const min = opts.min ?? 4
  const a = (start.rot * Math.PI) / 180
  const cos = Math.cos(a)
  const sin = Math.sin(a)
  // Pointer delta in the element's own frame.
  const lx = dx * cos + dy * sin
  const ly = -dx * sin + dy * cos
  let w = start.w + hx * lx
  let h = start.h + hy * ly
  if (opts.keepRatio && hx && hy) {
    const r = start.w / Math.max(start.h, 0.001)
    if (w / r > h) h = w / r
    else w = h * r
  }
  w = Math.max(min, w)
  h = Math.max(min, h)
  // Fixed anchor (opposite handle) in local coordinates relative to centre.
  const ax = (-hx * start.w) / 2
  const ay = (-hy * start.h) / 2
  const cx0 = start.x + start.w / 2
  const cy0 = start.y + start.h / 2
  const anchorX = cx0 + ax * cos - ay * sin
  const anchorY = cy0 + ax * sin + ay * cos
  // New centre: anchor + rotated offset from anchor to the new centre.
  const ox = (hx * w) / 2
  const oy = (hy * h) / 2
  const ncx = anchorX + ox * cos - oy * sin
  const ncy = anchorY + ox * sin + oy * cos
  return { x: ncx - w / 2, y: ncy - h / 2, w, h }
}

/**
 * Snap the moving edges of a resized, unrotated box to the slide edges and
 * centre and to edges and centres of other boxes. `hx`/`hy` say which edges
 * move. Returns the snapped box and the guides to draw.
 */
export function snapResize(box: Box, hx: -1 | 0 | 1, hy: -1 | 0 | 1, others: Box[], slide: { w: number; h: number }, threshold: number, keepRatio = false): { box: Box; guides: Guide[] } {
  const xs = [0, slide.w / 2, slide.w, ...others.flatMap((o) => [o.x, o.x + o.w / 2, o.x + o.w])]
  const ys = [0, slide.h / 2, slide.h, ...others.flatMap((o) => [o.y, o.y + o.h / 2, o.y + o.h])]
  const near = (v: number, list: number[]) => {
    let best: number | undefined
    for (const t of list) if (Math.abs(t - v) <= threshold && (best === undefined || Math.abs(t - v) < Math.abs(best - v))) best = t
    return best
  }
  const out = { ...box }
  const guides: Guide[] = []
  let snapX: number | undefined
  let snapY: number | undefined
  if (hx === 1) {
    snapX = near(box.x + box.w, xs)
    if (snapX !== undefined) out.w = Math.max(4, snapX - box.x)
  } else if (hx === -1) {
    snapX = near(box.x, xs)
    if (snapX !== undefined) {
      out.w = Math.max(4, box.x + box.w - snapX)
      out.x = box.x + box.w - out.w
    }
  }
  if (hy === 1) {
    snapY = near(box.y + box.h, ys)
    if (snapY !== undefined) out.h = Math.max(4, snapY - box.y)
  } else if (hy === -1) {
    snapY = near(box.y, ys)
    if (snapY !== undefined) {
      out.h = Math.max(4, box.y + box.h - snapY)
      out.y = box.y + box.h - out.h
    }
  }
  if (keepRatio && hx && hy && (snapX !== undefined || snapY !== undefined)) {
    // Keep the ratio: the snapped axis wins, the other follows.
    const r = box.w / Math.max(0.001, box.h)
    if (snapX !== undefined) {
      const h = out.w / r
      if (hy === -1) out.y = box.y + box.h - h
      out.h = h
      snapY = undefined
    } else {
      const w = out.h * r
      if (hx === -1) out.x = box.x + box.w - w
      out.w = w
      snapX = undefined
    }
  }
  if (snapX !== undefined) guides.push(lineGuide('v', snapX, out, others, slide))
  if (snapY !== undefined) guides.push(lineGuide('h', snapY, out, others, slide))
  return { box: out, guides }
}

/** Snap a value to a grid. */
export function snapGrid(v: number, grid: number): number {
  return Math.round(v / grid) * grid
}
