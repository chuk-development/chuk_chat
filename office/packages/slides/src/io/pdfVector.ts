import fontkit from '@pdf-lib/fontkit'
import {
  type Color,
  LineCapStyle,
  PDFDocument,
  type PDFFont,
  type PDFImage,
  type PDFPage,
  StandardFonts,
  clip,
  concatTransformationMatrix,
  endPath,
  popGraphicsState,
  pushGraphicsState,
  rectangle,
  rgb,
} from 'pdf-lib'

import geistBold from '../fonts/Geist-Bold.ttf?url'
import geistBoldItalic from '../fonts/Geist-BoldItalic.ttf?url'
import geistItalic from '../fonts/Geist-Italic.ttf?url'
import geistRegular from '../fonts/Geist-Regular.ttf?url'
import geistSemiBold from '../fonts/Geist-SemiBold.ttf?url'
import geistSemiBoldItalic from '../fonts/Geist-SemiBoldItalic.ttf?url'
import type { DeckSnapshot, SlideElement, SlideSnapshot } from '../model/schema'
import { filterCss } from '../render/SlideView'
import { withRenderedSlide } from '../render/rasterize'

/*
 * PDF with real (selectable, searchable) text and vector shapes, made with
 * pdf-lib (MIT) and fontkit (MIT). The browser lays the slide out once
 * (same SlideView as on screen, elements unrotated), then every text word,
 * shape path, chart primitive, table cell and picture is drawn at the
 * measured place; rotation and flips are PDF transforms around the element
 * centre. Geist is embedded (subset); other fonts fall back to Helvetica or
 * Times. Browser only. The raster PDF (pdf:raster) stays as fallback.
 */

interface Fonts {
  /** weight: CSS font weight (400 regular, 600 semibold, 700 bold). */
  pick(family: string, weight: number, italic: boolean): { font: PDFFont; asc: number; desc: number; std: boolean }
}

async function bytes(url: string): Promise<Uint8Array> {
  return new Uint8Array(await (await fetch(url)).arrayBuffer())
}

async function loadFonts(pdf: PDFDocument): Promise<Fonts> {
  pdf.registerFontkit(fontkit)
  const [r, b, i, bi, sb, sbi] = await Promise.all([geistRegular, geistBold, geistItalic, geistBoldItalic, geistSemiBold, geistSemiBoldItalic].map(bytes))
  const metric = (data: Uint8Array) => {
    const f = fontkit.create(data)
    return { asc: f.ascent / f.unitsPerEm, desc: Math.abs(f.descent) / f.unitsPerEm }
  }
  const geist = {
    r: { font: await pdf.embedFont(r, { subset: true }), ...metric(r), std: false },
    b: { font: await pdf.embedFont(b, { subset: true }), ...metric(b), std: false },
    i: { font: await pdf.embedFont(i, { subset: true }), ...metric(i), std: false },
    bi: { font: await pdf.embedFont(bi, { subset: true }), ...metric(bi), std: false },
    sb: { font: await pdf.embedFont(sb, { subset: true }), ...metric(sb), std: false },
    sbi: { font: await pdf.embedFont(sbi, { subset: true }), ...metric(sbi), std: false },
  }
  const std = new Map<string, { font: PDFFont; asc: number; desc: number; std: boolean }>()
  const stdFont = async (name: StandardFonts, asc: number, desc: number) => {
    if (!std.has(name)) std.set(name, { font: await pdf.embedFont(name), asc, desc, std: true })
    return std.get(name)!
  }
  const times = {
    r: await stdFont(StandardFonts.TimesRoman, 0.683, 0.217),
    b: await stdFont(StandardFonts.TimesRomanBold, 0.683, 0.217),
    i: await stdFont(StandardFonts.TimesRomanItalic, 0.683, 0.217),
    bi: await stdFont(StandardFonts.TimesRomanBoldItalic, 0.683, 0.217),
  }
  const courier = await stdFont(StandardFonts.Courier, 0.629, 0.157)
  return {
    pick(family, weight, italic) {
      const f = family.toLowerCase()
      if (/courier|mono/.test(f) && !/geist/.test(f)) return courier
      const bold = weight >= 650
      const semi = weight >= 550 && !bold
      if (/georgia|times|serif/.test(f) && !/sans/.test(f)) return (bold || semi) && italic ? times.bi : bold || semi ? times.b : italic ? times.i : times.r
      if (semi) return italic ? geist.sbi : geist.sb
      return bold && italic ? geist.bi : bold ? geist.b : italic ? geist.i : geist.r
    },
  }
}

