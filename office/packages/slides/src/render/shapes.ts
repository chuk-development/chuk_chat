import type { ShapeKind, SlideElement, Theme } from '../model/schema'

/** SVG path of a shape in its own box (0..w, 0..h). */
export function shapePath(kind: ShapeKind, w: number, h: number): string {
  switch (kind) {
    case 'rect':
      return `M0 0H${w}V${h}H0Z`
    case 'roundRect': {
      const r = Math.min(w, h) * 0.16
      return `M${r} 0H${w - r}A${r} ${r} 0 0 1 ${w} ${r}V${h - r}A${r} ${r} 0 0 1 ${w - r} ${h}H${r}A${r} ${r} 0 0 1 0 ${h - r}V${r}A${r} ${r} 0 0 1 ${r} 0Z`
    }
    case 'ellipse':
      return `M${w / 2} 0A${w / 2} ${h / 2} 0 1 1 ${w / 2} ${h}A${w / 2} ${h / 2} 0 1 1 ${w / 2} 0Z`
    case 'triangle':
      return `M${w / 2} 0L${w} ${h}L0 ${h}Z`
    case 'line':
      return `M0 0L${w} ${h}`
    case 'arrow': {
      const head = Math.min(w * 0.45, h)
      return `M0 ${h * 0.25}L${w - head} ${h * 0.25}L${w - head} 0L${w} ${h / 2}L${w - head} ${h}L${w - head} ${h * 0.75}L0 ${h * 0.75}Z`
    }
    case 'star': {
      const pts: string[] = []
      for (let i = 0; i < 10; i++) {
        const a = -Math.PI / 2 + (i * Math.PI) / 5
        const r = i % 2 === 0 ? 0.5 : 0.2
        pts.push(`${(w / 2 + Math.cos(a) * r * w).toFixed(2)} ${(h / 2 + Math.sin(a) * r * h * 1.05 + h * 0.025).toFixed(2)}`)
      }
      return `M${pts.join('L')}Z`
    }
    case 'callout': {
      const bh = h * 0.78
      const r = Math.min(w, bh) * 0.12
      return `M${r} 0H${w - r}A${r} ${r} 0 0 1 ${w} ${r}V${bh - r}A${r} ${r} 0 0 1 ${w - r} ${bh}H${w * 0.36}L${w * 0.18} ${h}L${w * 0.22} ${bh}H${r}A${r} ${r} 0 0 1 0 ${bh - r}V${r}A${r} ${r} 0 0 1 ${r} 0Z`
    }
  }
}

export function isLineShape(el: Pick<SlideElement, 'type' | 'shape'>): boolean {
  return el.type === 'shape' && el.shape === 'line'
}

/** Resolve "$text", "$muted", "$accent", "$accent2", "$accent3", "$background" against the theme. */
export function resolveColor(c: string | null | undefined, theme: Theme): string | undefined {
  if (c === null || c === undefined || c === '') return undefined
  if (c === 'none' || c === 'transparent') return undefined
  if (!c.startsWith('$')) return c
  switch (c) {
    case '$text':
      return theme.text
    case '$muted':
      return theme.muted
    case '$accent':
      return theme.accent
    case '$accent2':
      return theme.accent2
    case '$accent3':
      return theme.accent3
    case '$background':
      return theme.background
  }
  return theme.text
}

const GEIST = '"Geist Variable", Geist, ui-sans-serif, system-ui, sans-serif'

export function resolveFont(f: string | undefined, theme: Theme, role: 'heading' | 'body' = 'body'): string {
  let name = f
  if (!name || name === '$body') name = role === 'heading' && !f ? theme.headingFont : theme.bodyFont
  if (name === '$heading') name = theme.headingFont
  if (/^geist( variable)?$/i.test(name)) return GEIST
  if (/serif$/i.test(name) && !/sans/i.test(name)) return `"${name}", Georgia, serif`
  return `"${name}", ${GEIST}`
}

/** Plain font family name for export (no CSS stack). */
export function fontName(f: string | undefined, theme: Theme): string {
  let name = f
  if (!name || name === '$body') name = theme.bodyFont
  if (name === '$heading') name = theme.headingFont
  return name.replace(/ Variable$/, '')
}

export const CHART_COLORS = (theme: Theme) => [theme.accent, theme.accent2, theme.accent3, '#0891b2', '#65a30d', '#db2777']
