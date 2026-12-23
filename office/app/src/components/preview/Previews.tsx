/*
 * Static renderings of template content: a docs page, a sheet grid and a
 * slide stage. Used at full size by the placeholder editors and scaled down
 * as thumbnails on the home page. Colors use the page tokens (white paper).
 */
import type { CSSProperties, ReactNode } from 'react'

import type { AppId } from '@/integration/types'
import type { DocBlock, SheetPreview, SlidePreview, Template } from '@/lib/templates'
import { cn } from '@/lib/utils'

export const PAGE_W = 794
export const PAGE_H = 1123
export const STAGE_W = 960
export const STAGE_H = 540

/* Docs */

export function DocBlocks({ blocks }: { blocks: DocBlock[] }) {
  return (
    <>
      {blocks.map((b, i) => {
        switch (b.t) {
          case 'h1':
            return (
              <h1 key={i} className="text-[28px] leading-9 font-semibold tracking-tight">
                {b.text}
              </h1>
            )
          case 'h2':
            return (
              <h2 key={i} className="mt-6 text-[19px] leading-7 font-semibold">
                {b.text}
              </h2>
            )
          case 'meta':
            return (
              <p key={i} className="mt-1.5 text-[13px] leading-5 text-page-muted">
                {b.text}
              </p>
            )
          case 'small':
            return (
              <p key={i} className="text-[11px] leading-4 text-page-muted underline decoration-page-border underline-offset-4">
                {b.text}
              </p>
            )
          case 'right':
            return (
              <p key={i} className="mt-6 text-right">
                {b.text}
              </p>
            )
          case 'li':
            return (
              <p key={i} className="mt-1 flex gap-3 pl-2">
                <span className="mt-[9px] size-1.5 shrink-0 rounded-full bg-page-muted" />
                <span>{b.text}</span>
              </p>
            )
          case 'quote':
            return (
              <blockquote key={i} className="mt-3 border-l-2 border-page-border pl-4 text-page-muted italic">
                {b.text}
              </blockquote>
            )
          case 'gap':
            return <div key={i} className="h-6" />
          case 'rule':
            return <hr key={i} className="my-4 border-page-border" />
          case 'table':
            return (
              <table key={i} className="mt-3 w-full border-collapse text-[14px] leading-5">
                <tbody>
                  {b.rows.map((r, ri) => (
                    <tr key={ri} className={cn(ri === 0 && 'bg-page-subtle font-medium', ri === b.rows.length - 1 && ri > 1 && r[0] === 'Summe' && 'font-semibold')}>
                      {r.map((c, ci) => (
                        <td key={ci} className={cn('border border-page-border px-3 py-1.5', ci > 0 && 'text-right tabular-nums')}>
                          {c}
                        </td>
                      ))}
                    </tr>
                  ))}
                </tbody>
              </table>
            )
          default:
            return (
              <p key={i} className="mt-2">
                {b.text}
              </p>
            )
        }
      })}
    </>
  )
}

export function DocPage({ blocks, className, style, children }: { blocks?: DocBlock[]; className?: string; style?: CSSProperties; children?: ReactNode }) {
  return (
    <article
      style={{ width: PAGE_W, minHeight: PAGE_H, padding: 96, ...style }}
      className={cn('rounded-[2px] border border-page-border bg-page text-[15px] leading-6 text-page-foreground', className)}
    >
      {blocks && <DocBlocks blocks={blocks} />}
      {children}
    </article>
  )
}

/* Sheets */

export const SHEET_COLS = 'ABCDEFGHIJKLMNOP'.split('')

export function SheetGrid({ data, cols = 8, rows = 24, colW = 100, rowH = 24, headW = 44 }: { data: SheetPreview; cols?: number; rows?: number; colW?: number; rowH?: number; headW?: number }) {
  const offset = data.title ? 2 : 0
  const body: string[][] = []
  if (data.title) body.push([data.title], [])
  body.push(data.header, ...data.rows)
  const lastRow = offset + data.rows.length
  return (
    <div className="bg-page text-page-foreground" style={{ width: headW + cols * colW }}>
      <div className="flex" style={{ height: rowH }}>
        <div className="border-r border-b border-page-border bg-page-subtle" style={{ width: headW }} />
        {SHEET_COLS.slice(0, cols).map((c) => (
          <div key={c} className="flex items-center justify-center border-r border-b border-page-border bg-page-subtle text-xs text-page-muted" style={{ width: colW }}>
            {c}
          </div>
        ))}
      </div>
      {Array.from({ length: rows }, (_, r) => (
        <div key={r} className="flex" style={{ height: rowH }}>
          <div className="flex items-center justify-center border-r border-b border-page-border bg-page-subtle text-xs text-page-muted tabular-nums" style={{ width: headW }}>
            {r + 1}
          </div>
          {SHEET_COLS.slice(0, cols).map((c, ci) => {
            const v = body[r]?.[ci]
            const isHeader = r === offset
            const isTitle = data.title && r === 0
            const isTotal = data.totalRow && r === lastRow
            const num = !isHeader && data.numCols?.includes(ci)
            return (
              <div
                key={c}
                className={cn(
                  'flex items-center overflow-hidden border-r border-b border-page-border px-1.5 text-[13px] whitespace-nowrap',
                  num && 'justify-end tabular-nums',
                  (isHeader || isTotal) && 'font-semibold',
                  isTitle && 'text-[15px] font-semibold',
                )}
                style={{ width: colW }}
              >
                {v}
              </div>
            )
          })}
        </div>
      ))}
    </div>
  )
}

