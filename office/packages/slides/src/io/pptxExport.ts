import JSZip from 'jszip'
import { safeLinkUrl } from '../security/url'
import PptxGenJS from 'pptxgenjs'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'

import { type PlannedEffect, animPlan } from '../model/anim'
import { resolveCell } from '../model/design'
import type { DeckSnapshot, Direction, Paragraph, SlideElement, SlideSnapshot, SlideTransition, Theme } from '../model/schema'
import { ICONS } from '../render/icons'
import { fontName, resolveColor } from '../render/shapes'

/*
 * pptx export with pptxgenjs (MIT). Coordinates are pt, pptxgenjs wants
 * inches (pt / 72). pptxgenjs cannot write transitions or click
 * animations, so they are added to the slide XML afterwards (JSZip).
 */

export interface PptxExportOptions {
  /** Turn an SVG (icons) into a PNG data URL. In the browser via canvas; without it SVG is embedded. */
  rasterizeSvg?: (svg: string, w: number, h: number) => Promise<string>
  title?: string
}

const IN = (pt: number) => Math.round((pt / 72) * 10000) / 10000

function col(c: string | null | undefined, theme: Theme): string | undefined {
  const v = resolveColor(c, theme)
  if (!v) return undefined
  const m = /^#?([0-9a-f]{6})$/i.exec(v) ?? /^#?([0-9a-f]{3})$/i.exec(v)
  if (!m) return undefined
  const h = m[1].length === 3 ? m[1].split('').map((x) => x + x).join('') : m[1]
  return h.toUpperCase()
}

const SHAPE: Record<string, string> = {
  rect: 'rect',
  roundRect: 'roundRect',
  ellipse: 'ellipse',
  triangle: 'triangle',
  line: 'line',
  arrow: 'rightArrow',
  star: 'star5',
  callout: 'wedgeRectCallout',
}

function runs(el: SlideElement, theme: Theme, defaultAlign?: 'center'): PptxGenJS.TextProps[] {
  const paras: Paragraph[] = el.paragraphs?.length ? el.paragraphs : [{ runs: [] }]
  const out: PptxGenJS.TextProps[] = []
  paras.forEach((p, pi) => {
    const last = pi === paras.length - 1
    const para: PptxGenJS.TextPropsOptions = {
      align: p.align ?? defaultAlign ?? 'left',
      ...(p.list ? { bullet: p.list === 'ordered' ? { type: 'number' } : true } : {}),
      ...(p.indent ? { indentLevel: p.indent } : {}),
    }
    const rs = p.runs.filter((r) => r.text)
    if (!rs.length) {
      out.push({ text: '', options: { ...para, breakLine: !last } })
      return
    }
    rs.forEach((r, ri) => {
      out.push({
        text: r.text,
        options: {
          ...para,
          ...(r.bold || el.bold ? { bold: true } : {}),
          ...(r.italic ? { italic: true } : {}),
          ...(r.underline ? { underline: { style: 'sng' } } : {}),
          ...(r.strike ? { strike: 'sngStrike' } : {}),
          ...(r.color ? { color: col(r.color, theme) } : {}),
          ...(r.size ? { fontSize: r.size } : {}),
          ...(r.font ? { fontFace: fontName(r.font, theme) } : {}),
          ...(safeLinkUrl(r.link) ? { hyperlink: { url: safeLinkUrl(r.link)! } } : {}),
          breakLine: ri === rs.length - 1 && !last,
        },
      })
    })
  })
  return out
}

