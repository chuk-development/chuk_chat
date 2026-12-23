import { AiOrigin, SlidesModel } from '../model/deck'
import { LAYOUTS, layoutById } from '../model/layouts'
import { paragraphsToPlain, textToParagraphs } from '../model/richtext'
import type { ChartData, Paragraph, ShapeKind, SlideElement } from '../model/schema'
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
  { name: 'slide_render', description: 'Render a slide to a PNG image to look at it.', parameters: { type: 'object', properties: { slide: num }, required: ['slide'] } },
  {
    name: 'slide_check',
    description: 'Check slides for overflowing text, overlaps, elements outside the slide, low contrast and empty placeholders. Without slide: all slides.',
    parameters: { type: 'object', properties: { slide: num } },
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
  if (e.anim) parts.push(`anim=${e.anim.type}#${e.anim.order}`)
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
    const lines = [`Folie ${s.index + 1} [${s.id}] Layout ${s.layout}${s.hidden ? ' (ausgeblendet)' : ''}${s.transition ? ` Übergang ${s.transition.type}` : ''}${s.background?.color ? ` Hintergrund ${s.background.color}` : ''}`]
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
    return p as Partial<SlideElement>
  }

  const tableFromCells = (cells: unknown): Partial<SlideElement> => {
    if (!Array.isArray(cells) || !cells.length) throw new Error('cells muss eine Liste von Zeilen sein')
    const rows = (cells as unknown[][]).map((row) => (Array.isArray(row) ? row.map((c) => String(c ?? '')) : [String(row)]))
    const cols = Math.max(...rows.map((row) => row.length))
    return { rows: rows.length, cols, cells: rows.map((row) => [...row, ...Array(cols - row.length).fill('')]) }
  }

  const checkChart = (c: unknown): ChartData => {
    const ch = c as ChartData
    if (!ch || !['bar', 'line', 'pie'].includes(ch.kind) || !Array.isArray(ch.labels) || !Array.isArray(ch.series)) throw new Error('chart braucht kind (bar|line|pie), labels und series')
    return { kind: ch.kind, labels: ch.labels.map(String), series: ch.series.map((s) => ({ name: String(s.name ?? ''), values: (s.values ?? []).map(Number) })), ...(ch.title ? { title: String(ch.title) } : {}) }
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
        else if (type === 'image') Object.assign(base, { w: 400, h: 300, fit: 'cover', src: String(a.src ?? '') })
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
