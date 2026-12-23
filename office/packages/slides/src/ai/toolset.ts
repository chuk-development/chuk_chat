import { checkChart } from '../editor/commands2'
import { safeImageSrc, safeLinkUrl } from '../security/url'
import { sanitizeSvgDataUrl } from '../security/svg'
import { addCommentThread } from '../model/comments'
import { AiOrigin, SlidesModel } from '../model/deck'
import { TABLE_STYLES, applyDesignIdea, designIdeas } from '../model/design'
import { LAYOUTS, layoutById } from '../model/layouts'
import { paragraphsToPlain, textToParagraphs } from '../model/richtext'
import { CHART_KINDS, type Paragraph, type ShapeKind, type SlideElement, type SlideTransition, TRANSITION_TYPES } from '../model/schema'
import { THEMES, themeById } from '../model/themes'
import { ICON_NAMES } from '../render/icons'
import type { OfficeToolset, ToolDef, ToolResult } from '../types'
import { type MeasureText, checkSlide, estimateTextHeight } from './check'

/*
 * AI toolset for Slides (contract: office/ARCHITECTURE.md). Slides are
 * numbered from 1 for the model; elements keep their stable ids. Each
 * changing call is one Yjs transaction with origin AiOrigin
 * ({ kind: 'ai', toolCall }), so one undo removes one AI step.
 */

export interface SlidesToolsetOptions {
  /** Render slide (by id) to a PNG data URL. Browser only. */
  render?: (slideId: string) => Promise<string>
  /** Exact text height (DOM). Falls back to an estimate. */
  measure?: MeasureText
  /** Called after each changing tool (e.g. to show the slide). */
  onChange?: (slideId: string | undefined) => void
  /** Called before each changing tool (e.g. to close the undo capture). */
  onBeforeChange?: () => void
  /** Author of AI comments. */
  aiUser?: { id: string; name: string; color: string }
}

const SHAPES: ShapeKind[] = ['rect', 'roundRect', 'ellipse', 'triangle', 'line', 'arrow', 'star', 'callout']
const STYLE_KEYS = [
  'x', 'y', 'w', 'h', 'rot', 'fill', 'stroke', 'strokeWidth', 'dash', 'opacity', 'fontSize', 'fontFamily', 'color', 'bold', 'valign', 'autofit',
  'padding', 'shape', 'src', 'fit', 'icon', 'link', 'flipH', 'flipV', 'name', 'headerRow', 'headerFill', 'lineHeight',
] as const

const num = { type: 'number' }
const str = { type: 'string' }
const props = {
  type: 'object',
  description:
    'Style and geometry: x, y, w, h, rot (pt; slide is 960x540 or 720x540), fill, stroke (hex or $accent/$text/$muted/$background, "none"), strokeWidth, fontSize, fontFamily, color, bold, valign (top|middle|bottom), autofit (none|shrink|resize), shape, src, icon, link, anim ({type: appear|fade, order}).',
}

