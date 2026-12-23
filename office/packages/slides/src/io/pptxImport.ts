import JSZip from 'jszip'
// The ESM build; the package's "main" is UMD, which Node test runs cannot import by name.
import { parse } from 'pptxtojson/dist/index.js'

import { SlidesModel, sizeFor } from '../model/deck'
import type { ChartData, DeckSize, ElementAnim, ShapeKind, SlideElement, SlideSnapshot, SlideTransition, Theme } from '../model/schema'
import { DEFAULT_THEME } from '../model/themes'
import { htmlToParagraphs, htmlToText } from './html'

/*
 * pptx import: pptxtojson (MIT) parses the package; we map its elements to
 * ours and read what it leaves out (click animations, theme fonts) from
 * the XML with JSZip. Sizes are pt on both sides; a deck that is not
 * 960x540 or 720x540 is scaled to the nearest of the two.
 */

type PElement = Record<string, unknown> & { type: string; left: number; top: number; width: number; height: number; id?: string; order?: number }

export interface ImportedDeck {
  size: DeckSize
  theme: Theme
  slides: Omit<SlideSnapshot, 'id' | 'index'>[]
  warnings: string[]
}

const SHAPE_MAP: Record<string, ShapeKind> = {
  rect: 'rect',
  roundRect: 'roundRect',
  snip1Rect: 'rect',
  ellipse: 'ellipse',
  triangle: 'triangle',
  rtTriangle: 'triangle',
  line: 'line',
  straightConnector1: 'line',
  bentConnector3: 'line',
  rightArrow: 'arrow',
  leftArrow: 'arrow',
  star5: 'star',
  star4: 'star',
  star6: 'star',
  wedgeRectCallout: 'callout',
  wedgeRoundRectCallout: 'callout',
  wedgeEllipseCallout: 'callout',
  cloudCallout: 'callout',
}

function hex(c: unknown): string | undefined {
  if (typeof c !== 'string' || !c) return undefined
  let s = c.trim()
  if (/^#[0-9a-f]{3}$/i.test(s)) s = `#${s[1]}${s[1]}${s[2]}${s[2]}${s[3]}${s[3]}`
  if (/^#[0-9a-f]{8}$/i.test(s)) s = s.slice(0, 7)
  return /^#[0-9a-f]{6}$/i.test(s) ? s.toLowerCase() : undefined
}

function fillColor(fill: unknown): string | undefined {
  const f = fill as { type?: string; value?: unknown } | null
  if (!f) return undefined
  if (f.type === 'color') return hex(f.value)
  if (f.type === 'gradient') {
    const g = f.value as { colors?: { color: string }[] }
    return hex(g.colors?.[0]?.color)
  }
  if (f.type === 'pattern') return hex((f.value as { foregroundColor?: string }).foregroundColor)
  return undefined
}

function fillImage(fill: unknown): string | undefined {
  const f = fill as { type?: string; value?: { base64?: string } } | null
  return f?.type === 'image' && f.value?.base64 ? f.value.base64 : undefined
}

/** Read click animations per slide from the XML: spid -> anim. */
async function readAnimations(zip: JSZip): Promise<Map<string, ElementAnim>[]> {
  const pres = await zip.file('ppt/presentation.xml')?.async('string')
  const rels = await zip.file('ppt/_rels/presentation.xml.rels')?.async('string')
  if (!pres || !rels) return []
  const relTarget = new Map<string, string>()
  for (const m of rels.matchAll(/<Relationship\b[^>]*>/g)) {
    const id = /Id="([^"]+)"/.exec(m[0])?.[1]
    const target = /Target="([^"]+)"/.exec(m[0])?.[1]
    if (id && target) relTarget.set(id, target.replace(/^\/?(ppt\/)?/, 'ppt/'))
  }
  const out: Map<string, ElementAnim>[] = []
  for (const m of pres.matchAll(/<p:sldId\b[^>]*r:id="([^"]+)"/g)) {
    const path = relTarget.get(m[1])
    const xml = path ? await zip.file(path)?.async('string') : undefined
    const anims = new Map<string, ElementAnim>()
    const timing = xml ? /<p:timing>[\s\S]*<\/p:timing>/.exec(xml)?.[0] : undefined
    if (timing) {
      let order = 0
      // Each click group starts with a delay="indefinite" condition.
      const clicks = timing.split(/<p:cond delay="indefinite"\s*\/>/).slice(1)
      for (const click of clicks) {
        order++
        for (const eff of click.matchAll(/presetID="(\d+)"[^>]*presetClass="entr"[\s\S]*?<p:spTgt spid="(\d+)"/g)) {
          if (!anims.has(eff[2])) anims.set(eff[2], { type: eff[1] === '10' ? 'fade' : 'appear', order })
        }
      }
    }
    out.push(anims)
  }
  return out
}