function textOpts(el: SlideElement, theme: Theme, objectName: string): PptxGenJS.TextPropsOptions {
  const pad = el.padding ?? 6
  return {
    x: IN(el.x),
    y: IN(el.y),
    w: IN(Math.max(el.w, 1)),
    h: IN(Math.max(el.h, 1)),
    rotate: el.rot || undefined,
    fontFace: fontName(el.fontFamily ?? (el.placeholder === 'title' ? '$heading' : '$body'), theme),
    fontSize: el.fontSize ?? 18,
    color: col(el.color ?? (el.type === 'shape' ? '#ffffff' : '$text'), theme),
    bold: el.bold || undefined,
    valign: el.valign ?? (el.type === 'shape' ? 'middle' : 'top'),
    margin: pad,
    fit: el.autofit === 'shrink' ? 'shrink' : el.autofit === 'resize' ? 'resize' : 'none',
    // Our default 1.2 matches PowerPoint's single spacing.
    ...(el.lineHeight && Math.abs(el.lineHeight - 1.2) > 0.05 ? { lineSpacingMultiple: Math.round((el.lineHeight / 1.2) * 100) / 100 } : {}),
    objectName,
    ...(safeLinkUrl(el.link) ? { hyperlink: { url: safeLinkUrl(el.link)! } } : {}),
  }
}

function line(el: SlideElement, theme: Theme): PptxGenJS.ShapeLineProps | undefined {
  const c = col(el.stroke, theme)
  if (!c) return undefined
  return { color: c, width: el.strokeWidth ?? 1, dashType: el.dash === 'dash' ? 'dash' : el.dash === 'dot' ? 'sysDot' : 'solid' }
}

function dataUri(src: string): { data?: string; path?: string } {
  if (src.startsWith('data:')) return { data: src.slice(5) }
  return { path: src }
}

export async function exportPptx(deck: DeckSnapshot, opts: PptxExportOptions = {}): Promise<Blob> {
  const buf = await exportPptxBuffer(deck, opts)
  return new Blob([buf], { type: 'application/vnd.openxmlformats-officedocument.presentationml.presentation' })
}

export async function exportPptxBuffer(deck: DeckSnapshot, opts: PptxExportOptions = {}): Promise<ArrayBuffer> {
  const pptx = new PptxGenJS()
  const theme = deck.theme
  pptx.defineLayout({ name: 'DECK', width: IN(deck.size.w), height: IN(deck.size.h) })
  pptx.layout = 'DECK'
  pptx.title = opts.title ?? 'Präsentation'
  pptx.theme = { headFontFace: fontName('$heading', theme), bodyFontFace: fontName('$body', theme) }

  const names = nameMap(deck)
  for (const s of deck.slides) {
    const slide = pptx.addSlide()
    if (s.hidden) slide.hidden = true
    const bgDef = s.background ?? s.baseBackground
    const bg = col(bgDef?.color, theme) ?? col(theme.background, theme)
    if (bgDef?.image) slide.background = { ...dataUri(bgDef.image) }
    else if (bg) slide.background = { color: bg }
    if (s.notes) slide.addNotes(s.notes)

    for (const el of [...(s.underlay ?? []), ...s.elements, ...(s.overlay ?? [])]) await addEl(pptx, slide, el, theme, opts, names)
  }

  const out = (await pptx.write({ outputType: 'arraybuffer' })) as ArrayBuffer
  return addTransitionsAndAnimations(out, deck)
}


type NameMap = (el: SlideElement) => string

/**
 * Shape names: "el-<id>" (the post-processing finds the shapes by it), or
 * "!!<key>" for elements that morph between slides, so PowerPoint's morph
 * pairs them by name.
 */
function nameMap(deck: DeckSnapshot): NameMap {
  const keys = new Map<string, number>()
  for (const s of deck.slides) for (const e of s.elements) keys.set(e.mid ?? e.id, (keys.get(e.mid ?? e.id) ?? 0) + 1)
  return (el) => ((keys.get(el.mid ?? el.id) ?? 0) > 1 ? `!!${el.mid ?? el.id}-${el.id}` : `el-${el.id}`)
}