function parseColor(c: string | null | undefined): { color: Color; alpha: number } | undefined {
  if (!c || c === 'none' || c === 'transparent') return undefined
  let m = /^rgba?\(\s*([\d.]+)[ ,]+([\d.]+)[ ,]+([\d.]+)(?:[ ,/]+([\d.]+%?))?\s*\)$/.exec(c.trim())
  if (m) {
    const a = m[4] === undefined ? 1 : m[4].endsWith('%') ? Number(m[4].slice(0, -1)) / 100 : Number(m[4])
    if (a <= 0) return undefined
    return { color: rgb(Number(m[1]) / 255, Number(m[2]) / 255, Number(m[3]) / 255), alpha: a }
  }
  m = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(c.trim())
  if (m) {
    const h = m[1].length === 3 ? m[1].split('').map((x) => x + x).join('') : m[1]
    return { color: rgb(parseInt(h.slice(0, 2), 16) / 255, parseInt(h.slice(2, 4), 16) / 255, parseInt(h.slice(4, 6), 16) / 255), alpha: 1 }
  }
  // Named or other colours: let the browser resolve them.
  const probe = document.createElement('span')
  probe.style.color = c
  document.body.appendChild(probe)
  const v = getComputedStyle(probe).color
  probe.remove()
  return v && v !== c && v.startsWith('rgb') ? parseColor(v) : undefined
}

/** WinAnsi-safe text for the standard fonts. */
function stdSafe(t: string) {
  return t.replace(/[^\x20-\x7e\xa0-\xff€„“”‚‘’–—…•]/g, '?')
}

class Painter {
  constructor(
    readonly pdf: PDFDocument,
    readonly page: PDFPage,
    readonly H: number,
    readonly fonts: Fonts,
    readonly images: Map<string, PDFImage>,
  ) {}

  y(v: number) {
    return this.H - v
  }

  /** Rotation (clockwise, deg) and flips around a centre, in slide units. */
  push(cx: number, cy: number, rot: number, flipH = false, flipV = false) {
    this.page.pushOperators(pushGraphicsState())
    if (!rot && !flipH && !flipV) return
    const yc = this.y(cy)
    const t = (-rot * Math.PI) / 180
    const c = Math.cos(t)
    const s = Math.sin(t)
    this.page.pushOperators(concatTransformationMatrix(c, s, -s, c, cx - c * cx + s * yc, yc - s * cx - c * yc))
    if (flipH || flipV) {
      const sx = flipH ? -1 : 1
      const sy = flipV ? -1 : 1
      this.page.pushOperators(concatTransformationMatrix(sx, 0, 0, sy, cx - sx * cx, yc - sy * yc))
    }
  }

  pop() {
    this.page.pushOperators(popGraphicsState())
  }

  clipRect(x: number, y: number, w: number, h: number) {
    this.page.pushOperators(rectangle(x, this.y(y + h), w, h), clip(), endPath())
  }

  path(d: string, x: number, y: number, o: { fill?: string | null; stroke?: string | null; width?: number; dash?: number[]; opacity?: number; fillOpacity?: number; scale?: number; round?: boolean }) {
    const fill = parseColor(o.fill)
    const stroke = parseColor(o.stroke)
    if (!fill && !stroke) return
    this.page.drawSvgPath(d, {
      x,
      y: this.y(y),
      ...(o.scale ? { scale: o.scale } : {}),
      ...(fill ? { color: fill.color, opacity: fill.alpha * (o.opacity ?? 1) * (o.fillOpacity ?? 1) } : {}),
      ...(stroke && (o.width ?? 1) > 0
        ? { borderColor: stroke.color, borderWidth: o.width ?? 1, borderOpacity: stroke.alpha * (o.opacity ?? 1), ...(o.dash?.length ? { borderDashArray: o.dash } : {}), ...(o.round ? { borderLineCap: LineCapStyle.Round } : {}) }
        : {}),
    })
  }

