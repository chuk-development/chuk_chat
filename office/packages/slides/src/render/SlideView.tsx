import { ImagePlus, Play } from 'lucide-react'
import { type CSSProperties, type ReactNode, memo, useLayoutEffect, useRef } from 'react'

import { type AnimPlan, effectCss, visibleAt } from '../model/anim'
import { resolveCell } from '../model/design'
import { paragraphsToHtml, paragraphsToPlain } from '../model/richtext'
import type { DeckSize, ImageFilter, SlideBackground, SlideElement, SlideSnapshot, Theme } from '../model/schema'
import { useSrc } from './blobs'
import { ChartSvg } from './Chart'
import { ICONS } from './icons'
import { isLineShape, resolveColor, resolveFont, shapePath } from './shapes'

/*
 * One renderer for every place a slide is drawn: the stage, thumbnails,
 * present mode and PNG/PDF export (which serialises this DOM). Inline styles
 * plus the classes in styles.css; text uses Quill's HTML structure so the
 * in-place editor looks the same.
 *
 * Layers: background (slide, else layout/master), master and layout art
 * (`underlay`, not selectable), the slide's elements, footer/number/date
 * (`overlay`), then `children` (editors).
 */

export type RenderMode = 'edit' | 'thumb' | 'present' | 'export'

export interface SlideViewProps {
  slide: SlideSnapshot
  size: DeckSize
  theme: Theme
  /** Rendered width in CSS px. */
  width: number
  mode: RenderMode
  /** Element whose text body is hidden (the in-place editor draws it). */
  editingId?: string
  /** Table cell hidden while its editor is open: "elementId:row:col". */
  editingCell?: string
  /** Present mode: clicks done on this slide. */
  step?: number
  /** Present mode: animation plan of the slide (else effects are ignored). */
  plan?: AnimPlan
  /** Play the effects of `step` now (forward navigation). */
  play?: boolean
  /** CSS transition for the element boxes (morph). */
  elementTransition?: string
  children?: ReactNode
  className?: string
  style?: CSSProperties
}

export function slideBackground(slide: Pick<SlideSnapshot, 'background' | 'baseBackground'>, theme: Theme, image?: string): CSSProperties {
  const bg: SlideBackground | undefined = slide.background ?? slide.baseBackground
  const color = resolveColor(bg?.color, theme) ?? theme.background
  const img = image ?? bg?.image
  if (img) return { backgroundColor: color, backgroundImage: `url("${img}")`, backgroundSize: 'cover', backgroundPosition: 'center' }
  return { backgroundColor: color }
}

export const SlideView = memo(function SlideView({ slide, size, theme, width, mode, editingId, editingCell, step, plan, play, elementTransition, children, className, style }: SlideViewProps) {
  const scale = width / size.w
  const bgImage = useSrc((slide.background ?? slide.baseBackground)?.image)
  return (
    <div
      className={`os-slide${slide.masterKind ? ' is-master' : ''} ${className ?? ''}`}
      data-slide-id={slide.id}
      style={{ width, height: (width * size.h) / size.w, position: 'relative', overflow: 'hidden', ...slideBackground(slide, theme, bgImage), ...style }}
    >
      <div className="os-slide-inner" style={{ width: size.w, height: size.h, transform: `scale(${scale})`, transformOrigin: '0 0', position: 'absolute', left: 0, top: 0 }}>
        {slide.underlay?.map((el) => <ElementView key={`u-${el.id}`} el={el} theme={theme} mode={mode} layer="under" />)}
        {slide.elements.map((el) => {
          let hidden = false
          let anim: string | undefined
          if (mode === 'present' && plan && step !== undefined) {
            const fx = plan.effects.get(el.id)
            hidden = !visibleAt(plan, el.id, step)
            if (fx && play && fx.step === step) {
              anim = effectCss(fx)
              hidden = false
            }
          }
          return (
            <ElementView
              key={el.id}
              el={el}
              theme={theme}
              mode={slide.masterKind && mode === 'thumb' ? 'edit' : mode}
              hideText={el.id === editingId}
              hideCell={editingCell?.startsWith(`${el.id}:`) ? editingCell.slice(el.id.length + 1) : undefined}
              hidden={hidden}
              anim={anim}
              transition={elementTransition}
            />
          )
        })}
        {slide.overlay?.map((el) => <ElementView key={`o-${el.id}`} el={el} theme={theme} mode={mode} layer="over" />)}
        {children}
      </div>
    </div>
  )
})

