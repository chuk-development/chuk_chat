import { bounds, overlapArea } from '../editor/geometry'
import type { SlidesModel } from '../model/deck'
import { paragraphsToPlain } from '../model/richtext'
import type { SlideElement, Theme } from '../model/schema'
import { resolveColor } from '../render/shapes'

/*
 * Layout checks for a slide: text that overflows its box, overlapping
 * content, elements outside the slide, low contrast, empty placeholders.
 * Text height comes from a measure function: the DOM in the browser
 * (exact), or a font-metric estimate in Node.
 */

export type MeasureText = (el: SlideElement, theme: Theme) => number

/** Estimated text height in pt (Geist-like metrics: average glyph 0.53 em). */
export const estimateTextHeight: MeasureText = (el) => {
  const pad = el.padding ?? 6
  const avail = Math.max(10, el.w - 2 * pad)
  const lh = el.lineHeight ?? 1.2
  let h = 0
  for (const p of el.paragraphs ?? []) {
    const fs = Math.max(el.fontSize ?? 18, ...p.runs.map((r) => r.size ?? 0))
    const text = p.runs.map((r) => r.text).join('')
    const indent = p.list ? fs * 1.5 : 0
    const width = text.length * fs * (el.bold ? 0.56 : 0.53)
    // Word wrap wastes some space at line ends.
    const lines = Math.max(1, Math.ceil((width * 1.08) / Math.max(10, avail - indent - (p.indent ?? 0) * fs * 3)))
    h += lines * fs * lh
  }
  return h + 2 * pad
}

export interface Issue {
  kind: 'overflow' | 'overlap' | 'outside' | 'contrast' | 'empty'
  slide: number
  ids: string[]
  message: string
}

function luminance(hex: string): number | undefined {
  const m = /^#?([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(hex.trim())
  if (!m) return undefined
  let h = m[1]
  if (h.length === 3) h = h.split('').map((c) => c + c).join('')
  const ch = [0, 2, 4].map((i) => parseInt(h.slice(i, i + 2), 16) / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4))
  return 0.2126 * ch[0] + 0.7152 * ch[1] + 0.0722 * ch[2]
}

export function contrastRatio(a: string, b: string): number | undefined {
  const la = luminance(a)
  const lb = luminance(b)
  if (la === undefined || lb === undefined) return undefined
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
}

const hasText = (e: SlideElement) => paragraphsToPlain(e.paragraphs).trim().length > 0

export function checkSlide(model: SlidesModel, slideId: string, measure: MeasureText = estimateTextHeight): Issue[] {
  const s = model.slide(slideId)
  if (!s) return []
  const theme = model.theme
  const size = model.size
  const n = s.index + 1
  const issues: Issue[] = []
  const els = s.elements

  for (const e of els) {
    // Empty placeholders show nothing in the presentation.
    if (e.placeholder) {
      const empty = e.type === 'image' ? !e.src : !hasText(e)
      if (empty) issues.push({ kind: 'empty', slide: n, ids: [e.id], message: `Leerer Platzhalter (${e.placeholder}) ${e.id}` })
    }
    // Outside the slide.
    const b = bounds(e)
    const tol = 1
    if (b.x < -tol || b.y < -tol || b.x + b.w > size.w + tol || b.y + b.h > size.h + tol) {
      const fully = b.x >= size.w || b.y >= size.h || b.x + b.w <= 0 || b.y + b.h <= 0
      issues.push({ kind: 'outside', slide: n, ids: [e.id], message: `${e.id} liegt ${fully ? 'ganz' : 'teilweise'} außerhalb der Folie (x=${Math.round(b.x)} y=${Math.round(b.y)} w=${Math.round(b.w)} h=${Math.round(b.h)})` })
    }
    // Overflowing text.
    if ((e.type === 'text' || e.type === 'shape') && hasText(e)) {
      const need = measure(e, theme)
      if (e.autofit === 'shrink') {
        const scale = e.h / need
        if (scale < 0.6) issues.push({ kind: 'overflow', slide: n, ids: [e.id], message: `Text in ${e.id} wird stark verkleinert (${Math.round(scale * 100)} %): zu viel Text für die Box` })
      } else if (need > e.h + 2) {
        issues.push({ kind: 'overflow', slide: n, ids: [e.id], message: `Text in ${e.id} läuft über: braucht ${Math.round(need)} pt Höhe, Box hat ${Math.round(e.h)} pt` })
      }
      // Contrast against the element fill or the slide background.
      const fg = resolveColor(e.color ?? (e.type === 'shape' ? '#ffffff' : '$text'), theme)
      const fill = e.type === 'shape' ? resolveColor(e.fill === undefined ? '$accent' : e.fill, theme) : resolveColor(e.fill, theme)
      const bg = fill ?? backgroundBehind(e, els, theme) ?? resolveColor(s.background?.color, theme) ?? theme.background
      const runColors = (e.paragraphs ?? []).flatMap((p) => p.runs.map((r) => r.color)).filter(Boolean) as string[]
      for (const c of new Set([fg, ...runColors.map((c) => resolveColor(c, theme))])) {
        if (!c) continue
        const r = contrastRatio(c, bg)
        if (r !== undefined && r < 3) {
          issues.push({ kind: 'contrast', slide: n, ids: [e.id], message: `Geringer Kontrast in ${e.id}: ${c} auf ${bg} (${r.toFixed(1)}:1, mindestens 3:1)` })
          break
        }
      }
    }
  }

  // Overlaps between content (text with text/image/table/chart). Shapes
  // without text are decoration and may sit behind text.
  const content = els.filter((e) => (e.type === 'text' && hasText(e)) || e.type === 'image' || e.type === 'table' || e.type === 'chart' || (e.type === 'shape' && hasText(e)))
  for (let i = 0; i < content.length; i++) {
    for (let j = i + 1; j < content.length; j++) {
      const a = content[i]
      const b = content[j]
      if (a.group && a.group === b.group) continue
      const ba = bounds(a)
      const bb = bounds(b)
      const area = overlapArea(ba, bb)
      const smaller = Math.min(ba.w * ba.h, bb.w * bb.h)
      if (smaller > 0 && area / smaller > 0.08) {
        issues.push({ kind: 'overlap', slide: n, ids: [a.id, b.id], message: `${a.id} und ${b.id} überlappen (${Math.round((area / smaller) * 100)} %)` })
      }
    }
  }
  return issues
}

/** Fill of the topmost filled shape below an element that covers its centre. */
function backgroundBehind(e: SlideElement, els: SlideElement[], theme: Theme): string | undefined {
  const idx = els.indexOf(e)
  const cx = e.x + e.w / 2
  const cy = e.y + e.h / 2
  for (let i = idx - 1; i >= 0; i--) {
    const o = els[i]
    if (o.type !== 'shape' || o.shape === 'line') continue
    if (cx >= o.x && cx <= o.x + o.w && cy >= o.y && cy <= o.y + o.h) return resolveColor(o.fill === undefined ? '$accent' : o.fill, theme)
  }
  return undefined
}
