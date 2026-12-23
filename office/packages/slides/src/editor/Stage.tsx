import { type MouseEvent as RMouseEvent, type PointerEvent as RPointerEvent, useLayoutEffect, useRef, useState } from 'react'

import type { SlideElement } from '../model/schema'
import { SlideView } from '../render/SlideView'
import type { SlidesController } from './controller'
import { type Box, type Guide, bounds, intersects, resizeBox, snapMove, union } from './geometry'
import { TextEditor } from './TextEditor'

/*
 * The stage: the current slide scaled to fit (or zoomed), plus selection
 * frames, handles, smart guides, marquee and the selections of other users.
 * All pointer math is in slide units (pt).
 */

const GAP = 32
const HANDLES: [-1 | 0 | 1, -1 | 0 | 1, string][] = [
  [-1, -1, 'nwse-resize'],
  [0, -1, 'ns-resize'],
  [1, -1, 'nesw-resize'],
  [-1, 0, 'ew-resize'],
  [1, 0, 'ew-resize'],
  [-1, 1, 'nesw-resize'],
  [0, 1, 'ns-resize'],
  [1, 1, 'nwse-resize'],
]

type Drag =
  | { kind: 'move'; x0: number; y0: number; start: Map<string, SlideElement>; moved: boolean }
  | { kind: 'resize'; x0: number; y0: number; hx: -1 | 0 | 1; hy: -1 | 0 | 1; start: Map<string, SlideElement>; box: Box; single: boolean }
  | { kind: 'rotate'; el: SlideElement; cx: number; cy: number }
  | { kind: 'marquee'; x0: number; y0: number; add: boolean; base: string[] }