export function elementBoxStyle(el: Pick<SlideElement, 'x' | 'y' | 'w' | 'h' | 'rot' | 'flipH' | 'flipV'>): CSSProperties {
  const t: string[] = []
  if (el.rot) t.push(`rotate(${el.rot}deg)`)
  return {
    position: 'absolute',
    left: el.x,
    top: el.y,
    width: Math.max(el.w, 0),
    height: Math.max(el.h, 0),
    transform: t.length ? t.join(' ') : undefined,
  }
}

export function filterCss(f: ImageFilter | undefined): string | undefined {
  if (!f) return undefined
  const parts: string[] = []
  if (f.grayscale) parts.push(`grayscale(${f.grayscale})`)
  if (f.sepia) parts.push(`sepia(${f.sepia})`)
  if (f.brightness !== undefined && f.brightness !== 1) parts.push(`brightness(${f.brightness})`)
  if (f.contrast !== undefined && f.contrast !== 1) parts.push(`contrast(${f.contrast})`)
  if (f.saturate !== undefined && f.saturate !== 1) parts.push(`saturate(${f.saturate})`)
  return parts.length ? parts.join(' ') : undefined
}

export const ElementView = memo(function ElementView({
  el,
  theme,
  mode,
  hideText,
  hideCell,
  hidden,
  anim,
  transition,
  layer,
}: {
  el: SlideElement
  theme: Theme
  mode: RenderMode
  hideText?: boolean
  hideCell?: string
  hidden?: boolean
  /** CSS animation of a present-mode effect that plays now. */
  anim?: string
  transition?: string
  /** Master/layout art or footer: not selectable. */
  layer?: 'under' | 'over'
}) {
  const box = elementBoxStyle(el)
  const flip = el.flipH || el.flipV ? `scale(${el.flipH ? -1 : 1}, ${el.flipV ? -1 : 1})` : undefined
  const style: CSSProperties = { ...box, opacity: hidden ? 0 : (el.opacity ?? 1) }
  if (anim) {
    style.animation = anim
    style.visibility = undefined
  }
  if (transition) style.transition = transition
  if (hidden) style.visibility = 'hidden'
  const attrs = layer ? { 'data-layer-el': el.id } : { 'data-el-id': el.id }
  return (
    <div className="os-el" {...attrs} data-el-type={el.type} data-ph={el.placeholder} style={style}>
      <ElementBody el={el} theme={theme} mode={mode} hideText={hideText} hideCell={hideCell} flip={flip} />
    </div>
  )
})

function strokeDash(el: SlideElement, sw: number): string | undefined {
  if (el.dash === 'dash') return `${sw * 4} ${sw * 2}`
  if (el.dash === 'dot') return `${sw} ${sw * 1.5}`
  return undefined
}

