import { type MouseEvent as RMouseEvent, type PointerEvent as RPointerEvent, useLayoutEffect, useRef, useState } from 'react'

import type { SlideElement } from '../model/schema'
import { SlideView } from '../render/SlideView'
import type { SlidesController } from './controller'
import { type Box, type Guide, bounds, intersects, resizeBox, snapGrid, snapMove, snapResize, union } from './geometry'
import { CommentMarkers, ContextBar, CropGhost, GridOverlay, PainterHint, PreviewOverlay, RemoteCarets, Rulers, TableSelection } from './StageExtras'
import { CellEditor } from './TableEditor'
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
  | { kind: 'crop'; x0: number; y0: number; hx: -1 | 0 | 1; hy: -1 | 0 | 1; el: SlideElement }
  | { kind: 'cropPan'; x0: number; y0: number; el: SlideElement }
  | { kind: 'cells'; id: string; r0: number; c0: number }

/** Full picture frame of a cropped image (slide units). */
function cropFrame(el: SlideElement) {
  const c = el.crop ?? { l: 0, t: 0, r: 0, b: 0 }
  const W = el.w / Math.max(0.05, 1 - c.l - c.r)
  const H = el.h / Math.max(0.05, 1 - c.t - c.b)
  return { x: el.x - c.l * W, y: el.y - c.t * H, w: W, h: H }
}

/** Cell under the pointer: "r:c" of the td. */
function cellAt(clientX: number, clientY: number): [number, number] | undefined {
  const td = document.elementsFromPoint(clientX, clientY).find((n) => n instanceof HTMLElement && n.dataset.cell) as HTMLElement | undefined
  if (!td) return undefined
  const [r, c] = td.dataset.cell!.split(':').map(Number)
  return [r, c]
}