async function addEl(pptx: PptxGenJS, slide: PptxGenJS.Slide, el: SlideElement, theme: Theme, opts: PptxExportOptions, nameOf: NameMap): Promise<void> {
  const objectName = nameOf(el)
  switch (el.type) {
    case 'text': {
      const fill = col(el.fill, theme)
      slide.addText(runs(el, theme), { ...textOpts(el, theme, objectName), ...(fill ? { fill: { color: fill } } : {}), ...(line(el, theme) ? { line: line(el, theme) } : {}) })
      return
    }
    case 'shape': {
      const kind = SHAPE[el.shape ?? 'rect'] as PptxGenJS.SHAPE_NAME
      if (el.shape === 'line') {
        slide.addShape(kind, {
          x: IN(el.x),
          y: IN(el.y),
          w: IN(Math.max(el.w, 0)),
          h: IN(Math.max(el.h, 0)),
          rotate: el.rot || undefined,
          flipH: el.flipH,
          flipV: el.flipV,
          line: line({ ...el, stroke: el.stroke ?? '$text', strokeWidth: el.strokeWidth ?? 2 }, theme),
          objectName,
        })
        return
      }
      const fill = col(el.fill === undefined ? '$accent' : el.fill, theme)
      const shapeOpts = {
        ...textOpts(el, theme, objectName),
        shape: kind,
        fill: fill ? { color: fill, ...(el.opacity !== undefined && el.opacity < 1 ? { transparency: Math.round((1 - el.opacity) * 100) } : {}) } : { type: 'none' as const },
        line: line(el, theme) ?? { type: 'none' as const },
        flipH: el.flipH,
        flipV: el.flipV,
        ...(el.shape === 'roundRect' ? { rectRadius: 0.16 } : {}),
      } as PptxGenJS.TextPropsOptions
      const hasText = el.paragraphs?.some((p) => p.runs.some((r) => r.text))
      slide.addText(hasText ? runs(el, theme, 'center') : '', shapeOpts)
      return
    }
    case 'video': {
      if (!el.src?.startsWith('data:')) return
      try {
        slide.addMedia({ type: 'video', data: el.src.slice(5), x: IN(el.x), y: IN(el.y), w: IN(el.w), h: IN(el.h), ...(el.poster?.startsWith('data:') ? { cover: el.poster.slice(5) } : {}) } as PptxGenJS.MediaProps)
      } catch {
        /* pptxgenjs cannot embed this video; it is left out */
      }
      return
    }
    case 'image': {
      if (!el.src) return
      slide.addImage({
        ...dataUri(el.src),
        x: IN(el.x),
        y: IN(el.y),
        w: IN(el.w),
        h: IN(el.h),
        rotate: el.rot || undefined,
        flipH: el.flipH,
        flipV: el.flipV,
        objectName,
        // A crop is written as srcRect afterwards; cover/contain only without one.
        ...(!el.crop && (el.fit === 'contain' || el.fit === 'cover') ? { sizing: { type: el.fit, w: IN(el.w), h: IN(el.h) } } : {}),
        ...(safeLinkUrl(el.link) ? { hyperlink: { url: safeLinkUrl(el.link)! } } : {}),
      })
      return
    }
    case 'table': {
      const cells = el.cells ?? []
      const covered = new Set<string>()
      const span = new Map<string, { rs: number; cs: number }>()
      for (const m of el.merges ?? []) {
        span.set(`${m.r}:${m.c}`, { rs: m.rs, cs: m.cs })
        for (let r = m.r; r < m.r + m.rs; r++) for (let c = m.c; c < m.c + m.cs; c++) if (r !== m.r || c !== m.c) covered.add(`${r}:${c}`)
      }
      const rows: PptxGenJS.TableRow[] = cells.map((row, r) =>
        row.flatMap((text, c) => {
          if (covered.has(`${r}:${c}`)) return []
          const st = resolveCell(el, theme, r, c)
          const sp = span.get(`${r}:${c}`)
          const b = col(st.border, theme)
          const none = { type: 'none' as const }
          const edge = b ? { type: 'solid' as const, pt: 1, color: b } : none
          return [
            {
              text,
              options: {
                ...(st.fill ? { fill: { color: col(st.fill, theme)! } } : {}),
                ...(st.color ? { color: col(st.color, theme) } : {}),
                ...(st.bold ? { bold: true } : {}),
                ...(st.italic ? { italic: true } : {}),
                ...(st.align ? { align: st.align } : {}),
                ...(st.valign ? { valign: st.valign } : {}),
                ...(sp && sp.rs > 1 ? { rowspan: sp.rs } : {}),
                ...(sp && sp.cs > 1 ? { colspan: sp.cs } : {}),
                border: [edge, st.horizontal ? none : edge, st.headLine ? { type: 'solid' as const, pt: 2, color: col(st.headLine, theme)! } : edge, st.horizontal ? none : edge],
              },
            },
          ]
        }),
      )
      const cols = el.cols ?? cells[0]?.length ?? 1
      const colW = (el.colW && el.colW.length === cols ? el.colW : Array(cols).fill(1 / cols)).map((f) => IN(el.w * f))
      if (rows.length)
        slide.addTable(rows, {
          x: IN(el.x),
          y: IN(el.y),
          w: IN(el.w),
          colW,
          rowH: IN(el.h / Math.max(1, rows.length)),
          fontSize: el.fontSize ?? 14,
          fontFace: fontName(el.fontFamily, theme),
          color: col(el.color ?? '$text', theme),
          valign: 'middle',
          margin: Math.round((el.fontSize ?? 14) * 0.4),
          objectName,
        } as PptxGenJS.TableProps)
      return
    }
    case 'chart': {
      const c = el.chart
      if (!c) break
      const colors = [theme.accent, theme.accent2, theme.accent3, '#0891b2', '#65a30d', '#db2777'].map((x) => col(x, theme)!)
      const round = c.kind === 'pie' || c.kind === 'doughnut'
      const data =
        c.kind === 'scatter'
          ? [{ name: 'X', values: c.labels.map((l) => Number(String(l).replace(',', '.')) || 0) }, ...c.series.map((s) => ({ name: s.name, values: s.values }))]
          : c.series.map((s) => ({ name: s.name, labels: c.labels, values: s.values }))
      const T = pptx.ChartType
      const type = ({ pie: T.pie, doughnut: T.doughnut, line: T.line, area: T.area, scatter: T.scatter, bar: T.bar, barH: T.bar, stacked: T.bar }[c.kind] ?? T.bar) as unknown as PptxGenJS.CHART_NAME
      slide.addChart(type, data, {
        x: IN(el.x),
        y: IN(el.y),
        w: IN(el.w),
        h: IN(el.h),
        barDir: c.kind === 'barH' ? 'bar' : 'col',
        ...(c.kind === 'stacked' ? { barGrouping: 'stacked' } : {}),
        ...(c.kind === 'scatter' ? { lineSize: 0, lineDataSymbolSize: 7 } : {}),
        // One series: one color for every bar (pptxgenjs would vary them per point).
        chartColors: !round && c.series.length === 1 ? [colors[0]] : colors,
        showLegend: c.series.length > 1 || round,
        legendPos: 'b',
        legendFontSize: 11,
        catAxisLabelColor: col('$muted', theme),
        valAxisLabelColor: col('$muted', theme),
        catAxisLabelFontSize: 11,
        valAxisLabelFontSize: 11,
        valGridLine: { color: 'E4E4E7', size: 1 },
        ...(c.kind !== 'scatter' ? { lineSize: 2 } : {}),
        ...(c.title ? { showTitle: true, title: c.title } : {}),
        objectName,
      } as PptxGenJS.IChartOpts)
      return
    }
    case 'icon': {
      const Icon = ICONS[el.icon ?? 'star'] ?? ICONS.star
      const svg = renderToStaticMarkup(createElement(Icon, { width: 96, height: 96, color: resolveColor(el.color ?? '$accent', theme), strokeWidth: el.strokeWidth ?? 2 })).replace(
        '<svg ',
        '<svg xmlns="http://www.w3.org/2000/svg" ',
      )
      const w = Math.min(el.w, el.h)
      const src = opts.rasterizeSvg ? await opts.rasterizeSvg(svg, 256, 256) : `data:image/svg+xml;base64,${b64(svg)}`
      slide.addImage({ ...dataUri(src), x: IN(el.x + (el.w - w) / 2), y: IN(el.y + (el.h - w) / 2), w: IN(w), h: IN(w), rotate: el.rot || undefined, objectName })
      return
    }
  }
}

