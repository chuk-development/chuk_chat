import JSZip from 'jszip'
// The ESM build; the package's "main" is UMD, which Node test runs cannot import by name.
import { parse } from 'pptxtojson/dist/index.js'

import * as Y from 'yjs'

import { SlidesModel, layoutSlideId, newId, sizeFor } from '../model/deck'
import type { AnimType, CellStyle, ChartData, DeckSize, Direction, ElementAnim, ShapeKind, SlideAdvance, SlideElement, SlideSnapshot, SlideTransition, TableMerge, Theme, TransitionType } from '../model/schema'
import { DEFAULT_THEME } from '../model/themes'
import { htmlToParagraphs, htmlToText } from './html'
import { DEFAULT_LIMITS, Deadline, ImportLimitError, LIMIT_MESSAGES, type ImportLimits } from '../security/limits'
import { checkOfficeZip } from '../security/zip'
import { cleanPictureDataUrl } from '../security/image'
import { safeLinkUrl } from '../security/url'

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
  slides: (Omit<SlideSnapshot, 'id' | 'index'> & { section?: string })[]
  /** Layouts of the pptx with their art (master graphics), shown under the slides of that layout. */
  layouts?: { id: string; name: string; elements: SlideElement[] }[]
  /** Section names by the index of their first slide. */
  sections?: { name: string; start: number }[]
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

interface SlideXml {
  anims: Map<string, ElementAnim>
  hidden: boolean
  transition?: SlideTransition
  advance?: SlideAdvance
  /** Path of the slide's layout part. */
  layout?: string
}

function attrOf(tag: string, name: string): string | undefined {
  return new RegExp(`\\b${name}="([^"]*)"`).exec(tag)?.[1]
}

const ENTR: Record<string, AnimType> = { '1': 'appear', '2': 'flyIn', '10': 'fade', '22': 'wipe', '23': 'zoom', '53': 'zoom' }
const EMPH: Record<string, AnimType> = { '8': 'spin', '26': 'pulse', '6': 'pulse' }
const EXIT: Record<string, AnimType> = { '1': 'disappear', '2': 'flyOut', '10': 'fadeOut', '23': 'zoomOut', '53': 'zoomOut' }
/** presetSubtype of fly/wipe -> side (1 top, 2 right, 4 bottom, 8 left). */
const SUBTYPE: Record<string, Direction> = { '1': 'top', '2': 'right', '4': 'bottom', '8': 'left' }

/** Effects of p:timing in sequence order, with start, duration, delay and direction. */
export function parseTiming(xml: string): Map<string, ElementAnim> {
  const anims = new Map<string, ElementAnim>()
  const timing = /<p:timing>[\s\S]*<\/p:timing>/.exec(xml)?.[0]
  if (!timing) return anims
  const re = /<p:cTn\b[^>]*presetClass="(entr|emph|exit)"[^>]*>/g
  const hits = [...timing.matchAll(re)]
  let order = 0
  hits.forEach((m, i) => {
    const tag = m[0]
    const body = timing.slice(m.index! + tag.length, hits[i + 1]?.index ?? timing.length)
    const spid = /<p:spTgt spid="(\d+)"/.exec(body)?.[1]
    if (!spid || anims.has(spid)) return
    const id = attrOf(tag, 'presetID') ?? '1'
    const cls = m[1]
    const type = cls === 'entr' ? (ENTR[id] ?? 'fade') : cls === 'emph' ? (EMPH[id] ?? 'pulse') : (EXIT[id] ?? 'fadeOut')
    const node = attrOf(tag, 'nodeType')
    const start = node === 'withEffect' ? 'withPrevious' : node === 'afterEffect' ? 'afterPrevious' : 'onClick'
    // The effect's own delay sits in its stCondLst; durations on the behaviours.
    const delay = Number(/<p:stCondLst>\s*<p:cond delay="(\d+)"/.exec(body)?.[1] ?? 0)
    // A behaviour that plays back and forth (autoRev) takes twice its dur.
    const durs = [...body.matchAll(/<p:cTn\b[^>]*\bdur="(\d+)"[^>]*>|<p:cTn\b[^>]*\bdur="(\d+)"[^>]*\/>/g)]
      .map((d) => Number(d[1] ?? d[2]) * (/autoRev="1"/.test(d[0]) ? 2 : 1))
      .filter((d) => d > 1)
    const sub = attrOf(tag, 'presetSubtype')
    const anim: ElementAnim = { type, order: ++order }
    if (start !== 'onClick') anim.start = start
    if (durs.length && type !== 'appear' && type !== 'disappear') anim.duration = Math.min(20000, Math.max(...durs))
    if (delay) anim.delay = delay
    if ((type === 'flyIn' || type === 'flyOut' || type === 'wipe') && sub && SUBTYPE[sub]) anim.dir = SUBTYPE[sub]
    anims.set(spid, anim)
  })
  // A first effect "with/after previous" stays on slide entry; everything else keeps its click.
  return anims
}

