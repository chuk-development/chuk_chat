import {
  BarChart3,
  Columns3,
  Crop,
  ImageUp,
  MessageSquare,
  Paintbrush,
  RotateCcw,
  Rows3,
  TableCellsMerge,
  TableCellsSplit,
  Trash2,
} from 'lucide-react'
import { type PointerEvent as RPointerEvent, type ReactNode, useEffect, useLayoutEffect, useMemo, useState } from 'react'
import type * as Y from 'yjs'

import { animPlan, stepDuration } from '../model/anim'
import { listComments } from '../model/comments'
import { TABLE_STYLES } from '../model/design'
import { CHART_KINDS, type SlideElement, type SlideSnapshot } from '../model/schema'
import { useSrc } from '../render/blobs'
import { SlideView } from '../render/SlideView'
import { type CaretJson, rangeRects, resolveCaret } from './carets'
import type { RemotePeer, SlidesController } from './controller'
import { TransitionStage } from './Present'

/* Extra layers of the stage: grid, rulers, comment markers, remote carets, crop frame, table selection, context bars, previews. */

export function GridOverlay({ scale, size, grid }: { scale: number; size: { w: number; h: number }; grid: number }) {
  const step = grid * scale
  return (
    <div
      className="os-grid"
      data-testid="gridlines"
      style={{
        width: size.w * scale,
        height: size.h * scale,
        backgroundImage: `linear-gradient(to right, rgba(113,113,122,0.18) 1px, transparent 1px), linear-gradient(to bottom, rgba(113,113,122,0.18) 1px, transparent 1px)`,
        backgroundSize: `${step}px ${step}px`,
      }}
    />
  )
}

const CM = 28.3465

/** Rulers in cm, zero at the slide centre (like PowerPoint). */
export function Rulers({ scale, size }: { scale: number; size: { w: number; h: number } }) {
  const ticks = (len: number) => {
    const half = len / 2 / CM
    const out: { pos: number; major: boolean; label?: string }[] = []
    for (let k = Math.ceil(-half * 2) / 2; k <= half; k += 0.5) {
      const major = Number.isInteger(k)
      out.push({ pos: (len / 2 + k * CM) * scale, major, label: major ? String(Math.abs(k)) : undefined })
    }
    return out
  }
  return (
    <>
      <div className="os-ruler is-h" data-testid="ruler" style={{ width: size.w * scale }}>
        {ticks(size.w).map((t, i) => (
          <span key={i} className={t.major ? 'is-major' : ''} style={{ left: t.pos }}>
            {t.label !== undefined && <b>{t.label}</b>}
          </span>
        ))}
      </div>
      <div className="os-ruler is-v" style={{ height: size.h * scale }}>
        {ticks(size.h).map((t, i) => (
          <span key={i} className={t.major ? 'is-major' : ''} style={{ top: t.pos }}>
            {t.label !== undefined && <b>{t.label}</b>}
          </span>
        ))}
      </div>
    </>
  )
}

/** Speech bubble at the top right of each element (or slide) with open comments. */
export function CommentMarkers({ ctl, slide, scale }: { ctl: SlidesController; slide: SlideSnapshot; scale: number }) {
  const threads = listComments(ctl.model.doc).filter((t) => t.slideId === slide.id && !t.resolved)
  if (!threads.length) return null
  const groups = new Map<string, typeof threads>()
  for (const t of threads) {
    const key = t.elementId && slide.elements.some((e) => e.id === t.elementId) ? t.elementId : '__slide'
    groups.set(key, [...(groups.get(key) ?? []), t])
  }
  return (
    <>
      {[...groups.entries()].map(([key, list]) => {
        const el = slide.elements.find((e) => e.id === key)
        const x = el ? (el.x + el.w) * scale : ctl.model.size.w * scale - 8
        const y = el ? el.y * scale : 8
        const active = list.some((t) => t.id === ctl.activeComment)
        return (
          <button
            key={key}
            type="button"
            className={`os-comment-marker${active ? ' is-active' : ''}`}
            data-testid="comment-marker"
            data-comment-anchor={key}
            title={`${list.length} Kommentar${list.length > 1 ? 'e' : ''}`}
            style={{ left: x - 4, top: y - 14 }}
            onPointerDown={(e) => e.stopPropagation()}
            onClick={(e) => {
              e.stopPropagation()
              ctl.run('setActiveComment', { id: list[0].id })
            }}
          >
            <MessageSquare size={13} />
            <span>{list.length}</span>
          </button>
        )
      })}
    </>
  )
}

