import { ChevronLeft, ChevronRight, Eraser, Highlighter, MonitorUp, MousePointer2, PanelsTopLeft, Pause, PenLine, Play, RotateCcw, Square, Trash2, X } from 'lucide-react'
import { type PointerEvent as RPointerEvent, type ReactNode, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { createPortal } from 'react-dom'

import { animPlan } from '../model/anim'
import type { DeckSnapshot, Direction, SlideElement, SlideSnapshot, SlideTransition } from '../model/schema'
import { SlideView } from '../render/SlideView'
import type { PresentState, SlidesController } from './controller'

/*
 * Present mode: full screen with transitions (fade, push, wipe, zoom,
 * cover, morph), click effects with start, duration and delay, slide
 * timings, keyboard and touch navigation, black/white screen, laser,
 * pen/highlighter/eraser (drawings are not saved), the rehearsal clock, and
 * the presenter view (current, next, notes, timer, thumbnail strip) as a
 * split view or in its own window.
 *
 * Keys: Right, Down, Space, Enter, PageDown, N = next; Left, Up, Backspace,
 * PageUp, P = back; Home/End; number + Enter = go to slide; B / W = black /
 * white screen; L = laser; R = presenter view; Ctrl+P pen, Ctrl+I
 * highlighter, Ctrl+E eraser, Ctrl+A arrow, E = clear drawings; Esc = end.
 * Touch: tap = next, swipe left/right.
 */

export interface Stroke {
  tool: 'pen' | 'highlighter'
  color: string
  points: [number, number][]
}

function useWindowSize(win: Window = window) {
  const [s, set] = useState({ w: win.innerWidth, h: win.innerHeight })
  useEffect(() => {
    const on = () => set({ w: win.innerWidth, h: win.innerHeight })
    win.addEventListener('resize', on)
    return () => win.removeEventListener('resize', on)
  }, [win])
  return s
}

function useNow(ms = 1000) {
  const [now, setNow] = useState(Date.now())
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), ms)
    return () => clearInterval(t)
  }, [ms])
  return now
}

export function fmtTime(ms: number) {
  const s = Math.floor(Math.max(0, ms) / 1000)
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const sec = s % 60
  const mm = String(m).padStart(2, '0')
  const ss = String(sec).padStart(2, '0')
  return h ? `${h}:${mm}:${ss}` : `${mm}:${ss}`
}

function handleKey(ctl: SlidesController, e: KeyboardEvent, digits: { current: string }, clearSlide: () => void) {
  const k = e.key
  const mod = e.ctrlKey || e.metaKey
  let used = true
  if (mod && (k === 'p' || k === 'P')) ctl.run('present.pen', { tool: 'pen' })
  else if (mod && (k === 'i' || k === 'I')) ctl.run('present.pen', { tool: 'highlighter' })
  else if (mod && (k === 'e' || k === 'E')) ctl.run('present.pen', { tool: 'eraser' })
  else if (mod && (k === 'a' || k === 'A')) ctl.run('present.pen', { tool: 'none' })
  else if (mod && (k === 'l' || k === 'L')) ctl.run('present.laser')
  else if (mod) used = false
  else if (/^[0-9]$/.test(k)) {
    digits.current += k
  } else if (k === 'Enter' && digits.current) {
    ctl.run('present.goto', { index: Number(digits.current) - 1 })
    digits.current = ''
  } else if (['ArrowRight', 'ArrowDown', ' ', 'Enter', 'PageDown', 'n', 'N'].includes(k)) ctl.run('present.next')
  else if (['ArrowLeft', 'ArrowUp', 'Backspace', 'PageUp', 'p', 'P'].includes(k)) ctl.run('present.prev')
  else if (k === 'Home') ctl.run('present.goto', { index: 0 })
  else if (k === 'End') ctl.run('present.goto', { index: ctl.showSlideIds().length - 1 })
  else if (k === 'b' || k === 'B' || k === '.') ctl.setBlank('black')
  else if (k === 'w' || k === 'W' || k === ',') ctl.setBlank('white')
  else if (k === 'l' || k === 'L') ctl.run('present.laser')
  else if (k === 'r' || k === 'R') ctl.run('present.presenter')
  else if (k === 'e' || k === 'E') clearSlide()
  else if (k === 'Escape') {
    if (ctl.present?.ink) ctl.run('present.pen', { tool: 'none' })
    else ctl.run('present.stop')
  } else used = false
  if (!/^[0-9]$/.test(k) && k !== 'Enter') digits.current = ''
  if (used) {
    e.preventDefault()
    e.stopPropagation()
  }
}

