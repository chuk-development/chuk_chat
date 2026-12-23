import { ChevronLeft, ChevronRight, MonitorUp, MousePointer2, PanelsTopLeft, X } from 'lucide-react'
import { type ReactNode, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'

import type { DeckSnapshot, SlideSnapshot } from '../model/schema'
import { SlideView } from '../render/SlideView'
import type { SlidesController } from './controller'

/*
 * Present mode: full screen with transitions (fade, push), click
 * animations (appear, fade in), keyboard navigation, black/white screen,
 * laser pointer, and the presenter view (current, next, notes, timer) as a
 * split view or in its own window.
 *
 * Keys: Right, Down, Space, Enter, PageDown, N = next; Left, Up, Backspace,
 * PageUp, P = back; Home/End; number + Enter = go to slide; B / W = black /
 * white screen; L = laser; R = presenter view; Esc = end.
 */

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

function fmtTime(ms: number) {
  const s = Math.floor(ms / 1000)
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const sec = s % 60
  const mm = String(m).padStart(2, '0')
  const ss = String(sec).padStart(2, '0')
  return h ? `${h}:${mm}:${ss}` : `${mm}:${ss}`
}

function handleKey(ctl: SlidesController, e: KeyboardEvent, digits: { current: string }) {
  const k = e.key
  let used = true
  if (/^[0-9]$/.test(k)) {
    digits.current += k
  } else if (k === 'Enter' && digits.current) {
    ctl.run('present.goto', { index: Number(digits.current) - 1 })
    digits.current = ''
  } else if (['ArrowRight', 'ArrowDown', ' ', 'Enter', 'PageDown', 'n', 'N'].includes(k)) ctl.run('present.next')
  else if (['ArrowLeft', 'ArrowUp', 'Backspace', 'PageUp', 'p', 'P'].includes(k)) ctl.run('present.prev')
  else if (k === 'Home') ctl.run('present.goto', { index: 0 })
  else if (k === 'End') ctl.run('present.goto', { index: ctl.visibleSlideIds().length - 1 })
  else if (k === 'b' || k === 'B' || k === '.') ctl.setBlank('black')
  else if (k === 'w' || k === 'W' || k === ',') ctl.setBlank('white')
  else if (k === 'l' || k === 'L') ctl.run('present.laser')
  else if (k === 'r' || k === 'R') ctl.run('present.presenter')
  else if (k === 'Escape') ctl.run('present.stop')
  else used = false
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

  useEffect(() => {
    const on = (e: KeyboardEvent) => handleKey(ctl, e, digits)
    window.addEventListener('keydown', on, true)
    return () => window.removeEventListener('keydown', on, true)
  }, [ctl])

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

  const slides = deck.slides.filter((s) => !s.hidden)
  if (!slides.length) return null

  return (
    <>
      {p.presenter ? <PresenterView ctl={ctl} deck={deck} slides={slides} /> : <Audience ctl={ctl} deck={deck} slides={slides} />}
      {p.popout && (
        <PopoutWindow onClose={() => ctl.run('present.popout', { on: false })} onKey={(e) => handleKey(ctl, e, digits)}>
          {(win) => <PresenterView ctl={ctl} deck={deck} slides={slides} win={win} />}
        </PopoutWindow>
      )}
    </>
  )
}

function Audience({ ctl, deck, slides }: { ctl: SlidesController; deck: DeckSnapshot; slides: SlideSnapshot[] }) {
  const p = ctl.present!
  const win = useWindowSize()
  const scale = Math.min(win.w / deck.size.w, win.h / deck.size.h)
  const w = Math.floor(deck.size.w * scale)
  const h = Math.floor(deck.size.h * scale)
  const cur = slides[Math.min(p.index, slides.length - 1)]
  const [prev, setPrev] = useState<{ slide: SlideSnapshot; dir: 1 | -1; key: number } | null>(null)
  const last = useRef<{ index: number; slide: SlideSnapshot } | null>(null)
  const [laser, setLaser] = useState<{ x: number; y: number } | null>(null)
  const stageRef = useRef<HTMLDivElement>(null)

  useLayoutEffect(() => {
    const l = last.current
    if (l && l.index !== p.index && cur.transition && cur.transition.type !== 'none') {
      setPrev({ slide: l.slide, dir: p.index > l.index ? 1 : -1, key: Date.now() })
      const t = setTimeout(() => setPrev(null), cur.transition.duration ?? 500)
      last.current = { index: p.index, slide: cur }
      return () => clearTimeout(t)
    }
    if (!l || l.index !== p.index) setPrev(null)
    last.current = { index: p.index, slide: cur }
  }, [p.index, cur])

  const tr = cur.transition
  const dur = `${tr?.duration ?? 500}ms`
  const inAnim = prev && tr ? (tr.type === 'fade' ? `os-fade-in ${dur} ease both` : tr.type === 'push' ? `${prev.dir > 0 ? 'os-push-in' : 'os-push-in-back'} ${dur} ease both` : undefined) : undefined
  const outAnim = prev && tr?.type === 'push' ? `${prev.dir > 0 ? 'os-push-out' : 'os-push-out-back'} ${dur} ease both` : undefined

  return (
    <div
      className={`os-present${p.laser ? ' is-laser' : ''}`}
      data-testid="present"
      data-index={p.index}
      data-step={p.step}
      onClick={(e) => {
        if ((e.target as HTMLElement).closest('button')) return
        ctl.run('present.next')
      }}
      onContextMenu={(e) => {
        e.preventDefault()
        ctl.run('present.prev')
      }}
      onPointerMove={(e) => {
        if (!p.laser || !stageRef.current) return
        const r = stageRef.current.getBoundingClientRect()
        setLaser({ x: e.clientX - r.left, y: e.clientY - r.top })
      }}
    >
      <div ref={stageRef} className="os-present-stage" style={{ width: w, height: h, overflow: 'hidden' }}>
        {prev && (
          <div key={`out-${prev.key}`} className="os-present-layer" style={{ animation: outAnim }}>
            <SlideView slide={prev.slide} size={deck.size} theme={deck.theme} width={w} mode="present" step={99} />
          </div>
        )}
        <div key={`in-${cur.id}-${prev?.key ?? 0}`} className="os-present-layer" style={{ animation: inAnim }} data-testid="present-slide" data-slide={cur.id}>
          <SlideView slide={cur} size={deck.size} theme={deck.theme} width={w} mode="present" step={p.step} />
        </div>
        {p.laser && laser && <span className="os-laser" data-testid="laser" style={{ left: laser.x, top: laser.y }} />}
        {p.blank && <div className="os-blank" data-testid="blank" style={{ background: p.blank === 'black' ? '#000' : '#fff' }} />}
      </div>
      <div className="os-present-hud">
        <button type="button" aria-label="Zurück" onClick={() => ctl.run('present.prev')}>
          <ChevronLeft size={18} />
        </button>
        <button type="button" aria-label="Weiter" onClick={() => ctl.run('present.next')}>
          <ChevronRight size={18} />
        </button>
        <button type="button" aria-label="Laserpointer" onClick={() => ctl.run('present.laser')}>
          <MousePointer2 size={16} />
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

function Fit({ slide, deck, maxW, maxH, step, label }: { slide?: SlideSnapshot; deck: DeckSnapshot; maxW: number; maxH: number; step?: number; label: string }) {
  const w = Math.max(40, Math.floor(Math.min(maxW, (maxH * deck.size.w) / deck.size.h)))
  return (
    <div>
      <div className="os-presenter-label" style={{ marginBottom: 6 }}>
        {label}
      </div>
      {slide ? (
        <SlideView slide={slide} size={deck.size} theme={deck.theme} width={w} mode="present" step={step} style={{ borderRadius: 6 }} />
      ) : (
        <div style={{ width: w, height: (w * deck.size.h) / deck.size.w, border: '1px dashed #3f3f46', borderRadius: 6, display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#71717a' }}>
          Ende der Präsentation
        </div>
      )}
    </div>
  )
}

function PresenterView({ ctl, deck, slides, win }: { ctl: SlidesController; deck: DeckSnapshot; slides: SlideSnapshot[]; win?: Window }) {
  const p = ctl.present!
  const size = useWindowSize(win ?? window)
  const now = useNow()
  const cur = slides[Math.min(p.index, slides.length - 1)]
  const curSteps = Math.max(0, ...cur.elements.map((e) => e.anim?.order ?? 0))
  const next = p.step < curSteps ? cur : slides[p.index + 1]
  const nextStep = p.step < curSteps ? p.step + 1 : 0
  const leftW = ((size.w - 56) * 1.6) / 2.6
  const rightW = (size.w - 56) / 2.6
  return (
    <div className="os-presenter" data-testid="presenter" tabIndex={-1}>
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
        <Fit slide={cur} deck={deck} maxW={leftW} maxH={size.h - 140} step={p.step} label="Aktuelle Folie" />
      </div>
      <div className="os-presenter-side">
        <Fit slide={next} deck={deck} maxW={rightW} maxH={(size.h - 140) * 0.42} step={nextStep} label="Als Nächstes" />
        <div className="os-presenter-label">Notizen</div>
        <div className="os-presenter-notes" data-testid="presenter-notes">
          {cur.notes || <span style={{ color: '#71717a' }}>Keine Notizen</span>}
        </div>
      </div>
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