export const SLIDE_TOOLS: ToolDef[] = [
  { name: 'slide_list', description: 'List all slides with number, id, layout, title and element count.', parameters: { type: 'object', properties: {} } },
  {
    name: 'slide_read',
    description: 'Read one slide: every element with id, type, x, y, w, h and text, plus notes.',
    parameters: { type: 'object', properties: { slide: { ...num, description: 'Slide number, 1-based' } }, required: ['slide'] },
  },
  {
    name: 'slide_add',
    description: `Add a slide with a layout (${LAYOUTS.map((l) => l.id).join(', ')}). Optional title and body text (lines starting with "- " are bullets).`,
    parameters: { type: 'object', properties: { layout: str, index: { ...num, description: 'Position, 1-based; default: end' }, title: str, subtitle: str, body: str, body2: str }, required: ['layout'] },
  },
  { name: 'slide_delete', description: 'Delete a slide.', parameters: { type: 'object', properties: { slide: num }, required: ['slide'] } },
  { name: 'slide_move', description: 'Move a slide to a new position (both 1-based).', parameters: { type: 'object', properties: { slide: num, to: num }, required: ['slide', 'to'] } },
  {
    name: 'slide_set_element',
    description: 'Change an element: text (plain, "\\n" = new paragraph, "- " = bullet), table cells, chart data, style and geometry.',
    parameters: { type: 'object', properties: { id: str, text: str, cells: { type: 'array', items: { type: 'array', items: str } }, chart: { type: 'object' }, props }, required: ['id'] },
  },
  {
    name: 'slide_add_element',
    description: `Add an element to a slide. type: text, shape (${SHAPES.join('|')}), image (src = data URL or https URL), table (cells), chart (chart = {kind: bar|line|pie, labels, series:[{name, values}]}), icon (lucide name, e.g. ${ICON_NAMES.slice(0, 8).join(', ')}).`,
    parameters: {
      type: 'object',
      properties: { slide: num, type: { type: 'string', enum: ['text', 'shape', 'image', 'table', 'chart', 'icon'] }, x: num, y: num, w: num, h: num, text: str, shape: str, src: str, icon: str, cells: { type: 'array', items: { type: 'array', items: str } }, chart: { type: 'object' }, props },
      required: ['slide', 'type'],
    },
  },
  { name: 'slide_delete_element', description: 'Delete an element by id.', parameters: { type: 'object', properties: { id: str }, required: ['id'] } },
  { name: 'slide_set_notes', description: 'Set the speaker notes of a slide (plain text).', parameters: { type: 'object', properties: { slide: num, notes: str }, required: ['slide', 'notes'] } },
  {
    name: 'slide_apply_theme',
    description: `Apply a design to the whole deck: ${THEMES.map((t) => t.id).join(', ')}. Or give a custom one with colors and fonts.`,
    parameters: {
      type: 'object',
      properties: { theme: str, background: str, text: str, accent: str, muted: str, headingFont: str, bodyFont: str },
    },
  },
  { name: 'slide_render', description: 'Render a slide to a PNG image to look at it.', parameters: { type: 'object', properties: { slide: num }, required: ['slide'] }, readOnly: true },
  {
    name: 'slide_check',
    description: 'Check slides for overflowing text, overlaps, elements outside the slide, low contrast and empty placeholders. Without slide: all slides.',
    parameters: { type: 'object', properties: { slide: num } },
    readOnly: true,
  },
  {
    name: 'slide_generate_from_outline',
    description:
      'Create several slides at once from an outline. Each item: title, and optionally subtitle, bullets (list of strings), right (second column bullets), notes, chart {kind, labels, series}, table (rows of strings), section (true = section header slide). The layout is chosen from the content unless "layout" is given.',
    parameters: {
      type: 'object',
      properties: {
        slides: {
          type: 'array',
          items: {
            type: 'object',
            properties: {
              title: str,
              subtitle: str,
              bullets: { type: 'array', items: str },
              right: { type: 'array', items: str },
              notes: str,
              layout: str,
              section: { type: 'boolean' },
              chart: { type: 'object' },
              table: { type: 'array', items: { type: 'array', items: str } },
            },
            required: ['title'],
          },
        },
        index: { ...num, description: 'Insert before this slide number; default: end' },
      },
      required: ['slides'],
    },
  },
  {
    name: 'slide_designer',
    description: 'Design ideas for a slide (layout suggestions made from its content). Without idea: list them. With idea (id or number): apply it; text and pictures stay.',
    parameters: { type: 'object', properties: { slide: num, idea: { type: ['string', 'number'] } }, required: ['slide'] },
  },
  {
    name: 'slide_add_chart',
    description: `Add a chart. kind: ${CHART_KINDS.join(', ')} (bar = columns, barH = horizontal bars, scatter: labels are x numbers). series: [{name, values}].`,
    parameters: {
      type: 'object',
      properties: { slide: num, kind: { type: 'string', enum: CHART_KINDS }, labels: { type: 'array', items: str }, series: { type: 'array', items: { type: 'object' } }, title: str, x: num, y: num, w: num, h: num },
      required: ['slide', 'kind', 'labels', 'series'],
    },
  },
  {
    name: 'slide_add_table',
    description: `Add a table from rows of cell texts (first row = header). style: ${TABLE_STYLES.map((t) => t.id).join(', ')}. merges: [{r, c, rs, cs}] (0-based).`,
    parameters: {
      type: 'object',
      properties: { slide: num, cells: { type: 'array', items: { type: 'array', items: str } }, style: str, header: { type: 'boolean' }, merges: { type: 'array', items: { type: 'object' } }, x: num, y: num, w: num, h: num },
      required: ['slide', 'cells'],
    },
  },
  {
    name: 'slide_set_transition',
    description: `Set the transition of a slide (or all = true): ${TRANSITION_TYPES.join(', ')} (morph moves elements that are on both slides, e.g. after duplicating). duration in seconds, dir: left|right|top|bottom, after = advance by itself after seconds.`,
    parameters: { type: 'object', properties: { slide: num, all: { type: 'boolean' }, type: { type: 'string', enum: TRANSITION_TYPES }, duration: num, dir: str, after: num }, required: ['type'] },
  },
  {
    name: 'slide_add_comment',
    description: 'Add a comment to a slide or to one element of it (elementId). Use @Name to mention someone.',
    parameters: { type: 'object', properties: { slide: num, elementId: str, text: str }, required: ['slide', 'text'] },
  },
]