function b64(s: string): string {
  const bytes = new TextEncoder().encode(s)
  let bin = ''
  for (const b of bytes) bin += String.fromCharCode(b)
  return btoa(bin)
}

/** Our "comes from" side to the OOXML dir of push/cover/wipe (the direction the slide moves). */
const ODIR: Record<Direction, string> = { right: 'l', left: 'r', bottom: 'u', top: 'd' }

export function transitionXml(t: SlideTransition | undefined, adv: SlideSnapshot['advance']): string {
  const attrs = `${adv?.onClick === false ? ' advClick="0"' : ''}${adv?.after ? ` advTm="${Math.round(adv.after)}"` : ''}`
  if (!t || t.type === 'none') return attrs ? `<p:transition${attrs}/>` : ''
  const d = t.duration ?? 500
  const spd = d < 400 ? 'fast' : d < 800 ? 'med' : 'slow'
  const dir = ODIR[t.dir ?? 'right']
  if (t.type === 'morph')
    return `<mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"><mc:Choice xmlns:p159="http://schemas.microsoft.com/office/powerpoint/2015/09/main" Requires="p159"><p:transition spd="slow" p14:dur="${d}" xmlns:p14="http://schemas.microsoft.com/office/powerpoint/2010/main"${attrs}><p159:morph option="byObject"/></p:transition></mc:Choice><mc:Fallback><p:transition spd="${spd}"${attrs}><p:fade/></p:transition></mc:Fallback></mc:AlternateContent>`
  const inner =
    t.type === 'push' ? `<p:push dir="${dir}"/>` : t.type === 'wipe' ? `<p:wipe dir="${dir}"/>` : t.type === 'cover' ? `<p:cover dir="${dir}"/>` : t.type === 'zoom' ? '<p:zoom/>' : '<p:fade/>'
  return `<p:transition spd="${spd}"${attrs}>${inner}</p:transition>`
}