function ElementBody({ el, theme, mode, hideText, hideCell, flip }: { el: SlideElement; theme: Theme; mode: RenderMode; hideText?: boolean; hideCell?: string; flip?: string }) {
  switch (el.type) {
    case 'shape': {
      const kind = el.shape ?? 'rect'
      const line = isLineShape(el) || kind === 'line'
      const fill = line ? undefined : resolveColor(el.fill === undefined ? '$accent' : el.fill, theme)
      const stroke = resolveColor(el.stroke === undefined ? (line ? '$text' : null) : el.stroke, theme)
      const sw = el.strokeWidth ?? (line ? 2 : stroke ? 1.5 : 0)
      return (
        <>
          <svg
            className="os-shape"
            width={Math.max(el.w, 1)}
            height={Math.max(el.h, 1)}
            viewBox={`0 0 ${Math.max(el.w, 1)} ${Math.max(el.h, 1)}`}
            style={{ position: 'absolute', left: 0, top: 0, overflow: 'visible', transform: flip }}
          >
            <path
              d={shapePath(kind, Math.max(el.w, 0.01), Math.max(el.h, 0.01))}
              fill={fill ?? 'none'}
              stroke={stroke ?? 'none'}
              strokeWidth={stroke ? sw : 0}
              strokeDasharray={stroke ? strokeDash(el, sw) : undefined}
              strokeLinecap={line ? 'round' : undefined}
              vectorEffect="non-scaling-stroke"
            />
          </svg>
          {!line && <TextBody el={el} theme={theme} mode={mode} hidden={hideText} defaultAlign="center" defaultVAlign="middle" />}
        </>
      )
    }
    case 'text': {
      const fill = resolveColor(el.fill, theme)
      const stroke = resolveColor(el.stroke, theme)
      return (
        <div
          style={{
            position: 'absolute',
            inset: 0,
            background: fill,
            border: stroke ? `${el.strokeWidth ?? 1}px ${el.dash === 'dash' ? 'dashed' : el.dash === 'dot' ? 'dotted' : 'solid'} ${stroke}` : undefined,
            boxSizing: 'border-box',
          }}
        >
          <TextBody el={el} theme={theme} mode={mode} hidden={hideText} />
        </div>
      )
    }
    case 'image':
      return <ImageBody el={el} theme={theme} mode={mode} flip={flip} />
    case 'video':
      return <VideoBody el={el} mode={mode} />
    case 'table':
      return <TableBody el={el} theme={theme} hideCell={hideCell} />
    case 'chart':
      return el.chart ? <ChartSvg chart={el.chart} w={el.w} h={el.h} theme={theme} /> : null
    case 'icon': {
      const Icon = ICONS[el.icon ?? 'star'] ?? ICONS.star
      return (
        <div style={{ position: 'absolute', inset: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', transform: flip }}>
          <Icon width={el.w} height={el.h} color={resolveColor(el.color ?? '$accent', theme)} strokeWidth={el.strokeWidth ?? 2} absoluteStrokeWidth={false} />
        </div>
      )
    }
  }
  return null
}

/** Picture with crop (fractions cut from each side) and filters. */
function ImageBody({ el, theme, mode, flip }: { el: SlideElement; theme: Theme; mode: RenderMode; flip?: string }) {
  const src = useSrc(el.src)
  if (!el.src) {
    if (mode === 'edit' || mode === 'thumb')
      return (
        <div className="os-img-ph">
          <ImagePlus size={Math.max(16, Math.min(48, el.w / 6))} strokeWidth={1.5} />
          {mode === 'edit' && <span>{el.hint ?? 'Bild einfügen'}</span>}
        </div>
      )
    return null
  }
  const stroke = resolveColor(el.stroke, theme)
  const c = el.crop
  const filter = filterCss(el.filter)
  const border = stroke ? `${el.strokeWidth ?? 1}px solid ${stroke}` : undefined
  if (!src) return <div className="os-img-loading" style={{ position: 'absolute', inset: 0, background: '#f4f4f5', border, boxSizing: 'border-box' }} />
  if (c && (c.l || c.t || c.r || c.b)) {
    const fw = 1 / Math.max(0.05, 1 - c.l - c.r)
    const fh = 1 / Math.max(0.05, 1 - c.t - c.b)
    return (
      <div style={{ position: 'absolute', inset: 0, overflow: 'hidden', transform: flip, border, boxSizing: 'border-box' }}>
        <img
          src={src}
          alt=""
          draggable={false}
          data-crop="1"
          style={{ position: 'absolute', left: `${-c.l * fw * 100}%`, top: `${-c.t * fh * 100}%`, width: `${fw * 100}%`, height: `${fh * 100}%`, maxWidth: 'none', filter }}
        />
      </div>
    )
  }
  return (
    <img
      src={src}
      alt=""
      draggable={false}
      style={{
        position: 'absolute',
        inset: 0,
        width: '100%',
        height: '100%',
        objectFit: el.fit === 'contain' ? 'contain' : el.fit === 'fill' ? 'fill' : 'cover',
        transform: flip,
        border,
        boxSizing: 'border-box',
        filter,
      }}
    />
  )
}

function VideoBody({ el, mode }: { el: SlideElement; mode: RenderMode }) {
  const src = useSrc(el.src)
  const poster = useSrc(el.poster)
  if (mode === 'present' && src) {
    return <video src={src} poster={poster} controls playsInline preload="metadata" style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', background: '#000', objectFit: 'contain' }} />
  }
  return (
    <div style={{ position: 'absolute', inset: 0, background: '#18181b', overflow: 'hidden' }}>
      {poster ? (
        <img src={poster} alt="" draggable={false} style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', objectFit: 'contain' }} />
      ) : src && mode !== 'export' ? (
        <video src={`${src}#t=0.1`} muted preload="metadata" style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', objectFit: 'contain', pointerEvents: 'none' }} />
      ) : null}
      <span className="os-video-badge" style={{ width: Math.max(24, Math.min(64, el.w / 6)), height: Math.max(24, Math.min(64, el.w / 6)) }}>
        <Play size={Math.max(12, Math.min(32, el.w / 12))} fill="currentColor" strokeWidth={0} />
      </span>
    </div>
  )
}

function TableBody({ el, theme, hideCell }: { el: SlideElement; theme: Theme; hideCell?: string }) {
  const rows = el.cells ?? []
  const cols = el.cols ?? rows[0]?.length ?? 0
  const colW = el.colW && el.colW.length === cols ? el.colW : Array.from({ length: cols }, () => 1 / Math.max(1, cols))
  const fs = el.fontSize ?? 14
  // Cells covered by a merge are not drawn; the first cell spans them.
  const covered = new Set<string>()
  const span = new Map<string, { rs: number; cs: number }>()
  for (const m of el.merges ?? []) {
    span.set(`${m.r}:${m.c}`, { rs: m.rs, cs: m.cs })
    for (let r = m.r; r < m.r + m.rs; r++) for (let c = m.c; c < m.c + m.cs; c++) if (r !== m.r || c !== m.c) covered.add(`${r}:${c}`)
  }
  return (
    <table
      className="os-table"
      style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', borderCollapse: 'collapse', tableLayout: 'fixed', fontSize: fs, fontFamily: resolveFont(el.fontFamily, theme), color: resolveColor(el.color ?? '$text', theme) }}
    >
      <colgroup>
        {colW.map((f, i) => (
          <col key={i} style={{ width: `${f * 100}%` }} />
        ))}
      </colgroup>
      <tbody>
        {rows.map((row, r) => (
          <tr key={r}>
            {row.map((cell, c) => {
              const key = `${r}:${c}`
              if (covered.has(key)) return null
              const sp = span.get(key)
              const st = resolveCell(el, theme, r, c)
              const line = st.border ? `1px solid ${st.border}` : undefined
              return (
                <td
                  key={c}
                  data-cell={key}
                  rowSpan={sp && sp.rs > 1 ? sp.rs : undefined}
                  colSpan={sp && sp.cs > 1 ? sp.cs : undefined}
                  style={{
                    borderTop: line,
                    borderBottom: st.headLine && (r === 0 || el.lastRow) ? `2px solid ${st.headLine}` : line,
                    borderLeft: st.horizontal ? undefined : line,
                    borderRight: st.horizontal ? undefined : line,
                    padding: `${fs * 0.3}px ${fs * 0.5}px`,
                    background: st.fill,
                    color: st.color,
                    fontWeight: st.bold ? 600 : undefined,
                    fontStyle: st.italic ? 'italic' : undefined,
                    textAlign: st.align,
                    verticalAlign: st.valign === 'top' ? 'top' : st.valign === 'bottom' ? 'bottom' : 'middle',
                    overflow: 'hidden',
                    wordBreak: 'break-word',
                    whiteSpace: 'pre-wrap',
                    ...(hideCell === key ? { color: 'transparent' } : {}),
                  }}
                >
                  {cell}
                </td>
              )
            })}
          </tr>
        ))}
      </tbody>
    </table>
  )
}

/** Fit text by scaling it down (autofit "shrink"): narrower virtual width, then scale. */
function fitShrink(outer: HTMLElement, inner: HTMLElement) {
  inner.style.width = '100%'
  inner.style.transform = ''
  const W = outer.clientWidth
  const H = outer.clientHeight
  if (!W || !H) return
  const natural = inner.scrollHeight
  if (natural <= H + 0.5) {
    inner.dataset.scale = '1'
    return
  }
  let lo = 0.25
  let hi = 1
  for (let i = 0; i < 8; i++) {
    const s = (lo + hi) / 2
    inner.style.width = `${W / s}px`
    if (inner.scrollHeight * s <= H) lo = s
    else hi = s
  }
  inner.style.width = `${W / lo}px`
  inner.style.transform = `scale(${lo})`
  inner.style.transformOrigin = '0 0'
  inner.dataset.scale = lo.toFixed(3)
}

export function textBoxStyle(el: SlideElement, theme: Theme, defaultVAlign: 'top' | 'middle' | 'bottom' = 'top'): CSSProperties {
  const va = el.valign ?? defaultVAlign
  const pad = el.padding ?? 6
  return {
    position: 'absolute',
    inset: 0,
    padding: pad,
    display: 'flex',
    flexDirection: 'column',
    justifyContent: va === 'middle' ? 'center' : va === 'bottom' ? 'flex-end' : 'flex-start',
    // Never inherit (thumbnails sit in <button>, which centers text).
    textAlign: 'left',
    fontFamily: resolveFont(el.fontFamily, theme),
    fontSize: el.fontSize ?? 18,
    fontWeight: el.bold ? 600 : 400,
    lineHeight: el.lineHeight ?? 1.2,
    color: resolveColor(el.color ?? (el.type === 'shape' ? '#ffffff' : '$text'), theme),
    boxSizing: 'border-box',
    overflow: el.autofit === 'shrink' ? 'hidden' : 'visible',
  }
}

function TextBody({
  el,
  theme,
  mode,
  hidden,
  defaultAlign,
  defaultVAlign,
}: {
  el: SlideElement
  theme: Theme
  mode: RenderMode
  hidden?: boolean
  defaultAlign?: 'center'
  defaultVAlign?: 'top' | 'middle' | 'bottom'
}) {
  const outer = useRef<HTMLDivElement>(null)
  const inner = useRef<HTMLDivElement>(null)
  const paras = el.paragraphs ?? []
  const empty = !paragraphsToPlain(paras).trim()
  const showHint = empty && el.placeholder && (mode === 'edit' || mode === 'thumb') && el.hint
  const html = showHint
    ? paragraphsToHtml([{ runs: [{ text: mode === 'thumb' ? '' : el.hint! }], align: paras[0]?.align ?? (defaultAlign === 'center' ? 'center' : undefined), list: undefined }])
    : paragraphsToHtml(paras.map((p) => (defaultAlign && !p.align ? { ...p, align: defaultAlign } : p)))
  const autofit = el.autofit ?? 'none'

  useLayoutEffect(() => {
    if (autofit !== 'shrink' || !outer.current || !inner.current) return
    fitShrink(outer.current, inner.current)
  })

  if (empty && !showHint) return null
  return (
    <div ref={outer} className="os-textbox" style={{ ...textBoxStyle(el, theme, defaultVAlign), visibility: hidden ? 'hidden' : undefined }}>
      <div ref={inner} className="os-fit">
        <div className={`ql-editor os-text${showHint ? ' os-hint' : ''}`} data-text-of={el.id} dangerouslySetInnerHTML={{ __html: html }} />
      </div>
    </div>
  )
}
