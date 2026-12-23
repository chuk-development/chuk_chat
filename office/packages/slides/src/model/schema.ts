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

export type ElementType = 'text' | 'shape' | 'image' | 'table' | 'chart' | 'icon'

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

export interface ElementAnim {
  type: 'appear' | 'fade'
  /** Click order on the slide, 1 = first click. */
  order: number
}

export interface ChartData {
  kind: 'bar' | 'line' | 'pie'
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

  // image
  src?: string
  fit?: 'cover' | 'contain' | 'fill'

  // table
  rows?: number
  cols?: number
  cells?: string[][]
  colW?: number[]
  headerRow?: boolean
  headerFill?: string
  borderColor?: string

  // chart
  chart?: ChartData

  // icon
  icon?: string
}

export interface SlideBackground {
  color?: string
  image?: string
}

export interface SlideTransition {
  type: 'none' | 'fade' | 'push'
  duration?: number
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

export interface DeckSize {
  w: number
  h: number
  ratio: '16:9' | '4:3'
}

export interface DeckSnapshot {
  size: DeckSize
  theme: Theme
  slides: SlideSnapshot[]
}