  rect(x: number, y: number, w: number, h: number, fill?: string | null, opacity = 1) {
    const f = parseColor(fill)
    if (!f || w <= 0 || h <= 0) return
    this.page.drawRectangle({ x, y: this.y(y + h), width: w, height: h, color: f.color, opacity: f.alpha * opacity })
  }

  line(x1: number, y1: number, x2: number, y2: number, color: string | null | undefined, width: number, opacity = 1) {
    const c = parseColor(color)
    if (!c || width <= 0) return
    this.page.drawLine({ start: { x: x1, y: this.y(y1) }, end: { x: x2, y: this.y(y2) }, color: c.color, thickness: width, opacity: c.alpha * opacity })
  }

  /** A word at the place the browser put it; `width` (when given) fits it exactly to the measured width. */
  text(t: string, x: number, top: number, height: number, size: number, family: string, weight: number, italic: boolean, color: string, opacity = 1, width?: number) {
    const c = parseColor(color)
    if (!c || !t.trim()) return
    const f = this.fonts.pick(family, weight, italic)
    const text = f.std ? stdSafe(t) : t
    // The line box of a glyph run is ascent + descent tall; the baseline sits ascent below its top.
    const content = (f.asc + f.desc) * size
    const baseline = top + (height - content) / 2 + f.asc * size
    const natural = f.font.widthOfTextAtSize(text, size)
    const sx = width && natural > 0 ? width / natural : 1
    const scaled = Math.abs(sx - 1) > 0.01 && sx > 0.5 && sx < 2
    if (scaled) this.page.pushOperators(pushGraphicsState(), concatTransformationMatrix(sx, 0, 0, 1, x - sx * x, 0))
    this.page.drawText(text, { x, y: this.y(baseline), size, font: f.font, color: c.color, opacity: c.alpha * opacity })
    if (scaled) this.page.pushOperators(popGraphicsState())
  }
}

/** Every text node under a root, with the words placed where the browser put them. */
function drawTextNodes(p: Painter, root: Element, origin: DOMRect, opacity: number, k: number) {
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => ((n.parentElement?.closest('.ql-ui') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT)),
  })
  const range = document.createRange()
  for (let n = walker.nextNode() as Text | null; n; n = walker.nextNode() as Text | null) {
    const el = n.parentElement!
    const cs = getComputedStyle(el)
    if (cs.visibility === 'hidden' || cs.color === 'transparent' || cs.color === 'rgba(0, 0, 0, 0)') continue
    const size = parseFloat(cs.fontSize) * k
    const weight = cs.fontWeight === 'bold' ? 700 : Number(cs.fontWeight) || 400
    const italic = cs.fontStyle === 'italic'
    const deco = decorations(el)
    const data = n.data
    let word = ''
    let wx = 0
    let wtop = 0
    let wh = 0
    let wend = 0
    const flush = () => {
      if (word.trim()) {
        p.text(word, wx, wtop, wh, size, cs.fontFamily, weight, italic, cs.color, opacity, wend - wx)
        if (deco.underline) p.line(wx, wtop + wh * 0.86, wend, wtop + wh * 0.86, cs.color, Math.max(0.5, size / 16), opacity)
        if (deco.strike) p.line(wx, wtop + wh * 0.55, wend, wtop + wh * 0.55, cs.color, Math.max(0.5, size / 16), opacity)
      }
      word = ''
    }
    for (let i = 0; i < data.length; i++) {
      const ch = data[i]
      range.setStart(n, i)
      range.setEnd(n, i + 1)
      const rects = range.getClientRects()
      const r = rects[rects.length - 1]
      if (!r) continue
      const x = (r.left - origin.left) / 1
      const top = r.top - origin.top
      if (/\s/.test(ch)) {
        flush()
        continue
      }
      if (word && Math.abs(top - wtop) > r.height * 0.5) flush()
      if (!word) {
        wx = x
        wtop = top
        wh = r.height
      }
      word += ch
      wend = r.right - origin.left
    }
    flush()
  }
}