/* Slides */

const ACCENT = '#ea580c'
const INK = '#09090b'
const MUTED = '#71717a'
const LINE = '#e4e4e7'

export function SlideContent({ s }: { s: SlidePreview }) {
  const ink = s.dark ? '#fafafa' : INK
  const muted = s.dark ? '#a1a1aa' : MUTED
  const title = (top = 64, size = 44) => (
    <div className="absolute font-semibold tracking-tight" style={{ left: 76, top, fontSize: size, color: ink }}>
      {s.title}
    </div>
  )
  switch (s.layout) {
    case 'title':
      return (
        <div className="absolute inset-0" style={{ background: s.dark ? '#18181b' : '#fff' }}>
          <div className="absolute" style={{ left: 76, top: 96, width: 56, height: 6, background: ACCENT }} />
          <div className="absolute text-[76px] leading-none font-semibold tracking-tight" style={{ left: 72, top: 200, color: ink }}>
            {s.title}
          </div>
          <div className="absolute text-[28px]" style={{ left: 76, top: 300, color: muted }}>
            {s.subtitle}
          </div>
          <div className="absolute rounded-full" style={{ right: -100, top: 140, width: 400, height: 400, border: `2px solid ${s.dark ? '#3f3f46' : LINE}` }} />
          <div className="absolute rounded-full" style={{ right: 80, top: 320, width: 28, height: 28, background: ACCENT }} />
        </div>
      )
    case 'timeline':
      return (
        <>
          {title()}
          <div className="absolute" style={{ left: 76, top: 214, width: 808, height: 2, background: LINE }} />
          {(s.items ?? []).map((q, i) => (
            <div key={q} className="absolute" style={{ left: 76 + i * 210, top: 205, width: 190 }}>
              <span className="block rounded-full" style={{ width: 20, height: 20, background: i === 0 ? ACCENT : '#d4d4d8' }} />
              <div className="mt-6 text-[30px] font-semibold" style={{ color: INK }}>
                {q}
              </div>
              <div className="mt-4 space-y-3">
                {[150, 120, 135].map((w, j) => (
                  <div key={j} className="rounded-full" style={{ width: w - i * 6, height: 10, background: j === 0 ? '#a1a1aa' : LINE }} />
                ))}
              </div>
            </div>
          ))}
        </>
      )
    case 'stats':
      return (
        <>
          {title()}
          {(s.items ?? []).map((it, i) => {
            const [n, l] = it.split('|')
            return (
              <div key={it} className="absolute" style={{ left: 76 + i * 280, top: 220, width: 250 }}>
                <div className="text-[64px] leading-none font-semibold tracking-tight" style={{ color: i === 1 ? ACCENT : INK }}>
                  {n}
                </div>
                <div className="mt-4 text-[22px]" style={{ color: MUTED }}>
                  {l}
                </div>
              </div>
            )
          })}
        </>
      )
    case 'agenda':
      return (
        <>
          {title()}
          {(s.items ?? []).map((it, i) => {
            const [time, ...rest] = it.split(' ')
            return (
              <div key={it} className="absolute flex items-center gap-6 text-[24px]" style={{ left: 80, top: 170 + i * 62, color: INK }}>
                <span className="w-24 font-mono text-[20px]" style={{ color: i === 1 ? ACCENT : MUTED }}>
                  {time}
                </span>
                {rest.join(' ')}
              </div>
            )
          })}
        </>
      )
    case 'split':
      return (
        <>
          <div className="absolute" style={{ right: 0, top: 0, width: 420, height: 540, background: '#f4f4f5' }}>
            <div className="absolute rounded-xl" style={{ left: 70, top: 120, width: 280, height: 300, background: '#fff', border: `2px solid ${LINE}` }} />
            <div className="absolute rounded-full" style={{ left: 100, top: 150, width: 60, height: 60, background: ACCENT }} />
            {[0, 1, 2].map((j) => (
              <div key={j} className="absolute rounded-full" style={{ left: 100, top: 250 + j * 40, width: 200 - j * 40, height: 12, background: LINE }} />
            ))}
          </div>
          <div className="absolute text-[50px] leading-tight font-semibold tracking-tight" style={{ left: 76, top: 160, width: 420, color: INK }}>
            {s.title}
          </div>
          <div className="absolute text-[22px] leading-snug" style={{ left: 76, top: 300, width: 400, color: MUTED }}>
            {s.subtitle}
          </div>
        </>
      )
    case 'columns':
    default:
      return (
        <>
          {title()}
          {(s.items ?? ['', '', '']).map((c, i) => (
            <div key={c + i} className="absolute rounded-xl" style={{ left: 76 + i * 276, top: 170, width: 252, height: 300, border: `2px solid ${LINE}` }}>
              <div className="px-6 pt-6 text-[26px] font-semibold" style={{ color: INK }}>
                {c}
              </div>
              <div className="mx-6 mt-3" style={{ width: 36, height: 3, background: i === 0 ? ACCENT : '#d4d4d8' }} />
              {[0, 1, 2].map((j) => (
                <div key={j} className="mx-6 mt-5 rounded-full" style={{ width: 180 - j * 30, height: 10, background: LINE }} />
              ))}
            </div>
          ))}
        </>
      )
  }
}

