import * as Y from 'yjs'
import type { Node as PMNode, Schema } from '@tiptap/pm/model'
import { initProseMirrorDoc, updateYFragment, yXmlFragmentToProseMirrorRootNode, type BindingMetadata } from '@tiptap/y-tiptap'

export const FRAGMENT = 'default'
export const SETTINGS_KEY = 'docSettings'

export function getFragment(doc: Y.Doc): Y.XmlFragment {
  return doc.getXmlFragment(FRAGMENT)
}

export function readDoc(doc: Y.Doc, schema: Schema): PMNode {
  return yXmlFragmentToProseMirrorRootNode(getFragment(doc), schema)
}

/** A detached binding (no view): maps Y types to the nodes of the returned document. */
export function detachedBinding(doc: Y.Doc, schema: Schema): { doc: PMNode; meta: BindingMetadata } {
  const r = initProseMirrorDoc(getFragment(doc), schema) as unknown as { doc: PMNode; meta: BindingMetadata }
  return { doc: r.doc, meta: r.meta }
}

/** Write a whole ProseMirror document into the Y fragment (diffs against the current content). */
export function writeDoc(doc: Y.Doc, node: PMNode, origin: unknown, meta?: BindingMetadata) {
  const m = meta ?? detachedBinding(doc, node.type.schema).meta
  doc.transact(() => updateYFragment(doc, getFragment(doc), node, m), origin)
  return m
}

// ---------------------------------------------------------------------------
// Document settings (shared in the Y doc, map "docSettings")

export type PaperSize = 'A4' | 'A5' | 'Letter' | 'Legal'
export type Orientation = 'portrait' | 'landscape'
export type MarginPreset = 'normal' | 'narrow' | 'moderate' | 'wide'

/** Margins in cm. */
export interface Margins {
  top: number
  right: number
  bottom: number
  left: number
}

export interface PageSetup {
  size: PaperSize
  orientation: Orientation
  margins: Margins
  /** Text columns (1–3). */
  columns: number
  /** Space between columns, cm. */
  columnGap: number
}

export interface Watermark {
  text: string
  color: string
  /** 0–1 */
  opacity: number
  layout: 'diagonal' | 'horizontal'
}

export interface PageBorder {
  style: 'single' | 'double' | 'dashed' | 'dotted'
  color: string
  /** Line width in pt. */
  width: number
}

export type HFAlign = 'left' | 'center' | 'right'
export type Restriction = 'none' | 'comment' | 'suggest' | 'view'

export interface DocSettings {
  header: string
  footer: string
  title: string
  headerAlign: HFAlign
  footerAlign: HFAlign
  /** Own header and footer on page 1 (Word: "Erste Seite anders"). */
  firstPageDifferent: boolean
  headerFirst: string
  footerFirst: string
  page: PageSetup
  pageColor: string | null
  watermark: Watermark | null
  pageBorder: PageBorder | null
  /** Design theme (style set), see THEMES. */
  theme: string
  /** Body font of the document (null = theme font). */
  font: string | null
  /** Heading font (null = body font). */
  headingFont: string | null
  lineNumbers: boolean
  /** BCP 47 language of the text (spell check, hyphenation, PDF). */
  language: string
  /** "Bearbeitung einschränken": what people may do. Client-side, like Word without password. */
  restrict: Restriction
}

export const DEFAULT_FOOTER = 'Seite {page} von {pages}'

export const MARGIN_PRESETS: Record<MarginPreset, Margins> = {
  normal: { top: 2.54, right: 2.54, bottom: 2.54, left: 2.54 },
  narrow: { top: 1.27, right: 1.27, bottom: 1.27, left: 1.27 },
  moderate: { top: 2.54, right: 1.91, bottom: 2.54, left: 1.91 },
  wide: { top: 2.54, right: 5.08, bottom: 2.54, left: 5.08 },
}

/** Paper sizes in mm (portrait). */
export const PAPER_MM: Record<PaperSize, { w: number; h: number }> = {
  A4: { w: 210, h: 297 },
  A5: { w: 148, h: 210 },
  Letter: { w: 215.9, h: 279.4 },
  Legal: { w: 215.9, h: 355.6 },
}

export const DEFAULT_PAGE: PageSetup = { size: 'A4', orientation: 'portrait', margins: MARGIN_PRESETS.normal, columns: 1, columnGap: 1.25 }

export const LANGUAGES: Record<string, string> = {
  'de-DE': 'Deutsch (Deutschland)',
  'de-AT': 'Deutsch (Österreich)',
  'de-CH': 'Deutsch (Schweiz)',
  'en-US': 'Englisch (USA)',
  'en-GB': 'Englisch (Vereinigtes Königreich)',
  'fr-FR': 'Französisch',
  'es-ES': 'Spanisch',
  'it-IT': 'Italienisch',
  'nl-NL': 'Niederländisch',
  'pl-PL': 'Polnisch',
}