function decorations(el: Element): { underline: boolean; strike: boolean } {
  let underline = false
  let strike = false
  for (let e: Element | null = el; e && !e.classList.contains('ql-editor') && e.tagName !== 'TD'; e = e.parentElement) {
    const d = getComputedStyle(e).textDecorationLine
    if (d.includes('underline') || e.tagName === 'U') underline = true
    if (d.includes('line-through') || e.tagName === 'S') strike = true
  }
  return { underline, strike }
}

/** Bullets and numbers of list items (CSS markers are not text nodes). */
function drawListMarkers(p: Painter, root: Element, origin: DOMRect, opacity: number, k: number) {
  const counters = new Map<number, number>()
  let lastOl: Element | null = null
  for (const li of root.querySelectorAll('li[data-list]')) {
    if (li.parentElement !== lastOl) {
      counters.clear()
      lastOl = li.parentElement
    }
    const indent = Number(/ql-indent-(\d+)/.exec(li.className)?.[1] ?? 0)
    for (const key of [...counters.keys()]) if (key > indent) counters.delete(key)
    const kind = li.getAttribute('data-list')
    const n = kind === 'ordered' ? (counters.get(indent) ?? 0) + 1 : 0
    if (kind === 'ordered') counters.set(indent, n)
    else counters.delete(indent)
    const cs = getComputedStyle(li)
    const ui = li.querySelector('.ql-ui')
    const first = document.createRange()
    const tn = [...li.childNodes].find((c) => c.nodeType === 3 || (c.nodeType === 1 && !(c as Element).classList.contains('ql-ui')))
    if (tn) first.selectNodeContents(tn)
    const fr = tn ? first.getClientRects()[0] : undefined
    const liRect = li.getBoundingClientRect()
    const size = parseFloat(cs.fontSize) * k
    const marker = kind === 'ordered' ? `${n}.` : '•'
    // The marker box is 1.1em wide, left aligned, right before the text (styles.css).
    const contentLeft = (fr?.left ?? liRect.left + 1.1 * size) - origin.left
    const top = (fr?.top ?? liRect.top) - origin.top
    const h = fr?.height ?? size * 1.2
    void ui
    p.text(marker, contentLeft - 1.1 * size, top, h, size, cs.fontFamily, Number(cs.fontWeight) || 400, false, cs.color, opacity)
  }
}

async function toImage(p: Painter, src: string, filter?: string): Promise<PDFImage | undefined> {
  const key = `${src.length}:${src.slice(-64)}:${filter ?? ''}`
  const have = p.images.get(key)
  if (have) return have
  let img: PDFImage | undefined
  const jpeg = /^data:image\/jpe?g/i.test(src)
  const png = /^data:image\/png/i.test(src)
  try {
    if (!filter && (jpeg || png)) {
      const b = Uint8Array.from(atob(src.slice(src.indexOf(',') + 1)), (c) => c.charCodeAt(0))
      img = jpeg ? await p.pdf.embedJpg(b) : await p.pdf.embedPng(b)
    } else {
      // Other formats and filters: through a canvas.
      const el = new Image()
      el.src = src
      await el.decode()
      const c = document.createElement('canvas')
      c.width = el.naturalWidth || 400
      c.height = el.naturalHeight || 300
      const ctx = c.getContext('2d')!
      if (filter) ctx.filter = filter
      ctx.drawImage(el, 0, 0)
      const url = c.toDataURL('image/png')
      img = await p.pdf.embedPng(Uint8Array.from(atob(url.slice(url.indexOf(',') + 1)), (ch) => ch.charCodeAt(0)))
    }
  } catch {
    img = undefined
  }
  if (img) p.images.set(key, img)
  return img
}