/** A 960x540 slide rendered at `width`. */
export function SlideStage({ width, children, className, background = '#fff' }: { width: number; children: ReactNode; className?: string; background?: string }) {
  const scale = width / STAGE_W
  return (
    <div className={className} style={{ width, height: (width * 9) / 16, position: 'relative', overflow: 'hidden', background }}>
      <div className="font-sans" style={{ position: 'absolute', left: 0, top: 0, width: STAGE_W, height: STAGE_H, transform: `scale(${scale})`, transformOrigin: '0 0' }}>
        {children}
      </div>
    </div>
  )
}

/* Thumbnails */

function Scaled({ w, h, inner, scale, children }: { w: number; h: number; inner: number; scale: number; children: ReactNode }) {
  return (
    <div style={{ width: w, height: h, overflow: 'hidden', position: 'relative' }}>
      <div style={{ width: inner, transform: `scale(${scale})`, transformOrigin: '0 0', position: 'absolute', left: 0, top: 0 }}>{children}</div>
    </div>
  )
}

const BLANK_DOC: DocBlock[] = []

/** Thumbnail of a template or document, `width` wide; docs are A4, sheets 4:3, slides 16:9 (the box is always 4:3, content centered). */
export function TemplateThumb({ app, template, width }: { app: AppId; template?: Template; width: number }) {
  const height = Math.round((width * 3) / 4)
  if (app === 'docs') {
    const pageW = Math.round(width * 0.78)
    const scale = pageW / PAGE_W
    return (
      <div className="flex justify-center overflow-hidden bg-canvas pt-3" style={{ width, height }}>
        <div className="shadow-xs">
          <Scaled w={pageW} h={height} inner={PAGE_W} scale={scale}>
            <DocPage blocks={template?.doc ?? BLANK_DOC} className="rounded-none" />
          </Scaled>
        </div>
      </div>
    )
  }
  if (app === 'sheets') {
    const data: SheetPreview = template?.sheet ?? { header: [], rows: [] }
    const inner = 44 + 6 * 100
    const scale = width / (inner * 0.92)
    return (
      <div className="overflow-hidden bg-page" style={{ width, height }}>
        <Scaled w={width} h={height} inner={inner} scale={scale}>
          <SheetGrid data={data} cols={6} rows={16} />
        </Scaled>
      </div>
    )
  }
  const slideW = Math.round(width * 0.86)
  return (
    <div className="flex items-center justify-center bg-canvas" style={{ width, height }}>
      <SlideStage width={slideW} className="rounded-[3px] shadow-xs ring-1 ring-black/5" background={template?.slide?.dark ? '#18181b' : '#fff'}>
        {template?.slide ? <SlideContent s={template.slide} /> : <BlankSlide />}
      </SlideStage>
    </div>
  )
}

/** Empty title slide with PowerPoint-like placeholders. */
export function BlankSlide({ hints = false }: { hints?: boolean }) {
  return (
    <>
      <div className="absolute flex items-center justify-center rounded-[4px] border-2 border-dashed text-[44px]" style={{ left: 120, top: 150, width: 720, height: 130, borderColor: LINE, color: '#a1a1aa' }}>
        {hints ? 'Titel hinzufügen' : ''}
      </div>
      <div className="absolute flex items-center justify-center rounded-[4px] border-2 border-dashed text-[24px]" style={{ left: 200, top: 310, width: 560, height: 80, borderColor: LINE, color: '#a1a1aa' }}>
        {hints ? 'Untertitel hinzufügen' : ''}
      </div>
    </>
  )
}