const PRESET: Record<string, [number, 'entr' | 'emph' | 'exit']> = {
  appear: [1, 'entr'],
  flyIn: [2, 'entr'],
  fade: [10, 'entr'],
  wipe: [22, 'entr'],
  zoom: [53, 'entr'],
  pulse: [26, 'emph'],
  spin: [8, 'emph'],
  disappear: [1, 'exit'],
  flyOut: [2, 'exit'],
  fadeOut: [10, 'exit'],
  zoomOut: [53, 'exit'],
}
const SUB: Record<Direction, number> = { top: 1, right: 2, bottom: 4, left: 8 }

/** Behaviours of one effect (p:set, p:anim, p:animEffect, p:animScale, p:animRot). */
function behaviours(fx: PlannedEffect, spid: string, next: () => number): string {
  const tgt = `<p:tgtEl><p:spTgt spid="${spid}"/></p:tgtEl>`
  const set = (val: 'visible' | 'hidden', delay = 0) =>
    `<p:set><p:cBhvr><p:cTn id="${next()}" dur="1" fill="hold"><p:stCondLst><p:cond delay="${delay}"/></p:stCondLst></p:cTn>${tgt}<p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val="${val}"/></p:to></p:set>`
  const anim = (attr: string, from: string, to: string) =>
    `<p:anim calcmode="lin" valueType="num"><p:cBhvr additive="base"><p:cTn id="${next()}" dur="${fx.dur}" fill="hold"/>${tgt}<p:attrNameLst><p:attrName>${attr}</p:attrName></p:attrNameLst></p:cBhvr><p:tavLst><p:tav tm="0"><p:val><p:strVal val="${from}"/></p:val></p:tav><p:tav tm="100000"><p:val><p:strVal val="${to}"/></p:val></p:tav></p:tavLst></p:anim>`
  const effect = (transition: 'in' | 'out', filter: string) => `<p:animEffect transition="${transition}" filter="${filter}"><p:cBhvr><p:cTn id="${next()}" dur="${fx.dur}"/>${tgt}</p:cBhvr></p:animEffect>`
  const dir = fx.dir ?? (fx.type === 'wipe' ? 'left' : 'bottom')
  const off: Record<Direction, [string, string]> = { left: ['ppt_x', '0-#ppt_w/2'], right: ['ppt_x', '1+#ppt_w/2'], top: ['ppt_y', '0-#ppt_h/2'], bottom: ['ppt_y', '1+#ppt_h/2'] }
  switch (fx.type) {
    case 'appear':
      return set('visible')
    case 'fade':
      return set('visible') + effect('in', 'fade')
    case 'flyIn': {
      const [a, v] = off[dir]
      return set('visible') + anim(a, v, `#${a}`)
    }
    case 'wipe':
      return set('visible') + effect('in', `wipe(${dir === 'top' ? 'down' : dir === 'bottom' ? 'up' : dir})`)
    case 'zoom':
      return set('visible') + anim('ppt_w', '0', '#ppt_w') + anim('ppt_h', '0', '#ppt_h') + effect('in', 'fade')
    case 'pulse':
      return `<p:animScale><p:cBhvr><p:cTn id="${next()}" dur="${Math.round(fx.dur / 2)}" autoRev="1" fill="hold"/>${tgt}</p:cBhvr><p:by x="112000" y="112000"/></p:animScale>`
    case 'spin':
      return `<p:animRot by="21600000"><p:cBhvr><p:cTn id="${next()}" dur="${fx.dur}" fill="hold"/>${tgt}<p:attrNameLst><p:attrName>r</p:attrName></p:attrNameLst></p:cBhvr></p:animRot>`
    case 'disappear':
      return set('hidden')
    case 'fadeOut':
      return effect('out', 'fade') + set('hidden', Math.max(0, fx.dur - 1))
    case 'flyOut': {
      const [a, v] = off[dir]
      return anim(a, `#${a}`, v) + set('hidden', Math.max(0, fx.dur - 1))
    }
    case 'zoomOut':
      return anim('ppt_w', '#ppt_w', '0') + anim('ppt_h', '#ppt_h', '0') + effect('out', 'fade') + set('hidden', Math.max(0, fx.dur - 1))
  }
  return set('visible')
}

