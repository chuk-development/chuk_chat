import { ImagePlus } from 'lucide-react'
import { type CSSProperties, type ReactNode, memo, useLayoutEffect, useRef } from 'react'

import { paragraphsToHtml, paragraphsToPlain } from '../model/richtext'
import type { DeckSize, SlideElement, SlideSnapshot, Theme } from '../model/schema'
import { ChartSvg } from './Chart'
import { ICONS } from './icons'
import { isLineShape, resolveColor, resolveFont, shapePath } from './shapes'

/*
 * One renderer for every place a slide is drawn: the stage, thumbnails,
 * present mode and PNG/PDF export (which serialises this DOM). Inline styles
 * plus the classes in styles.css; text uses Quill's HTML structure so the
 * in-place editor looks the same.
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
  /** Present mode: last animation step shown (elements with a higher order are hidden). */
  step?: number
  /** Elements faded in at this step (present mode). */
  children?: ReactNode
  className?: string
  style?: CSSProperties
}

export function slideBackground(slide: Pick<SlideSnapshot, 'background'>, theme: Theme): CSSProperties {
  const bg = slide.background
  const color = resolveColor(bg?.color, theme) ?? theme.background
  if (bg?.image) return { backgroundColor: color, backgroundImage: `url("${bg.image}")`, backgroundSize: 'cover', backgroundPosition: 'center' }
  return { backgroundColor: color }
}

export const SlideView = memo(function SlideView({ slide, size, theme, width, mode, editingId, step, children, className, style }: SlideViewProps) {
  const scale = width / size.w
  return (
    <div
      className={`os-slide ${className ?? ''}`}
      data-slide-id={slide.id}
      style={{ width, height: (width * size.h) / size.w, position: 'relative', overflow: 'hidden', ...slideBackground(slide, theme), ...style }}
    >
      <div className="os-slide-inner" style={{ width: size.w, height: size.h, transform: `scale(${scale})`, transformOrigin: '0 0', position: 'absolute', left: 0, top: 0 }}>
        {slide.elements.map((el) => {
          const hidden = mode === 'present' && el.anim && step !== undefined && el.anim.order > step
          return <ElementView key={el.id} el={el} theme={theme} mode={mode} hideText={el.id === editingId} hidden={hidden} />
        })}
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

export const ElementView = memo(function ElementView({
  el,
  theme,
  mode,
  hideText,
  hidden,
}: {
  el: SlideElement
  theme: Theme
  mode: RenderMode
  hideText?: boolean
  hidden?: boolean
}) {
  const box = elementBoxStyle(el)
  const flip = el.flipH || el.flipV ? `scale(${el.flipH ? -1 : 1}, ${el.flipV ? -1 : 1})` : undefined
  const style: CSSProperties = { ...box, opacity: hidden ? 0 : (el.opacity ?? 1) }
  if (mode === 'present' && el.anim?.type === 'fade') style.transition = 'opacity 500ms ease'
  return (
    <div className="os-el" data-el-id={el.id} data-el-type={el.type} style={style}>
      <ElementBody el={el} theme={theme} mode={mode} hideText={hideText} flip={flip} />
    </div>
  )
})

function strokeDash(el: SlideElement, sw: number): string | undefined {
  if (el.dash === 'dash') return `${sw * 4} ${sw * 2}`
  if (el.dash === 'dot') return `${sw} ${sw * 1.5}`
  return undefined
}

function ElementBody({ el, theme, mode, hideText, flip }: { el: SlideElement; theme: Theme; mode: RenderMode; hideText?: boolean; flip?: string }) {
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
    case 'image': {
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
      return (
        <img
          src={el.src}
          alt=""
          draggable={false}
          style={{
            position: 'absolute',
            inset: 0,
            width: '100%',
            height: '100%',
            objectFit: el.fit === 'contain' ? 'contain' : el.fit === 'fill' ? 'fill' : 'cover',
            transform: flip,
            border: stroke ? `${el.strokeWidth ?? 1}px solid ${stroke}` : undefined,
            boxSizing: 'border-box',
          }}
        />
      )
    }
    case 'table':
      return <TableBody el={el} theme={theme} />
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

function TableBody({ el, theme }: { el: SlideElement; theme: Theme }) {
  const rows = el.cells ?? []
  const cols = el.cols ?? rows[0]?.length ?? 0
  const colW = el.colW && el.colW.length === cols ? el.colW : Array.from({ length: cols }, () => 1 / Math.max(1, cols))
  const border = resolveColor(el.borderColor ?? '#d4d4d8', theme)
  const headerFill = resolveColor(el.headerFill ?? '$accent', theme)
  const fs = el.fontSize ?? 14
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
        {rows.map((row, r) => {
          const head = r === 0 && el.headerRow !== false
          return (
            <tr key={r}>
              {row.map((cell, c) => (
                <td
                  key={c}
                  data-cell={`${r}:${c}`}
                  style={{
                    border: `1px solid ${border}`,
                    padding: `${fs * 0.3}px ${fs * 0.5}px`,
                    background: head ? headerFill : r % 2 === 0 ? undefined : '#fafafa',
                    color: head ? '#ffffff' : undefined,
                    fontWeight: head ? 600 : undefined,
                    verticalAlign: 'middle',
                    overflow: 'hidden',
                    wordBreak: 'break-word',
                  }}
                >
                  {cell}
                </td>
              ))}
            </tr>
          )
        })}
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
        <div className={`ql-editor os-text${showHint ? ' os-hint' : ''}`} dangerouslySetInnerHTML={{ __html: html }} />
      </div>
    </div>
  )
}