export function Stage({ ctl }: { ctl: SlidesController }) {
  const deck = ctl.deck()
  const slide = deck.slides.find((s) => s.id === ctl.slideId)
  const wrap = useRef<HTMLDivElement>(null)
  const slideRef = useRef<HTMLDivElement>(null)
  const [avail, setAvail] = useState({ w: 800, h: 450 })
  const drag = useRef<Drag | null>(null)
  const [guides, setGuides] = useState<Guide[]>([])
  const [marquee, setMarquee] = useState<Box | null>(null)

  useLayoutEffect(() => {
    const el = wrap.current
    if (!el) return
    const update = () => setAvail({ w: el.clientWidth, h: el.clientHeight })
    update()
    const ro = new ResizeObserver(update)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  const size = deck.size
  const fit = Math.max(0.05, Math.min((avail.w - GAP * 2) / size.w, (avail.h - GAP * 2) / size.h))
  ctl.fitScale = fit
  const scale = ctl.zoom === 'fit' ? fit : ctl.zoom
  const width = Math.round(size.w * scale)
  const height = Math.round(size.h * scale)

  if (!slide) return <div ref={wrap} className="os-stage" />

  const els = slide.elements
  const selected = els.filter((e) => ctl.selection.includes(e.id))
  const editing = ctl.editingId ? els.find((e) => e.id === ctl.editingId) : undefined
  const peers = ctl.peers().filter((p) => p.slide === slide.id)

  const toSlide = (e: { clientX: number; clientY: number }) => {
    const r = slideRef.current!.getBoundingClientRect()
    return { x: (e.clientX - r.left) / scale, y: (e.clientY - r.top) / scale }
  }

  const onPointerDown = (e: RPointerEvent) => {
    if (e.button !== 0) return
    const target = e.target as HTMLElement
    if (target.closest('.os-handle, .os-rot-handle, [data-editing]')) return
    const p = toSlide(e)
    const hit = target.closest('[data-el-id]') as HTMLElement | null
    const id = hit?.dataset.elId
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    ctl.stopEditing(false)
    if (id && !ctl.readOnly) {
      const additive = e.shiftKey || e.ctrlKey || e.metaKey
      if (additive) ctl.select([id], 'toggle')
      else if (!ctl.selection.includes(id)) ctl.select([id])
      const start = new Map(ctl.selectedElements().map((x) => [x.id, x]))
      ctl.undo.stopCapturing()
      drag.current = { kind: 'move', x0: p.x, y0: p.y, start, moved: false }
    } else if (id) {
      ctl.select([id])
    } else {
      const add = e.shiftKey || e.ctrlKey || e.metaKey
      if (!add) ctl.select([])
      drag.current = { kind: 'marquee', x0: p.x, y0: p.y, add, base: add ? [...ctl.selection] : [] }
    }
    e.preventDefault()
    ;(e.currentTarget as HTMLElement).closest<HTMLElement>('.os-root')?.focus({ preventScroll: true })
  }

  const onPointerMove = (e: RPointerEvent) => {
    const d = drag.current
    if (!d) return
    const p = toSlide(e)
    if (d.kind === 'move') {
      let dx = p.x - d.x0
      let dy = p.y - d.y0
      if (!d.moved && Math.hypot(dx * scale, dy * scale) < 3) return
      d.moved = true
      if (e.shiftKey) {
        if (Math.abs(dx) > Math.abs(dy)) dy = 0
        else dx = 0
      }
      const startBoxes = [...d.start.values()].map(bounds)
      const ub = union(startBoxes)!
      let g: Guide[] = []
      if (!e.altKey) {
        const others = els.filter((x) => !d.start.has(x.id)).map(bounds)
        const snap = snapMove({ ...ub, x: ub.x + dx, y: ub.y + dy }, others, size, 6 / scale)
        dx += snap.dx
        dy += snap.dy
        g = snap.guides
      }
      setGuides(g)
      ctl.model.transact(() => {
        for (const s of d.start.values()) ctl.model.updateElement(slide.id, s.id, { x: Math.round((s.x + dx) * 10) / 10, y: Math.round((s.y + dy) * 10) / 10 })
      })
    } else if (d.kind === 'resize') {
      const dx = p.x - d.x0
      const dy = p.y - d.y0
      if (d.single) {
        const s = [...d.start.values()][0]
        const line = s.type === 'shape' && s.shape === 'line'
        const keep = (s.type === 'image' || s.type === 'icon') !== e.shiftKey
        const r = resizeBox({ x: s.x, y: s.y, w: s.w, h: s.h, rot: s.rot }, d.hx, d.hy, dx, dy, { keepRatio: keep, min: line ? 0 : 4 })
        ctl.model.updateElement(slide.id, s.id, roundBox(r))
      } else {
        const r = resizeBox({ ...d.box, rot: 0 }, d.hx, d.hy, dx, dy, { keepRatio: e.shiftKey })
        const sx = r.w / Math.max(d.box.w, 0.01)
        const sy = r.h / Math.max(d.box.h, 0.01)
        ctl.model.transact(() => {
          for (const s of d.start.values()) {
            ctl.model.updateElement(slide.id, s.id, roundBox({ x: r.x + (s.x - d.box.x) * sx, y: r.y + (s.y - d.box.y) * sy, w: s.w * sx, h: s.h * sy }))
          }
        })
      }
    } else if (d.kind === 'rotate') {
      let a = (Math.atan2(p.y - d.cy, p.x - d.cx) * 180) / Math.PI + 90
      a = ((a % 360) + 360) % 360
      if (e.shiftKey) a = Math.round(a / 15) * 15
      else for (const t of [0, 90, 180, 270, 360]) if (Math.abs(a - t) < 3) a = t
      ctl.model.updateElement(slide.id, d.el.id, { rot: Math.round((a % 360) * 10) / 10 })
    } else if (d.kind === 'marquee') {
      const box = { x: Math.min(d.x0, p.x), y: Math.min(d.y0, p.y), w: Math.abs(p.x - d.x0), h: Math.abs(p.y - d.y0) }
      setMarquee(box)
      const hits = els.filter((x) => intersects(bounds(x), box)).map((x) => x.id)
      const next = [...new Set([...d.base, ...hits])]
      if (next.join() !== ctl.selection.join()) ctl.select(next)
    }
  }

  const onPointerUp = () => {
    const d = drag.current
    drag.current = null
    setGuides([])
    setMarquee(null)
    if (d && d.kind !== 'marquee') ctl.undo.stopCapturing()
  }

  const startResize = (e: RPointerEvent, hx: -1 | 0 | 1, hy: -1 | 0 | 1) => {
    e.stopPropagation()
    e.preventDefault()
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    const p = toSlide(e)
    const start = new Map(selected.map((x) => [x.id, x]))
    ctl.stopEditing(false)
    ctl.undo.stopCapturing()
    drag.current = { kind: 'resize', x0: p.x, y0: p.y, hx, hy, start, box: union(selected.map(bounds))!, single: selected.length === 1 }
  }

  const startRotate = (e: RPointerEvent, el: SlideElement) => {
    e.stopPropagation()
    e.preventDefault()
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    ctl.undo.stopCapturing()
    drag.current = { kind: 'rotate', el, cx: el.x + el.w / 2, cy: el.y + el.h / 2 }
  }

  const onDoubleClick = (e: RMouseEvent) => {
    // Pointer capture retargets the click to the stage: look up what is under the pointer.
    const under = document.elementsFromPoint(e.clientX, e.clientY).find((n) => n.closest('[data-el-id]') && slideRef.current?.contains(n))
    const hit = under?.closest('[data-el-id]') as HTMLElement | null
    const id = hit?.dataset.elId
    if (!id) return
    const el = els.find((x) => x.id === id)
    if (!el) return
    if (el.type === 'image' && !el.src) {
      ctl.select([id])
      ctl.pickImage?.()
      return
    }
    ctl.startEditing(id)
  }

  const single = selected.length === 1 ? selected[0] : undefined
  const multiBox = selected.length > 1 ? union(selected.map(bounds)) : undefined

  return (
    <div
      ref={wrap}
      className="os-stage"
      onPointerDown={onPointerDown}
      onPointerMove={onPointerMove}
      onPointerUp={onPointerUp}
      onPointerCancel={onPointerUp}
      onDoubleClick={onDoubleClick}
    >
      <div className="os-stage-pad">
        <div ref={slideRef} className="os-stage-slide" style={{ width, height }} data-testid="stage-slide">
          <SlideView slide={slide} size={size} theme={deck.theme} width={width} mode="edit" editingId={editing?.id}>
            {editing && <TextEditor key={editing.id} ctl={ctl} el={editing} theme={deck.theme} slideId={slide.id} />}
          </SlideView>
          <div className="os-overlay">
            {peers.map((peer) =>
              els
                .filter((x) => peer.sel.includes(x.id))
                .map((x) => (
                  <div key={`${peer.clientId}-${x.id}`} className="os-peer-frame" data-peer={peer.user.name} style={{ ...frameStyle(x, scale, 3), borderColor: peer.user.color }}>
                    {x.id === peer.sel[0] && (
                      <span className="os-peer-label" style={{ background: peer.user.color, transform: x.rot ? `rotate(${-x.rot}deg)` : undefined, transformOrigin: '0 100%' }}>
                        {peer.user.name}
                        {peer.editing === x.id ? ' bearbeitet' : ''}
                      </span>
                    )}
                  </div>
                )),
            )}
            {selected.map((x) => (
              <div key={x.id} className={`os-sel-frame${selected.length > 1 ? ' is-multi' : ''}`} style={frameStyle(x, scale, 0)} />
            ))}
            {single && !ctl.readOnly && <SingleHandles el={single} scale={scale} onResize={startResize} onRotate={startRotate} />}
            {multiBox && !ctl.readOnly && (
              <div className="os-sel-frame" style={{ left: multiBox.x * scale, top: multiBox.y * scale, width: multiBox.w * scale, height: multiBox.h * scale }}>
                {HANDLES.map(([hx, hy, cursor]) => (
                  <span
                    key={`${hx}${hy}`}
                    className="os-handle"
                    data-handle={`${hx},${hy}`}
                    style={{ left: `${(hx + 1) * 50}%`, top: `${(hy + 1) * 50}%`, cursor }}
                    onPointerDown={(e) => startResize(e, hx, hy)}
                  />
                ))}
              </div>
            )}
            {guides.map((g, i) => (
              <GuideView key={i} g={g} scale={scale} />
            ))}
            {marquee && <div className="os-marquee" style={{ left: marquee.x * scale, top: marquee.y * scale, width: marquee.w * scale, height: marquee.h * scale }} />}
          </div>
        </div>
      </div>
    </div>
  )
}

function roundBox(b: Box): Box {
  const r = (n: number) => Math.round(n * 10) / 10
  return { x: r(b.x), y: r(b.y), w: r(b.w), h: r(b.h) }
}

function frameStyle(x: SlideElement, scale: number, pad: number) {
  return {
    left: x.x * scale - pad,
    top: x.y * scale - pad,
    width: Math.max(1, x.w * scale + pad * 2),
    height: Math.max(1, x.h * scale + pad * 2),
    transform: x.rot ? `rotate(${x.rot}deg)` : undefined,
  }
}

function SingleHandles({
  el,
  scale,
  onResize,
  onRotate,
}: {
  el: SlideElement
  scale: number
  onResize: (e: RPointerEvent, hx: -1 | 0 | 1, hy: -1 | 0 | 1) => void
  onRotate: (e: RPointerEvent, el: SlideElement) => void
}) {
  const line = el.type === 'shape' && el.shape === 'line'
  const handles = line ? HANDLES.filter(([hx, hy]) => (hx === -1 && hy === -1) || (hx === 1 && hy === 1)) : HANDLES
  const cursorFor = (c: string) => (el.rot ? 'crosshair' : c)
  return (
    <div className="os-sel-frame" style={{ ...frameStyle(el, scale, 0), border: 'none' }}>
      {handles.map(([hx, hy, cursor]) => (
        <span
          key={`${hx}${hy}`}
          className="os-handle"
          data-handle={`${hx},${hy}`}
          style={{ left: `${(hx + 1) * 50}%`, top: `${(hy + 1) * 50}%`, cursor: cursorFor(cursor) }}
          onPointerDown={(e) => onResize(e, hx, hy)}
        />
      ))}
      {!line && (
        <>
          <span className="os-rot-stem" style={{ left: '50%', top: -20, height: 20 }} />
          <span className="os-rot-handle" data-handle="rotate" style={{ left: '50%', top: -22 }} onPointerDown={(e) => onRotate(e, el)} />
        </>
      )}
    </div>
  )
}

function GuideView({ g, scale }: { g: Guide; scale: number }) {
  if (g.gaps) {
    // Equal spacing: short bars in each gap.
    return (
      <>
        {g.gaps.map(([a, b], i) =>
          g.axis === 'h' ? (
            <div key={i} className="os-gap" style={{ left: a * scale, top: g.pos * scale - 4, width: (b - a) * scale, height: 8, borderLeftWidth: 1, borderRightWidth: 1, borderTopWidth: 0 }}>
              <div className="os-guide" style={{ left: 0, right: 0, top: 3.5, height: 1 }} />
            </div>
          ) : (
            <div key={i} className="os-gap" style={{ top: a * scale, left: g.pos * scale - 4, height: (b - a) * scale, width: 8, borderTopWidth: 1, borderBottomWidth: 1 }}>
              <div className="os-guide" style={{ top: 0, bottom: 0, left: 3.5, width: 1 }} />
            </div>
          ),
        )}
      </>
    )
  }
  return g.axis === 'v' ? (
    <div className="os-guide" data-guide="v" style={{ left: g.pos * scale - 0.5, top: g.from * scale, width: 1, height: (g.to - g.from) * scale }} />
  ) : (
    <div className="os-guide" data-guide="h" style={{ top: g.pos * scale - 0.5, left: g.from * scale, height: 1, width: (g.to - g.from) * scale }} />
  )
}