const TRANS: Record<string, TransitionType> = { fade: 'fade', push: 'push', wipe: 'wipe', zoom: 'zoom', cover: 'cover', pull: 'cover', morph: 'morph', dissolve: 'fade', cut: 'none', split: 'wipe', randomBar: 'fade', circle: 'zoom' }
const PDIR: Record<string, Direction> = { l: 'right', r: 'left', u: 'bottom', d: 'top' }

/** Transition and timing of a slide from its XML (also the PowerPoint 2010+ variants in mc:AlternateContent). */
export function parseTransition(xml: string): { transition?: SlideTransition; advance?: SlideAdvance } {
  const block = /<p:transition\b[\s\S]*?(<\/p:transition>|\/>)/.exec(xml)?.[0]
  const morph = /<p159:morph\b/.test(xml)
  if (!block && !morph) return {}
  const head = /<p:transition\b[^>]*>/.exec(block ?? '')?.[0] ?? ''
  const advance: SlideAdvance = {}
  if (attrOf(head, 'advClick') === '0') advance.onClick = false
  const tm = attrOf(head, 'advTm')
  if (tm) advance.after = Number(tm)
  const durAttr = attrOf(head, 'p14:dur') ?? attrOf(head, 'dur')
  const spd = attrOf(head, 'spd')
  const duration = durAttr ? Number(durAttr) : spd === 'fast' ? 300 : spd === 'slow' ? 1000 : 500
  let transition: SlideTransition | undefined
  if (morph) transition = { type: 'morph', duration: Math.max(500, duration) }
  else {
    const child = /<p:transition\b[^>]*>\s*<(?:p|p14):(\w+)\b([^>]*)\/?>/.exec(block ?? '')
    if (child) {
      const type = TRANS[child[1]] ?? 'fade'
      const dir = attrOf(child[2], 'dir')
      if (type !== 'none') transition = { type, duration: Math.min(5000, duration), ...(dir && PDIR[dir] ? { dir: PDIR[dir] } : {}) }
    }
  }
  return { ...(transition ? { transition } : {}), ...(Object.keys(advance).length ? { advance } : {}) }
}

