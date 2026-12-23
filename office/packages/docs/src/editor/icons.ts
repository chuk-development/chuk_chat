/**
 * Lucide icons (ISC) as plain SVG strings, for node views (no React there)
 * and for "Einfügen > Symbole" (an icon becomes an SVG image in the text).
 */
import * as fileText from 'lucide-react/icons/file-text'
import * as sheet from 'lucide-react/icons/sheet'
import * as presentation from 'lucide-react/icons/presentation'
import * as flag from 'lucide-react/icons/flag'
import * as calendar from 'lucide-react/icons/calendar'
import * as alignLeft from 'lucide-react/icons/text-align-start'
import * as alignCenter from 'lucide-react/icons/text-align-center'
import * as alignRight from 'lucide-react/icons/text-align-end'
import * as wrapText from 'lucide-react/icons/text-wrap'
import * as textCursor from 'lucide-react/icons/text-cursor-input'

type IconNode = [string, Record<string, string>][]
type IconModule = { __iconData?: { name: string; node: IconNode } }

function nodeOf(m: unknown): IconNode {
  return (m as IconModule).__iconData?.node ?? []
}

function esc(v: string) {
  return v.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;')
}

export function svgFromNode(node: IconNode, size = 16, color = 'currentColor', strokeWidth = 1.75): string {
  const inner = node
    .map(([tag, attrs]) => `<${tag} ${Object.entries(attrs).filter(([k]) => k !== 'key').map(([k, v]) => `${k}="${esc(String(v))}"`).join(' ')}/>`)
    .join('')
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="${esc(color)}" stroke-width="${strokeWidth}" stroke-linecap="round" stroke-linejoin="round">${inner}</svg>`
}

export const UI_ICONS = {
  docs: nodeOf(fileText),
  sheets: nodeOf(sheet),
  slides: nodeOf(presentation),
  bookmark: nodeOf(flag),
  calendar: nodeOf(calendar),
  alignLeft: nodeOf(alignLeft),
  alignCenter: nodeOf(alignCenter),
  alignRight: nodeOf(alignRight),
  wrap: nodeOf(wrapText),
  alt: nodeOf(textCursor),
}

export function uiIcon(name: keyof typeof UI_ICONS, size = 14): HTMLElement {
  const span = document.createElement('span')
  span.className = 'od-icon'
  span.innerHTML = svgFromNode(UI_ICONS[name], size)
  return span
}

/** Icons offered by "Symbole" (insert.icon). Loaded on demand. */
export const INSERT_ICONS: Record<string, () => Promise<unknown>> = {
  star: () => import('lucide-react/icons/star'),
  heart: () => import('lucide-react/icons/heart'),
  check: () => import('lucide-react/icons/check'),
  'circle-check': () => import('lucide-react/icons/circle-check'),
  'triangle-alert': () => import('lucide-react/icons/triangle-exclamation-point'),
  info: () => import('lucide-react/icons/info'),
  lightbulb: () => import('lucide-react/icons/lightbulb'),
  phone: () => import('lucide-react/icons/phone'),
  mail: () => import('lucide-react/icons/mail'),
  'map-pin': () => import('lucide-react/icons/map-pin'),
  clock: () => import('lucide-react/icons/clock'),
  calendar: () => import('lucide-react/icons/calendar'),
  user: () => import('lucide-react/icons/user'),
  users: () => import('lucide-react/icons/users'),
  house: () => import('lucide-react/icons/house'),
  rocket: () => import('lucide-react/icons/rocket'),
  'thumbs-up': () => import('lucide-react/icons/thumbs-up'),
  euro: () => import('lucide-react/icons/euro'),
  award: () => import('lucide-react/icons/award'),
  target: () => import('lucide-react/icons/target'),
  'trending-up': () => import('lucide-react/icons/trending-up'),
  shield: () => import('lucide-react/icons/shield'),
  lock: () => import('lucide-react/icons/lock'),
  link: () => import('lucide-react/icons/link'),
}

/** German labels for the icon picker. */
export const INSERT_ICON_LABELS: Record<string, string> = {
  star: 'Stern',
  heart: 'Herz',
  check: 'Haken',
  'circle-check': 'Erledigt',
  'triangle-alert': 'Warnung',
  info: 'Info',
  lightbulb: 'Idee',
  phone: 'Telefon',
  mail: 'E-Mail',
  'map-pin': 'Ort',
  clock: 'Uhr',
  calendar: 'Kalender',
  user: 'Person',
  users: 'Personen',
  house: 'Haus',
  rocket: 'Rakete',
  'thumbs-up': 'Daumen hoch',
  euro: 'Euro',
  award: 'Auszeichnung',
  target: 'Ziel',
  'trending-up': 'Wachstum',
  shield: 'Schutz',
  lock: 'Schloss',
  link: 'Link',
}

export async function iconSvg(name: string, color = '#09090b', size = 48): Promise<string> {
  const load = INSERT_ICONS[name]
  if (!load) throw new Error(`Unbekanntes Symbol: ${name}`)
  return svgFromNode(nodeOf(await load()), size, color, 2)
}

/** Simple shapes for "Formen" as SVG. */
export function shapeSvg(shape: string, o: { fill?: string; stroke?: string; width?: number; height?: number } = {}): string {
  const w = o.width ?? 160
  const h = o.height ?? (shape === 'line' || shape === 'arrow' ? 40 : 100)
  const fill = o.fill ?? '#dbeafe'
  const stroke = o.stroke ?? '#2563eb'
  const sw = 2
  let body: string
  switch (shape) {
    case 'rect':
      body = `<rect x="${sw}" y="${sw}" width="${w - 2 * sw}" height="${h - 2 * sw}" rx="6" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`
      break
    case 'ellipse':
      body = `<ellipse cx="${w / 2}" cy="${h / 2}" rx="${w / 2 - sw}" ry="${h / 2 - sw}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`
      break
    case 'triangle':
      body = `<polygon points="${w / 2},${sw} ${w - sw},${h - sw} ${sw},${h - sw}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}" stroke-linejoin="round"/>`
      break
    case 'arrow':
      body = `<line x1="${sw}" y1="${h / 2}" x2="${w - 14}" y2="${h / 2}" stroke="${stroke}" stroke-width="${sw * 1.5}" stroke-linecap="round"/><polygon points="${w - sw},${h / 2} ${w - 18},${h / 2 - 9} ${w - 18},${h / 2 + 9}" fill="${stroke}"/>`
      break
    case 'line':
      body = `<line x1="${sw}" y1="${h / 2}" x2="${w - sw}" y2="${h / 2}" stroke="${stroke}" stroke-width="${sw * 1.5}" stroke-linecap="round"/>`
      break
    default:
      throw new Error(`Unbekannte Form: ${shape}`)
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">${body}</svg>`
}

export const SHAPE_LABELS: Record<string, string> = { rect: 'Rechteck', ellipse: 'Ellipse', triangle: 'Dreieck', arrow: 'Pfeil', line: 'Linie' }