function q(s: string, max = 160): string {
  const one = s.replace(/\n/g, ' / ')
  return JSON.stringify(one.length > max ? `${one.slice(0, max)} …` : one)
}

function r(n: number): number {
  return Math.round(n * 10) / 10
}

export function describeElement(e: SlideElement): string {
  const kind = e.type === 'shape' ? `shape(${e.shape})` : e.type === 'chart' ? `chart(${e.chart?.kind})` : e.type === 'table' ? `table(${e.rows}x${e.cols})` : e.type === 'icon' ? `icon(${e.icon})` : e.type
  const parts = [`${e.id} ${kind} x=${r(e.x)} y=${r(e.y)} w=${r(e.w)} h=${r(e.h)}`]
  if (e.rot) parts.push(`rot=${r(e.rot)}`)
  if (e.placeholder) parts.push(`placeholder=${e.placeholder}`)
  if (e.group) parts.push(`group=${e.group}`)
  if (e.fill) parts.push(`fill=${e.fill}`)
  if (e.fontSize) parts.push(`size=${e.fontSize}`)
  if (e.anim) parts.push(`anim=${e.anim.type}#${e.anim.order}${e.anim.start && e.anim.start !== 'onClick' ? `/${e.anim.start}` : ''}`)
  if (e.crop) parts.push(`crop=${['l', 't', 'r', 'b'].map((k) => Math.round((e.crop as unknown as Record<string, number>)[k] * 100)).join('/')}%`)
  if (e.filter) parts.push(`filter=${JSON.stringify(e.filter)}`)
  if (e.merges?.length) parts.push(`merges=${JSON.stringify(e.merges)}`)
  if (e.tableStyle) parts.push(`style=${e.tableStyle}`)
  if (e.deco) parts.push('deco')
  if (e.link) parts.push(`link=${e.link}`)
  const text = paragraphsToPlain(e.paragraphs ?? (e.paragraphs === undefined ? undefined : []))
  if (e.paragraphs && e.paragraphs.some((p) => p.list)) {
    const lines = e.paragraphs.map((p) => `${p.list === 'bullet' ? '- ' : p.list === 'ordered' ? '1. ' : ''}${p.runs.map((x) => x.text).join('')}`)
    parts.push(q(lines.join('\n')))
  } else if (text) parts.push(q(text))
  if (e.type === 'image') parts.push(e.src ? `src=${e.src.startsWith('data:') ? `data(${Math.round(e.src.length / 1024)} KB)` : e.src}` : 'src=(leer)')
  if (e.cells) parts.push(q(e.cells.map((row) => row.join(' | ')).join('\n'), 300))
  if (e.chart) parts.push(`labels=${JSON.stringify(e.chart.labels)} series=${JSON.stringify(e.chart.series)}`)
  return parts.join(' ')
}