export function Stage({ ctl }: { ctl: SlidesController }) {
  const deck = ctl.deck()
  const slide = ctl.currentSlide()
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

  if (!slide)
    return (
      <div className="os-stage-wrap">
        <div ref={wrap} className="os-stage" />
      </div>
    )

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
    if (target.closest('.os-handle, .os-rot-handle, [data-editing], .os-cell-editor, .os-ctxbar, .os-comment-marker, .os-preview')) return
    const p = toSlide(e)
    const hit = target.closest('[data-el-id]') as HTMLElement | null
    const id = hit?.dataset.elId
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    ctl.stopEditing(false)
    if (ctl.cellEdit) ctl.run('table.stopEdit')
    // Format painter: the click applies the format.
    if (ctl.painter && id && !ctl.readOnly) {
      ctl.run('format.painter', { apply: ctl.expandGroups([id]) })
      e.preventDefault()
      return
    }
    // Crop mode: drag the picture inside its frame.
    const cropEl = ctl.cropId ? els.find((x) => x.id === ctl.cropId) : undefined
    if (cropEl && id === cropEl.id) {
      ctl.undo.stopCapturing()
      drag.current = { kind: 'cropPan', x0: p.x, y0: p.y, el: cropEl }
      e.preventDefault()
      return
    }
    if (cropEl && id !== cropEl.id) ctl.run('image.crop', { on: false })
    // A click into a selected table selects cells (drag: a range).
    const hitEl = id ? els.find((x) => x.id === id) : undefined
    if (hitEl?.type === 'table' && ctl.selection.length === 1 && ctl.selection[0] === id && !e.shiftKey && !ctl.readOnly) {
      const cell = cellAt(e.clientX, e.clientY)
      if (cell) {
        ctl.run('table.selectCells', { id, r0: cell[0], c0: cell[1] })
        drag.current = { kind: 'cells', id: id!, r0: cell[0], c0: cell[1] }
        e.preventDefault()
        return
      }
    }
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
      if (ctl.snapToGrid && !e.altKey) {
        const gx = snapGrid(ub.x + dx, ctl.gridSize) - ub.x
        const gy = snapGrid(ub.y + dy, ctl.gridSize) - ub.y
        if (!g.some((x) => x.axis === 'v')) dx = gx
        if (!g.some((x) => x.axis === 'h')) dy = gy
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
        let r = resizeBox({ x: s.x, y: s.y, w: s.w, h: s.h, rot: s.rot }, d.hx, d.hy, dx, dy, { keepRatio: keep, min: line ? 0 : 4 })
        if (!s.rot && !e.altKey && !line) {
          if (ctl.snapToGrid) {
            const gx = (v: number) => snapGrid(v, ctl.gridSize)
            if (d.hx === 1) r = { ...r, w: Math.max(4, gx(r.x + r.w) - r.x) }
            if (d.hx === -1) r = { ...r, x: gx(r.x), w: Math.max(4, r.x + r.w - gx(r.x)) }
            if (d.hy === 1) r = { ...r, h: Math.max(4, gx(r.y + r.h) - r.y) }
            if (d.hy === -1) r = { ...r, y: gx(r.y), h: Math.max(4, r.y + r.h - gx(r.y)) }
            setGuides([])
          } else {
            const others = els.filter((x) => x.id !== s.id).map(bounds)
            const snapped = snapResize(r, d.hx, d.hy, others, size, 6 / scale, keep)
            r = snapped.box
            setGuides(snapped.guides)
          }
        }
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
    } else if (d.kind === 'crop') {
      // Move the crop edges; the picture keeps its place and scale.
      const f = cropFrame(d.el)
      const r = resizeBox({ x: d.el.x, y: d.el.y, w: d.el.w, h: d.el.h, rot: 0 }, d.hx, d.hy, p.x - d.x0, p.y - d.y0, { min: 8 })
      const x0 = Math.max(f.x, r.x)
      const y0 = Math.max(f.y, r.y)
      const x1 = Math.min(f.x + f.w, r.x + r.w)
      const y1 = Math.min(f.y + f.h, r.y + r.h)
      const crop = { l: (x0 - f.x) / f.w, t: (y0 - f.y) / f.h, r: (f.x + f.w - x1) / f.w, b: (f.y + f.h - y1) / f.h }
      ctl.model.updateElement(slide.id, d.el.id, { ...roundBox({ x: x0, y: y0, w: x1 - x0, h: y1 - y0 }), crop: roundCrop(crop) })
    } else if (d.kind === 'cropPan') {
      // Move the picture under the fixed frame.
      const f = cropFrame(d.el)
      const fx = Math.min(d.el.x, Math.max(d.el.x + d.el.w - f.w, f.x + (p.x - d.x0)))
      const fy = Math.min(d.el.y, Math.max(d.el.y + d.el.h - f.h, f.y + (p.y - d.y0)))
      const crop = { l: (d.el.x - fx) / f.w, t: (d.el.y - fy) / f.h, r: (fx + f.w - d.el.x - d.el.w) / f.w, b: (fy + f.h - d.el.y - d.el.h) / f.h }
      ctl.model.updateElement(slide.id, d.el.id, { crop: roundCrop(crop) })
    } else if (d.kind === 'cells') {
      const cell = cellAt(e.clientX, e.clientY)
      const s = ctl.tableSel
      if (cell && s && (s.r1 !== cell[0] || s.c1 !== cell[1])) ctl.run('table.selectCells', { id: d.id, r0: d.r0, c0: d.c0, r1: cell[0], c1: cell[1] })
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
    const cropping = ctl.cropId ? selected.find((x) => x.id === ctl.cropId) : undefined
    if (cropping) {
      ctl.undo.stopCapturing()
      drag.current = { kind: 'crop', x0: p.x, y0: p.y, hx, hy, el: cropping }
      return
    }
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
    if (!el || ctl.readOnly) return
    if (el.type === 'image' && !el.src) {
      ctl.select([id])
      ctl.pickImage?.()
      return
    }
    if (el.type === 'image') return ctl.run('image.crop', { id, on: true })
    if (el.type === 'chart') return ctl.run('chart.edit', { id })
    if (el.type === 'table') {
      const cell = cellAt(e.clientX, e.clientY)
      if (cell) ctl.run('table.editCell', { id, r: cell[0], c: cell[1] })
      return
    }
    ctl.startEditing(id)
  }

  const single = selected.length === 1 ? selected[0] : undefined
  const multiBox = selected.length > 1 ? union(selected.map(bounds)) : undefined
  const cropEl = single && ctl.cropId === single.id ? single : undefined
  const cellEdit = ctl.cellEdit && editingTable(ctl, els)

  return (
    <div className="os-stage-wrap">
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
          {ctl.ruler && <Rulers scale={scale} size={size} />}
          <SlideView
            slide={slide}
            size={size}
            theme={deck.theme}
            width={width}
            mode="edit"
            editingId={editing?.id}
            editingCell={cellEdit ? `${cellEdit.el.id}:${cellEdit.r}:${cellEdit.c}` : undefined}
          >
            {editing && <TextEditor key={editing.id} ctl={ctl} el={editing} theme={deck.theme} slideId={slide.id} />}
            {cellEdit && <CellEditor key={`${cellEdit.el.id}:${cellEdit.r}:${cellEdit.c}`} ctl={ctl} el={cellEdit.el} theme={deck.theme} slideId={slide.id} r={cellEdit.r} c={cellEdit.c} />}
          </SlideView>
          <div className="os-overlay">
            {ctl.gridlines && <GridOverlay scale={scale} size={size} grid={ctl.gridSize} />}
            {cropEl && <CropGhost el={cropEl} scale={scale} />}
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
            <RemoteCarets ctl={ctl} peers={peers} slideEl={slideRef.current} slideId={slide.id} />
            {selected.map((x) => (
              <div key={x.id} className={`os-sel-frame${selected.length > 1 ? ' is-multi' : ''}${cropEl ? ' is-crop' : ''}`} style={frameStyle(x, scale, 0)} />
            ))}
            {ctl.tableSel && <TableSelection ctl={ctl} slideEl={slideRef.current} scale={scale} />}
            {single && !ctl.readOnly && <SingleHandles el={single} scale={scale} onResize={startResize} onRotate={startRotate} crop={Boolean(cropEl)} />}
            {single && single.type === 'table' && !ctl.readOnly && (
              <span
                className="os-table-grip"
                title="Tabelle verschieben"
                style={{ left: single.x * scale, top: single.y * scale - 10, width: single.w * scale }}
                onPointerDown={(e) => {
                  e.stopPropagation()
                  e.preventDefault()
                  ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
                  const p = toSlide(e)
                  ctl.undo.stopCapturing()
                  drag.current = { kind: 'move', x0: p.x, y0: p.y, start: new Map([[single.id, single]]), moved: false }
                }}
                onPointerMove={onPointerMove}
                onPointerUp={onPointerUp}
              />
            )}
            {ctl.view !== 'master' && <CommentMarkers ctl={ctl} slide={slide} scale={scale} />}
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
          {ctl.preview && <PreviewOverlay ctl={ctl} width={width} />}
        </div>
      </div>
    </div>
    {/* Outside the scrolled content: never widens the stage. */}
    {single && !ctl.readOnly && !editing && !drag.current && <ContextBar ctl={ctl} el={single} scale={scale} />}
    {ctl.painter && <PainterHint />}
    </div>
  )
}

