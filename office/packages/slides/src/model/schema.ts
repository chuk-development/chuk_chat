/*
 * Plain data types of a deck. The Yjs layout is in model/deck.ts; these are
 * the snapshots that renderers, exporters and the AI toolset read.
 *
 * Units: 1 unit = 1 pt. 16:9 = 960 x 540, 4:3 = 720 x 540 (PowerPoint sizes).
 */

export type ShapeKind =
  | 'rect'
  | 'roundRect'
  | 'ellipse'
  | 'triangle'
  | 'line'
  | 'arrow'
  | 'star'
  | 'callout'

export type ElementType = 'text' | 'shape' | 'image' | 'table' | 'chart' | 'icon' | 'video'

export type Align = 'left' | 'center' | 'right' | 'justify'
export type ListKind = 'bullet' | 'ordered'

export interface Run {
  text: string
  bold?: boolean
  italic?: boolean
  underline?: boolean
  strike?: boolean
  color?: string
  /** Font size in pt. */
  size?: number
  font?: string
  link?: string
}

export interface Paragraph {
  runs: Run[]
  align?: Align
  list?: ListKind
  indent?: number
}

export type Autofit = 'none' | 'shrink' | 'resize'
export type VAlign = 'top' | 'middle' | 'bottom'

/** Entrance, emphasis and exit effects (PowerPoint names in README). */
export type AnimType =
  | 'appear'
  | 'fade'
  | 'flyIn'
  | 'zoom'
  | 'wipe'
  | 'pulse'
  | 'spin'
  | 'fadeOut'
  | 'flyOut'
  | 'zoomOut'
  | 'disappear'

export const ANIM_TYPES: AnimType[] = ['appear', 'fade', 'flyIn', 'zoom', 'wipe', 'pulse', 'spin', 'fadeOut', 'flyOut', 'zoomOut', 'disappear']

/** Effect class: entrance (hidden before), emphasis (always visible), exit (hidden after). */
export function animClass(t: AnimType): 'entr' | 'emph' | 'exit' {
  if (t === 'pulse' || t === 'spin') return 'emph'
  if (t === 'fadeOut' || t === 'flyOut' || t === 'zoomOut' || t === 'disappear') return 'exit'
  return 'entr'
}

export type AnimStart = 'onClick' | 'withPrevious' | 'afterPrevious'
export type Direction = 'left' | 'right' | 'top' | 'bottom'

export interface ElementAnim {
  type: AnimType
  /**
   * Sequence order on the slide (animation pane order). Elements with the same
   * order and start "onClick" play on the same click.
   */
  order: number
  /** Default onClick. withPrevious/afterPrevious join the click before. */
  start?: AnimStart
  /** ms, default 500 (appear/disappear: 1). */
  duration?: number
  /** ms after the start of its group (afterPrevious: after the previous effect). */
  delay?: number
  /** flyIn/flyOut/wipe: the side the element comes from or leaves to. */
  dir?: Direction
}

export type ChartKind = 'bar' | 'barH' | 'stacked' | 'line' | 'area' | 'pie' | 'doughnut' | 'scatter'
export const CHART_KINDS: ChartKind[] = ['bar', 'barH', 'stacked', 'line', 'area', 'pie', 'doughnut', 'scatter']

export interface ChartData {
  /** bar = columns, barH = horizontal bars, stacked = stacked columns; scatter: labels are x values. */
  kind: ChartKind
  labels: string[]
  series: { name: string; values: number[] }[]
  title?: string
}

/** Flat element snapshot. Style keys live next to geometry keys. */
export interface SlideElement {
  id: string
  type: ElementType
  x: number
  y: number
  w: number
  h: number
  /** Rotation in degrees, clockwise. */
  rot: number
  /** Fractional index; higher draws later. Ties break by id. */
  z: string
  name?: string
  /** Elements with the same group id move and select together. */
  group?: string
  link?: string
  anim?: ElementAnim
  /** Layout placeholder role: title, subtitle, body, body2, image, caption. */
  placeholder?: string
  /** Placeholder hint shown while empty (editor only). */
  hint?: string
  /** Morph identity: duplicated slides keep it, so morph moves the element (default: id). */
  mid?: string
  /** Decoration added by the designer (removed when another design idea is applied). */
  deco?: boolean

  // style
  fill?: string | null
  stroke?: string | null
  strokeWidth?: number
  dash?: 'solid' | 'dash' | 'dot'
  opacity?: number
  flipH?: boolean
  flipV?: boolean

  // text (text boxes and shapes)
  paragraphs?: Paragraph[]
  fontFamily?: string
  fontSize?: number
  /** Default weight of the whole box (titles). Runs can add bold, not remove it. */
  bold?: boolean
  /** Text color; "$text", "$muted", "$accent" refer to the theme. */
  color?: string
  valign?: VAlign
  padding?: number
  autofit?: Autofit
  lineHeight?: number