/** p:timing for the effects of a slide: one group per click, effects at their begin time (start, delay). */
export function timingXml(elements: SlideElement[], spidOf: (id: string) => string | undefined): string {
  const plan = animPlan(elements)
  let id = 2
  const next = () => ++id
  const groups: string[] = []
  plan.byStep.forEach((effects, step) => {
    const list = effects.filter((f) => spidOf(f.id))
    if (!list.length) return
    const g = next()
    const blocks = list
      .map((fx, k) => {
        const el = elements.find((e) => e.id === fx.id)!
        const start = el.anim!.start ?? 'onClick'
        const node = k === 0 && step > 0 && start === 'onClick' ? 'clickEffect' : start === 'afterPrevious' ? 'afterEffect' : 'withEffect'
        const [preset, cls] = PRESET[fx.type] ?? [10, 'entr']
        const sub = fx.type === 'flyIn' || fx.type === 'flyOut' || fx.type === 'wipe' ? SUB[fx.dir ?? (fx.type === 'wipe' ? 'left' : 'bottom')] : 0
        const outer = next()
        const eff = next()
        // Like PowerPoint: the block starts at the effect's base time, the effect itself waits its own delay.
        const own = Math.max(0, el.anim!.delay ?? 0)
        return `<p:par><p:cTn id="${outer}" fill="hold"><p:stCondLst><p:cond delay="${Math.round(Math.max(0, fx.begin - own))}"/></p:stCondLst><p:childTnLst><p:par><p:cTn id="${eff}" presetID="${preset}" presetClass="${cls}" presetSubtype="${sub}" fill="hold" nodeType="${node}"><p:stCondLst><p:cond delay="${Math.round(own)}"/></p:stCondLst><p:childTnLst>${behaviours(fx, spidOf(fx.id)!, next)}</p:childTnLst></p:cTn></p:par></p:childTnLst></p:cTn></p:par>`
      })
      .join('')
    groups.push(`<p:par><p:cTn id="${g}" fill="hold"><p:stCondLst><p:cond delay="${step === 0 ? 0 : 'indefinite'}"/>${step === 0 ? '' : ''}</p:stCondLst><p:childTnLst>${blocks}</p:childTnLst></p:cTn></p:par>`)
  })
  if (!groups.length) return ''
  return `<p:timing><p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot"><p:childTnLst><p:seq concurrent="1" nextAc="seek"><p:cTn id="2" dur="indefinite" nodeType="mainSeq"><p:childTnLst>${groups.join('')}</p:childTnLst></p:cTn><p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst><p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq></p:childTnLst></p:cTn></p:par></p:tnLst></p:timing>`
}