export function Present({ ctl }: { ctl: SlidesController }) {
  const p = ctl.present!
  const deck = ctl.deck()
  const digits = useRef('')
  const entered = useRef(false)
  const [ink, setInk] = useState<Record<string, Stroke[]>>({})
  const ids = ctl.showSlideIds()
  const slides = useMemo(() => deck.slides.filter((s) => ids.includes(s.id)), [deck, ids.join()])
  const cur = slides[Math.min(p.index, slides.length - 1)]
  const curId = cur?.id
  const clearSlide = () => curId && setInk((m) => ({ ...m, [curId]: [] }))
  const clearRef = useRef(clearSlide)
  clearRef.current = clearSlide

  useEffect(() => {
    const on = (e: KeyboardEvent) => handleKey(ctl, e, digits, () => clearRef.current())
    window.addEventListener('keydown', on, true)
    return () => window.removeEventListener('keydown', on, true)
  }, [ctl])

  useEffect(() => {
    if (p.inkReset) setInk({})
  }, [p.inkReset])

  useEffect(() => {
    const el = document.documentElement
    if (!document.fullscreenElement && el.requestFullscreen) {
      el.requestFullscreen()
        .then(() => (entered.current = true))
        .catch(() => undefined)
    }
    const onFs = () => {
      if (!document.fullscreenElement && entered.current) ctl.run('present.stop')
    }
    document.addEventListener('fullscreenchange', onFs)
    return () => {
      document.removeEventListener('fullscreenchange', onFs)
      if (document.fullscreenElement && entered.current) document.exitFullscreen().catch(() => undefined)
    }
  }, [ctl])

  // Slide timings: advance by itself (not while rehearsing).
  const useTimings = deck.show?.useTimings !== false
  useEffect(() => {
    const after = cur?.advance?.after
    if (!after || !useTimings || p.rehearse || p.blank) return
    const left = Math.max(0, after - (Date.now() - (p.enteredAt ?? Date.now())))
    const t = setTimeout(() => {
      const n = ctl.showSlideIds().length
      const live = ctl.present
      if (!live) return
      if (live.index < n - 1) ctl.run('present.goto', { index: live.index + 1 })
      else if (live.loop) ctl.run('present.goto', { index: 0 })
    }, left)
    return () => clearTimeout(t)
  }, [ctl, curId, p.index, p.enteredAt, useTimings, p.rehearse, p.blank, cur?.advance?.after])

  if (!slides.length || !cur) return null
  const strokes = ink[cur.id] ?? []
  const setStrokes = (fn: (s: Stroke[]) => Stroke[]) => setInk((m) => ({ ...m, [cur.id]: fn(m[cur.id] ?? []) }))

  return (
    <>
      {p.presenter ? (
        <PresenterView ctl={ctl} deck={deck} slides={slides} strokes={strokes} setStrokes={setStrokes} />
      ) : (
        <Audience ctl={ctl} deck={deck} slides={slides} strokes={strokes} setStrokes={setStrokes} />
      )}
      {p.popout && (
        <PopoutWindow onClose={() => ctl.run('present.popout', { on: false })} onKey={(e) => handleKey(ctl, e, digits, () => clearRef.current())}>
          {(win) => <PresenterView ctl={ctl} deck={deck} slides={slides} win={win} strokes={strokes} setStrokes={setStrokes} />}
        </PopoutWindow>
      )}
    </>
  )
}

// ------------------------------------------------------------- transitions

const morphKey = (e: SlideElement) => e.mid ?? e.id