  // shape
  shape?: ShapeKind

  // image (src: data URL, https URL or blob store ref "office-blob:…")
  src?: string
  fit?: 'cover' | 'contain' | 'fill'
  /** Crop as fractions of the picture cut from each side (pptx srcRect). */
  crop?: Crop
  /** Simple picture filters. */
  filter?: ImageFilter
  /** Pixel size of the picture (reset, crop). */
  natural?: { w: number; h: number }
  // video (src as image; poster = still image)
  poster?: string

  // table
  rows?: number
  cols?: number
  cells?: string[][]
  colW?: number[]
  headerRow?: boolean
  headerFill?: string
  borderColor?: string
  /** Merged cell ranges (index based, as read). */
  merges?: TableMerge[]
  /** Per cell style, key "row:col" (index based, as read). */
  cellStyles?: Record<string, CellStyle>
  /** Table style preset id (see TABLE_STYLES). */
  tableStyle?: string
  bandRows?: boolean
  firstCol?: boolean
  lastRow?: boolean
  /** Stable row and column ids (tables made since round 2); cells are keyed "rowId:colId". */
  rowIds?: string[]
  colIds?: string[]

  // chart
  chart?: ChartData

  // icon
  icon?: string
}

export interface Crop {
  l: number
  t: number
  r: number
  b: number
}

export interface ImageFilter {
  /** 0..1 */
  grayscale?: number
  /** 1 = unchanged, 0..2 */
  brightness?: number
  /** 1 = unchanged, 0..2 */
  contrast?: number
  /** 1 = unchanged, 0..2 */
  saturate?: number
  /** 0..1 */
  sepia?: number
}

export interface TableMerge {
  r: number
  c: number
  rs: number
  cs: number
}

export interface CellStyle {
  fill?: string | null
  color?: string
  bold?: boolean
  italic?: boolean
  align?: 'left' | 'center' | 'right'
  valign?: VAlign
}

export interface SlideBackground {
  color?: string
  image?: string
}

export type TransitionType = 'none' | 'fade' | 'push' | 'wipe' | 'zoom' | 'cover' | 'morph'
export const TRANSITION_TYPES: TransitionType[] = ['none', 'fade', 'push', 'wipe', 'zoom', 'cover', 'morph']

export interface SlideTransition {
  type: TransitionType
  duration?: number
  /** push, wipe, cover: the side the new slide comes from (default right). */
  dir?: Direction
}

/** How the show leaves a slide. */
export interface SlideAdvance {
  /** Default true. false: a click does not advance (keys still do). */
  onClick?: boolean
  /** Advance by itself after this many ms. */
  after?: number
}

export interface SlideSnapshot {
  id: string
  index: number
  layout: string
  hidden: boolean
  background?: SlideBackground
  transition?: SlideTransition
  notes: string
  elements: SlideElement[]
  advance?: SlideAdvance
  /** Master and layout art drawn under the slide (read only, not selectable). */
  underlay?: SlideElement[]
  /** Footer, date and slide number drawn over the slide (read only). */
  overlay?: SlideElement[]
  /** Background of the layout or master when the slide has none. */
  baseBackground?: SlideBackground
  /** Master view only: what this pseudo slide is. */
  masterKind?: 'master' | 'layout'
  name?: string
}

export interface Section {
  id: string
  name: string
  /** Id of the first slide of the section. */
  start: string
}

export interface FooterSettings {
  number?: boolean
  text?: string
  /** none, auto (today, updates) or fixed text. */
  date?: 'none' | 'auto' | 'fixed'
  dateText?: string
  /** Not on slides with the title layout. */
  skipTitle?: boolean
}

export interface ShowSettings {
  loop?: boolean
  /** Play the show without click animations. */
  noAnimations?: boolean
  /** Use the saved slide timings (advance.after). Default true. */
  useTimings?: boolean
  /** 1-based range, inclusive. */
  from?: number
  to?: number
  penColor?: string
}

export interface Theme {
  id: string
  name: string
  headingFont: string
  bodyFont: string
  background: string
  text: string
  muted: string
  accent: string
  accent2: string
  accent3: string
}

export type DeckRatio = '16:9' | '4:3' | '16:10' | 'a4' | 'custom'

export interface DeckSize {
  w: number
  h: number
  ratio: DeckRatio
}

export interface DeckSnapshot {
  size: DeckSize
  theme: Theme
  slides: SlideSnapshot[]
  sections?: Section[]
  footer?: FooterSettings
  show?: ShowSettings
}
