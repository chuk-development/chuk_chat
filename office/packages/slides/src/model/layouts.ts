import type { Paragraph, SlideElement } from './schema'

/*
 * Master and layouts. A layout is a list of placeholders on a 960 x 540
 * stage; for 4:3 decks x and w scale by 720/960. A new slide gets one
 * element per placeholder (role in `placeholder`, hint text in `hint`).
 */

export interface PlaceholderDef {
  role: 'title' | 'subtitle' | 'body' | 'body2' | 'image' | 'caption'
  x: number
  y: number
  w: number
  h: number
  fontSize?: number
  bold?: boolean
  align?: 'left' | 'center'
  valign?: 'top' | 'middle' | 'bottom'
  list?: boolean
  muted?: boolean
  hint: string
}

export interface LayoutDef {
  id: string
  name: string
  placeholders: PlaceholderDef[]
}

const TITLE: PlaceholderDef = { role: 'title', x: 64, y: 40, w: 832, h: 76, fontSize: 36, bold: true, valign: 'middle', hint: 'Titel hinzufügen' }
const BODY_HINT = 'Text hinzufügen'

export const LAYOUTS: LayoutDef[] = [
  {
    id: 'titel',
    name: 'Titel',
    placeholders: [
      { role: 'title', x: 80, y: 170, w: 800, h: 110, fontSize: 48, bold: true, align: 'center', valign: 'bottom', hint: 'Titel hinzufügen' },
      { role: 'subtitle', x: 80, y: 296, w: 800, h: 60, fontSize: 22, align: 'center', muted: true, hint: 'Untertitel hinzufügen' },
    ],
  },
  {
    id: 'titel-inhalt',
    name: 'Titel und Inhalt',
    placeholders: [TITLE, { role: 'body', x: 64, y: 136, w: 832, h: 352, fontSize: 22, list: true, hint: BODY_HINT }],
  },
  {
    id: 'zwei-spalten',
    name: 'Zwei Spalten',
    placeholders: [
      TITLE,
      { role: 'body', x: 64, y: 136, w: 404, h: 352, fontSize: 20, list: true, hint: BODY_HINT },
      { role: 'body2', x: 492, y: 136, w: 404, h: 352, fontSize: 20, list: true, hint: BODY_HINT },
    ],
  },
  { id: 'nur-titel', name: 'Nur Titel', placeholders: [TITLE] },
  { id: 'leer', name: 'Leer', placeholders: [] },
  {
    id: 'abschnitt',
    name: 'Abschnitt',
    placeholders: [
      { role: 'title', x: 64, y: 196, w: 832, h: 90, fontSize: 44, bold: true, valign: 'bottom', hint: 'Abschnittstitel hinzufügen' },
      { role: 'subtitle', x: 64, y: 300, w: 832, h: 50, fontSize: 20, muted: true, hint: 'Text hinzufügen' },
    ],
  },
  {
    id: 'bild-beschriftung',
    name: 'Bild mit Beschriftung',
    placeholders: [
      { role: 'title', x: 64, y: 64, w: 320, h: 96, fontSize: 30, bold: true, valign: 'bottom', hint: 'Titel hinzufügen' },
      { role: 'image', x: 424, y: 64, w: 472, h: 412, hint: 'Bild einfügen' },
      { role: 'caption', x: 64, y: 176, w: 320, h: 300, fontSize: 16, muted: true, hint: 'Beschriftung hinzufügen' },
    ],
  },
]

export function layoutById(id: string): LayoutDef | undefined {
  const k = id.toLowerCase()
  return LAYOUTS.find((l) => l.id === k || l.name.toLowerCase() === k)
}

/** Element props (without id/z) for the placeholders of a layout. */
export function layoutElements(
  layoutId: string,
  deckW: number,
  texts?: Partial<Record<PlaceholderDef['role'], Paragraph[]>>,
): Omit<SlideElement, 'id' | 'z'>[] {
  const layout = layoutById(layoutId) ?? LAYOUTS[1]
  const sx = deckW / 960
  return layout.placeholders.map((p) => {
    const base = { x: Math.round(p.x * sx), y: p.y, w: Math.round(p.w * sx), h: p.h, rot: 0, placeholder: p.role, hint: p.hint }
    if (p.role === 'image') return { ...base, type: 'image' as const, src: '', fit: 'cover' as const }
    const paragraphs = texts?.[p.role] ?? [{ runs: [], ...(p.list ? { list: 'bullet' as const } : {}), ...(p.align === 'center' ? { align: 'center' as const } : {}) }]
    return {
      ...base,
      type: 'text' as const,
      paragraphs: paragraphs.map((para) => ({
        ...para,
        ...(p.align === 'center' && !para.align ? { align: 'center' as const } : {}),
        ...(p.list && para.list === undefined && texts?.[p.role] === undefined ? { list: 'bullet' as const } : {}),
      })),
      ...(p.bold ? { bold: true } : {}),
      fontSize: p.fontSize,
      valign: p.valign ?? 'top',
      autofit: 'shrink' as const,
      ...(p.muted ? { color: '$muted' } : {}),
      ...(p.role === 'title' || p.role === 'subtitle' ? { fontFamily: p.role === 'title' ? '$heading' : '$body' } : {}),
    }
  })
}
