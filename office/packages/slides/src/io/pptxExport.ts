import JSZip from 'jszip'
import PptxGenJS from 'pptxgenjs'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'

import type { DeckSnapshot, Paragraph, SlideElement, Theme } from '../model/schema'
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
          ...(r.link ? { hyperlink: { url: r.link } } : {}),
          breakLine: ri === rs.length - 1 && !last,
        },
      })
    })
  })
  return out
}

function textOpts(el: SlideElement, theme: Theme): PptxGenJS.TextPropsOptions {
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
    objectName: `el-${el.id}`,
    ...(el.link ? { hyperlink: { url: el.link } } : {}),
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

  for (const s of deck.slides) {
    const slide = pptx.addSlide()
    if (s.hidden) slide.hidden = true
    const bg = col(s.background?.color, theme) ?? col(theme.background, theme)
    if (s.background?.image) slide.background = { ...dataUri(s.background.image) }
    else if (bg) slide.background = { color: bg }
    if (s.notes) slide.addNotes(s.notes)

    for (const el of s.elements) {
      switch (el.type) {
        case 'text': {
          const fill = col(el.fill, theme)
          slide.addText(runs(el, theme), { ...textOpts(el, theme), ...(fill ? { fill: { color: fill } } : {}), ...(line(el, theme) ? { line: line(el, theme) } : {}) })
          break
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
              objectName: `el-${el.id}`,
            })
            break
          }
          const fill = col(el.fill === undefined ? '$accent' : el.fill, theme)
          const shapeOpts = {
            ...textOpts(el, theme),
            shape: kind,
            fill: fill ? { color: fill, ...(el.opacity !== undefined && el.opacity < 1 ? { transparency: Math.round((1 - el.opacity) * 100) } : {}) } : { type: 'none' as const },
            line: line(el, theme) ?? { type: 'none' as const },
            flipH: el.flipH,
            flipV: el.flipV,
            ...(el.shape === 'roundRect' ? { rectRadius: 0.16 } : {}),
          } as PptxGenJS.TextPropsOptions
          const hasText = el.paragraphs?.some((p) => p.runs.some((r) => r.text))
          slide.addText(hasText ? runs(el, theme, 'center') : '', shapeOpts)
          break
        }
        case 'image': {
          if (!el.src) break
          slide.addImage({
            ...dataUri(el.src),
            x: IN(el.x),
            y: IN(el.y),
            w: IN(el.w),
            h: IN(el.h),
            rotate: el.rot || undefined,
            flipH: el.flipH,
            flipV: el.flipV,
            objectName: `el-${el.id}`,
            ...(el.fit === 'contain' || el.fit === 'cover' ? { sizing: { type: el.fit, w: IN(el.w), h: IN(el.h) } } : {}),
            ...(el.link ? { hyperlink: { url: el.link } } : {}),
          })
          break
        }
        case 'table': {
          const head = col(el.headerFill ?? '$accent', theme)
          const border = col(el.borderColor ?? '#d4d4d8', theme)
          const cells = el.cells ?? []
          const rows: PptxGenJS.TableRow[] = cells.map((row, r) =>
            row.map((text) => ({
              text,
              options: r === 0 && el.headerRow !== false ? { bold: true, color: 'FFFFFF', fill: { color: head ?? 'EA580C' } } : r % 2 === 1 ? {} : { fill: { color: 'FAFAFA' } },
            })),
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
              border: { type: 'solid', pt: 1, color: border ?? 'D4D4D8' },
              valign: 'middle',
              margin: Math.round((el.fontSize ?? 14) * 0.4),
              objectName: `el-${el.id}`,
            } as PptxGenJS.TableProps)
          break
        }
        case 'chart': {
          const c = el.chart
          if (!c) break
          const colors = [theme.accent, theme.accent2, theme.accent3, '#0891b2', '#65a30d', '#db2777'].map((x) => col(x, theme)!)
          const data = c.series.map((s) => ({ name: s.name, labels: c.labels, values: s.values }))
          const type = c.kind === 'pie' ? pptx.ChartType.pie : c.kind === 'line' ? pptx.ChartType.line : pptx.ChartType.bar
          slide.addChart(type, data, {
            x: IN(el.x),
            y: IN(el.y),
            w: IN(el.w),
            h: IN(el.h),
            barDir: 'col',
            // One series: one color for every bar (pptxgenjs would vary them per point).
            chartColors: c.kind !== 'pie' && c.series.length === 1 ? [colors[0]] : colors,
            showLegend: c.series.length > 1 || c.kind === 'pie',
            legendPos: 'b',
            legendFontSize: 11,
            catAxisLabelColor: col('$muted', theme),
            valAxisLabelColor: col('$muted', theme),
            catAxisLabelFontSize: 11,
            valAxisLabelFontSize: 11,
            valGridLine: { color: 'E4E4E7', size: 1 },
            lineSize: 2,
            ...(c.title ? { showTitle: true, title: c.title } : {}),
            objectName: `el-${el.id}`,
          } as PptxGenJS.IChartOpts)
          break
        }
        case 'icon': {
          const Icon = ICONS[el.icon ?? 'star'] ?? ICONS.star
          const svg = renderToStaticMarkup(createElement(Icon, { width: 96, height: 96, color: resolveColor(el.color ?? '$accent', theme), strokeWidth: el.strokeWidth ?? 2 })).replace(
            '<svg ',
            '<svg xmlns="http://www.w3.org/2000/svg" ',
          )
          const w = Math.min(el.w, el.h)
          const src = opts.rasterizeSvg ? await opts.rasterizeSvg(svg, 256, 256) : `data:image/svg+xml;base64,${b64(svg)}`
          slide.addImage({ ...dataUri(src), x: IN(el.x + (el.w - w) / 2), y: IN(el.y + (el.h - w) / 2), w: IN(w), h: IN(w), rotate: el.rot || undefined, objectName: `el-${el.id}` })
          break
        }
      }
    }
  }

  const out = (await pptx.write({ outputType: 'arraybuffer' })) as ArrayBuffer
  return addTransitionsAndAnimations(out, deck)
}