async function readThemeFonts(zip: JSZip): Promise<{ major?: string; minor?: string }> {
  const name = Object.keys(zip.files).find((n) => /^ppt\/theme\/theme\d+\.xml$/.test(n))
  const xml = name ? await zip.file(name)!.async('string') : ''
  const major = /<a:majorFont>\s*<a:latin typeface="([^"]*)"/.exec(xml)?.[1]
  const minor = /<a:minorFont>\s*<a:latin typeface="([^"]*)"/.exec(xml)?.[1]
  return { major: major || undefined, minor: minor || undefined }
}

export async function importPptx(data: ArrayBuffer): Promise<ImportedDeck> {
  const warnings: string[] = []
  const zip = await JSZip.loadAsync(data)
  const [json, anims, fonts] = await Promise.all([parse(data, { imageMode: 'base64', videoMode: 'none', audioMode: 'none' }), readAnimations(zip), readThemeFonts(zip)])

  const src = json.size ?? { width: 960, height: 540 }
  const ratio = src.width / Math.max(1, src.height) < 1.55 ? '4:3' : '16:9'
  const size = sizeFor(ratio)
  const sx = size.w / src.width
  const sy = size.h / src.height
  const fs = Math.min(sx, sy)

  const accents = (json.themeColors ?? []).map(hex).filter(Boolean) as string[]
  const theme: Theme = {
    ...DEFAULT_THEME,
    id: 'import',
    name: 'Importiert',
    headingFont: fonts.major ?? DEFAULT_THEME.headingFont,
    bodyFont: fonts.minor ?? DEFAULT_THEME.bodyFont,
    accent: accents[0] ?? DEFAULT_THEME.accent,
    accent2: accents[1] ?? DEFAULT_THEME.accent2,
    accent3: accents[2] ?? DEFAULT_THEME.accent3,
  }

  const slides: ImportedDeck['slides'] = json.slides.map((s, si) => {
    const els: Omit<SlideElement, 'z'>[] = []
    const slideAnims = anims[si] ?? new Map()
    let groupN = 0

    const add = (e: PElement, ox: number, oy: number, group: string | undefined) => {
      const x = (e.left + ox) * sx
      const y = (e.top + oy) * sy
      const w = e.width * sx
      const h = e.height * sy
      const base = {
        id: `${si}-${els.length}`,
        x: round(x),
        y: round(y),
        w: round(w),
        h: round(h),
        rot: Number(e.rotate ?? 0) || 0,
        ...(e.isFlipH ? { flipH: true } : {}),
        ...(e.isFlipV ? { flipV: true } : {}),
        ...(group ? { group } : {}),
        ...(typeof e.link === 'string' && e.link ? { link: e.link } : {}),
        ...(e.id && slideAnims.get(String(e.id)) ? { anim: slideAnims.get(String(e.id)) } : {}),
      }
      switch (e.type) {
        case 'group':
        case 'diagram': {
          const g = `g${si}-${groupN++}`
          for (const c of (e.elements as PElement[]) ?? []) add(c, e.left + ox, e.top + oy, e.type === 'group' ? g : group)
          return
        }
        case 'text':
        case 'shape': {
          const paragraphs = htmlToParagraphs(String(e.content ?? ''), fs)
          const inset = e.textInset as { l: number; t: number; r: number; b: number } | undefined
          const va = e.vAlign === 'mid' ? 'middle' : e.vAlign === 'down' ? 'bottom' : 'top'
          const auto = (e.autoFit as { type?: string } | undefined)?.type
          const stroke = Number(e.borderWidth ?? 0) > 0 ? hex(e.borderColor) : undefined
          const textProps = {
            paragraphs,
            valign: va as SlideElement['valign'],
            padding: inset ? round(((inset.l + inset.r + inset.t + inset.b) / 4) * fs) : 6,
            ...(auto === 'text' ? { autofit: 'shrink' as const } : {}),
            ...(stroke ? { stroke, strokeWidth: round(Number(e.borderWidth) * fs) } : {}),
            ...(e.borderType === 'dashed' ? { dash: 'dash' as const } : e.borderType === 'dotted' ? { dash: 'dot' as const } : {}),
          }
          if (e.type === 'text') {
            const img = fillImage(e.fill)
            if (img) els.push({ ...base, type: 'image', src: img, fit: 'cover' })
            els.push({ ...base, ...(img ? { id: `${base.id}t` } : {}), type: 'text', fill: fillColor(e.fill) ?? null, ...textProps })
            return
          }
          const kind = SHAPE_MAP[String(e.shapType)]
          if (!kind) warnings.push(`Folie ${si + 1}: Form "${String(e.shapType)}" als Rechteck übernommen`)
          const line = kind === 'line'
          const fill = fillColor(e.fill)
          els.push({
            ...base,
            type: 'shape',
            shape: kind ?? 'rect',
            fill: line ? undefined : (fill ?? null),
            ...textProps,
            ...(line ? { stroke: hex(e.borderColor) ?? '#000000', strokeWidth: Math.max(0.5, round(Number(e.borderWidth ?? 1) * fs)), paragraphs: undefined } : {}),
            ...(String(e.shapType) === 'leftArrow' ? { flipH: !e.isFlipH } : {}),
          })
          return
        }
        case 'image': {
          const src = String(e.base64 ?? '')
          if (!src) {
            warnings.push(`Folie ${si + 1}: Bild ohne Daten übersprungen`)
            return
          }
          const stroke = Number(e.borderWidth ?? 0) > 0 ? hex(e.borderColor) : undefined
          els.push({ ...base, type: 'image', src, fit: 'fill', ...(stroke ? { stroke, strokeWidth: round(Number(e.borderWidth) * fs) } : {}) })
          return
        }
        case 'table': {
          const rows = (e.data as { text: string; fillColor?: string; fontColor?: string; fontBold?: boolean }[][]) ?? []
          const cells = rows.map((r) => r.map((c) => htmlToText(c.text ?? '')))
          const cols = Math.max(0, ...cells.map((r) => r.length))
          const colWidths = (e.colWidths as number[] | undefined) ?? []
          const total = colWidths.reduce((a, b) => a + b, 0)
          const firstHtml = rows[0]?.[0]?.text ?? ''
          const sizeMatch = /font-size:\s*([\d.]+)pt/.exec(firstHtml)
          const head = rows[0]?.[0]?.fillColor
          els.push({
            ...base,
            type: 'table',
            rows: cells.length,
            cols,
            cells: cells.map((r) => [...r, ...Array(cols - r.length).fill('')]),
            ...(total > 0 && colWidths.length === cols ? { colW: colWidths.map((c) => c / total) } : {}),
            fontSize: sizeMatch ? round(parseFloat(sizeMatch[1]) * fs) : 14,
            headerRow: true,
            ...(hex(head) ? { headerFill: hex(head) } : {}),
          })
          return
        }
        case 'chart': {
          const chart = mapChart(e)
          if (chart) els.push({ ...base, type: 'chart', chart })
          else warnings.push(`Folie ${si + 1}: Diagrammtyp "${String(e.chartType)}" nicht unterstützt`)
          return
        }
        case 'math': {
          const pic = String(e.picBase64 ?? '')
          if (pic) els.push({ ...base, type: 'image', src: pic, fit: 'contain' })
          return
        }
        default:
          warnings.push(`Folie ${si + 1}: ${e.type} nicht unterstützt`)
      }
    }

    const layout = [...((s.layoutElements as unknown as PElement[]) ?? [])].sort((a, b) => (a.order ?? 0) - (b.order ?? 0))
    for (const e of layout) add(e, 0, 0, undefined)
    const main = [...(s.elements as unknown as PElement[])].sort((a, b) => (a.order ?? 0) - (b.order ?? 0))
    for (const e of main) add(e, 0, 0, undefined)

    const bgColor = fillColor(s.fill)
    const bgImage = fillImage(s.fill)
    const t = s.transition as { type?: string; duration?: number } | null | undefined
    const transition: SlideTransition | undefined =
      t && (t.type === 'fade' || t.type === 'push') ? { type: t.type, duration: Math.min(2000, t.duration ?? 500) } : t && t.type && t.type !== 'none' ? { type: 'fade', duration: Math.min(2000, t.duration ?? 500) } : undefined
    return {
      layout: 'leer',
      hidden: false,
      ...(bgColor || bgImage ? { background: { ...(bgColor ? { color: bgColor } : {}), ...(bgImage ? { image: bgImage } : {}) } } : {}),
      ...(transition ? { transition } : {}),
      notes: htmlToText(String(s.note ?? '')),
      // z is assigned on insert, in this order.
      elements: els as SlideElement[],
    }
  })
  return { size, theme, slides, warnings }
}

function mapChart(e: PElement): ChartData | undefined {
  const type = String(e.chartType)
  const kind = /^bar/.test(type) || type === 'bar3DChart' ? 'bar' : /^line/.test(type) || type === 'areaChart' ? 'line' : /pie|doughnut/i.test(type) ? 'pie' : undefined
  if (!kind) return undefined
  const data = (e.data as { key: string; values: { x: string; y: number }[]; xlabels: Record<string, string> }[]) ?? []
  const first = data[0]
  const labels = first ? first.values.map((v) => first.xlabels?.[v.x] ?? v.x) : []
  return { kind, labels, series: data.map((d) => ({ name: String(d.key), values: d.values.map((v) => Number(v.y) || 0) })) }
}

function round(n: number): number {
  return Math.round(n * 100) / 100
}

/** Replace the whole deck with an imported one (one transaction). */
export function applyImport(model: SlidesModel, deck: ImportedDeck, origin?: unknown): void {
  model.transact(() => {
    model.deck.set('v', 1)
    model.deck.set('size', deck.size)
    model.deck.set('theme', deck.theme)
    model.deleteSlides(model.slideIds())
    deck.slides.forEach((s) => model.insertSlideSnapshot(s))
  }, origin)
}