interface CaretBox {
  key: string
  color: string
  name: string
  caret?: { x: number; y: number; h: number }
  sel: { x: number; y: number; w: number; h: number }[]
}

/** Carets and selections of other users inside text boxes and table cells, with name labels. */
export function RemoteCarets({ ctl, peers, slideEl, slideId }: { ctl: SlidesController; peers: RemotePeer[]; slideEl: HTMLElement | null; slideId: string }) {
  const [boxes, setBoxes] = useState<CaretBox[]>([])
  const version = ctl.getVersion()
  useLayoutEffect(() => {
    if (!slideEl) return
    const base = slideEl.getBoundingClientRect()
    const out: CaretBox[] = []
    for (const p of peers) {
      const c = p.caret as CaretJson | undefined
      if (!c || p.slide !== slideId) continue
      let yt: Y.Text | undefined
      let root: Element | null = null
      if (c.cell) {
        const el = ctl.model.yElement(slideId, c.el)
        const cells = el?.get('cells') as Y.Map<unknown> | undefined
        const rowIds = (el?.get('rowIds') as Y.Array<string> | undefined)?.toArray()
        const colIds = (el?.get('colIds') as Y.Array<string> | undefined)?.toArray()
        const key = rowIds && colIds ? `${rowIds[c.cell[0]]}:${colIds[c.cell[1]]}` : `${c.cell[0]}:${c.cell[1]}`
        const v = cells?.get(key)
        yt = v && typeof v === 'object' && 'toDelta' in (v as object) ? (v as Y.Text) : undefined
        root = slideEl.querySelector(`[data-el-id="${c.el}"] [data-cell="${c.cell[0]}:${c.cell[1]}"]`)
        if (ctl.cellEdit && ctl.cellEdit.id === c.el && ctl.cellEdit.r === c.cell[0] && ctl.cellEdit.c === c.cell[1]) root = null
      } else {
        yt = ctl.model.yText(slideId, c.el)
        root = slideEl.querySelector(`[data-edit-id="${c.el}"] .ql-editor`) ?? slideEl.querySelector(`[data-text-of="${c.el}"]`)
      }
      if (!yt || !root) continue
      const pos = resolveCaret(ctl.model.doc, yt, c)
      if (!pos) continue
      const sel = pos.length ? rangeRects(root, pos.index, pos.length).map((r) => ({ x: r.left - base.left, y: r.top - base.top, w: r.width, h: r.height })) : []
      const caretRects = rangeRects(root, pos.index + pos.length, 0)
      const cr = caretRects[0]
      out.push({ key: `${p.clientId}`, color: p.user.color, name: p.user.name, sel, ...(cr ? { caret: { x: cr.left - base.left, y: cr.top - base.top, h: cr.height } } : {}) })
    }
    if (JSON.stringify(out) !== JSON.stringify(boxes)) setBoxes(out)
  })
  void version
  return (
    <>
      {boxes.map((b) => (
        <div key={b.key} className="os-remote-caret" data-testid="remote-caret" data-peer={b.name}>
          {b.sel.map((s, i) => (
            <span key={i} className="os-remote-sel" style={{ left: s.x, top: s.y, width: s.w, height: s.h, background: b.color }} />
          ))}
          {b.caret && (
            <span className="os-remote-bar" style={{ left: b.caret.x - 1, top: b.caret.y, height: b.caret.h, background: b.color }}>
              <span className="os-remote-name" style={{ background: b.color }}>
                {b.name}
              </span>
            </span>
          )}
        </div>
      ))}
    </>
  )
}