async function drawImageEl(p: Painter, el: SlideElement, src: string, opacity: number) {
  const img = await toImage(p, src, filterCss(el.filter))
  if (!img) return
  const iw = img.width
  const ih = img.height
  p.page.pushOperators(pushGraphicsState())
  p.clipRect(el.x, el.y, el.w, el.h)
  let x = el.x
  let y = el.y
  let w = el.w
  let h = el.h
  if (el.crop && (el.crop.l || el.crop.t || el.crop.r || el.crop.b)) {
    w = el.w / Math.max(0.05, 1 - el.crop.l - el.crop.r)
    h = el.h / Math.max(0.05, 1 - el.crop.t - el.crop.b)
    x = el.x - el.crop.l * w
    y = el.y - el.crop.t * h
  } else if (el.fit !== 'fill') {
    const k = el.fit === 'contain' ? Math.min(el.w / iw, el.h / ih) : Math.max(el.w / iw, el.h / ih)
    w = iw * k
    h = ih * k
    x = el.x + (el.w - w) / 2
    y = el.y + (el.h - h) / 2
  }
  p.page.drawImage(img, { x, y: p.y(y + h), width: w, height: h, opacity })
  p.pop()
}

function svgPathOf(node: Element): string | undefined {
  const a = (n: string) => Number(node.getAttribute(n) ?? 0)
  switch (node.tagName.toLowerCase()) {
    case 'path':
      return node.getAttribute('d') ?? undefined
    case 'rect': {
      const x = a('x')
      const y = a('y')
      const w = a('width')
      const h = a('height')
      const r = Math.min(a('rx') || a('ry'), w / 2, h / 2)
      if (!r) return `M${x} ${y}H${x + w}V${y + h}H${x}Z`
      return `M${x + r} ${y}H${x + w - r}A${r} ${r} 0 0 1 ${x + w} ${y + r}V${y + h - r}A${r} ${r} 0 0 1 ${x + w - r} ${y + h}H${x + r}A${r} ${r} 0 0 1 ${x} ${y + h - r}V${y + r}A${r} ${r} 0 0 1 ${x + r} ${y}Z`
    }
    case 'circle':
    case 'ellipse': {
      const cx = a('cx')
      const cy = a('cy')
      const rx = a('r') || a('rx')
      const ry = a('r') || a('ry')
      return `M${cx - rx} ${cy}A${rx} ${ry} 0 1 0 ${cx + rx} ${cy}A${rx} ${ry} 0 1 0 ${cx - rx} ${cy}Z`
    }
    case 'line':
      return `M${a('x1')} ${a('y1')}L${a('x2')} ${a('y2')}`
    case 'polyline':
    case 'polygon': {
      const pts = (node.getAttribute('points') ?? '').trim().split(/[\s,]+/).map(Number)
      if (pts.length < 4) return undefined
      let d = `M${pts[0]} ${pts[1]}`
      for (let i = 2; i + 1 < pts.length; i += 2) d += `L${pts[i]} ${pts[i + 1]}`
      return node.tagName.toLowerCase() === 'polygon' ? `${d}Z` : d
    }
  }
  return undefined
}