export function createSlidesToolset(model: SlidesModel, opts: SlidesToolsetOptions = {}): OfficeToolset {
  let calls = 0
  const measure = opts.measure ?? estimateTextHeight

  const slideIdOf = (n: unknown): string => {
    const ids = model.slideIds()
    const i = Number(n)
    if (!Number.isInteger(i) || i < 1 || i > ids.length) throw new Error(`Folie ${String(n)} gibt es nicht (1 bis ${ids.length})`)
    return ids[i - 1]
  }

  const readSlide = (id: string): string => {
    const s = model.slide(id)!
    const sec = model.sections().find((x) => x.start === s.id)
    const lines = [
      `${sec ? `Abschnitt "${sec.name}"\n` : ''}Folie ${s.index + 1} [${s.id}] Layout ${s.layout}${s.hidden ? ' (ausgeblendet)' : ''}${s.transition ? ` Übergang ${s.transition.type}` : ''}${s.advance?.after ? ` nach ${s.advance.after / 1000} s` : ''}${s.background?.color ? ` Hintergrund ${s.background.color}` : ''}`,
    ]
    for (const e of s.elements) lines.push(`  ${describeElement(e)}`)
    if (!s.elements.length) lines.push('  (keine Elemente)')
    if (s.notes) lines.push(`  Notizen: ${q(s.notes, 400)}`)
    return lines.join('\n')
  }

  const readView = (o: { range?: string; slide?: number } = {}): string => {
    const size = model.size
    const ids = model.slideIds()
    let pick = ids
    if (o.slide) pick = [slideIdOf(o.slide)]
    else if (o.range) {
      const m = /^(\d+)(?:\s*-\s*(\d+))?$/.exec(o.range.trim())
      if (m) pick = ids.slice(Number(m[1]) - 1, Number(m[2] ?? m[1]))
    }
    const head = `Präsentation: ${ids.length} Folien, ${size.w}x${size.h} pt (${size.ratio}), Design ${model.theme.id}`
    return [head, ...pick.map(readSlide)].join('\n')
  }

  /** Context of the call that runs now (agent loop: run id and call id). */
  let callCtx: { runId: string; toolCallId: string } | undefined

  /** Run a change as one AI transaction. */
  const change = (fn: () => string, slideOf?: () => string | undefined): ToolResult => {
    const origin = callCtx ? new AiOrigin(callCtx.toolCallId, callCtx.runId) : new AiOrigin(`slides-${++calls}`)
    opts.onBeforeChange?.()
    const out = model.transact(fn, origin)
    opts.onChange?.(slideOf?.())
    return { ok: true, result: out }
  }

  const elementPatch = (a: Record<string, unknown>): Partial<SlideElement> => {
    const p: Record<string, unknown> = {}
    const src = { ...a, ...((a.props as Record<string, unknown>) ?? {}) }
    for (const k of STYLE_KEYS) if (src[k] !== undefined) p[k] = src[k] === 'none' && (k === 'fill' || k === 'stroke') ? null : src[k]
    if (src.anim !== undefined) p.anim = src.anim
    for (const k of ['x', 'y', 'w', 'h', 'rot', 'fontSize', 'strokeWidth']) if (p[k] !== undefined) p[k] = Number(p[k])
    if (p.shape !== undefined && !SHAPES.includes(p.shape as ShapeKind)) throw new Error(`Unbekannte Form: ${String(p.shape)} (${SHAPES.join(', ')})`)
    // Model output passes the same checks as files (SEC-12): links and image sources.
    if (p.link !== undefined && p.link !== null && p.link !== '') {
      const link = safeLinkUrl(String(p.link))
      if (!link) throw new Error('link: nur http, https, mailto oder tel erlaubt')
      p.link = link
    }
    if (p.src !== undefined && p.src !== '') {
      const clean = safeImageSrc(String(p.src), { svg: (u) => sanitizeSvgDataUrl(u) })
      if (!clean) throw new Error('src: nur Blob-Ref, https-URL oder Bild-Daten (PNG, JPEG, GIF, WebP, SVG) erlaubt')
      p.src = clean
    }
    return p as Partial<SlideElement>
  }

  const tableFromCells = (cells: unknown): Partial<SlideElement> => {
    if (!Array.isArray(cells) || !cells.length) throw new Error('cells muss eine Liste von Zeilen sein')
    const rows = (cells as unknown[][]).map((row) => (Array.isArray(row) ? row.map((c) => String(c ?? '')) : [String(row)]))
    const cols = Math.max(...rows.map((row) => row.length))
    return { rows: rows.length, cols, cells: rows.map((row) => [...row, ...Array(cols - row.length).fill('')]) }
  }

  const exec = async (name: string, a: Record<string, unknown>): Promise<ToolResult> => {
    switch (name) {
      case 'slide_list': {
        const lines = model.slideIds().map((id, i) => {
          const s = model.slide(id)!
          const title = s.elements.find((e) => e.placeholder === 'title') ?? s.elements.find((e) => e.type === 'text')
          return `${i + 1}. [${id}] ${s.layout}${s.hidden ? ' (ausgeblendet)' : ''} ${q(paragraphsToPlain(title?.paragraphs) || '(ohne Titel)', 80)} ${s.elements.length} Elemente`
        })
        return { ok: true, result: lines.join('\n') || '(keine Folien)' }
      }
      case 'slide_read':
        return { ok: true, result: readSlide(slideIdOf(a.slide)) }
      case 'slide_add': {
        const layout = layoutById(String(a.layout ?? ''))
        if (!layout) throw new Error(`Unbekanntes Layout: ${String(a.layout)}. Erlaubt: ${LAYOUTS.map((l) => l.id).join(', ')}`)
        const texts: Record<string, Paragraph[]> = {}
        for (const role of ['title', 'subtitle', 'body', 'body2', 'caption'] as const) {
          const t = a[role]
          if (typeof t === 'string' && t) texts[role] = role === 'body' || role === 'body2' ? bodyParagraphs(t) : textToParagraphs(t)
        }
        let id = ''
        const res = change(
          () => {
            id = model.addSlide(layout.id, a.index !== undefined ? Number(a.index) - 1 : undefined, texts)
            return `Folie ${model.slideIndex(id) + 1} angelegt [${id}].\n${readSlide(id)}`
          },
          () => id,
        )
        return res
      }
      case 'slide_delete': {
        const id = slideIdOf(a.slide)
        if (model.slideCount() <= 1) throw new Error('Die letzte Folie kann nicht gelöscht werden')
        return change(() => {
          model.deleteSlides([id])
          return `Folie ${String(a.slide)} gelöscht. Jetzt ${model.slideCount()} Folien.`
        })
      }
      case 'slide_move': {
        const id = slideIdOf(a.slide)
        const to = Math.max(1, Math.min(model.slideCount(), Number(a.to)))
        return change(
          () => {
            model.moveSlides([id], to - 1)
            return `Folie ${String(a.slide)} ist jetzt Folie ${model.slideIndex(id) + 1}.`
          },
          () => id,
        )
      }
      case 'slide_set_element': {
        const id = String(a.id ?? '')
        const sid = model.slideOfElement(id)
        if (!sid) throw new Error(`Element ${id} gibt es nicht`)
        const el = model.element(sid, id)!
        const patch = elementPatch(a)
        if (a.cells !== undefined) {
          if (el.type !== 'table') throw new Error(`${id} ist keine Tabelle`)
          Object.assign(patch, tableFromCells(a.cells))
        }
        if (a.chart !== undefined) {
          if (el.type !== 'chart') throw new Error(`${id} ist kein Diagramm`)
          patch.chart = checkChart(a.chart)
        }
        if (a.text !== undefined && el.type !== 'text' && el.type !== 'shape') throw new Error(`${id} (${el.type}) hat keinen Text`)
        return change(
          () => {
            if (Object.keys(patch).length) model.updateElement(sid, id, patch)
            if (a.text !== undefined) model.setText(sid, id, keepListStyle(String(a.text), el))
            return `Geändert: ${describeElement(model.element(sid, id)!)}`
          },
          () => sid,
        )
      }
      case 'slide_add_element': {
        const sid = slideIdOf(a.slide)
        const type = String(a.type) as SlideElement['type']
        const size = model.size
        const base: Omit<SlideElement, 'id' | 'z'> = { type, x: 0, y: 0, w: 300, h: 100, rot: 0 }
        if (type === 'text') Object.assign(base, { w: 400, h: 80, fontSize: 20, autofit: 'shrink' })
        else if (type === 'shape') Object.assign(base, { shape: 'rect', w: 200, h: 120, fill: '$accent' })
        else if (type === 'image') {
          const clean = a.src ? safeImageSrc(String(a.src), { svg: (u) => sanitizeSvgDataUrl(u) }) : ''
          if (clean === null) throw new Error('src: nur Blob-Ref, https-URL oder Bild-Daten (PNG, JPEG, GIF, WebP, SVG) erlaubt')
          Object.assign(base, { w: 400, h: 300, fit: 'cover', src: clean })
        }
        else if (type === 'table') Object.assign(base, { w: 600, h: 160, fontSize: 16, headerRow: true, ...tableFromCells(a.cells ?? [['', ''], ['', '']]) })
        else if (type === 'chart') Object.assign(base, { w: 480, h: 300, chart: checkChart(a.chart ?? { kind: 'bar', labels: ['A', 'B', 'C'], series: [{ name: 'Werte', values: [1, 2, 3] }] }) })
        else if (type === 'icon') {
          const icon = String(a.icon ?? 'star')
          if (!ICON_NAMES.includes(icon)) throw new Error(`Unbekanntes Symbol: ${icon}. Erlaubt: ${ICON_NAMES.join(', ')}`)
          Object.assign(base, { w: 64, h: 64, icon, color: '$accent' })
        } else throw new Error(`Unbekannter Typ: ${type}`)
        const patch = elementPatch(a)
        if (type === 'shape' && patch.shape === 'line') Object.assign(base, { h: 0, fill: undefined, stroke: '$text', strokeWidth: 2 })
        Object.assign(base, patch)
        if (a.x === undefined && (a.props as Record<string, unknown> | undefined)?.x === undefined) base.x = Math.round((size.w - base.w) / 2)
        if (a.y === undefined && (a.props as Record<string, unknown> | undefined)?.y === undefined) base.y = Math.round((size.h - base.h) / 2)
        if (a.text !== undefined && (type === 'text' || type === 'shape')) base.paragraphs = bodyParagraphs(String(a.text))
        let id = ''
        return change(
          () => {
            id = model.addElement(sid, base)
            return `Hinzugefügt: ${describeElement(model.element(sid, id)!)}`
          },
          () => sid,
        )
      }
      case 'slide_delete_element': {
        const id = String(a.id ?? '')
        const sid = model.slideOfElement(id)
        if (!sid) throw new Error(`Element ${id} gibt es nicht`)
        return change(
          () => {
            model.deleteElements(sid, [id])
            return `Element ${id} gelöscht.`
          },
          () => sid,
        )
      }
      case 'slide_set_notes': {
        const sid = slideIdOf(a.slide)
        return change(
          () => {
            model.setNotes(sid, String(a.notes ?? ''))
            return `Notizen von Folie ${String(a.slide)} gesetzt (${String(a.notes ?? '').length} Zeichen).`
          },
          () => sid,
        )
      }
      case 'slide_apply_theme': {
        const base = a.theme ? themeById(String(a.theme)) : model.theme
        if (!base) throw new Error(`Unbekanntes Design: ${String(a.theme)}. Erlaubt: ${THEMES.map((t) => t.id).join(', ')}`)
        const custom = ['background', 'text', 'accent', 'muted', 'headingFont', 'bodyFont'].some((k) => a[k] !== undefined)
        const theme = { ...base, ...(custom ? { id: 'eigen', name: 'Eigenes Design' } : {}) }
        for (const k of ['background', 'text', 'accent', 'muted', 'headingFont', 'bodyFont'] as const) if (typeof a[k] === 'string') theme[k] = a[k] as string
        return change(() => {
          model.applyTheme(theme)
          return `Design ${theme.id} angewendet: Hintergrund ${theme.background}, Text ${theme.text}, Akzent ${theme.accent}, Schrift ${theme.headingFont}/${theme.bodyFont}.`
        })
      }
      case 'slide_render': {
        const sid = slideIdOf(a.slide)
        if (!opts.render) return { ok: false, result: 'Rendern ist hier nicht verfügbar (kein Browser).' }
        const image = await opts.render(sid)
        return { ok: true, result: `Folie ${String(a.slide)} gerendert.`, image }
      }
      case 'slide_generate_from_outline': {
        const items = a.slides as Record<string, unknown>[]
        if (!Array.isArray(items) || !items.length) throw new Error('slides muss eine Liste mit mindestens einer Folie sein')
        const at = a.index !== undefined ? Number(a.index) - 1 : undefined
        const made: string[] = []
        return change(
          () => {
            items.forEach((it, k) => {
              const bullets = Array.isArray(it.bullets) ? (it.bullets as unknown[]).map(String) : typeof it.body === 'string' ? String(it.body).split('\n') : []
              const right = Array.isArray(it.right) ? (it.right as unknown[]).map(String) : []
              const hasVisual = Boolean(it.chart || it.table)
              let layout = typeof it.layout === 'string' && layoutById(it.layout) ? layoutById(it.layout)!.id : ''
              if (!layout) layout = it.section ? 'abschnitt' : k === 0 && at === undefined && !bullets.length && !hasVisual && model.slideCount() <= 1 ? 'titel' : hasVisual ? 'nur-titel' : right.length ? 'zwei-spalten' : bullets.length ? 'titel-inhalt' : it.subtitle ? 'titel' : 'nur-titel'
              const texts: Record<string, Paragraph[]> = { title: textToParagraphs(String(it.title ?? '')) }
              if (typeof it.subtitle === 'string' && it.subtitle) texts.subtitle = textToParagraphs(it.subtitle)
              if (bullets.length) texts.body = bullets.map((b) => ({ runs: [{ text: b.replace(/^[-•]\s*/, '') }], list: 'bullet' as const }))
              if (right.length) texts.body2 = right.map((b) => ({ runs: [{ text: b.replace(/^[-•]\s*/, '') }], list: 'bullet' as const }))
              const id = model.addSlide(layout, at !== undefined ? at + k : undefined, texts)
              if (typeof it.notes === 'string') model.setNotes(id, it.notes)
              const size = model.size
              if (it.chart) model.addElement(id, { type: 'chart', x: 64, y: 136, w: size.w - 128, h: size.h - 176, rot: 0, chart: checkChart(it.chart) })
              else if (Array.isArray(it.table)) model.addElement(id, { type: 'table', x: 64, y: 140, w: size.w - 128, h: Math.min(size.h - 180, 40 * (it.table as unknown[]).length), rot: 0, fontSize: 16, headerRow: true, ...tableFromCells(it.table) })
              made.push(id)
            })
            return `${made.length} Folien angelegt: ${made.map((id) => `${model.slideIndex(id) + 1} [${id}]`).join(', ')}.\n${made.map(readSlide).join('\n')}`
          },
          () => made[made.length - 1],
        )
      }
      case 'slide_designer': {
        const sid = slideIdOf(a.slide)
        const slide = model.slide(sid)!
        const ideas = designIdeas(slide, model.size, model.theme)
        if (a.idea === undefined || a.idea === null || a.idea === '') {
          return { ok: true, result: `Designideen für Folie ${String(a.slide)}:\n${ideas.map((x, i) => `${i + 1}. ${x.id}: ${x.name}`).join('\n')}\nAnwenden mit idea = Nummer oder id.` }
        }
        const idea = typeof a.idea === 'number' || /^\d+$/.test(String(a.idea)) ? ideas[Number(a.idea) - 1] : ideas.find((x) => x.id === a.idea)
        if (!idea) throw new Error(`Diese Designidee gibt es nicht. Möglich: ${ideas.map((x, i) => `${i + 1} (${x.id})`).join(', ')}`)
        return change(
          () => {
            applyDesignIdea(model, sid, idea)
            return `Designidee "${idea.name}" auf Folie ${String(a.slide)} angewendet.\n${readSlide(sid)}`
          },
          () => sid,
        )
      }
      case 'slide_add_chart': {
        const sid = slideIdOf(a.slide)
        const chart = checkChart({ kind: a.kind, labels: a.labels, series: a.series, ...(a.title ? { title: a.title } : {}) })
        const size = model.size
        const w = Number(a.w ?? 560)
        const h = Number(a.h ?? 320)
        let id = ''
        return change(
          () => {
            id = model.addElement(sid, { type: 'chart', x: Number(a.x ?? Math.round((size.w - w) / 2)), y: Number(a.y ?? Math.round((size.h - h) / 2 + 30)), w, h, rot: 0, chart })
            return `Diagramm hinzugefügt: ${describeElement(model.element(sid, id)!)}`
          },
          () => sid,
        )
      }
      case 'slide_add_table': {
        const sid = slideIdOf(a.slide)
        const t = tableFromCells(a.cells)
        if (a.style !== undefined && !TABLE_STYLES.some((x) => x.id === a.style)) throw new Error(`Unbekanntes Tabellenformat: ${String(a.style)} (${TABLE_STYLES.map((x) => x.id).join(', ')})`)
        const size = model.size
        const w = Number(a.w ?? Math.min(size.w - 128, (t.cols ?? 1) * 180))
        const h = Number(a.h ?? Math.min(size.h - 160, (t.rows ?? 1) * 40))
        let id = ''
        return change(
          () => {
            id = model.addElement(sid, {
              type: 'table',
              x: Number(a.x ?? Math.round((size.w - w) / 2)),
              y: Number(a.y ?? Math.round((size.h - h) / 2 + 30)),
              w,
              h,
              rot: 0,
              fontSize: 16,
              headerRow: a.header !== false,
              ...(a.style ? { tableStyle: String(a.style) } : {}),
              ...t,
            })
            if (Array.isArray(a.merges)) for (const m of a.merges as { r: number; c: number; rs?: number; cs?: number }[]) model.tableMerge(sid, id, Number(m.r), Number(m.c), Number(m.r) + Number(m.rs ?? 1) - 1, Number(m.c) + Number(m.cs ?? 1) - 1)
            return `Tabelle hinzugefügt: ${describeElement(model.element(sid, id)!)}`
          },
          () => sid,
        )
      }
      case 'slide_set_transition': {
        const type = String(a.type) as SlideTransition['type']
        if (!TRANSITION_TYPES.includes(type)) throw new Error(`Unbekannter Übergang: ${type} (${TRANSITION_TYPES.join(', ')})`)
        const ids = a.all ? model.slideIds() : [slideIdOf(a.slide ?? 1)]
        return change(
          () => {
            for (const id of ids) {
              const t: SlideTransition = { type, duration: Math.round(Number(a.duration ?? (type === 'morph' ? 1 : 0.5)) * 1000) }
              if (typeof a.dir === 'string') t.dir = a.dir as SlideTransition['dir']
              model.setSlideProps(id, { transition: type === 'none' ? null : t })
              if (a.after !== undefined) {
                const adv = { ...(model.slide(id)?.advance ?? {}) }
                if (Number(a.after) > 0) adv.after = Math.round(Number(a.after) * 1000)
                else delete adv.after
                model.setSlideProps(id, { advance: Object.keys(adv).length ? adv : null })
              }
            }
            return `Übergang ${type} für ${a.all ? 'alle Folien' : `Folie ${model.slideIndex(ids[0]) + 1}`} gesetzt.`
          },
          () => ids[0],
        )
      }
      case 'slide_add_comment': {
        const sid = slideIdOf(a.slide)
        const elementId = typeof a.elementId === 'string' && a.elementId ? a.elementId : null
        if (elementId && !model.yElement(sid, elementId)) throw new Error(`Element ${elementId} ist nicht auf Folie ${String(a.slide)}`)
        const text = String(a.text ?? '').trim()
        if (!text) throw new Error('text fehlt')
        const user = opts.aiUser ?? { id: 'ai', name: 'KI', color: '#71717a' }
        const el = elementId ? model.element(sid, elementId) : undefined
        const label = el ? `Folie ${model.slideIndex(sid) + 1}, ${paragraphsToPlain(el.paragraphs).trim().slice(0, 40) || el.type}` : `Folie ${model.slideIndex(sid) + 1}`
        const origin = callCtx ? new AiOrigin(callCtx.toolCallId, callCtx.runId) : new AiOrigin(`slides-${++calls}`)
        const id = addCommentThread(model.doc, { slideId: sid, elementId, quote: label, user, text }, origin)
        opts.onChange?.(sid)
        return { ok: true, result: `Kommentar ${id} auf ${label} angelegt.`, change: { target: elementId ?? sid, summary: 'Kommentar' } }
      }
      case 'slide_check': {
        const ids = a.slide !== undefined ? [slideIdOf(a.slide)] : model.slideIds()
        const issues = ids.flatMap((id) => checkSlide(model, id, measure))
        if (!issues.length) return { ok: true, result: a.slide !== undefined ? `Folie ${String(a.slide)}: keine Probleme.` : 'Keine Probleme gefunden.' }
        return { ok: true, result: issues.map((i) => `Folie ${i.slide}: [${i.kind}] ${i.message}`).join('\n') }
      }
    }
    throw new Error(`Unbekanntes Werkzeug: ${name}`)
  }

  return {
    app: 'slides',
    tools: SLIDE_TOOLS,
    readView,
    async execute(name: string, args: unknown, ctx?: { runId: string; toolCallId: string }): Promise<ToolResult> {
      callCtx = ctx
      try {
        return await exec(name, (args ?? {}) as Record<string, unknown>)
      } catch (e) {
        return { ok: false, result: `Fehler: ${(e as Error).message}` }
      } finally {
        callCtx = undefined
      }
    },
  }
}

/** Body text: every line a bullet unless the text has no line breaks and no list marker. */
function bodyParagraphs(t: string): Paragraph[] {
  return textToParagraphs(t)
}

/** New text for an element; a body placeholder keeps its bullets for plain lines. */
function keepListStyle(text: string, el: SlideElement): Paragraph[] {
  const paras = textToParagraphs(text)
  const wasList = el.paragraphs?.some((p) => p.list)
  const align = el.paragraphs?.[0]?.align
  return paras.map((p) => ({
    ...p,
    ...(wasList && !p.list && /^(body|body2)$/.test(el.placeholder ?? '') ? { list: 'bullet' as const } : {}),
    ...(align && !p.align ? { align } : {}),
  }))
}