/** Per slide: animations, hidden flag, transition, layout part (XML that pptxtojson drops). */
async function readSlides(zip: JSZip): Promise<SlideXml[]> {
  const pres = await zip.file('ppt/presentation.xml')?.async('string')
  const rels = await zip.file('ppt/_rels/presentation.xml.rels')?.async('string')
  if (!pres || !rels) return []
  const relTarget = new Map<string, string>()
  for (const m of rels.matchAll(/<Relationship\b[^>]*>/g)) {
    const id = /Id="([^"]+)"/.exec(m[0])?.[1]
    const target = /Target="([^"]+)"/.exec(m[0])?.[1]
    if (id && target) relTarget.set(id, target.replace(/^\/?(ppt\/)?/, 'ppt/'))
  }
  const out: SlideXml[] = []
  for (const m of pres.matchAll(/<p:sldId\b[^>]*r:id="([^"]+)"/g)) {
    const path = relTarget.get(m[1])
    const xml = path ? await zip.file(path)?.async('string') : undefined
    const relPath = path ? path.replace(/slides\/(slide\d+\.xml)$/, 'slides/_rels/$1.rels') : undefined
    const srels = relPath ? await zip.file(relPath)?.async('string') : undefined
    const layoutRel = srels ? /<Relationship\b[^>]*Type="[^"]*\/slideLayout"[^>]*Target="([^"]+)"/.exec(srels)?.[1] ?? /<Relationship\b[^>]*Target="([^"]+)"[^>]*Type="[^"]*\/slideLayout"/.exec(srels)?.[1] : undefined
    const sld = xml ? /<p:sld\b[^>]*>/.exec(xml)?.[0] ?? '' : ''
    out.push({
      anims: xml ? parseTiming(xml) : new Map(),
      hidden: attrOf(sld, 'show') === '0',
      ...(xml ? parseTransition(xml) : {}),
      ...(layoutRel ? { layout: layoutRel.replace(/^\.\.\//, 'ppt/') } : {}),
    })
  }
  return out
}

/** Sections (p14:sectionLst in presentation.xml): name and the index of its first slide. */
async function readSections(zip: JSZip): Promise<{ name: string; start: number }[]> {
  const pres = await zip.file('ppt/presentation.xml')?.async('string')
  if (!pres || !/sectionLst/.test(pres)) return []
  const ids = [...pres.matchAll(/<p:sldId\b[^>]*\bid="(\d+)"/g)].map((m) => m[1])
  const out: { name: string; start: number }[] = []
  for (const sec of pres.matchAll(/<p14:section\b[^>]*name="([^"]*)"[^>]*>([\s\S]*?)<\/p14:section>/g)) {
    const first = /<p14:sldId id="(\d+)"/.exec(sec[2])?.[1]
    const start = first ? ids.indexOf(first) : -1
    if (start >= 0) out.push({ name: decodeXml(sec[1]), start })
  }
  return out
}

function decodeXml(s: string) {
  return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&')
}

async function layoutName(zip: JSZip, path: string): Promise<string | undefined> {
  const xml = await zip.file(path)?.async('string')
  const n = xml ? /<p:cSld\b[^>]*name="([^"]*)"/.exec(xml)?.[1] : undefined
  return n ? decodeXml(n) : undefined
}

async function readThemeFonts(zip: JSZip): Promise<{ major?: string; minor?: string }> {
  const name = Object.keys(zip.files).find((n) => /^ppt\/theme\/theme\d+\.xml$/.test(n))
  const xml = name ? await zip.file(name)!.async('string') : ''
  const major = /<a:majorFont>\s*<a:latin typeface="([^"]*)"/.exec(xml)?.[1]
  const minor = /<a:minorFont>\s*<a:latin typeface="([^"]*)"/.exec(xml)?.[1]
  return { major: major || undefined, minor: minor || undefined }
}

export interface PptxImportOptions {
  limits?: ImportLimits
  deadline?: Deadline
}

/** A picture from the file that may be stored and shown (raster within the size limits, or sanitised SVG), else null. */
function cleanPicture(src: string, limits: ImportLimits): string | null {
  // The bytes decide, not the label: an "image/png" that is SVG is sanitised as SVG.
  return cleanPictureDataUrl(src, limits)
}