/** Start and end snapshots of a morph: matched elements move, the others fade. */
export function morphFrames(from: SlideSnapshot, to: SlideSnapshot): { start: SlideSnapshot; end: SlideSnapshot } {
  const prev = new Map(from.elements.map((e) => [morphKey(e), e]))
  const next = new Set(to.elements.map(morphKey))
  const startEls: SlideElement[] = []
  const endEls: SlideElement[] = []
  for (const e of to.elements) {
    const m = prev.get(morphKey(e))
    if (m) startEls.push({ ...e, x: m.x, y: m.y, w: m.w, h: m.h, rot: m.rot, opacity: m.opacity })
    else startEls.push({ ...e, opacity: 0 })
    endEls.push(e)
  }
  for (const e of from.elements) {
    if (next.has(morphKey(e))) continue
    const ghost = { ...e, id: `morph-old-${e.id}` }
    startEls.push(ghost)
    endEls.push({ ...ghost, opacity: 0 })
  }
  return { start: { ...to, elements: startEls }, end: { ...to, elements: endEls } }
}

function slideKeyframes(t: SlideTransition, back: boolean): { inK: Keyframe[]; outK?: Keyframe[]; outOnTop?: boolean } {
  const dir: Direction = t.dir ?? 'right'
  const sign = back ? -1 : 1
  const off = (side: Direction, k: number) => {
    const v = `${k * 100}%`
    if (side === 'right') return `translate(${v}, 0)`
    if (side === 'left') return `translate(calc(${v} * -1), 0)`
    if (side === 'bottom') return `translate(0, ${v})`
    return `translate(0, calc(${v} * -1))`
  }
  const opposite: Record<Direction, Direction> = { right: 'left', left: 'right', top: 'bottom', bottom: 'top' }
  const from = back ? opposite[dir] : dir
  switch (t.type) {
    case 'fade':
      return { inK: [{ opacity: 0 }, { opacity: 1 }] }
    case 'push':
      return { inK: [{ transform: off(from, 1) }, { transform: off(from, 0) }], outK: [{ transform: off(opposite[from], 0) }, { transform: off(opposite[from], 1) }] }
    case 'cover':
      return { inK: [{ transform: off(from, 1) }, { transform: off(from, 0) }] }
    case 'wipe': {
      const clip: Record<Direction, string> = { right: 'inset(0 0 0 100%)', left: 'inset(0 100% 0 0)', bottom: 'inset(100% 0 0 0)', top: 'inset(0 0 100% 0)' }
      return { inK: [{ clipPath: clip[from] }, { clipPath: 'inset(0 0 0 0)' }] }
    }
    case 'zoom':
      return {
        inK: [
          { transform: `scale(${back ? 1.4 : 0.5})`, opacity: 0 },
          { transform: 'scale(1)', opacity: 1 },
        ],
        outK: [{ opacity: 1 }, { opacity: 0 }],
      }
    default:
      void sign
      return { inK: [{ opacity: 0 }, { opacity: 1 }] }
  }
}

/**
 * The slide with its entry transition from `prev` (fade, push, wipe, zoom,
 * cover via the Web Animations API; morph as two frames with CSS transitions).
 */