/** Crop mode: the whole picture faintly outside the frame. */
export function CropGhost({ el, scale }: { el: SlideElement; scale: number }) {
  const src = useSrc(el.src)
  const c = el.crop ?? { l: 0, t: 0, r: 0, b: 0 }
  const W = el.w / Math.max(0.05, 1 - c.l - c.r)
  const H = el.h / Math.max(0.05, 1 - c.t - c.b)
  if (!src) return null
  return (
    <div className="os-crop-ghost" style={{ left: (el.x - c.l * W) * scale, top: (el.y - c.t * H) * scale, width: W * scale, height: H * scale, transform: el.rot ? `rotate(${el.rot}deg)` : undefined }}>
      <img src={src} alt="" draggable={false} />
    </div>
  )
}

/** Highlight of the selected table cells. */
export function TableSelection({ ctl, slideEl, scale }: { ctl: SlidesController; slideEl: HTMLElement | null; scale: number }) {
  const s = ctl.tableSel
  const [rect, setRect] = useState<{ x: number; y: number; w: number; h: number } | null>(null)
  useLayoutEffect(() => {
    if (!s || !slideEl) return setRect(null)
    const base = slideEl.getBoundingClientRect()
    const rs = [Math.min(s.r0, s.r1), Math.max(s.r0, s.r1)]
    const cs = [Math.min(s.c0, s.c1), Math.max(s.c0, s.c1)]
    let x0 = Infinity
    let y0 = Infinity
    let x1 = -Infinity
    let y1 = -Infinity
    for (const td of slideEl.querySelectorAll<HTMLElement>(`[data-el-id="${s.id}"] [data-cell]`)) {
      const [r, c] = td.dataset.cell!.split(':').map(Number)
      const rsSpan = Number(td.getAttribute('rowspan') ?? 1)
      const csSpan = Number(td.getAttribute('colspan') ?? 1)
      if (r + rsSpan - 1 < rs[0] || r > rs[1] || c + csSpan - 1 < cs[0] || c > cs[1]) continue
      const b = td.getBoundingClientRect()
      x0 = Math.min(x0, b.left)
      y0 = Math.min(y0, b.top)
      x1 = Math.max(x1, b.right)
      y1 = Math.max(y1, b.bottom)
    }
    const next = Number.isFinite(x0) ? { x: x0 - base.left, y: y0 - base.top, w: x1 - x0, h: y1 - y0 } : null
    if (JSON.stringify(next) !== JSON.stringify(rect)) setRect(next)
  })
  void scale
  if (!rect) return null
  return <div className="os-cell-sel" data-testid="cell-selection" style={{ left: rect.x, top: rect.y, width: rect.w, height: rect.h }} />
}

function Tb({ label, children, onClick, on, testId }: { label: string; children: ReactNode; onClick: () => void; on?: boolean; testId?: string }) {
  return (
    <button type="button" className={`os-ctx-btn${on ? ' is-on' : ''}`} title={label} aria-label={label} data-testid={testId} onPointerDown={(e) => e.stopPropagation()} onClick={onClick}>
      {children}
    </button>
  )
}

