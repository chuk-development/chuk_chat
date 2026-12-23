import type { SlidesModel } from './deck'
import { paragraphsToPlain } from './richtext'
import type { CellStyle, DeckSize, Paragraph, SlideElement, SlideSnapshot, Theme } from './schema'

/*
 * Design helpers, all offline and rule based: colour mixing, table styles,
 * shape quick styles, theme variants and the "Designer" (layout ideas made
 * from the content of a slide).
 */

// ---------------------------------------------------------------- colours

function hexToRgb(hex: string): [number, number, number] | undefined {
  const m = /^#?([0-9a-f]{6})$/i.exec(hex.trim()) ?? /^#?([0-9a-f]{3})$/i.exec(hex.trim())
  if (!m) return undefined
  const h = m[1].length === 3 ? m[1].split('').map((x) => x + x).join('') : m[1]
  return [parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16)]
}

/** Mix two hex colours; t = 0 gives a, t = 1 gives b. */
export function mix(a: string, b: string, t: number): string {
  const x = hexToRgb(a)
  const y = hexToRgb(b)
  if (!x || !y) return a
  const c = x.map((v, i) => Math.round(v + (y[i] - v) * t))
  return `#${c.map((v) => v.toString(16).padStart(2, '0')).join('')}`
}

export function luminance(hex: string): number {
  const c = hexToRgb(hex)
  if (!c) return 1
  const [r, g, b] = c.map((v) => {
    const s = v / 255
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
  })
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

export function isDark(hex: string): boolean {
  return luminance(hex) < 0.35
}

/** Theme colour by name ("$accent") or the value itself. */
export function themeColor(c: string | null | undefined, theme: Theme): string | undefined {
  if (!c) return undefined
  const map: Record<string, string> = {
    $text: theme.text,
    $muted: theme.muted,
    $accent: theme.accent,
    $accent2: theme.accent2,
    $accent3: theme.accent3,
    $background: theme.background,
  }
  return map[c] ?? c
}

// ----------------------------------------------------------- table styles

export interface TableStyleDef {
  id: string
  name: string
  /** Header row: fill, text colour, bold. */
  head: (t: Theme) => { fill?: string; color?: string; bold?: boolean; line?: string }
  /** Banded rows (odd body rows). */
  band: (t: Theme) => string | undefined
  /** Fill of body rows. */
  body: (t: Theme) => string | undefined
  border: (t: Theme) => string | undefined
  /** Only horizontal lines. */
  horizontal?: boolean
}

export const TABLE_STYLES: TableStyleDef[] = [
  {
    id: 'akzent',
    name: 'Akzent',
    head: (t) => ({ fill: t.accent, color: '#ffffff', bold: true }),
    band: () => '#fafafa',
    body: () => undefined,
    border: () => '#d4d4d8',
  },
  {
    id: 'streifen',
    name: 'Streifen',
    head: (t) => ({ fill: t.accent2, color: isDark(t.accent2) ? '#ffffff' : t.text, bold: true }),
    band: (t) => mix(t.accent, t.background, 0.88),
    body: () => undefined,
    border: () => undefined,
  },
  {
    id: 'hell',
    name: 'Hell',
    head: (t) => ({ color: t.text, bold: true, line: t.text }),
    band: () => undefined,
    body: () => undefined,
    border: (t) => mix(t.text, t.background, 0.82),
    horizontal: true,
  },
  {
    id: 'raster',
    name: 'Raster',
    head: (t) => ({ color: t.text, bold: true, fill: mix(t.text, t.background, 0.93) }),
    band: () => undefined,
    body: () => undefined,
    border: (t) => t.text,
  },
  {
    id: 'dunkel',
    name: 'Dunkel',
    head: () => ({ fill: '#09090b', color: '#ffffff', bold: true }),
    band: () => '#3f3f46',
    body: () => '#27272a',
    border: () => '#52525b',
  },
  {
    id: 'einfach',
    name: 'Einfach',
    head: (t) => ({ color: t.text, bold: true }),
    band: () => undefined,
    body: () => undefined,
    border: () => '#d4d4d8',
  },
  {
    id: 'ohne',
    name: 'Ohne Linien',
    head: (t) => ({ color: t.accent, bold: true }),
    band: () => undefined,
    body: () => undefined,
    border: () => undefined,
  },
]

export function tableStyleById(id: string | undefined): TableStyleDef {
  return TABLE_STYLES.find((s) => s.id === id) ?? TABLE_STYLES[0]
}

export interface ResolvedCell {
  fill?: string
  color?: string
  bold?: boolean
  italic?: boolean
  align?: 'left' | 'center' | 'right'
  valign?: 'top' | 'middle' | 'bottom'
  /** Border colour (undefined: none). */
  border?: string
  /** Thick line under the header (style "hell"). */
  headLine?: string
  horizontal?: boolean
}

/** The look of one cell: table style, header/band/first column flags, then the cell's own style. */
export function resolveCell(el: SlideElement, theme: Theme, r: number, c: number): ResolvedCell {
  const st = tableStyleById(el.tableStyle)
  const rows = el.rows ?? el.cells?.length ?? 0
  const head = r === 0 && el.headerRow !== false
  const last = el.lastRow && r === rows - 1 && rows > 1
  const out: ResolvedCell = { border: st.border(theme), horizontal: st.horizontal }
  if (head) {
    const h = st.head(theme)
    out.fill = h.fill
    out.color = h.color
    out.bold = h.bold
    out.headLine = h.line
    if (el.headerFill && el.tableStyle === undefined) out.fill = themeColor(el.headerFill, theme)
  } else {
    const bodyIndex = el.headerRow !== false ? r - 1 : r
    out.fill = st.body(theme)
    if (el.bandRows !== false && bodyIndex % 2 === 1) out.fill = st.band(theme) ?? out.fill
    if (st.id === 'dunkel') out.color = '#fafafa'
    if (last) {
      out.bold = true
      out.headLine = st.head(theme).line ?? out.border
    }
    if (el.firstCol && c === 0) out.bold = true
  }
  if (el.borderColor && el.tableStyle === undefined) out.border = themeColor(el.borderColor, theme)
  const own: CellStyle | undefined = el.cellStyles?.[`${r}:${c}`]
  if (own) {
    if (own.fill !== undefined) out.fill = own.fill === null ? undefined : themeColor(own.fill, theme)
    if (own.color) out.color = themeColor(own.color, theme)
    if (own.bold !== undefined) out.bold = own.bold
    if (own.italic !== undefined) out.italic = own.italic
    if (own.align) out.align = own.align
    if (own.valign) out.valign = own.valign
  }
  return out
}

// ------------------------------------------------------------ quick styles

export interface QuickStyle {
  id: string
  name: string
  props: (t: Theme) => Partial<SlideElement>
}

export const QUICK_STYLES: QuickStyle[] = [
  { id: 'akzent', name: 'Akzent gefüllt', props: () => ({ fill: '$accent', stroke: null, color: '#ffffff', dash: undefined }) },
  { id: 'dunkel', name: 'Dunkel gefüllt', props: (t) => ({ fill: '$accent2', stroke: null, color: isDark(t.accent2) ? '#ffffff' : '$text', dash: undefined }) },
  { id: 'hell', name: 'Hell getönt', props: (t) => ({ fill: mix(t.accent, t.background, 0.85), stroke: null, color: '$text', dash: undefined }) },
  { id: 'akzent-kontur', name: 'Akzent Kontur', props: () => ({ fill: null, stroke: '$accent', strokeWidth: 2, color: '$accent', dash: undefined }) },
  { id: 'kontur', name: 'Kontur', props: () => ({ fill: null, stroke: '$text', strokeWidth: 1.5, color: '$text', dash: undefined }) },
  { id: 'subtil', name: 'Subtil', props: (t) => ({ fill: mix(t.text, t.background, 0.94), stroke: mix(t.text, t.background, 0.82), strokeWidth: 1, color: '$text', dash: undefined }) },
  { id: 'gestrichelt', name: 'Gestrichelt', props: () => ({ fill: null, stroke: '$muted', strokeWidth: 1.5, dash: 'dash', color: '$text' }) },
  { id: 'grau', name: 'Grau', props: () => ({ fill: '$accent3', stroke: null, color: '$text', dash: undefined }) },
]

// ----------------------------------------------------------- theme variants

/** Colour variants of a theme (Entwurf > Varianten). The first one is the theme itself. */
export function themeVariants(t: Theme): Theme[] {
  const base = t.id.replace(/-v\d+$/, '')
  const dark = isDark(t.background)
  const v = (n: number, name: string, patch: Partial<Theme>): Theme => ({ ...t, ...patch, id: `${base}-v${n}`, name: `${t.name.replace(/ \(.*\)$/, '')} (${name})` })
  return [
    { ...t },
    v(1, dark ? 'Hell' : 'Dunkel', dark ? { background: '#ffffff', text: '#09090b', muted: '#71717a' } : { background: '#18181b', text: '#fafafa', muted: '#a1a1aa', accent2: '#fafafa', accent3: '#52525b' }),
    v(2, 'Getönt', { background: mix(t.accent, '#ffffff', dark ? 0.8 : 0.93), text: dark ? '#18181b' : t.text, muted: mix(t.accent, '#18181b', 0.45) }),
    v(3, 'Akzent', { accent: t.accent2 === t.text || isDark(t.accent2) === dark ? t.accent3 : t.accent2, accent2: t.accent, accent3: t.accent3 }),
    v(4, 'Kühl', { accent: '#0891b2', accent2: t.accent2, accent3: '#a5f3fc' }),
    v(5, 'Wald', { accent: '#15803d', accent2: t.accent2, accent3: '#bbf7d0' }),
  ]
}

// ---------------------------------------------------------------- designer

export interface DesignIdea {
  id: string
  name: string
  /** Complete element list of the slide after applying (existing ids keep their element). */
  elements: SlideElement[]
  /** Background to set (undefined: keep the slide's own). null: remove. */
  background?: { color?: string } | null
  /** Small decoration shapes of the old design that this idea replaces (deleted on apply). */
  remove?: string[]
}

interface Content {
  title?: SlideElement
  subtitle?: SlideElement
  body?: SlideElement
  items: Paragraph[]
  itemEls: SlideElement[]
  images: SlideElement[]
  visuals: SlideElement[]
  others: SlideElement[]
  /** Small decoration shapes (lines, dots, numbered circles): an idea brings its own. */
  minor: SlideElement[]
  /** Text boxes whose lines went into the body (removed on apply). */
  merged: SlideElement[]
}

const ITEM = 'Punkt '

function isText(e: SlideElement) {
  return e.type === 'text'
}

function text(e?: SlideElement) {
  return paragraphsToPlain(e?.paragraphs).trim()
}

/** What is on the slide: title, subtitle, body lines, pictures, charts/tables, the rest. */
export function slideContent(slide: Pick<SlideSnapshot, 'elements'>, size: { w: number; h: number } = { w: 960, h: 540 }): Content {
  const els = slide.elements.filter((e) => !e.deco)
  const itemEls = els.filter((e) => isText(e) && e.name?.startsWith(ITEM)).sort((a, b) => Number(a.name!.slice(ITEM.length)) - Number(b.name!.slice(ITEM.length)))
  const rest = els.filter((e) => !itemEls.includes(e))
  const texts = rest.filter(isText)
  let title = texts.find((e) => e.placeholder === 'title')
  if (!title) {
    const top = [...texts].filter((e) => text(e)).sort((a, b) => (b.fontSize ?? 18) - (a.fontSize ?? 18) || a.y - b.y)[0]
    if (top && (top.fontSize ?? 18) >= 28) title = top
  }
  const subtitle = texts.find((e) => e !== title && e.placeholder === 'subtitle' && text(e))
  const bodies = texts.filter((e) => e !== title && e !== subtitle && (text(e) || /^(body|body2|caption)$/.test(e.placeholder ?? '')))
  const body = bodies.find((e) => text(e)) ?? bodies[0]
  const items: Paragraph[] = []
  for (const b of bodies) for (const p of b.paragraphs ?? []) if (p.runs.some((r) => r.text.trim())) items.push(p)
  for (const e of itemEls) for (const p of e.paragraphs ?? []) if (p.runs.some((r) => r.text.trim())) items.push({ ...p, list: undefined })
  const images = rest.filter((e) => e.type === 'image' && e.src)
  const visuals = rest.filter((e) => e.type === 'chart' || e.type === 'table')
  // An icon is the picture of a slide without one.
  if (!images.length && !visuals.length) {
    const icon = rest.filter((e) => e.type === 'icon').sort((a, b) => b.w * b.h - a.w * a.h)[0]
    if (icon) visuals.push(icon)
  }
  const used = new Set([title, subtitle, ...bodies, ...images, ...visuals].filter(Boolean))
  const area = size.w * size.h
  const minor = rest.filter(
    (e) => !used.has(e) && e.type === 'shape' && (e.shape === 'line' || (e.w * e.h < area * 0.04 && paragraphsToPlain(e.paragraphs).trim().length <= 3)),
  )
  const others = rest.filter((e) => !used.has(e) && !minor.includes(e) && !(e.type === 'image' && !e.src))
  const merged = bodies.filter((b) => b !== (body ?? bodies[0]))
  return { title, subtitle, body: body ?? undefined, items, itemEls, images, visuals, others, minor, merged }
}

let seq = 0
const nid = () => `new-${++seq}`

function deco(props: Omit<SlideElement, 'id' | 'z' | 'deco'>): SlideElement {
  return { ...props, id: nid(), z: '', deco: true } as SlideElement
}

/**
 * Layout ideas for a slide (6 to 8, depending on the content). Pure: the
 * slide does not change; `applyDesignIdea` writes one of them.
 */
export function designIdeas(slide: SlideSnapshot, size: DeckSize, theme: Theme): DesignIdea[] {
  const c = slideContent(slide, size)
  const W = size.w
  const H = size.h
  const sx = W / 960
  const sy = H / 540
  const X = (n: number) => Math.round(n * sx)
  const Y = (n: number) => Math.round(n * sy)
  const ideas: DesignIdea[] = []
  const onAccent = isDark(theme.accent) ? '#ffffff' : theme.text
  const lines = c.items.length
  const shortBody = lines <= 2 && c.items.every((p) => p.runs.map((r) => r.text).join('').length < 90)

  const titleEl = (box: { x: number; y: number; w: number; h: number }, o: Partial<SlideElement> = {}): SlideElement | undefined => {
    if (!c.title) return undefined
    return { ...c.title, ...box, rot: 0, autofit: 'shrink', fontFamily: c.title.fontFamily ?? '$heading', color: '$text', valign: 'bottom', bold: true, ...o }
  }
  const bodyParas = (list: boolean): Paragraph[] =>
    c.items.length ? c.items.map((p) => ({ ...p, list: list ? (p.list ?? 'bullet') : undefined, align: undefined })) : [{ runs: [] }]
  const bodyEl = (box: { x: number; y: number; w: number; h: number }, o: Partial<SlideElement> = {}, list = true, align?: 'center'): SlideElement | undefined => {
    const src = c.body ?? c.itemEls[0] ?? c.subtitle
    if (!src) return undefined
    const paras = (src !== c.subtitle ? bodyParas(list) : (c.subtitle!.paragraphs ?? [])).map((p) => (align ? { ...p, align } : p))
    return { ...src, ...box, rot: 0, name: undefined, paragraphs: paras, autofit: 'shrink', color: '$text', valign: 'top', ...o }
  }
  const sub = (box: { x: number; y: number; w: number; h: number }, o: Partial<SlideElement> = {}): SlideElement | undefined =>
    c.subtitle && (c.body || c.itemEls.length) ? { ...c.subtitle, ...box, rot: 0, color: '$muted', ...o } : undefined
  const keep = [...c.others]
  const pack = (id: string, name: string, list: (SlideElement | undefined)[], background?: DesignIdea['background']): void => {
    const els = list.filter(Boolean) as SlideElement[]
    // Pictures and charts that the idea did not place stay where they are.
    for (const v of [...c.images, ...c.visuals]) if (!els.some((e) => e.id === v.id)) els.push(v)
    // Text boxes whose lines the idea shows elsewhere go, unless the idea keeps them itself.
    const remove = [...c.minor, ...c.merged].map((e) => e.id).filter((x) => !els.some((e) => e.id === x))
    ideas.push({ id, name, elements: [...els.filter((e) => e.deco), ...els.filter((e) => !e.deco), ...keep], background, ...(remove.length ? { remove } : {}) })
  }
  const visual = c.images[0] ?? c.visuals[0]
  const vBox = (box: { x: number; y: number; w: number; h: number }, fit: 'cover' | 'contain' = 'cover'): SlideElement | undefined => {
    if (!visual) return undefined
    if (visual.type === 'icon') {
      // A symbol stays a symbol: a square in the middle of the slot.
      const side = Math.round(Math.min(box.w, box.h) * 0.6)
      return { ...visual, x: Math.round(box.x + (box.w - side) / 2), y: Math.round(box.y + (box.h - side) / 2), w: side, h: side, rot: 0 }
    }
    return { ...visual, ...box, rot: 0, ...(visual.type === 'image' ? { fit, crop: undefined } : {}) }
  }

  // 1. Classic: title, accent rule, content (picture right).
  pack('klassisch', 'Klassisch', [
    titleEl({ x: X(64), y: Y(40), w: X(832), h: Y(76) }, { fontSize: 34 }),
    deco({ type: 'shape', shape: 'rect', x: X(64), y: Y(124), w: X(72), h: 4, rot: 0, fill: '$accent', stroke: null }),
    bodyEl({ x: X(64), y: Y(148), w: visual ? X(420) : X(832), h: Y(340) }, { fontSize: 22 }),
    vBox({ x: X(516), y: Y(148), w: X(380), h: Y(340) }, visual?.type === 'image' ? 'cover' : 'contain'),
  ], null)

  // 2. Accent bar on the left.
  pack('leiste', 'Akzentleiste', [
    deco({ type: 'shape', shape: 'rect', x: 0, y: 0, w: X(20), h: H, rot: 0, fill: '$accent', stroke: null }),
    titleEl({ x: X(80), y: Y(48), w: X(820), h: Y(80) }, { fontSize: 36 }),
    sub({ x: X(80), y: Y(130), w: X(820), h: Y(36) }, { fontSize: 18 }),
    bodyEl({ x: X(80), y: Y(c.subtitle && c.body ? 184 : 156), w: visual ? X(440) : X(820), h: Y(320) }, { fontSize: 21 }),
    vBox({ x: X(556), y: Y(156), w: X(344), h: Y(320) }),
  ], null)

  // 3. Split: title on an accent panel.
  pack('geteilt', 'Geteilt', [
    deco({ type: 'shape', shape: 'rect', x: 0, y: 0, w: X(360), h: H, rot: 0, fill: '$accent', stroke: null }),
    titleEl({ x: X(40), y: Y(60), w: X(280), h: Y(300) }, { fontSize: 36, color: onAccent, valign: 'bottom' }),
    sub({ x: X(40), y: Y(370), w: X(280), h: Y(100) }, { fontSize: 16, color: onAccent }),
    bodyEl({ x: X(408), y: Y(72), w: X(500), h: Y(396) }, { fontSize: 21, valign: 'middle' }),
    visual && !c.body ? vBox({ x: X(408), y: Y(72), w: X(500), h: Y(396) }) : undefined,
  ], null)

  // 4. Centred.
  pack('zentriert', 'Zentriert', [
    titleEl({ x: X(96), y: Y(lines ? 96 : 170), w: X(768), h: Y(100) }, { fontSize: lines ? 40 : 52, paragraphs: (c.title?.paragraphs ?? []).map((p) => ({ ...p, align: 'center' as const })) }),
    deco({ type: 'shape', shape: 'rect', x: Math.round(W / 2 - X(36)), y: Y(lines ? 210 : 284), w: X(72), h: 4, rot: 0, fill: '$accent', stroke: null }),
    bodyEl({ x: X(144), y: Y(lines ? 236 : 304), w: X(672), h: Y(lines ? 240 : 80) }, { fontSize: 22 }, false, 'center'),
  ], null)

  // 5. Picture half (left), text right.
  if (visual) {
    pack('bild-links', visual.type === 'image' ? 'Bild links' : visual.type === 'icon' ? 'Symbol links' : 'Grafik links', [
      visual.type === 'icon'
        ? deco({ type: 'shape', shape: 'rect', x: 0, y: 0, w: Math.round(W * 0.4), h: H, rot: 0, fill: mix(theme.accent, theme.background, 0.9), stroke: null })
        : undefined,
      vBox(visual.type === 'icon' ? { x: 0, y: 0, w: Math.round(W * 0.4), h: H } : { x: 0, y: 0, w: Math.round(W * 0.46), h: H }, visual.type === 'image' ? 'cover' : 'contain'),
      titleEl({ x: X(visual.type === 'icon' ? 430 : 484), y: Y(56), w: X(visual.type === 'icon' ? 470 : 420), h: Y(110) }, { fontSize: 34 }),
      deco({ type: 'shape', shape: 'rect', x: X(visual.type === 'icon' ? 430 : 484), y: Y(176), w: X(56), h: 4, rot: 0, fill: '$accent', stroke: null }),
      bodyEl({ x: X(visual.type === 'icon' ? 430 : 484), y: Y(200), w: X(visual.type === 'icon' ? 470 : 420), h: Y(290) }, { fontSize: 19 }),
    ], null)
  }

  // 6. Full-bleed picture with a dark scrim and white text.
  if (c.images[0]) {
    const img = c.images[0]
    pack('vollbild', 'Vollbild', [
      { ...img, x: 0, y: 0, w: W, h: H, rot: 0, fit: 'cover', crop: undefined },
      deco({ type: 'shape', shape: 'rect', x: 0, y: Math.round(H * 0.52), w: W, h: Math.round(H * 0.48), rot: 0, fill: '#000000', opacity: 0.55, stroke: null }),
      titleEl({ x: X(56), y: Y(300), w: X(848), h: Y(96) }, { fontSize: 40, color: '#ffffff' }),
      bodyEl({ x: X(56), y: Y(404), w: X(848), h: Y(110) }, { fontSize: 18, color: '#ffffff' }, false),
    ], null)
  }

  // 7. Cards: one card per point (2 to 6 points).
  if (lines >= 2 && lines <= 6 && (!visual || visual.type === 'icon')) {
    const n = lines
    const perRow = n <= 3 ? n : Math.ceil(n / 2)
    const rows = Math.ceil(n / perRow)
    const gap = X(20)
    const top = Y(150)
    const cw = (X(832) - gap * (perRow - 1)) / perRow
    const ch = (Y(340) - gap * (rows - 1)) / rows
    const list: (SlideElement | undefined)[] = [titleEl({ x: X(64), y: Y(40), w: X(visual ? 740 : 832), h: Y(80) }, { fontSize: 34 }), visual ? vBox({ x: X(820), y: Y(30), w: X(100), h: Y(100) }) : undefined]
    c.items.forEach((p, i) => {
      const col = i % perRow
      const row = Math.floor(i / perRow)
      const x = X(64) + col * (cw + gap)
      const y = top + row * (ch + gap)
      list.push(deco({ type: 'shape', shape: 'roundRect', x, y, w: cw, h: ch, rot: 0, fill: mix(theme.accent, theme.background, 0.9), stroke: null }))
      list.push(deco({ type: 'shape', shape: 'rect', x: x + 18, y: y + 20, w: 28, h: 4, rot: 0, fill: '$accent', stroke: null }))
      list.push(itemEl(c, i, p, { x: x + 18, y: y + 36, w: cw - 36, h: ch - 52 }, { fontSize: n > 4 ? 17 : 19 }))
    })
    pack('karten', 'Karten', list, null)
  }

  // 8. Steps: numbered circles in a row (3 to 5 points).
  if (lines >= 3 && lines <= 5 && (!visual || visual.type === 'icon')) {
    const n = lines
    const left = X(64)
    const span = X(832)
    const step = span / n
    const cy = Y(230)
    const r = X(26)
    const list: (SlideElement | undefined)[] = [
      titleEl({ x: X(64), y: Y(40), w: X(visual ? 740 : 832), h: Y(80) }, { fontSize: 34 }),
      visual ? vBox({ x: X(820), y: Y(30), w: X(100), h: Y(100) }) : undefined,
      deco({ type: 'shape', shape: 'line', x: left + step / 2, y: cy, w: step * (n - 1), h: 0, rot: 0, stroke: '$accent3', strokeWidth: 2 }),
    ]
    c.items.forEach((p, i) => {
      const cx = left + step * (i + 0.5)
      list.push(
        deco({
          type: 'shape',
          shape: 'ellipse',
          x: cx - r,
          y: cy - r,
          w: r * 2,
          h: r * 2,
          rot: 0,
          fill: '$accent',
          stroke: null,
          color: onAccent,
          bold: true,
          fontSize: 20,
          paragraphs: [{ runs: [{ text: String(i + 1) }], align: 'center' }],
        }),
      )
      list.push(itemEl(c, i, { ...p, align: 'center' }, { x: cx - step / 2 + 8, y: cy + r + 18, w: step - 16, h: Y(200) }, { fontSize: n > 4 ? 16 : 18 }))
    })
    pack('schritte', 'Schritte', list, null)
  }

  // 9. Big statement: short or no body.
  if (shortBody && c.title) {
    pack(
      'aussage',
      'Große Aussage',
      [
        titleEl({ x: X(80), y: Y(130), w: X(800), h: Y(190) }, { fontSize: 54, color: onAccent, valign: 'bottom' }),
        bodyEl({ x: X(80), y: Y(336), w: X(800), h: Y(90) }, { fontSize: 22, color: onAccent }, false),
        deco({ type: 'shape', shape: 'rect', x: X(80), y: Y(110), w: X(64), h: 5, rot: 0, fill: onAccent, stroke: null }),
      ],
      { color: '$accent' },
    )
  }

  // 10. Two columns of points.
  if (lines >= 4 && (!visual || visual.type === 'icon')) {
    const half = Math.ceil(lines / 2)
    const list: (SlideElement | undefined)[] = [titleEl({ x: X(64), y: Y(40), w: X(visual ? 740 : 832), h: Y(80) }, { fontSize: 34 }), visual ? vBox({ x: X(820), y: Y(30), w: X(100), h: Y(100) }) : undefined]
    list.push(deco({ type: 'shape', shape: 'line', x: X(480), y: Y(150), w: 0, h: Y(320), rot: 0, stroke: '$accent3', strokeWidth: 1 }))
    list.push(itemEl(c, 0, undefined, { x: X(64), y: Y(150), w: X(390), h: Y(330) }, { fontSize: 20 }, c.items.slice(0, half)))
    list.push(itemEl(c, 1, undefined, { x: X(506), y: Y(150), w: X(390), h: Y(330) }, { fontSize: 20 }, c.items.slice(half)))
    pack('spalten', 'Zwei Spalten', list, null)
  }

  return ideas.slice(0, 8)
}

/** A text element for point i (keeps the id of the body or of an earlier point element). */
function itemEl(c: Content, i: number, p: Paragraph | undefined, box: { x: number; y: number; w: number; h: number }, o: Partial<SlideElement>, paras?: Paragraph[]): SlideElement {
  const reuse = c.itemEls[i] ?? (i === 0 ? c.body : undefined)
  const base: SlideElement = reuse ? { ...reuse } : ({ id: nid(), z: '', type: 'text', x: 0, y: 0, w: 10, h: 10, rot: 0 } as SlideElement)
  const list = paras ?? (p ? [{ ...p, list: undefined }] : [{ runs: [] }])
  return {
    ...base,
    ...box,
    rot: 0,
    type: 'text',
    placeholder: reuse?.placeholder && i === 0 ? reuse.placeholder : undefined,
    name: `${ITEM}${i + 1}`,
    paragraphs: list.map((x) => (paras ? { ...x, list: x.list ?? 'bullet' } : x)),
    autofit: 'shrink',
    color: '$text',
    valign: 'top',
    fill: undefined,
    stroke: undefined,
    ...o,
  }
}

/** Snapshot of a slide with an idea applied (for thumbnails). */
export function previewIdea(slide: SlideSnapshot, idea: DesignIdea): SlideSnapshot {
  return {
    ...slide,
    elements: idea.elements.map((e, i) => ({ ...e, z: String(i).padStart(4, '0') })),
    background: idea.background === null ? undefined : (idea.background ?? slide.background),
  }
}

/** Write a design idea to a slide (one transaction). Old decorations and point boxes go. */
export function applyDesignIdea(model: SlidesModel, slideId: string, idea: DesignIdea): void {
  model.transact(() => {
    const current = new Map(model.elements(slideId).map((e) => [e.id, e]))
    const want = new Set(idea.elements.map((e) => e.id))
    const gone = [...current.values()].filter((e) => !want.has(e.id) && (e.deco || e.name?.startsWith(ITEM) || idea.remove?.includes(e.id))).map((e) => e.id)
    if (gone.length) model.deleteElements(slideId, gone)
    const decos: string[] = []
    for (const e of idea.elements) {
      const { id, z: _z, paragraphs, ...rest } = e
      const have = current.get(id)
      if (have) {
        const patch: Record<string, unknown> = {}
        for (const [k, v] of Object.entries(rest)) {
          const cur = (have as unknown as Record<string, unknown>)[k]
          if (JSON.stringify(cur) !== JSON.stringify(v)) patch[k] = v
        }
        for (const k of ['name', 'color', 'fill', 'stroke', 'crop', 'opacity'] as const) if (!(k in rest) && have[k] !== undefined && e.deco !== true) patch[k] = undefined
        if (Object.keys(patch).length) model.updateElement(slideId, id, patch as Partial<SlideElement>)
        if (paragraphs && JSON.stringify(paragraphs) !== JSON.stringify(have.paragraphs)) model.setText(slideId, id, paragraphs)
      } else {
        const nid2 = model.addElement(slideId, { ...rest, ...(paragraphs ? { paragraphs } : {}) } as Omit<SlideElement, 'id' | 'z'>)
        if (e.deco) decos.push(nid2)
      }
    }
    // Decorations sit under the content, in their own order.
    if (decos.length) model.sendToBack(slideId, decos)
    if (idea.background === null) model.setSlideProps(slideId, { background: null })
    else if (idea.background) model.setSlideProps(slideId, { background: idea.background })
  })
}