export function TransitionStage({
  slide,
  prev,
  back,
  deck,
  width,
  step,
  play,
  noAnimations,
  onDone,
  children,
}: {
  slide: SlideSnapshot
  prev: SlideSnapshot | null
  back: boolean
  deck: DeckSnapshot
  width: number
  step: number
  play: boolean
  noAnimations?: boolean
  onDone?: () => void
  children?: ReactNode
}) {
  const tr = slide.transition && slide.transition.type !== 'none' ? slide.transition : undefined
  const dur = tr?.duration ?? (tr?.type === 'morph' ? 1000 : 500)
  const inRef = useRef<HTMLDivElement>(null)
  const outRef = useRef<HTMLDivElement>(null)
  const [phase, setPhase] = useState<'start' | 'end' | 'done'>(prev && tr ? 'start' : 'done')
  const plan = useMemo(() => animPlan(slide.elements, { off: noAnimations }), [slide, noAnimations])
  const morph = useMemo(() => (prev && tr?.type === 'morph' ? morphFrames(prev, slide) : null), [prev, slide, tr?.type])

  useLayoutEffect(() => {
    if (!prev || !tr) {
      setPhase('done')
      return
    }
    setPhase('start')
    if (tr.type === 'morph') {
      let r2 = 0
      const r1 = requestAnimationFrame(() => (r2 = requestAnimationFrame(() => setPhase('end'))))
      const t = setTimeout(() => {
        setPhase('done')
        onDone?.()
      }, dur + 40)
      return () => {
        cancelAnimationFrame(r1)
        cancelAnimationFrame(r2)
        clearTimeout(t)
      }
    }
    const k = slideKeyframes(tr, back)
    const opts: KeyframeAnimationOptions = { duration: dur, easing: 'cubic-bezier(0.4, 0, 0.2, 1)', fill: 'both' }
    const a = inRef.current?.animate?.(k.inK, opts)
    const b = k.outK ? outRef.current?.animate?.(k.outK, opts) : undefined
    const finish = () => {
      setPhase('done')
      onDone?.()
    }
    const t = setTimeout(finish, dur + 40)
    return () => {
      clearTimeout(t)
      a?.cancel()
      b?.cancel()
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [prev, slide.id])

  if (morph && phase !== 'done') {
    const frame = phase === 'start' ? morph.start : morph.end
    const ease = `${dur}ms cubic-bezier(0.4, 0, 0.2, 1)`
    return (
      <div className="os-present-layer" data-testid="present-slide" data-slide={slide.id} data-morph="1">
        <SlideView
          slide={frame}
          size={deck.size}
          theme={deck.theme}
          width={width}
          mode="present"
          step={99}
          elementTransition={phase === 'end' ? `left ${ease}, top ${ease}, width ${ease}, height ${ease}, transform ${ease}, opacity ${ease}` : undefined}
        />
      </div>
    )
  }
  return (
    <>
      {prev && phase !== 'done' && (
        <div ref={outRef} className="os-present-layer">
          <SlideView slide={prev} size={deck.size} theme={deck.theme} width={width} mode="present" step={99} />
        </div>
      )}
      <div ref={inRef} className="os-present-layer" data-testid="present-slide" data-slide={slide.id}>
        <SlideView slide={slide} size={deck.size} theme={deck.theme} width={width} mode="present" step={step} plan={plan} play={play && phase !== 'start'} />
        {children}
      </div>
    </>
  )
}

/** Keep the previous slide for the transition of the current one. */
function usePrevSlide(p: PresentState, cur: SlideSnapshot) {
  const last = useRef<{ index: number; slide: SlideSnapshot } | null>(null)
  const [prev, setPrev] = useState<{ slide: SlideSnapshot; back: boolean; key: number } | null>(null)
  useLayoutEffect(() => {
    const l = last.current
    if (l && l.index !== p.index && l.slide.id !== cur.id && cur.transition && cur.transition.type !== 'none') setPrev({ slide: l.slide, back: p.index < l.index, key: Date.now() })
    else if (!l || l.index !== p.index) setPrev(null)
    last.current = { index: p.index, slide: cur }
  }, [p.index, cur.id])
  return [prev, () => setPrev(null)] as const
}

// -------------------------------------------------------------------- ink

function InkLayer({ ctl, deck, strokes, setStrokes }: { ctl: SlidesController; deck: DeckSnapshot; strokes: Stroke[]; setStrokes: (fn: (s: Stroke[]) => Stroke[]) => void }) {
  const p = ctl.present!
  const svg = useRef<SVGSVGElement>(null)
  const drawing = useRef<Stroke | null>(null)
  const [, force] = useState(0)
  const tool = p.ink
  const toSlide = (e: RPointerEvent): [number, number] => {
    const r = svg.current!.getBoundingClientRect()
    return [((e.clientX - r.left) / r.width) * deck.size.w, ((e.clientY - r.top) / r.height) * deck.size.h]
  }
  const erase = (pt: [number, number]) =>
    setStrokes((list) => list.filter((s) => !s.points.some(([x, y]) => Math.hypot(x - pt[0], y - pt[1]) < (s.tool === 'highlighter' ? 14 : 10))))
  const path = (s: Stroke) => (s.points.length ? `M${s.points.map(([x, y]) => `${x.toFixed(1)} ${y.toFixed(1)}`).join('L')}` : '')
  return (
    <svg
      ref={svg}
      className={`os-ink${tool ? ' is-active' : ''}`}
      data-testid="ink"
      data-strokes={strokes.length}
      viewBox={`0 0 ${deck.size.w} ${deck.size.h}`}
      preserveAspectRatio="none"
      style={{ cursor: tool === 'eraser' ? 'cell' : tool ? 'crosshair' : undefined }}
      onPointerDown={(e) => {
        if (!tool) return
        e.stopPropagation()
        e.preventDefault()
        ;(e.currentTarget as Element).setPointerCapture(e.pointerId)
        const pt = toSlide(e)
        if (tool === 'eraser') {
          drawing.current = { tool: 'pen', color: '', points: [] }
          erase(pt)
          return
        }
        drawing.current = { tool, color: tool === 'highlighter' ? '#facc15' : (p.inkColor ?? '#ef4444'), points: [pt] }
        force((n) => n + 1)
      }}
      onPointerMove={(e) => {
        const d = drawing.current
        if (!d) return
        const pt = toSlide(e)
        if (tool === 'eraser') return erase(pt)
        d.points.push(pt)
        force((n) => n + 1)
      }}
      onPointerUp={() => {
        const d = drawing.current
        drawing.current = null
        if (d && d.points.length && tool !== 'eraser') setStrokes((list) => [...list, d])
      }}
      onClick={(e) => tool && e.stopPropagation()}
    >
      {[...strokes, ...(drawing.current && drawing.current.points.length ? [drawing.current] : [])].map((s, i) => (
        <path
          key={i}
          d={path(s)}
          fill="none"
          stroke={s.color}
          strokeWidth={s.tool === 'highlighter' ? 18 : 3}
          strokeOpacity={s.tool === 'highlighter' ? 0.4 : 1}
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      ))}
    </svg>
  )
}

// --------------------------------------------------------------- audience

function Audience({
  ctl,
  deck,
  slides,
  strokes,
  setStrokes,
}: {
  ctl: SlidesController
  deck: DeckSnapshot
  slides: SlideSnapshot[]
  strokes: Stroke[]
  setStrokes: (fn: (s: Stroke[]) => Stroke[]) => void
}) {
  const p = ctl.present!
  const win = useWindowSize()
  const scale = Math.min(win.w / deck.size.w, win.h / deck.size.h)
  const w = Math.floor(deck.size.w * scale)
  const h = Math.floor(deck.size.h * scale)
  const cur = slides[Math.min(p.index, slides.length - 1)]
  const [prev, clearPrev] = usePrevSlide(p, cur)
  const [laser, setLaser] = useState<{ x: number; y: number } | null>(null)
  const stageRef = useRef<HTMLDivElement>(null)
  const touch = useRef<{ x: number; y: number; t: number } | null>(null)
  const lastTouch = useRef(0)
  const steps = ctl.presentSteps(cur)

  const clickNext = () => {
    if (p.ink) return
    if (cur.advance?.onClick === false && p.step >= steps) return
    ctl.run('present.next')
  }

  return (
    <div
      className={`os-present${p.laser ? ' is-laser' : ''}${p.ink ? ' is-ink' : ''}`}
      data-testid="present"
      data-index={p.index}
      data-step={p.step}
      onClick={(e) => {
        if ((e.target as HTMLElement).closest('button, video')) return
        if (Date.now() - lastTouch.current < 600) return
        clickNext()
      }}
      onContextMenu={(e) => {
        e.preventDefault()
        ctl.run('present.prev')
      }}
      onPointerDown={(e) => {
        if (e.pointerType === 'touch' && !p.ink) touch.current = { x: e.clientX, y: e.clientY, t: Date.now() }
      }}
      onPointerUp={(e) => {
        const t = touch.current
        touch.current = null
        if (!t || e.pointerType !== 'touch' || (e.target as HTMLElement).closest('button, video')) return
        lastTouch.current = Date.now()
        const dx = e.clientX - t.x
        const dy = e.clientY - t.y
        if (Math.abs(dx) > 40 && Math.abs(dx) > Math.abs(dy)) ctl.run(dx < 0 ? 'present.next' : 'present.prev')
        else if (Math.hypot(dx, dy) < 12) clickNext()
      }}
      onPointerMove={(e) => {
        if (!p.laser || !stageRef.current) return
        const r = stageRef.current.getBoundingClientRect()
        setLaser({ x: e.clientX - r.left, y: e.clientY - r.top })
      }}
    >
      <div ref={stageRef} className="os-present-stage" style={{ width: w, height: h, overflow: 'hidden' }}>
        <TransitionStage
          key={`${cur.id}-${prev?.key ?? 0}`}
          slide={cur}
          prev={prev?.slide ?? null}
          back={Boolean(prev?.back)}
          deck={deck}
          width={w}
          step={p.step}
          play={p.forward !== false}
          noAnimations={p.noAnimations}
          onDone={clearPrev}
        />
        <InkLayer ctl={ctl} deck={deck} strokes={strokes} setStrokes={setStrokes} />
        {p.laser && laser && <span className="os-laser" data-testid="laser" style={{ left: laser.x, top: laser.y }} />}
        {p.blank && <div className="os-blank" data-testid="blank" style={{ background: p.blank === 'black' ? '#000' : '#fff' }} />}
      </div>
      {p.rehearse && <RehearsalBar ctl={ctl} />}
      <div className="os-present-hud">
        <button type="button" aria-label="Zurück" onClick={() => ctl.run('present.prev')}>
          <ChevronLeft size={18} />
        </button>
        <span className="os-present-pos">
          {p.index + 1} / {slides.length}
        </span>
        <button type="button" aria-label="Weiter" onClick={() => ctl.run('present.next')}>
          <ChevronRight size={18} />
        </button>
        <InkButtons ctl={ctl} />
        <button type="button" aria-label="Schwarzer Bildschirm" className={p.blank === 'black' ? 'is-on' : ''} onClick={() => ctl.setBlank('black')}>
          <Square size={16} fill="currentColor" />
        </button>
        <button type="button" aria-label="Weißer Bildschirm" className={p.blank === 'white' ? 'is-on' : ''} onClick={() => ctl.setBlank('white')}>
          <Square size={16} />
        </button>
        <button type="button" aria-label="Referentenansicht" onClick={() => ctl.run('present.presenter')}>
          <PanelsTopLeft size={16} />
        </button>
        <button type="button" aria-label="Referentenansicht in eigenem Fenster" onClick={() => ctl.run('present.popout')}>
          <MonitorUp size={16} />
        </button>
        <button type="button" aria-label="Präsentation beenden" onClick={() => ctl.run('present.stop')}>
          <X size={18} />
        </button>
      </div>
    </div>
  )
}

function InkButtons({ ctl }: { ctl: SlidesController }) {
  const p = ctl.present!
  const tool = (t: 'pen' | 'highlighter' | 'eraser') => ctl.run('present.pen', { tool: t })
  return (
    <>
      <button type="button" aria-label="Laserpointer" className={p.laser ? 'is-on' : ''} onClick={() => ctl.run('present.laser')}>
        <MousePointer2 size={16} />
      </button>
      <button type="button" aria-label="Stift" data-testid="ink-pen" className={p.ink === 'pen' ? 'is-on' : ''} onClick={() => tool('pen')}>
        <PenLine size={16} />
      </button>
      <button type="button" aria-label="Textmarker" data-testid="ink-highlighter" className={p.ink === 'highlighter' ? 'is-on' : ''} onClick={() => tool('highlighter')}>
        <Highlighter size={16} />
      </button>
      <button type="button" aria-label="Radierer" className={p.ink === 'eraser' ? 'is-on' : ''} onClick={() => tool('eraser')}>
        <Eraser size={16} />
      </button>
      <button type="button" aria-label="Alle Zeichnungen löschen" onClick={() => ctl.run('present.clearInk')}>
        <Trash2 size={16} />
      </button>
    </>
  )
}

function RehearsalBar({ ctl }: { ctl: SlidesController }) {
  const p = ctl.present!
  const r = p.rehearse!
  const now = useNow(250)
  const at = r.pausedAt ?? now
  const slideMs = at - r.slideStart
  return (
    <div className="os-rehearse" data-testid="rehearse" onClick={(e) => e.stopPropagation()}>
      <span className="os-rehearse-label">Probelauf</span>
      <span className="os-rehearse-time" data-testid="rehearse-slide">
        {fmtTime(slideMs)}
      </span>
      <button type="button" aria-label={r.pausedAt ? 'Fortsetzen' : 'Anhalten'} onClick={() => ctl.run('present.pause')}>
        {r.pausedAt ? <Play size={14} /> : <Pause size={14} />}
      </button>
      <button type="button" aria-label="Folie neu starten" onClick={() => ctl.run('present.repeat')}>
        <RotateCcw size={14} />
      </button>
      <span className="os-rehearse-total">Gesamt {fmtTime(r.total + slideMs)}</span>
    </div>
  )
}

// ---------------------------------------------------------- presenter view

function Fit({ slide, deck, maxW, maxH, step, label, children }: { slide?: SlideSnapshot; deck: DeckSnapshot; maxW: number; maxH: number; step?: number; label: string; children?: ReactNode }) {
  const w = Math.max(40, Math.floor(Math.min(maxW, (maxH * deck.size.w) / deck.size.h)))
  const plan = useMemo(() => (slide ? animPlan(slide.elements) : undefined), [slide])
  return (
    <div>
      <div className="os-presenter-label" style={{ marginBottom: 6 }}>
        {label}
      </div>
      {slide ? (
        <div style={{ position: 'relative', width: w }}>
          <SlideView slide={slide} size={deck.size} theme={deck.theme} width={w} mode="present" step={step} plan={plan} style={{ borderRadius: 6 }} />
          {children}
        </div>
      ) : (
        <div style={{ width: w, height: (w * deck.size.h) / deck.size.w, border: '1px dashed #3f3f46', borderRadius: 6, display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#71717a' }}>
          Ende der Präsentation
        </div>
      )}
    </div>
  )
}

function PresenterView({
  ctl,
  deck,
  slides,
  win,
  strokes,
  setStrokes,
}: {
  ctl: SlidesController
  deck: DeckSnapshot
  slides: SlideSnapshot[]
  win?: Window
  strokes: Stroke[]
  setStrokes: (fn: (s: Stroke[]) => Stroke[]) => void
}) {
  const p = ctl.present!
  const size = useWindowSize(win ?? window)
  const now = useNow()
  const cur = slides[Math.min(p.index, slides.length - 1)]
  const curSteps = ctl.presentSteps(cur)
  const next = p.step < curSteps ? cur : slides[p.index + 1]
  const nextStep = p.step < curSteps ? p.step + 1 : 0
  const narrow = size.w < 760
  const thumbs = p.thumbs !== false
  const thumbH = thumbs ? 96 : 0
  const leftW = narrow ? size.w - 40 : ((size.w - 56) * 1.6) / 2.6
  const rightW = narrow ? size.w - 40 : (size.w - 56) / 2.6
  const availH = size.h - 140 - thumbH
  const stripRef = useRef<HTMLDivElement>(null)
  useEffect(() => {
    stripRef.current?.querySelector('[aria-current="true"]')?.scrollIntoView?.({ block: 'nearest', inline: 'center' })
  }, [p.index])
  return (
    <div className={`os-presenter${narrow ? ' is-narrow' : ''}${thumbs ? ' has-thumbs' : ''}`} data-testid="presenter" tabIndex={-1}>
      <div className="os-presenter-top">
        <span className="os-presenter-time" data-testid="timer">
          {fmtTime(now - p.startedAt)}
        </span>
        <span className="os-presenter-clock">{new Date(now).toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })}</span>
        <span className="os-spacer" />
        <span className="os-presenter-label" data-testid="presenter-pos">
          Folie {p.index + 1} von {slides.length}
        </span>
        <button type="button" className="os-btn" onClick={() => ctl.run('present.prev')}>
          <ChevronLeft size={16} /> Zurück
        </button>
        <button type="button" className="os-btn" onClick={() => ctl.run('present.next')}>
          Weiter <ChevronRight size={16} />
        </button>
        <span className="os-presenter-tools">
          <InkButtons ctl={ctl} />
          <button type="button" aria-label="Schwarzer Bildschirm" data-testid="presenter-black" className={p.blank === 'black' ? 'is-on' : ''} onClick={() => ctl.setBlank('black')}>
            <Square size={16} fill="currentColor" />
          </button>
          <button type="button" aria-label="Weißer Bildschirm" className={p.blank === 'white' ? 'is-on' : ''} onClick={() => ctl.setBlank('white')}>
            <Square size={16} />
          </button>
        </span>
        {!win && (
          <button type="button" className="os-btn" onClick={() => ctl.run('present.presenter', { on: false })}>
            Publikumsansicht
          </button>
        )}
        <button type="button" className="os-btn" onClick={() => ctl.run('present.stop')}>
          <X size={16} /> Beenden
        </button>
      </div>
      <div className="os-presenter-cur">
        <Fit slide={cur} deck={deck} maxW={leftW} maxH={narrow ? availH * 0.45 : availH} step={p.step} label={p.blank ? `Aktuelle Folie (Bildschirm ${p.blank === 'black' ? 'schwarz' : 'weiß'})` : 'Aktuelle Folie'}>
          <InkLayer ctl={ctl} deck={deck} strokes={strokes} setStrokes={setStrokes} />
        </Fit>
      </div>
      <div className="os-presenter-side">
        <Fit slide={next} deck={deck} maxW={rightW} maxH={narrow ? availH * 0.25 : availH * 0.42} step={nextStep} label="Als Nächstes" />
        <div className="os-presenter-label">Notizen</div>
        <div className="os-presenter-notes" data-testid="presenter-notes">
          {cur.notes || <span style={{ color: '#71717a' }}>Keine Notizen</span>}
        </div>
      </div>
      {thumbs && (
        <div className="os-presenter-thumbs" ref={stripRef} data-testid="presenter-thumbs">
          {slides.map((s, i) => (
            <button
              key={s.id}
              type="button"
              aria-label={`Folie ${i + 1}`}
              aria-current={i === p.index ? 'true' : undefined}
              className={i === p.index ? 'is-active' : ''}
              onClick={() => ctl.run('present.goto', { index: i })}
            >
              <SlideView slide={s} size={deck.size} theme={deck.theme} width={Math.round((64 * deck.size.w) / deck.size.h)} mode="thumb" />
              <span>{i + 1}</span>
            </button>
          ))}
        </div>
      )}
    </div>
  )
}

/** Render children into a separate browser window (presenter view on a second screen). */
function PopoutWindow({ children, onClose, onKey }: { children: (win: Window) => ReactNode; onClose: () => void; onKey: (e: KeyboardEvent) => void }) {
  const [win, setWin] = useState<Window | null>(null)
  useEffect(() => {
    const w = window.open('', 'chuk-office-presenter', 'width=1200,height=760')
    if (!w) {
      onClose()
      return
    }
    w.document.title = 'Referentenansicht'
    w.document.head.innerHTML = ''
    document.querySelectorAll('style, link[rel="stylesheet"]').forEach((n) => w.document.head.appendChild(n.cloneNode(true)))
    w.document.body.style.margin = '0'
    const key = (e: KeyboardEvent) => onKey(e)
    w.addEventListener('keydown', key, true)
    w.addEventListener('beforeunload', onClose)
    setWin(w)
    return () => {
      w.removeEventListener('beforeunload', onClose)
      w.close()
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])
  return win ? createPortal(children(win), win.document.body) : null
}