/** Small toolbar above a selected table, picture or chart. */
export function ContextBar({ ctl, el, scale }: { ctl: SlidesController; el: SlideElement; scale: number }) {
  void scale
  const run = (c: string, a?: unknown) => {
    try {
      ctl.run(c, a)
    } catch {
      /* commands report through state */
    }
  }
  let body: ReactNode = null
  if (el.type === 'table') {
    body = (
      <>
        <Tb label="Zeile oberhalb einfügen" testId="tbl-row-above" onClick={() => run('table.insertRow', { where: 'above' })}>
          <Rows3 size={15} />
          <small>Oben</small>
        </Tb>
        <Tb label="Zeile unterhalb einfügen" testId="tbl-row-below" onClick={() => run('table.insertRow', { where: 'below' })}>
          <Rows3 size={15} />
          <small>Unten</small>
        </Tb>
        <Tb label="Spalte links einfügen" testId="tbl-col-left" onClick={() => run('table.insertCol', { where: 'left' })}>
          <Columns3 size={15} />
          <small>Links</small>
        </Tb>
        <Tb label="Spalte rechts einfügen" testId="tbl-col-right" onClick={() => run('table.insertCol', { where: 'right' })}>
          <Columns3 size={15} />
          <small>Rechts</small>
        </Tb>
        <Tb label="Zeile löschen" testId="tbl-row-del" onClick={() => run('table.deleteRow')}>
          <Trash2 size={15} />
          <small>Zeile</small>
        </Tb>
        <Tb label="Spalte löschen" testId="tbl-col-del" onClick={() => run('table.deleteCol')}>
          <Trash2 size={15} />
          <small>Spalte</small>
        </Tb>
        <span className="os-ctx-sep" />
        <Tb label="Zellen verbinden" testId="tbl-merge" onClick={() => run('table.merge')}>
          <TableCellsMerge size={15} />
        </Tb>
        <Tb label="Zellen teilen" testId="tbl-unmerge" onClick={() => run('table.unmerge')}>
          <TableCellsSplit size={15} />
        </Tb>
        <label className="os-ctx-color" title="Zellfarbe">
          <span style={{ background: '#fde68a' }} />
          <input type="color" aria-label="Zellfarbe" data-testid="tbl-fill" onPointerDown={(e) => e.stopPropagation()} onChange={(e) => run('table.cellStyle', { fill: e.target.value })} />
        </label>
        <select
          className="os-ctx-select"
          aria-label="Tabellenformat"
          data-testid="tbl-style"
          value={el.tableStyle ?? 'akzent'}
          onPointerDown={(e) => e.stopPropagation()}
          onChange={(e) => run('table.style', { style: e.target.value })}
        >
          {TABLE_STYLES.map((s) => (
            <option key={s.id} value={s.id}>
              {s.name}
            </option>
          ))}
        </select>
        <Tb label="Kopfzeile" on={el.headerRow !== false} onClick={() => run('table.style', { headerRow: el.headerRow === false })}>
          <small>Kopf</small>
        </Tb>
        <Tb label="Gebänderte Zeilen" on={el.bandRows !== false} onClick={() => run('table.style', { bandRows: el.bandRows === false })}>
          <small>Bänder</small>
        </Tb>
      </>
    )
  } else if (el.type === 'image' && el.src) {
    body = (
      <>
        <Tb label="Zuschneiden" testId="img-crop" on={ctl.cropId === el.id} onClick={() => run('image.crop')}>
          <Crop size={15} />
          <small>Zuschneiden</small>
        </Tb>
        <Tb label="Bild ersetzen" testId="img-replace" onClick={() => run('image.replace')}>
          <ImageUp size={15} />
          <small>Ersetzen</small>
        </Tb>
        <Tb label="Bild zurücksetzen" testId="img-reset" onClick={() => run('image.reset')}>
          <RotateCcw size={15} />
        </Tb>
        <select
          className="os-ctx-select"
          aria-label="Filter"
          data-testid="img-filter"
          value={el.filter?.grayscale ? 'grayscale' : el.filter?.sepia ? 'sepia' : el.filter?.saturate !== undefined ? 'washout' : el.filter?.contrast ? 'contrast' : el.filter?.brightness ? (el.filter.brightness > 1 ? 'bright' : 'dark') : 'none'}
          onPointerDown={(e) => e.stopPropagation()}
          onChange={(e) => run('image.filter', { preset: e.target.value })}
        >
          <option value="none">Ohne Filter</option>
          <option value="grayscale">Graustufen</option>
          <option value="sepia">Sepia</option>
          <option value="bright">Heller</option>
          <option value="dark">Dunkler</option>
          <option value="contrast">Mehr Kontrast</option>
          <option value="washout">Verwaschen</option>
        </select>
      </>
    )
  } else if (el.type === 'chart') {
    body = (
      <>
        <Tb label="Daten bearbeiten" testId="chart-edit" onClick={() => run('chart.edit', { id: el.id })}>
          <BarChart3 size={15} />
          <small>Daten bearbeiten</small>
        </Tb>
        <select
          className="os-ctx-select"
          aria-label="Diagrammtyp"
          data-testid="chart-kind"
          value={el.chart?.kind}
          onPointerDown={(e) => e.stopPropagation()}
          onChange={(e) => run('chart.type', { kind: e.target.value })}
        >
          {CHART_KINDS.map((k) => (
            <option key={k} value={k}>
              {CHART_NAMES[k]}
            </option>
          ))}
        </select>
      </>
    )
  } else return null
  return (
    <div className="os-ctxbar" data-testid={`ctxbar-${el.type}`} onPointerDown={(e) => e.stopPropagation()}>
      {body}
    </div>
  )
}