function num(v: unknown, d: number): number {
  const n = Number(v)
  return Number.isFinite(n) ? n : d
}

export function normalizePage(v: unknown): PageSetup {
  const p = (v && typeof v === 'object' ? v : {}) as Partial<PageSetup>
  const m = (p.margins ?? {}) as Partial<Margins>
  const size = (['A4', 'A5', 'Letter', 'Legal'] as const).includes(p.size as PaperSize) ? (p.size as PaperSize) : 'A4'
  return {
    size,
    orientation: p.orientation === 'landscape' ? 'landscape' : 'portrait',
    margins: {
      top: Math.max(0, num(m.top, 2.54)),
      right: Math.max(0, num(m.right, 2.54)),
      bottom: Math.max(0, num(m.bottom, 2.54)),
      left: Math.max(0, num(m.left, 2.54)),
    },
    columns: Math.max(1, Math.min(3, Math.round(num(p.columns, 1)))),
    columnGap: Math.max(0.2, num(p.columnGap, 1.25)),
  }
}

export function getSettings(doc: Y.Doc): DocSettings {
  const m = doc.getMap<unknown>(SETTINGS_KEY)
  const s = (k: string, d: string) => (typeof m.get(k) === 'string' ? (m.get(k) as string) : d)
  const align = (k: string, d: HFAlign): HFAlign => (['left', 'center', 'right'].includes(String(m.get(k))) ? (m.get(k) as HFAlign) : d)
  const restrict = String(m.get('restrict') ?? 'none')
  return {
    header: s('header', ''),
    footer: s('footer', DEFAULT_FOOTER),
    title: s('title', ''),
    headerAlign: align('headerAlign', 'center'),
    footerAlign: align('footerAlign', 'center'),
    firstPageDifferent: !!m.get('firstPageDifferent'),
    headerFirst: s('headerFirst', ''),
    footerFirst: s('footerFirst', ''),
    page: normalizePage(m.get('page')),
    pageColor: (m.get('pageColor') as string) || null,
    watermark: (m.get('watermark') as Watermark) || null,
    pageBorder: (m.get('pageBorder') as PageBorder) || null,
    theme: s('theme', 'standard'),
    font: (m.get('font') as string) || null,
    headingFont: (m.get('headingFont') as string) || null,
    lineNumbers: !!m.get('lineNumbers'),
    language: s('language', 'de-DE'),
    restrict: (['none', 'comment', 'suggest', 'view'].includes(restrict) ? restrict : 'none') as Restriction,
  }
}

export function setSetting<K extends keyof DocSettings>(doc: Y.Doc, key: K, value: DocSettings[K] | string, origin: unknown = null) {
  doc.transact(() => {
    const m = doc.getMap<unknown>(SETTINGS_KEY)
    if (value == null) m.delete(key)
    else m.set(key, value)
  }, origin)
}

export function setSettings(doc: Y.Doc, patch: Partial<DocSettings>, origin: unknown = null) {
  doc.transact(() => {
    const m = doc.getMap<unknown>(SETTINGS_KEY)
    for (const [k, v] of Object.entries(patch)) {
      if (v == null) m.delete(k)
      else m.set(k, v)
    }
  }, origin)
}

// ---------------------------------------------------------------------------
// Page geometry in CSS px (96 dpi)

export const PX_PER_CM = 96 / 2.54

export interface PageGeometry {
  pageW: number
  pageH: number
  margin: { top: number; right: number; bottom: number; left: number }
  gap: number
  columns: number
  colGap: number
}

export function pageGeometry(p: PageSetup): PageGeometry {
  const mm = PAPER_MM[p.size]
  let w = Math.round((mm.w / 10) * PX_PER_CM)
  let h = Math.round((mm.h / 10) * PX_PER_CM)
  if (p.orientation === 'landscape') [w, h] = [h, w]
  const cm = (v: number) => Math.round(v * PX_PER_CM)
  const margin = { top: cm(p.margins.top), right: cm(p.margins.right), bottom: cm(p.margins.bottom), left: cm(p.margins.left) }
  // Keep at least 2 cm of text area.
  const minText = cm(2)
  if (w - margin.left - margin.right < minText) margin.left = margin.right = Math.max(0, Math.floor((w - minText) / 2))
  if (h - margin.top - margin.bottom < minText) margin.top = margin.bottom = Math.max(0, Math.floor((h - minText) / 2))
  return { pageW: w, pageH: h, margin, gap: 24, columns: p.columns, colGap: cm(p.columnGap) }
}