function b64(s: string): string {
  const bytes = new TextEncoder().encode(s)
  let bin = ''
  for (const b of bytes) bin += String.fromCharCode(b)
  return btoa(bin)
}

function transitionXml(t: { type: string; duration?: number }): string {
  const d = t.duration ?? 500
  const spd = d < 400 ? 'fast' : d < 800 ? 'med' : 'slow'
  const inner = t.type === 'push' ? '<p:push dir="l"/>' : '<p:fade/>'
  return `<p:transition spd="${spd}">${inner}</p:transition>`
}

function timingXml(clicks: { spid: string; type: 'appear' | 'fade' }[][]): string {
  let id = 2
  const groups = clicks
    .map((effects) => {
      const g = ++id
      const inner = ++id
      const effs = effects
        .map((e) => {
          const eid = ++id
          const setId = ++id
          const fadeId = ++id
          const set = `<p:set><p:cBhvr><p:cTn id="${setId}" dur="1" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn><p:tgtEl><p:spTgt spid="${e.spid}"/></p:tgtEl><p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val="visible"/></p:to></p:set>`
          const fade = e.type === 'fade' ? `<p:animEffect transition="in" filter="fade"><p:cBhvr><p:cTn id="${fadeId}" dur="500"/><p:tgtEl><p:spTgt spid="${e.spid}"/></p:tgtEl></p:cBhvr></p:animEffect>` : ''
          return `<p:par><p:cTn id="${eid}" presetID="${e.type === 'fade' ? 10 : 1}" presetClass="entr" presetSubtype="0" fill="hold" nodeType="clickEffect"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>${set}${fade}</p:childTnLst></p:cTn></p:par>`
        })
        .join('')
      return `<p:par><p:cTn id="${g}" fill="hold"><p:stCondLst><p:cond delay="indefinite"/></p:stCondLst><p:childTnLst><p:par><p:cTn id="${inner}" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>${effs}</p:childTnLst></p:cTn></p:par></p:childTnLst></p:cTn></p:par>`
    })
    .join('')
  return `<p:timing><p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot"><p:childTnLst><p:seq concurrent="1" nextAc="seek"><p:cTn id="2" dur="indefinite" nodeType="mainSeq"><p:childTnLst>${groups}</p:childTnLst></p:cTn><p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst><p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq></p:childTnLst></p:cTn></p:par></p:tnLst></p:timing>`
}

async function addTransitionsAndAnimations(buf: ArrayBuffer, deck: DeckSnapshot): Promise<ArrayBuffer> {
  const need = deck.slides.some((s) => (s.transition && s.transition.type !== 'none') || s.elements.some((e) => e.anim))
  if (!need) return buf
  const zip = await JSZip.loadAsync(buf)
  for (let i = 0; i < deck.slides.length; i++) {
    const s = deck.slides[i]
    const path = `ppt/slides/slide${i + 1}.xml`
    const file = zip.file(path)
    if (!file) continue
    let xml = await file.async('string')
    let extra = ''
    if (s.transition && s.transition.type !== 'none') extra += transitionXml(s.transition)
    const animated = s.elements.filter((e) => e.anim).sort((a, b) => a.anim!.order - b.anim!.order)
    if (animated.length) {
      const byOrder = new Map<number, { spid: string; type: 'appear' | 'fade' }[]>()
      for (const e of animated) {
        const m = new RegExp(`<p:cNvPr id="(\\d+)" name="el-${e.id}"`).exec(xml)
        if (!m) continue
        const list = byOrder.get(e.anim!.order) ?? []
        list.push({ spid: m[1], type: e.anim!.type })
        byOrder.set(e.anim!.order, list)
      }
      if (byOrder.size) extra += timingXml([...byOrder.entries()].sort((a, b) => a[0] - b[0]).map(([, v]) => v))
    }
    if (!extra) continue
    xml = xml.replace(/<p:transition[\s\S]*?<\/p:transition>|<p:timing>[\s\S]*?<\/p:timing>/g, '')
    xml = xml.replace('</p:sld>', `${extra}</p:sld>`)
    zip.file(path, xml)
  }
  return zip.generateAsync({ type: 'arraybuffer', compression: 'DEFLATE' })
}