export const CHART_NAMES: Record<string, string> = {
  bar: 'Säulen',
  barH: 'Balken',
  stacked: 'Gestapelte Säulen',
  line: 'Linie',
  area: 'Fläche',
  pie: 'Kreis',
  doughnut: 'Ring',
  scatter: 'Punkte (XY)',
}

/** Format painter cursor hint. */
export function PainterHint() {
  return (
    <div className="os-painter-hint" data-testid="painter-hint">
      <Paintbrush size={14} /> Format übertragen: Element anklicken (Esc bricht ab)
    </div>
  )
}

/** Transition or animation preview over the stage slide. Ends by itself or on click. */
export function PreviewOverlay({ ctl, width }: { ctl: SlidesController; width: number }) {
  const pv = ctl.preview!
  const deck = ctl.deck()
  const slides = deck.slides
  const i = slides.findIndex((s) => s.id === pv.slideId)
  const slide = slides[i]
  const plan = useMemo(() => (slide ? animPlan(slide.elements) : undefined), [slide])
  const [step, setStep] = useState(pv.kind === 'animation' ? 0 : 0)
  const blank: SlideSnapshot | null = useMemo(() => (slide ? { ...slide, id: 'preview-blank', elements: [], background: { color: '#000000' }, overlay: undefined, underlay: undefined } : null), [slide])
  const prev = pv.kind === 'transition' ? (slides[i - 1] ?? blank) : null

  useEffect(() => {
    if (!slide || !plan) return
    if (pv.kind === 'transition') {
      const t = setTimeout(() => ctl.run('preview.stop'), (slide.transition?.duration ?? 500) + 600)
      return () => clearTimeout(t)
    }
    if (step > plan.steps) {
      const t = setTimeout(() => ctl.run('preview.stop'), 500)
      return () => clearTimeout(t)
    }
    const t = setTimeout(() => setStep((s) => s + 1), step === 0 ? stepDuration(plan, 0) + 400 : stepDuration(plan, step) + 500)
    return () => clearTimeout(t)
  }, [ctl, pv.key, step, slide, plan, pv.kind])

  if (!slide) return null
  const height = (width * deck.size.h) / deck.size.w
  return (
    <div
      className="os-preview"
      data-testid="preview"
      data-kind={pv.kind}
      data-step={step}
      style={{ width, height }}
      onPointerDown={(e) => {
        e.stopPropagation()
        ctl.run('preview.stop')
      }}
    >
      {pv.kind === 'transition' ? (
        <TransitionStage key={pv.key} slide={slide} prev={prev} back={false} deck={deck} width={width} step={99} play={false} />
      ) : (
        <SlideView slide={slide} size={deck.size} theme={deck.theme} width={width} mode="present" step={Math.min(step, plan?.steps ?? 0)} plan={plan} play />
      )}
    </div>
  )
}

export type { RPointerEvent }