function escXml(s: string) {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

/** Crop (srcRect) and filters (grayscale, brightness/contrast) on the pictures of a slide XML. */
function pictureFixes(xml: string, elements: SlideElement[], nameOf: NameMap): string {
  for (const el of elements) {
    if (el.type !== 'image' || (!el.crop && !el.filter)) continue
    const at = xml.indexOf(`name="${nameOf(el)}"`)
    if (at < 0) continue
    const blipAt = xml.indexOf('<a:blip ', at)
    if (blipAt < 0) continue
    const tagEnd = xml.indexOf('>', blipAt)
    let fx = ''
    if (el.filter?.grayscale) fx += '<a:grayscl/>'
    const bright = el.filter?.brightness !== undefined ? Math.round((el.filter.brightness - 1) * 100000) : 0
    const contrast = el.filter?.contrast !== undefined ? Math.round((el.filter.contrast - 1) * 100000) : 0
    if (bright || contrast) fx += `<a:lum${bright ? ` bright="${bright}"` : ''}${contrast ? ` contrast="${contrast}"` : ''}/>`
    let end: number
    if (xml[tagEnd - 1] === '/') {
      if (fx) {
        xml = `${xml.slice(0, tagEnd - 1)}>${fx}</a:blip>${xml.slice(tagEnd + 1)}`
        end = xml.indexOf('</a:blip>', blipAt) + 9
      } else end = tagEnd + 1
    } else {
      if (fx) xml = xml.slice(0, tagEnd + 1) + fx + xml.slice(tagEnd + 1)
      end = xml.indexOf('</a:blip>', blipAt) + 9
    }
    if (el.crop) {
      const c = el.crop
      const k = (n: number) => Math.round(n * 100000)
      xml = xml.slice(0, end) + `<a:srcRect l="${k(c.l)}" t="${k(c.t)}" r="${k(c.r)}" b="${k(c.b)}"/>` + xml.slice(end).replace(/^<a:srcRect[^>]*\/>/, '')
    }
  }
  return xml
}

/** pptxgenjs can give a table frame the id of another shape: make every cNvPr id on a slide unique. */
function uniqueShapeIds(xml: string): string {
  const seen = new Set<string>()
  let max = Math.max(0, ...[...xml.matchAll(/<p:cNvPr id="(\d+)"/g)].map((m) => Number(m[1])))
  return xml.replace(/<p:cNvPr id="(\d+)"/g, (m, id: string) => {
    if (!seen.has(id)) {
      seen.add(id)
      return m
    }
    const next = String(++max)
    seen.add(next)
    return `<p:cNvPr id="${next}"`
  })
}

async function addTransitionsAndAnimations(buf: ArrayBuffer, deck: DeckSnapshot): Promise<ArrayBuffer> {
  const names = nameMap(deck)
  const pics = deck.slides.some((s) => s.elements.some((e) => e.type === 'image' && (e.crop || e.filter)))
  void pics
  const zip = await JSZip.loadAsync(buf)
  for (let i = 0; i < deck.slides.length; i++) {
    const s = deck.slides[i]
    const path = `ppt/slides/slide${i + 1}.xml`
    const file = zip.file(path)
    if (!file) continue
    let xml = await file.async('string')
    xml = uniqueShapeIds(xml)
    xml = pictureFixes(xml, s.elements, names)
    const spidOf = (id: string) => {
      const el = s.elements.find((e) => e.id === id)
      if (!el) return undefined
      return new RegExp(`<p:cNvPr id="(\\d+)" name="${names(el).replace(/[!]/g, '\\!')}"`).exec(xml)?.[1]
    }
    const extra = transitionXml(s.transition, s.advance) + timingXml(s.elements, spidOf)
    if (extra) {
      xml = xml.replace(/<mc:AlternateContent[^>]*>\s*<mc:Choice[^>]*>\s*<p:transition[\s\S]*?<\/mc:AlternateContent>|<p:transition[\s\S]*?<\/p:transition>|<p:transition[^>]*\/>|<p:timing>[\s\S]*?<\/p:timing>/g, '')
      // CT_Slide order: cSld, clrMapOvr, transition, timing, extLst.
      if (xml.includes('</p:clrMapOvr>')) xml = xml.replace('</p:clrMapOvr>', `</p:clrMapOvr>${extra}`)
      else xml = xml.replace('</p:sld>', `${extra}</p:sld>`)
    }
    zip.file(path, xml)
  }
  if (deck.sections?.length) {
    const pres = await zip.file('ppt/presentation.xml')!.async('string')
    const ids = [...pres.matchAll(/<p:sldId\b[^>]*\bid="(\d+)"/g)].map((m) => m[1])
    const order = deck.slides.map((x) => x.id)
    const secs = deck.sections
    const lst = secs
      .map((sec, k) => {
        const from = order.indexOf(sec.start)
        const to = k + 1 < secs.length ? order.indexOf(secs[k + 1].start) : order.length
        const sl = ids.slice(from, to).map((x) => `<p14:sldId id="${x}"/>`).join('')
        const guid = `{${(sec.id + '00000000000000000000000000000000').replace(/[^0-9a-f]/gi, '0').slice(0, 8)}-0000-4000-8000-${String(k).padStart(12, '0')}}`.toUpperCase()
        return `<p14:section name="${escXml(sec.name)}" id="${guid}"><p14:sldIdLst>${sl}</p14:sldIdLst></p14:section>`
      })
      .join('')
    // Slides before the first section get PowerPoint's default section.
    const first = order.indexOf(secs[0].start)
    const lead = first > 0 ? `<p14:section name="Standardabschnitt" id="{00000000-0000-4000-8000-FFFFFFFFFFFF}"><p14:sldIdLst>${ids.slice(0, first).map((x) => `<p14:sldId id="${x}"/>`).join('')}</p14:sldIdLst></p14:section>` : ''
    const ext = `<p:ext uri="{521415D9-36F7-43E2-AB2F-B90AF26B5E84}"><p14:sectionLst xmlns:p14="http://schemas.microsoft.com/office/powerpoint/2010/main">${lead}${lst}</p14:sectionLst></p:ext>`
    const next = pres.includes('<p:extLst>') ? pres.replace('<p:extLst>', `<p:extLst>${ext}`) : pres.replace('</p:presentation>', `<p:extLst>${ext}</p:extLst></p:presentation>`)
    zip.file('ppt/presentation.xml', next)
  }
  return zip.generateAsync({ type: 'arraybuffer', compression: 'DEFLATE' })
}