/** Charts and icons: walk the SVG primitives (element-local coordinates, optional viewBox scale). */
function drawSvg(p: Painter, svg: SVGSVGElement, ox: number, oy: number, opacity: number) {
  const vb = svg.viewBox?.baseVal
  const W = Number(svg.getAttribute('width') ?? vb?.width ?? 0)
  const Hh = Number(svg.getAttribute('height') ?? vb?.height ?? 0)
  let s = 1
  let dx = 0
  let dy = 0
  if (vb && vb.width && (vb.width !== W || vb.height !== Hh)) {
    s = Math.min(W / vb.width, Hh / vb.height)
    dx = (W - vb.width * s) / 2 - vb.x * s
    dy = (Hh - vb.height * s) / 2 - vb.y * s
  }
  // The <svg> may be centred inside its element (icons).
  const box = svg.getBoundingClientRect()
  const host = svg.closest('.os-el')!.getBoundingClientRect()
  ox += box.left - host.left
  oy += box.top - host.top
  const inherit = (n: Element, attr: string): string | null => {
    for (let e: Element | null = n; e && e !== svg.parentElement; e = e.parentElement) {
      const v = e.getAttribute(attr)
      if (v !== null) return v
    }
    return null
  }
  for (const node of svg.querySelectorAll('path, rect, circle, ellipse, line, polyline, polygon, text')) {
    if (node.tagName.toLowerCase() === 'text') {
      const t = node.textContent ?? ''
      const size = Number(node.getAttribute('font-size') ?? 12) * s
      const fill = inherit(node, 'fill') ?? '#000000'
      const weight = Number(node.getAttribute('font-weight') ?? 400)
      const anchor = node.getAttribute('text-anchor') ?? 'start'
      const f = p.fonts.pick('Geist', weight, false)
      const w = f.font.widthOfTextAtSize(f.std ? stdSafe(t) : t, size)
      let x = ox + dx + Number(node.getAttribute('x') ?? 0) * s
      if (anchor === 'middle') x -= w / 2
      else if (anchor === 'end') x -= w
      const base = oy + dy + Number(node.getAttribute('y') ?? 0) * s
      p.text(t, x, base - f.asc * size - ((size * 1.0 - (f.asc + f.desc) * size) / 2), size * 1.0, size, 'Geist', weight, false, fill, opacity)
      continue
    }
    const d = svgPathOf(node)
    if (!d) continue
    const fill = inherit(node, 'fill') ?? (svg.getAttribute('fill') === 'none' ? 'none' : '#000000')
    const stroke = inherit(node, 'stroke')
    const sw = Number(inherit(node, 'stroke-width') ?? 1)
    const fo = Number(inherit(node, 'fill-opacity') ?? 1)
    const so = Number(inherit(node, 'stroke-opacity') ?? 1)
    const dash = (node.getAttribute('stroke-dasharray') ?? '').split(/[\s,]+/).filter(Boolean).map(Number)
    const nonScaling = node.getAttribute('vector-effect') === 'non-scaling-stroke'
    p.path(d, ox + dx, oy + dy, {
      fill: fill === 'currentColor' ? getComputedStyle(svg).color : fill,
      stroke: stroke === 'currentColor' ? getComputedStyle(svg).color : stroke,
      width: nonScaling ? sw : sw * s,
      dash,
      opacity: opacity * so,
      fillOpacity: fo / Math.max(so, 0.001),
      scale: s,
      round: (inherit(node, 'stroke-linecap') ?? '') === 'round',
    })
  }
}

async function drawElement(p: Painter, node: HTMLElement, el: SlideElement, origin: DOMRect) {
  const opacity = el.opacity ?? 1
  const shapeFlip = el.type === 'shape' || el.type === 'image' || el.type === 'icon'
  p.push(el.x + el.w / 2, el.y + el.h / 2, el.rot || 0, shapeFlip && el.flipH, shapeFlip && el.flipV)
  try {
    if (el.type === 'image' && el.src) {
      await drawImageEl(p, el, el.src, opacity)
      const b = node.querySelector('img, div')
      const cs = b ? getComputedStyle(b) : undefined
      if (cs && parseFloat(cs.borderTopWidth) > 0) {
        const bw = parseFloat(cs.borderTopWidth)
        p.path(`M${bw / 2} ${bw / 2}H${el.w - bw / 2}V${el.h - bw / 2}H${bw / 2}Z`, el.x, el.y, { stroke: cs.borderTopColor, width: bw, opacity })
      }
    } else if (el.type === 'video') {
      if (el.poster) await drawImageEl(p, { ...el, fit: 'contain' }, el.poster, opacity)
      else p.rect(el.x, el.y, el.w, el.h, '#18181b', opacity)
    }
    // Text box background and border.
    if (el.type === 'text') {
      const box = node.firstElementChild as HTMLElement | null
      const cs = box ? getComputedStyle(box) : undefined
      if (cs) {
        p.rect(el.x, el.y, el.w, el.h, cs.backgroundColor, opacity)
        const bw = parseFloat(cs.borderTopWidth)
        if (bw > 0) {
          const dash = cs.borderTopStyle === 'dashed' ? [bw * 4, bw * 2] : cs.borderTopStyle === 'dotted' ? [bw, bw * 1.5] : undefined
          p.path(`M${bw / 2} ${bw / 2}H${el.w - bw / 2}V${el.h - bw / 2}H${bw / 2}Z`, el.x, el.y, { stroke: cs.borderTopColor, width: bw, dash, opacity })
        }
      }
    }
    if (el.type === 'table') {
      for (const td of node.querySelectorAll<HTMLElement>('td')) {
        const r = td.getBoundingClientRect()
        const x = r.left - origin.left
        const y = r.top - origin.top
        const cs = getComputedStyle(td)
        p.rect(x, y, r.width, r.height, cs.backgroundColor, opacity)
      }
      for (const td of node.querySelectorAll<HTMLElement>('td')) {
        const r = td.getBoundingClientRect()
        const x = r.left - origin.left
        const y = r.top - origin.top
        const cs = getComputedStyle(td)
        const side = (w: string, c: string, style: string) => (style !== 'none' && parseFloat(w) > 0 ? { w: parseFloat(w), c } : undefined)
        const t = side(cs.borderTopWidth, cs.borderTopColor, cs.borderTopStyle)
        const b = side(cs.borderBottomWidth, cs.borderBottomColor, cs.borderBottomStyle)
        const l = side(cs.borderLeftWidth, cs.borderLeftColor, cs.borderLeftStyle)
        const rr = side(cs.borderRightWidth, cs.borderRightColor, cs.borderRightStyle)
        if (t) p.line(x, y, x + r.width, y, t.c, t.w, opacity)
        if (b) p.line(x, y + r.height, x + r.width, y + r.height, b.c, b.w, opacity)
        if (l) p.line(x, y, x, y + r.height, l.c, l.w, opacity)
        if (rr) p.line(x + r.width, y, x + r.width, y + r.height, rr.c, rr.w, opacity)
        drawTextNodes(p, td, origin, opacity, 1)
      }
    }
    for (const svg of node.querySelectorAll<SVGSVGElement>(':scope > svg, :scope > div > svg')) drawSvg(p, svg, el.x, el.y, opacity)
    const ed = node.querySelector('.ql-editor')
    if (ed) {
      const fit = ed.closest('.os-fit') as HTMLElement | null
      const k = Number(fit?.dataset.scale ?? 1) || 1
      drawListMarkers(p, ed, origin, opacity, k)
      drawTextNodes(p, ed, origin, opacity, k)
    }
  } finally {
    p.pop()
  }
}