function editingTable(ctl: SlidesController, els: SlideElement[]) {
  const c = ctl.cellEdit!
  const el = els.find((x) => x.id === c.id && x.type === 'table')
  return el ? { el, r: c.r, c: c.c } : undefined
}

function roundCrop(c: { l: number; t: number; r: number; b: number }) {
  const k = (n: number) => Math.max(0, Math.round(n * 10000) / 10000)
  return { l: k(c.l), t: k(c.t), r: k(c.r), b: k(c.b) }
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
  crop,
}: {
  el: SlideElement
  scale: number
  onResize: (e: RPointerEvent, hx: -1 | 0 | 1, hy: -1 | 0 | 1) => void
  onRotate: (e: RPointerEvent, el: SlideElement) => void
  crop?: boolean
}) {
  const line = el.type === 'shape' && el.shape === 'line'
  const handles = line ? HANDLES.filter(([hx, hy]) => (hx === -1 && hy === -1) || (hx === 1 && hy === 1)) : HANDLES
  const cursorFor = (c: string) => (el.rot ? 'crosshair' : c)
  return (
    <div className="os-sel-frame" style={{ ...frameStyle(el, scale, 0), border: 'none' }}>
      {handles.map(([hx, hy, cursor]) => (
        <span
          key={`${hx}${hy}`}
          className={`os-handle${crop ? ' is-crop' : ''}`}
          data-handle={`${hx},${hy}`}
          style={{ left: `${(hx + 1) * 50}%`, top: `${(hy + 1) * 50}%`, cursor: cursorFor(cursor) }}
          onPointerDown={(e) => onResize(e, hx, hy)}
        />
      ))}
      {!line && !crop && (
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