export async function importPptx(data: ArrayBuffer, opts: PptxImportOptions = {}): Promise<ImportedDeck> {
  const warnings: string[] = []
  const L = opts.limits ?? DEFAULT_LIMITS
  const deadline = opts.deadline ?? new Deadline(L.timeBudgetMs)
  // Zip bomb, DTD and nesting checks before pptxtojson sees the file (SEC-16).
  const { zip, entries } = await checkOfficeZip(data, JSZip, L, { deadline })
  const slideParts = entries.filter((e) => /^ppt\/slides\/slide\d+\.xml$/.test(e.name)).length
  if (slideParts > L.slidesMax) throw new ImportLimitError('slides', LIMIT_MESSAGES.slides(slideParts, L.slidesMax))
  const [json, xmls, fonts, sections] = await Promise.all([parse(data, { imageMode: 'base64', videoMode: 'none', audioMode: 'none' }), readSlides(zip), readThemeFonts(zip), readSections(zip)])
  deadline.checkNow()
  if (json.slides.length > L.slidesMax) throw new ImportLimitError('slides', LIMIT_MESSAGES.slides(json.slides.length, L.slidesMax))
  let droppedPictures = 0
  let droppedLinks = 0
  const picture = (src: string | undefined): string | undefined => {
    if (!src) return undefined
    const clean = cleanPicture(src, L)
    if (!clean) droppedPictures++
    return clean ?? undefined
  }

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

  // One layout pseudo slide per pptx layout: its art is drawn under the slides once, not copied onto each.
  const layoutIds = new Map<string, string>()
  const layouts: NonNullable<ImportedDeck['layouts']> = []

  const slides: ImportedDeck['slides'] = json.slides.map((s, si) => {
    const els: Omit<SlideElement, 'z'>[] = []
    const sx0 = xmls[si]
    const slideAnims = sx0?.anims ?? new Map<string, ElementAnim>()
    let groupN = 0

    const add = (e: PElement, ox: number, oy: number, group: string | undefined, into: Omit<SlideElement, 'z'>[] = els) => {
      const els2 = into
      deadline.check()
      if (els2.length >= L.slideMaxElements) {
        warnings.push(`Folie ${si + 1}: mehr als ${L.slideMaxElements} Elemente, der Rest wurde nicht übernommen`)
        return
      }
      const link = typeof e.link === 'string' && e.link ? safeLinkUrl(e.link) : null
      if (typeof e.link === 'string' && e.link && !link) droppedLinks++
      const x = (e.left + ox) * sx
      const y = (e.top + oy) * sy
      const w = e.width * sx
      const h = e.height * sy
      const base = {
        id: `${si}-${els2.length}`,
        x: round(x),
        y: round(y),
        w: round(w),
        h: round(h),
        rot: Number(e.rotate ?? 0) || 0,
        ...(e.isFlipH ? { flipH: true } : {}),
        ...(e.isFlipV ? { flipV: true } : {}),
        ...(group ? { group } : {}),
        ...(link ? { link } : {}),
        ...(e.id && slideAnims.get(String(e.id)) ? { anim: slideAnims.get(String(e.id)) } : {}),
      }
      switch (e.type) {
        case 'group':
        case 'diagram': {
          const g = `g${si}-${groupN++}`
          for (const c of (e.elements as PElement[]) ?? []) add(c, e.left + ox, e.top + oy, e.type === 'group' ? g : group, els2)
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
            const img = picture(fillImage(e.fill))
            if (img) els2.push({ ...base, type: 'image', src: img, fit: 'cover' })
            els2.push({ ...base, ...(img ? { id: `${base.id}t` } : {}), type: 'text', fill: fillColor(e.fill) ?? null, ...textProps })
            return
          }
          const kind = SHAPE_MAP[String(e.shapType)]
          if (!kind) warnings.push(`Folie ${si + 1}: Form "${String(e.shapType)}" als Rechteck übernommen`)
          const line = kind === 'line'
          const fill = fillColor(e.fill)
          els2.push({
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
          const raw = String(e.base64 ?? '')
          if (!raw) {
            warnings.push(`Folie ${si + 1}: Bild ohne Daten übersprungen`)
            return
          }
          const src = picture(raw)
          if (!src) return
          const stroke = Number(e.borderWidth ?? 0) > 0 ? hex(e.borderColor) : undefined
          const rc = e.rect as { t?: number; b?: number; l?: number; r?: number } | undefined
          const crop = rc && (rc.t || rc.b || rc.l || rc.r) ? { l: (rc.l ?? 0) / 100, t: (rc.t ?? 0) / 100, r: (rc.r ?? 0) / 100, b: (rc.b ?? 0) / 100 } : undefined
          const f = e.filters as { brightness?: number; contrast?: number; saturation?: number } | undefined
          const filter = f && (f.brightness || f.contrast || f.saturation !== undefined)
            ? { ...(f.brightness ? { brightness: 1 + f.brightness / 100 } : {}), ...(f.contrast ? { contrast: 1 + f.contrast / 100 } : {}), ...(f.saturation !== undefined && f.saturation !== 100 ? { saturate: f.saturation / 100 } : {}) }
            : undefined
          els2.push({ ...base, type: 'image', src, fit: 'fill', ...(crop ? { crop } : {}), ...(filter && Object.keys(filter).length ? { filter } : {}), ...(stroke ? { stroke, strokeWidth: round(Number(e.borderWidth) * fs) } : {}) })
          return
        }
        case 'table': {
          const rows = (e.data as { text: string; fillColor?: string; fontColor?: string; fontBold?: boolean; rowSpan?: number; colSpan?: number; hMerge?: number; vMerge?: number; vAlign?: string }[][]) ?? []
          const cells = rows.map((r) => r.map((c) => (c.hMerge || c.vMerge ? '' : htmlToText(c.text ?? ''))))
          const merges: TableMerge[] = []
          const cellStyles: Record<string, CellStyle> = {}
          rows.forEach((row, r) =>
            row.forEach((c, ci) => {
              if (!c.hMerge && !c.vMerge && ((c.rowSpan ?? 1) > 1 || (c.colSpan ?? 1) > 1)) merges.push({ r, c: ci, rs: c.rowSpan ?? 1, cs: c.colSpan ?? 1 })
              const st: CellStyle = {}
              const fill = hex(c.fillColor)
              if (fill) st.fill = fill
              const color = hex(c.fontColor)
              if (color) st.color = color
              if (c.fontBold) st.bold = true
              const align = /text-align:\s*(center|right)/.exec(c.text ?? '')?.[1] as CellStyle['align'] | undefined
              if (align) st.align = align
              if (c.vAlign === 'top' || c.vAlign === 'up') st.valign = 'top'
              else if (c.vAlign === 'bottom' || c.vAlign === 'down') st.valign = 'bottom'
              if (Object.keys(st).length) cellStyles[`${r}:${ci}`] = st
            }),
          )
          const cols = Math.max(0, ...cells.map((r) => r.length))
          const colWidths = (e.colWidths as number[] | undefined) ?? []
          const total = colWidths.reduce((a, b) => a + b, 0)
          const firstHtml = rows[0]?.[0]?.text ?? ''
          const sizeMatch = /font-size:\s*([\d.]+)pt/.exec(firstHtml)
          const head = rows[0]?.[0]?.fillColor
          els2.push({
            ...base,
            type: 'table',
            rows: cells.length,
            cols,
            cells: cells.map((r) => [...r, ...Array(cols - r.length).fill('')]),
            ...(total > 0 && colWidths.length === cols ? { colW: colWidths.map((c) => c / total) } : {}),
            fontSize: sizeMatch ? round(parseFloat(sizeMatch[1]) * fs) : 14,
            // Imported cells carry their own fills: a plain table style under them.
            ...(Object.keys(cellStyles).length ? { tableStyle: 'einfach', headerRow: false, bandRows: false, cellStyles } : { headerRow: true, ...(hex(head) ? { headerFill: hex(head) } : {}) }),
            ...(merges.length ? { merges } : {}),
          })
          return
        }
        case 'chart': {
          const chart = mapChart(e)
          if (chart) els2.push({ ...base, type: 'chart', chart })
          else warnings.push(`Folie ${si + 1}: Diagrammtyp "${String(e.chartType)}" nicht unterstützt`)
          return
        }
        case 'math': {
          const pic = picture(String(e.picBase64 ?? '')) ?? ''
          if (pic) els2.push({ ...base, type: 'image', src: pic, fit: 'contain' })
          return
        }
        default:
          warnings.push(`Folie ${si + 1}: ${e.type} nicht unterstützt`)
      }
    }

    const layoutEls = [...((s.layoutElements as unknown as PElement[]) ?? [])].sort((a, b) => (a.order ?? 0) - (b.order ?? 0))
    let layoutId: string | undefined
    const lpath = sx0?.layout
    if (lpath && layoutEls.length) {
      layoutId = layoutIds.get(lpath)
      if (!layoutId) {
        layoutId = `pptx${layoutIds.size + 1}`
        layoutIds.set(lpath, layoutId)
        const art: Omit<SlideElement, 'z'>[] = []
        for (const e of layoutEls) add(e, 0, 0, undefined, art)
        layouts.push({ id: layoutId, name: lpath, elements: art.map((x, i) => ({ ...x, id: `${layoutId}-${i}` })) as SlideElement[] })
      }
    } else for (const e of layoutEls) add(e, 0, 0, undefined)
    const main = [...(s.elements as unknown as PElement[])].sort((a, b) => (a.order ?? 0) - (b.order ?? 0))
    for (const e of main) add(e, 0, 0, undefined)

    const bgColor = fillColor(s.fill)
    const bgImage = picture(fillImage(s.fill))
    const t = s.transition as { type?: string; duration?: number } | null | undefined
    const fromLib: SlideTransition | undefined =
      t && t.type && t.type !== 'none' ? { type: TRANS[t.type] && TRANS[t.type] !== 'none' ? TRANS[t.type] : 'fade', duration: Math.min(2000, t.duration ?? 500) } : undefined
    const transition = sx0?.transition ?? fromLib
    return {
      layout: layoutId ?? 'leer',
      hidden: Boolean(sx0?.hidden),
      ...(bgColor || bgImage ? { background: { ...(bgColor ? { color: bgColor } : {}), ...(bgImage ? { image: bgImage } : {}) } } : {}),
      ...(transition ? { transition } : {}),
      ...(sx0?.advance ? { advance: sx0.advance } : {}),
      notes: htmlToText(String(s.note ?? '')),
      // z is assigned on insert, in this order.
      elements: els as SlideElement[],
    }
  })
  for (const l of layouts) l.name = (await layoutName(zip, l.name)) ?? `Layout ${l.id.slice(4)}`
  // Links inside the text runs (pptxtojson HTML) pass the same URL check.
  const cleanRuns = (els: { paragraphs?: { runs: { link?: string }[] }[] }[]) => {
    for (const e of els) for (const p of e.paragraphs ?? []) for (const r of p.runs) {
      if (r.link === undefined) continue
      const u = safeLinkUrl(r.link)
      if (u) r.link = u
      else {
        delete r.link
        droppedLinks++
      }
    }
  }
  for (const sl of slides) cleanRuns(sl.elements)
  for (const l of layouts) cleanRuns(l.elements)
  if (droppedPictures) warnings.push(`${droppedPictures} Bild${droppedPictures === 1 ? '' : 'er'} nicht übernommen (zu groß oder ungültig)`)
  if (droppedLinks) warnings.push(`${droppedLinks} Link${droppedLinks === 1 ? '' : 's'} mit nicht erlaubtem Ziel entfernt`)
  return { size, theme, slides, warnings, ...(layouts.length ? { layouts } : {}), ...(sections.length ? { sections } : {}) }
}

function mapChart(e: PElement): ChartData | undefined {
  const type = String(e.chartType)
  const dir = String(e.barDir ?? '')
  const grouping = String(e.grouping ?? '')
  const kind: ChartData['kind'] | undefined =
    /^bar/.test(type) || type === 'bar3DChart'
      ? dir === 'bar'
        ? 'barH'
        : /stacked/i.test(grouping)
          ? 'stacked'
          : 'bar'
      : /^area/.test(type)
        ? 'area'
        : /^line/.test(type)
          ? 'line'
          : /doughnut/i.test(type)
            ? 'doughnut'
            : /pie/i.test(type)
              ? 'pie'
              : /scatter/i.test(type)
                ? 'scatter'
                : undefined
  if (!kind) return undefined
  const data = (e.data as { key: string; values: { x: string; y: number }[]; xlabels: Record<string, string> }[]) ?? []
  const first = data[0]
  const labels = first ? first.values.map((v) => first.xlabels?.[v.x] ?? v.x) : []
  return { kind, labels, series: data.map((d) => ({ name: String(d.key), values: d.values.map((v) => Number(v.y) || 0) })) }
}

function round(n: number): number {
  return Math.round(n * 100) / 100
}

/** Replace the whole deck with an imported one (one transaction): slides, layouts with their art, sections. */
export function applyImport(model: SlidesModel, deck: ImportedDeck, origin?: unknown): void {
  model.transact(() => {
    model.deck.set('v', 1)
    model.deck.set('size', deck.size)
    model.deck.set('theme', deck.theme)
    for (const k of [...model.sectionsMap.keys()]) model.sectionsMap.delete(k)
    model.deleteSlides(model.slideIds())
    for (const k of [...model.masters.keys()]) model.masters.delete(k)
    if (deck.layouts?.length) {
      model.ensureMasters()
      deck.layouts.forEach((l, i) => {
        const s = new Y.Map<unknown>()
        const id = layoutSlideId(l.id)
        s.set('id', id)
        s.set('layout', l.id)
        s.set('name', l.name)
        s.set('pos', 100 + i)
        s.set('hidden', false)
        s.set('notes', new Y.Text())
        s.set('elements', new Y.Map())
        model.masters.set(id, s)
        for (const el of l.elements) {
          const { id: _x, ...rest } = el
          model.addElement(id, rest)
        }
      })
    }
    const ids = deck.slides.map((s) => model.insertSlideSnapshot(s))
    for (const sec of deck.sections ?? []) {
      const start = ids[sec.start]
      if (start) {
        const id = newId('x')
        model.sectionsMap.set(id, { id, name: sec.name, start })
      }
    }
  }, origin)
}