/** The slide with every rotation removed (rotation becomes a PDF transform). */
function unrotated(slide: SlideSnapshot): SlideSnapshot {
  const flat = (e: SlideElement) => ({ ...e, rot: 0, flipH: false, flipV: false })
  return { ...slide, elements: slide.elements.map(flat), ...(slide.underlay ? { underlay: slide.underlay.map(flat) } : {}), ...(slide.overlay ? { overlay: slide.overlay.map(flat) } : {}) }
}

export async function exportVectorPdf(deck: DeckSnapshot, opts: { title?: string } = {}): Promise<Blob> {
  const pdf = await PDFDocument.create()
  pdf.setTitle(opts.title ?? 'Präsentation')
  pdf.setProducer('Chuk Office')
  pdf.setCreator('Chuk Office')
  const fonts = await loadFonts(pdf)
  const images = new Map<string, PDFImage>()
  const { w, h } = deck.size
  for (const slide of deck.slides.filter((s) => !s.hidden)) {
    const page = pdf.addPage([w, h])
    const p = new Painter(pdf, page, h, fonts, images)
    const flatDeck: DeckSnapshot = { ...deck, slides: deck.slides.map((s) => (s.id === slide.id ? unrotated(s) : s)) }
    await withRenderedSlide(flatDeck, slide.id, async (root) => {
      const origin = root.getBoundingClientRect()
      // Background.
      const bg = getComputedStyle(root)
      p.rect(0, 0, w, h, bg.backgroundColor)
      const bgImg = (slide.background ?? slide.baseBackground)?.image
      if (bgImg) await drawImageEl(p, { id: 'bg', type: 'image', x: 0, y: 0, w, h, rot: 0, z: '', fit: 'cover' }, bgImg, 1)
      const all = [...(slide.underlay ?? []), ...slide.elements, ...(slide.overlay ?? [])]
      const byId = new Map(all.map((e) => [e.id, e]))
      for (const node of root.querySelectorAll<HTMLElement>('.os-slide-inner > .os-el')) {
        const id = node.dataset.elId ?? node.dataset.layerEl
        const el = id ? byId.get(id) : undefined
        if (el) await drawElement(p, node, el, origin)
      }
    })
  }
  const out = await pdf.save()
  return new Blob([out as BlobPart], { type: 'application/pdf' })
}