/** The preset name for margins, or 'custom'. */
export function marginPreset(m: Margins): MarginPreset | 'custom' {
  for (const [k, v] of Object.entries(MARGIN_PRESETS)) {
    if (Math.abs(v.top - m.top) < 0.01 && Math.abs(v.right - m.right) < 0.01 && Math.abs(v.bottom - m.bottom) < 0.01 && Math.abs(v.left - m.left) < 0.01) return k as MarginPreset
  }
  return 'custom'
}

// ---------------------------------------------------------------------------
// Design themes (style sets, Word "Entwurf > Designs")

export interface Theme {
  id: string
  label: string
  /** CSS font stack for the body in the editor. */
  body: string
  /** CSS font stack for headings. */
  heading: string
  /** Font name for docx and Typst (bundled: Geist). */
  exportBody: string
  exportHeading: string
  headingColor: string
  accent: string
  /** Heading weight. */
  weight: number
  /** Multiplier for spacing between blocks. */
  spacing: number
  /** Headings in capitals with letter spacing. */
  caps: boolean
}

export const THEMES: Theme[] = [
  { id: 'standard', label: 'Standard', body: "'Geist Variable', Geist, sans-serif", heading: "'Geist Variable', Geist, sans-serif", exportBody: 'Geist', exportHeading: 'Geist', headingColor: '#09090b', accent: '#2563eb', weight: 600, spacing: 1, caps: false },
  { id: 'modern', label: 'Modern', body: "'Geist Variable', Geist, sans-serif", heading: "'Geist Variable', Geist, sans-serif", exportBody: 'Geist', exportHeading: 'Geist', headingColor: '#1d4ed8', accent: '#1d4ed8', weight: 650, spacing: 1, caps: false },
  { id: 'klassisch', label: 'Klassisch', body: "Georgia, 'Times New Roman', serif", heading: "Georgia, 'Times New Roman', serif", exportBody: 'Georgia', exportHeading: 'Georgia', headingColor: '#1c1917', accent: '#7c2d12', weight: 600, spacing: 1.1, caps: false },
  { id: 'elegant', label: 'Elegant', body: "'Geist Variable', Geist, sans-serif", heading: "'Geist Variable', Geist, sans-serif", exportBody: 'Geist', exportHeading: 'Geist', headingColor: '#52525b', accent: '#52525b', weight: 400, spacing: 1.2, caps: true },
  { id: 'kompakt', label: 'Kompakt', body: "'Geist Variable', Geist, sans-serif", heading: "'Geist Variable', Geist, sans-serif", exportBody: 'Geist', exportHeading: 'Geist', headingColor: '#09090b', accent: '#0f766e', weight: 600, spacing: 0.6, caps: false },
]

export function getTheme(id: string): Theme {
  return THEMES.find((t) => t.id === id) ?? THEMES[0]
}

// ---------------------------------------------------------------------------
// Sources for citations (map "docSources")

export const SOURCES_KEY = 'docSources'

export interface Source {
  id: string
  author: string
  title: string
  year: string
  publisher?: string
  url?: string
}

export function listSources(doc: Y.Doc): Source[] {
  const out: Source[] = []
  doc.getMap<Source>(SOURCES_KEY).forEach((s) => out.push(s))
  return out.sort((a, b) => a.author.localeCompare(b.author, 'de') || a.year.localeCompare(b.year))
}

export function addSource(doc: Y.Doc, s: Omit<Source, 'id'> & { id?: string }, origin: unknown = null): string {
  const id = s.id ?? 'q' + Math.random().toString(36).slice(2, 9)
  doc.transact(() => doc.getMap<Source>(SOURCES_KEY).set(id, { id, author: s.author, title: s.title, year: String(s.year ?? ''), ...(s.publisher ? { publisher: s.publisher } : {}), ...(s.url ? { url: s.url } : {}) }), origin)
  return id
}

/** "(Müller 2020)", APA-like short form. */
export function citationLabel(s: Source | undefined, page?: string): string {
  if (!s) return '(Quelle fehlt)'
  const last = s.author.split(/[,;&]| und /)[0].trim().split(/\s+/).pop() ?? s.author
  const more = /[;&]| und /.test(s.author) ? ' u. a.' : ''
  return `(${last}${more} ${s.year}${page ? `, S. ${page}` : ''})`
}

/** One bibliography line, APA-like. */
export function bibliographyLine(s: Source): string {
  return `${s.author} (${s.year}). ${s.title}.${s.publisher ? ' ' + s.publisher + '.' : ''}${s.url ? ' ' + s.url : ''}`
}
