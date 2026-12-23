import * as Y from 'yjs'
import { safeLinkUrl } from '../security/url'
import { cleanImageSrc } from '../security/sanitizeHtml'
import { EditorState, type Transaction } from '@tiptap/pm/state'
import { Fragment, Slice, type Node as PMNode, type Schema } from '@tiptap/pm/model'
import type { EditorView } from '@tiptap/pm/view'
import { ySyncPluginKey, yUndoPluginKey, type BindingMetadata } from '@tiptap/y-tiptap'
import { AiOrigin, type OfficeToolset, type OfficeUser, type ToolCallContext, type ToolDef, type ToolResult } from '../types'
import { detachedBinding, getFragment, writeDoc } from '../collab/ydoc'
import { addCommentThread, listComments, toRelative } from '../collab/comments'
import { ensureBlockIds, forEachIdBlock } from '../extensions/blockIds'
import { collectSuggestions, createSuggestionPlugin, type SuggestionAuthor } from '../extensions/suggestions'
import { findMatches } from '../extensions/findReplace'
import { docToMarkdown, markdownToFragment } from '../convert/markdown'
import { checkDocument, formatIssues, type LayoutMeasure } from './check'
import { getSettings, setSettings, normalizePage, MARGIN_PRESETS, listSources, type MarginPreset, type PageSetup } from '../collab/ydoc'
import { collectHeadings } from '../extensions/nodes'
import { pageOfPos, type PageMap } from '../extensions/pagination'
import { IMAGE_WRAPS } from '../extensions/objects'
import type { BlobStore } from '../extensions/runtime'
import { docToTypst } from '../convert/typst'
import { renderTypstPage, svgToImage } from '../convert/pdf'
import { resolveImages } from '../convert/blobs'

export const AI_USER: OfficeUser = { id: 'ai', name: 'KI', color: '#71717a' }
export const AI_AUTHOR: SuggestionAuthor = { id: 'ai', name: 'KI', color: '#71717a', kind: 'ai' }

export interface DocsToolsetContext {
  doc: Y.Doc
  schema: Schema
  /** The live editor view, if there is one. AI changes then go through its binding (and its undo stack). */
  getView?: () => EditorView | null
  /** Apply AI changes as suggestions (track changes). */
  asSuggestion?: () => boolean
  /** PNG data URL of page n (1-based). Only with a live view. */
  render?: (page: number) => Promise<string>
  /** Layout measurements of the live view for doc_check. */
  measure?: () => LayoutMeasure | null
  /** Pages of the top-level blocks (live view), for doc_outline. */
  outlinePages?: () => PageMap | null
  /** Blob store, for doc_render via Typst (images). */
  blobs?: () => BlobStore | null
}

const str = { type: 'string' }
const LIST = new Set(['bulletList', 'orderedList', 'taskList'])
const ITEM = new Set(['listItem', 'taskItem'])

export const DOC_TOOLS: ToolDef[] = [
  {
    name: 'doc_read',
    description: 'Liest das Dokument als Markdown mit Block-IDs ([b12] ...). Optional nur einen Bereich: "b3-b9" oder "b3".',
    parameters: { type: 'object', properties: { range: { ...str, description: 'z. B. "b3-b9"; leer = alles' } } },
    readOnly: true,
  },
  {
    name: 'doc_replace_block',
    description: 'Ersetzt einen Block (oder Listenpunkt) durch neues Markdown. Unveränderter Text bleibt erhalten.',
    parameters: { type: 'object', properties: { id: str, markdown: str }, required: ['id', 'markdown'] },
  },
  {
    name: 'doc_insert_after',
    description: 'Fügt Markdown nach dem Block ein. id "start" = Anfang, "end" = Ende des Dokuments.',
    parameters: { type: 'object', properties: { id: str, markdown: str }, required: ['id', 'markdown'] },
  },
  {
    name: 'doc_delete_block',
    description: 'Löscht einen Block oder Listenpunkt.',
    parameters: { type: 'object', properties: { id: str }, required: ['id'] },
  },
  {
    name: 'doc_find_replace',
    description: 'Sucht Text und ersetzt ihn (Formatierung bleibt). all=false ersetzt nur den ersten Treffer.',
    parameters: {
      type: 'object',
      properties: { find: str, replace: str, all: { type: 'boolean' }, caseSensitive: { type: 'boolean' } },
      required: ['find', 'replace'],
    },
  },
  {
    name: 'doc_format',
    description:
      'Formatiert Text, der über "text" gefunden wird. marks: bold, italic, underline, strike, code (true/false), highlight/color (Farbe oder null), fontSize ("12pt"), fontFamily, link (URL oder null). Optional align (left|center|right|justify) und style (standard|heading1|heading2|heading3|title|quote) für die Blöcke der Treffer.',
    parameters: {
      type: 'object',
      properties: {
        text: str,
        occurrence: { type: 'integer', description: '1 = erster Treffer; leer = alle' },
        marks: { type: 'object' },
        align: str,
        style: str,
      },
      required: ['text'],
    },
  },
  {
    name: 'doc_insert_table',
    description: 'Fügt eine Tabelle nach dem Block ein. rows: Zeilen mit Zelltexten; header=true macht die erste Zeile zur Kopfzeile.',
    parameters: {
      type: 'object',
      properties: { after: str, rows: { type: 'array', items: { type: 'array', items: str } }, header: { type: 'boolean' } },
      required: ['after', 'rows'],
    },
  },
  {
    name: 'doc_comment',
    description: 'Setzt einen Kommentar an eine Textstelle (über "text" gefunden).',
    parameters: { type: 'object', properties: { text: str, comment: str, occurrence: { type: 'integer' } }, required: ['text', 'comment'] },
  },
  {
    name: 'doc_render',
    description: 'Rendert eine Seite als Bild (Seite 1 = erste Seite). Mit offener Ansicht wie am Bildschirm, sonst das Drucklayout (Typst). Nur wenn das Layout geprüft werden muss.',
    parameters: { type: 'object', properties: { page: { type: 'integer' }, print: { type: 'boolean', description: 'true = Drucklayout (Typst) statt Bildschirm' } }, required: ['page'] },
    readOnly: true,
  },
  {
    name: 'doc_outline',
    description: 'Gliederung: Titel und Überschriften mit Block-IDs, Ebene und Seite. Kurz, für den Überblick vor Änderungen.',
    parameters: { type: 'object', properties: {} },
    readOnly: true,
  },
  {
    name: 'doc_set_style',
    description: 'Setzt die Formatvorlage von Blöcken: standard, title, subtitle, heading1–heading6, quote, code, caption. ids: eine ID oder mehrere ("b3", "b3-b9" oder Liste).',
    parameters: {
      type: 'object',
      properties: { ids: { description: 'Block-ID(s)', oneOf: [str, { type: 'array', items: str }] }, style: str },
      required: ['ids', 'style'],
    },
  },
  {
    name: 'doc_insert_image',
    description: 'Fügt ein Bild nach einem Block ein (after: Block-ID, "start" oder "end"). ref: Blob-Referenz aus dem verschlüsselten Speicher (oder eine data-URL). alt: Alternativtext (Pflicht für Barrierefreiheit). width in px (max. Textbreite), wrap: inline|left|center|right.',
    parameters: {
      type: 'object',
      properties: { after: str, ref: str, alt: str, width: { type: 'number' }, wrap: str, caption: str },
      required: ['after', 'ref'],
    },
  },
  {
    name: 'doc_page_setup',
    description: 'Seite einrichten: size (A4|A5|Letter|Legal), orientation (portrait|landscape), margins (normal|narrow|moderate|wide oder {top,right,bottom,left} in cm), columns (1–3). Ohne Argumente: zeigt die aktuelle Einrichtung.',
    parameters: {
      type: 'object',
      properties: { size: str, orientation: str, margins: {}, columns: { type: 'integer' } },
    },
  },
  {
    name: 'doc_check',
    description: 'Prüft Layout und Inhalt: leere Überschriften, Sprünge in der Gliederung, kaputte Listen, Überlauf, Bilder ohne Alternativtext, offene Vorschläge.',
    parameters: { type: 'object', properties: {} },
    readOnly: true,
  },
]

function ok(result: string, image?: string): ToolResult {
  return image ? { ok: true, result, image } : { ok: true, result }
}
function fail(result: string): ToolResult {
  return { ok: false, result }
}

export interface BlockRef {
  node: PMNode
  pos: number
}

export function findBlock(doc: PMNode, id: string): BlockRef | null {
  let found: BlockRef | null = null
  forEachIdBlock(doc, (node, pos) => {
    if (!found && node.attrs.bid === id) found = { node, pos }
  })
  return found
}

export function blockIds(doc: PMNode): string[] {
  const out: string[] = []
  forEachIdBlock(doc, (node, _pos) => {
    if (node.attrs.bid && !LIST.has(node.type.name)) out.push(node.attrs.bid)
  })
  return out
}

/** "b3-b9", "b3..b9", "b3,b5" or "b3" -> set of ids in document order. */
export function parseRange(doc: PMNode, range: string): Set<string> | null {
  const ids = blockIds(doc)
  const out = new Set<string>()
  for (const part of range.split(',').map((s) => s.trim()).filter(Boolean)) {
    const m = /^(\w+)\s*(?:-|\.\.)\s*(\w+)$/.exec(part)
    if (m) {
      const a = ids.indexOf(m[1])
      const b = ids.indexOf(m[2])
      if (a < 0 || b < 0) return null
      for (let i = Math.min(a, b); i <= Math.max(a, b); i++) out.add(ids[i])
    } else {
      if (!ids.includes(part)) return null
      out.add(part)
    }
  }
  return out
}

function stripIds(frag: Fragment): Fragment {
  const nodes: PMNode[] = []
  frag.forEach((n) => {
    if (n.isText) return void nodes.push(n)
    const attrs = 'bid' in n.attrs ? { ...n.attrs, bid: null } : n.attrs
    nodes.push(n.isLeaf ? n.type.create(attrs, null, n.marks) : n.type.create(attrs, stripIds(n.content), n.marks))
  })
  return Fragment.fromArray(nodes)
}

function parseMd(md: string, schema: Schema): PMNode[] {
  const frag = stripIds(markdownToFragment(md, schema))
  const out: PMNode[] = []
  frag.forEach((n) => out.push(n))
  return out
}

/** Items for a list of type `listType` from parsed markdown nodes. */
function toItems(nodes: PMNode[], listType: string, schema: Schema): PMNode[] {
  const itemType = listType === 'taskList' ? schema.nodes.taskItem : schema.nodes.listItem
  const items: PMNode[] = []
  for (const n of nodes) {
    if (LIST.has(n.type.name)) {
      n.forEach((it) => items.push(itemType.create(itemType === it.type ? it.attrs : null, it.content)))
    } else if (n.isTextblock) {
      items.push(itemType.create(null, schema.nodes.paragraph.create(null, n.content)))
    } else items.push(itemType.create(null, [schema.nodes.paragraph.create(null, schema.text(n.textContent || ' '))]))
  }
  return items
}

function textOf(node: PMNode) {
  return node.textBetween(0, node.content.size, undefined, '\uFFFC')
}

/** Replace a text block's content with a minimal change (so comments and unchanged words stay). */
function replaceTextblock(tr: Transaction, pos: number, old: PMNode, nw: PMNode) {
  const start0 = old.content.findDiffStart(nw.content)
  const attrs = { ...nw.attrs, bid: old.attrs.bid, textAlign: old.attrs.textAlign, indent: old.attrs.indent, lineHeight: old.attrs.lineHeight, spaceBefore: old.attrs.spaceBefore, spaceAfter: old.attrs.spaceAfter }
  const cleanAttrs = Object.fromEntries(Object.entries(attrs).filter(([k]) => k in old.attrs))
  if (start0 != null) {
    const end = old.content.findDiffEnd(nw.content)!
    let start = start0
    let endA = end.a
    let endB = end.b
    const overlap = start - Math.min(endA, endB)
    if (overlap > 0) {
      endA += overlap
      endB += overlap
    }
    // Snap to word boundaries so the suggestion reads as whole words.
    const sa = textOf(old)
    const sb = textOf(nw)
    while (start > 0 && !/\s/.test(sa[start - 1])) start--
    while (endA < sa.length && endB < sb.length && !/\s/.test(sa[endA]) && sa[endA] === sb[endB]) {
      endA++
      endB++
    }
    tr.replace(pos + 1 + start, pos + 1 + endA, new Slice(nw.content.cut(start, endB), 0, 0))
  }
  const changed = Object.keys(cleanAttrs).some((k) => cleanAttrs[k] !== old.attrs[k])
  if (changed) tr.setNodeMarkup(tr.mapping.map(pos), old.type === nw.type ? undefined : nw.type, cleanAttrs)
}

export function createDocsToolset(ctx: DocsToolsetContext): OfficeToolset {
  const { doc: ydoc, schema } = ctx
  let callN = 0

  function current(): { doc: PMNode; meta: BindingMetadata; view: EditorView | null } {
    const view = ctx.getView?.() ?? null
    const binding = view ? (ySyncPluginKey.getState(view.state)?.binding as unknown as BindingMetadata | undefined) : undefined
    if (view && binding) return { doc: view.state.doc, meta: binding, view }
    const d = detachedBinding(ydoc, schema)
    return { doc: d.doc, meta: d.meta, view: null }
  }

  /** Context of the call that runs now (agent loop: run id and call id). */
  let runCtx: ToolCallContext | undefined
  const originFor = (name: string) => (runCtx ? new AiOrigin(runCtx.toolCallId, runCtx.runId) : new AiOrigin(`${name}#${++callN}`))

  /** Run one AI change as one Yjs transaction with origin {kind:'ai'}. */
  function change(name: string, fn: (tr: Transaction, doc: PMNode) => string | ToolResult): ToolResult {
    const { doc, meta, view } = current()
    const suggest = !!ctx.asSuggestion?.()
    const state = EditorState.create({ schema, doc, plugins: [createSuggestionPlugin(() => ({ mode: suggest ? 'suggest' : 'edit', author: AI_AUTHOR }))] })
    const tr = state.tr
    let msg: string | ToolResult
    try {
      msg = fn(tr, doc)
    } catch (e) {
      return fail(`${name}: ${(e as Error).message}`)
    }
    if (typeof msg !== 'string') return msg
    if (!tr.docChanged) return ok(`${msg} (keine Änderung)`)
    let next = state.applyTransaction(tr).state
    const idTr = ensureBlockIds(next)
    if (idTr) next = next.apply(idTr)
    const um = view ? (yUndoPluginKey.getState(view.state)?.undoManager as Y.UndoManager | undefined) : undefined
    um?.stopCapturing()
    writeDoc(ydoc, next.doc, originFor(name), meta)
    um?.stopCapturing()
    if (!suggest) return ok(msg)
    // The ids of the suggestions this call made, so a review can accept or reject them.
    const before = new Set(collectSuggestions(doc).map((s) => s.id))
    const made = collectSuggestions(next.doc).map((s) => s.id).filter((id) => !before.has(id))
    const res = ok(`${msg} (als Vorschlag)`)
    return made.length ? { ...res, change: { suggestionId: [...new Set(made)].join(' ') } } : res
  }

  function readView(options: { range?: string } = {}): string {
    const { doc } = current()
    let only: Set<string> | undefined
    if (options.range) {
      const r = parseRange(doc, options.range)
      if (!r) throw new Error(`Unbekannter Bereich: ${options.range}`)
      only = r
    }
    let out = docToMarkdown(doc, { ids: true, shortImages: true, inlineFootnotes: true, only, sources: listSources(ydoc) })
    if (!only) {
      const comments = listComments(ydoc).filter((c) => !c.resolved)
      if (comments.length) {
        out += '\nKommentare:\n'
        for (const c of comments) {
          out += `[${c.id}] zu „${c.quote.slice(0, 60)}“ (${c.author}): ${c.text}${c.replies.length ? ` (${c.replies.length} Antworten: ${c.replies.map((r) => `${r.author}: ${r.text}`).join(' | ')})` : ''}\n`
        }
      }
      const sugg = collectSuggestions(doc)
      if (sugg.length) out += `\nOffene Vorschläge: ${sugg.length} ({++eingefügt++}, {--gelöscht--})\n`
    }
    return out
  }

  function findText(doc: PMNode, text: string, occurrence?: number) {
    const all = findMatches(doc, text, true)
    const matches = all.length ? all : findMatches(doc, text, false)
    if (!matches.length) return null
    if (occurrence && occurrence > 0) return matches[occurrence - 1] ? [matches[occurrence - 1]] : null
    return matches
  }

  const tools: Record<string, (a: Record<string, unknown>) => Promise<ToolResult> | ToolResult> = {
    doc_read: (a) => {
      try {
        return ok(readView({ range: a.range ? String(a.range) : undefined }))
      } catch (e) {
        return fail((e as Error).message)
      }
    },

    doc_replace_block: (a) =>
      change('doc_replace_block', (tr, doc) => {
        const id = String(a.id ?? '')
        const ref = findBlock(doc, id)
        if (!ref) return fail(`Block ${id} nicht gefunden.`)
        const nodes = parseMd(String(a.markdown ?? ''), schema)
        if (ITEM.has(ref.node.type.name)) {
          const list = doc.resolve(ref.pos).parent
          const items = toItems(nodes, list.type.name, schema)
          if (items.length === 1 && items[0].childCount === 1 && ref.node.firstChild?.isTextblock && items[0].firstChild!.isTextblock) {
            replaceTextblock(tr, ref.pos + 1, ref.node.firstChild!, items[0].firstChild!)
          } else tr.replaceWith(ref.pos, ref.pos + ref.node.nodeSize, items)
          return `Listenpunkt ${id} ersetzt.`
        }
        if (!nodes.length) {
          tr.delete(ref.pos, ref.pos + ref.node.nodeSize)
          return `Block ${id} geleert und entfernt.`
        }
        if (nodes.length === 1 && ref.node.isTextblock && nodes[0].isTextblock) replaceTextblock(tr, ref.pos, ref.node, nodes[0])
        else tr.replaceWith(ref.pos, ref.pos + ref.node.nodeSize, nodes)
        return `Block ${id} ersetzt.`
      }),

    doc_insert_after: (a) =>
      change('doc_insert_after', (tr, doc) => {
        const id = String(a.id ?? '')
        const nodes = parseMd(String(a.markdown ?? ''), schema)
        if (!nodes.length) return fail('Kein Inhalt zum Einfügen.')
        if (id === 'start') {
          tr.insert(0, nodes)
          return `${nodes.length} Block/Blöcke am Anfang eingefügt.`
        }
        if (id === 'end') {
          tr.insert(doc.content.size, nodes)
          return `${nodes.length} Block/Blöcke am Ende eingefügt.`
        }
        const ref = findBlock(doc, id)
        if (!ref) return fail(`Block ${id} nicht gefunden.`)
        if (ITEM.has(ref.node.type.name)) {
          const $p = doc.resolve(ref.pos)
          const list = $p.parent
          if (nodes.every((n) => LIST.has(n.type.name))) {
            tr.insert(ref.pos + ref.node.nodeSize, toItems(nodes, list.type.name, schema))
            return `Listenpunkte nach ${id} eingefügt.`
          }
          // Not a list: after the whole (outermost) list.
          let d = $p.depth
          while (d > 1 && (LIST.has($p.node(d - 1).type.name) || ITEM.has($p.node(d - 1).type.name))) d--
          tr.insert($p.after(d), nodes)
          return `Nach der Liste mit ${id} eingefügt.`
        }
        tr.insert(ref.pos + ref.node.nodeSize, nodes)
        return `${nodes.length} Block/Blöcke nach ${id} eingefügt.`
      }),

    doc_delete_block: (a) =>
      change('doc_delete_block', (tr, doc) => {
        const id = String(a.id ?? '')
        const ref = findBlock(doc, id)
        if (!ref) return fail(`Block ${id} nicht gefunden.`)
        let from = ref.pos
        let to = ref.pos + ref.node.nodeSize
        if (ITEM.has(ref.node.type.name)) {
          const $p = doc.resolve(ref.pos)
          if ($p.parent.childCount === 1) {
            from = $p.before()
            to = $p.after()
          }
        }
        if (from === 0 && to === doc.content.size) {
          tr.replaceWith(from, to, schema.nodes.paragraph.create())
          return `Block ${id} gelöscht (Dokument ist jetzt leer).`
        }
        tr.delete(from, to)
        return `Block ${id} gelöscht.`
      }),

    doc_find_replace: (a) =>
      change('doc_find_replace', (tr, doc) => {
        const find = String(a.find ?? '')
        if (!find) return fail('find ist leer.')
        const matches = findMatches(doc, find, !!a.caseSensitive)
        if (!matches.length) return fail(`„${find}“ nicht gefunden.`)
        const list = a.all === false ? matches.slice(0, 1) : matches
        for (const m of [...list].reverse()) {
          const marks = doc.resolve(m.from + 1).marks().filter((mk) => mk.type.name !== 'insertion' && mk.type.name !== 'deletion')
          const rep = String(a.replace ?? '')
          if (rep) tr.replaceWith(m.from, m.to, schema.text(rep, marks))
          else tr.delete(m.from, m.to)
        }
        return `${list.length} Treffer ersetzt.`
      }),

    doc_format: (a) =>
      change('doc_format', (tr, doc) => {
        const text = String(a.text ?? '')
        const matches = findText(doc, text, a.occurrence ? Number(a.occurrence) : undefined)
        if (!matches) return fail(`„${text}“ nicht gefunden.`)
        const marks = (a.marks ?? {}) as Record<string, unknown>
        const M = schema.marks
        for (const m of matches) {
          for (const [k, v] of Object.entries(marks)) {
            switch (k) {
              case 'bold':
              case 'italic':
              case 'underline':
              case 'strike':
              case 'code':
              case 'subscript':
              case 'superscript':
                if (v) tr.addMark(m.from, m.to, M[k].create())
                else tr.removeMark(m.from, m.to, M[k])
                break
              case 'highlight':
                if (v) tr.addMark(m.from, m.to, M.highlight.create({ color: String(v) }))
                else tr.removeMark(m.from, m.to, M.highlight)
                break
              case 'link':
                if (v) {
                  // Model output: the same URL check as every other link (SEC-12).
                  const href = safeLinkUrl(String(v))
                  if (href) tr.addMark(m.from, m.to, M.link.create({ href }))
                }
                else tr.removeMark(m.from, m.to, M.link)
                break
              case 'color':
              case 'fontSize':
              case 'fontFamily': {
                // Merge into the existing textStyle mark of the range.
                const existing = doc.resolve(m.from + 1).marks().find((x) => x.type === M.textStyle)
                const attrs = { ...(existing?.attrs ?? {}), [k]: v == null ? null : String(v) }
                tr.addMark(m.from, m.to, M.textStyle.create(attrs))
                break
              }
              default:
                return fail(`Unbekannte Formatierung: ${k}`)
            }
          }
          if (a.align || a.style) {
            const $p = tr.doc.resolve(tr.mapping.map(m.from))
            const pos = $p.before($p.depth)
            const node = tr.doc.nodeAt(pos)
            if (node?.isTextblock) {
              const st = a.style ? String(a.style) : null
              const levels: Record<string, number> = { heading1: 1, heading2: 2, heading3: 3, title: 1 }
              if (st === 'standard') tr.setNodeMarkup(pos, schema.nodes.paragraph, { ...pickAttrs(node, schema.nodes.paragraph) })
              else if (st && levels[st]) tr.setNodeMarkup(pos, schema.nodes.heading, { ...pickAttrs(node, schema.nodes.heading), level: levels[st], isTitle: st === 'title' })
              else if (st === 'quote') {
                const range = tr.doc.resolve(pos + 1).blockRange()
                if (range) tr.wrap(range, [{ type: schema.nodes.blockquote }])
              } else if (st) return fail(`Unbekannter Stil: ${st}`)
              if (a.align) {
                const p2 = tr.mapping.map(m.from)
                const $q = tr.doc.resolve(p2)
                const bp = $q.before($q.depth)
                const bn = tr.doc.nodeAt(bp)
                if (bn && 'textAlign' in bn.attrs) tr.setNodeMarkup(bp, undefined, { ...bn.attrs, textAlign: String(a.align) })
              }
            }
          }
        }
        return `${matches.length} Stelle(n) formatiert.`
      }),

    doc_insert_table: (a) =>
      change('doc_insert_table', (tr, doc) => {
        const rows = (a.rows as unknown[][] | undefined) ?? []
        if (!rows.length) return fail('rows ist leer.')
        const cols = Math.max(...rows.map((r) => r.length))
        const header = a.header !== false
        const rowNodes = rows.map((r, ri) =>
          schema.nodes.tableRow.create(
            null,
            Array.from({ length: cols }, (_, ci) => {
              const t = String(r[ci] ?? '')
              const cellType = header && ri === 0 ? schema.nodes.tableHeader : schema.nodes.tableCell
              return cellType.create(null, schema.nodes.paragraph.create(null, t ? schema.text(t) : null))
            }),
          ),
        )
        const table = schema.nodes.table.create(null, rowNodes)
        const after = String(a.after ?? 'end')
        if (after === 'end') tr.insert(doc.content.size, table)
        else if (after === 'start') tr.insert(0, table)
        else {
          const ref = findBlock(doc, after)
          if (!ref) return fail(`Block ${after} nicht gefunden.`)
          let pos = ref.pos + ref.node.nodeSize
          if (ITEM.has(ref.node.type.name)) {
            const $p = doc.resolve(ref.pos)
            pos = $p.after(1)
          }
          tr.insert(pos, table)
        }
        return `Tabelle ${rows.length}×${cols} eingefügt.`
      }),

    doc_comment: (a) => {
      const { doc, meta } = current()
      const text = String(a.text ?? '')
      const matches = findText(doc, text, a.occurrence ? Number(a.occurrence) : 1)
      if (!matches) return fail(`„${text}“ nicht gefunden.`)
      const m = matches[0]
      const frag = getFragment(ydoc)
      const id = addCommentThread(
        ydoc,
        { from: toRelative(m.from, frag, meta.mapping), to: toRelative(m.to, frag, meta.mapping), quote: doc.textBetween(m.from, m.to), user: AI_USER, text: String(a.comment ?? '') },
        originFor('doc_comment'),
      )
      return ok(`Kommentar ${id} gesetzt.`)
    },

    doc_render: async (a) => {
      const page = Math.max(1, Number(a.page ?? 1))
      if (ctx.render && !a.print) {
        try {
          const img = await ctx.render(page)
          return ok(`Seite ${page} gerendert.`, img)
        } catch (e) {
          return fail((e as Error).message)
        }
      }
      // No live view (or print layout asked): the Typst layout of the PDF.
      try {
        const { doc } = current()
        const s = getSettings(ydoc)
        const d = await resolveImages(doc, ctx.blobs?.() ?? null)
        const r = await renderTypstPage(docToTypst(d, { header: s.header, footer: s.footer, title: s.title, settings: s, sources: listSources(ydoc) }), page)
        const img = await svgToImage(r.svg, r.width, r.height)
        return ok(`Seite ${page} von ${r.pages} im Drucklayout (Typst) gerendert.`, img)
      } catch (e) {
        return fail(`doc_render: ${(e as Error).message}`)
      }
    },

    doc_outline: () => {
      const { doc } = current()
      const map = ctx.outlinePages?.() ?? null
      const page = (pos: number) => (map && map.starts.length ? pageOfPos(map, pos) : null)
      const lines: string[] = []
      doc.forEach((n, pos) => {
        if (n.type.name === 'heading' && n.attrs.isTitle) lines.push(`[${n.attrs.bid}] Titel: ${n.textContent}${page(pos) ? ` (S. ${page(pos)})` : ''}`)
      })
      for (const h of collectHeadings(doc, 6)) lines.push(`${'  '.repeat(h.level - 1)}[${h.bid}] H${h.level} ${h.text}${h.pos != null && page(h.pos) ? ` (S. ${page(h.pos)})` : ''}`)
      const s = getSettings(ydoc)
      const head = `Seite: ${s.page.size}, ${s.page.orientation === 'landscape' ? 'quer' : 'hoch'}, ${s.page.columns} Spalte(n)`
      return ok(lines.length ? `${head}\n${lines.join('\n')}` : `${head}\nKeine Überschriften.`)
    },

    doc_set_style: (a) =>
      change('doc_set_style', (tr, doc) => {
        const style = String(a.style ?? '')
        const raw = Array.isArray(a.ids) ? a.ids.map(String).join(',') : String(a.ids ?? '')
        const ids = parseRange(doc, raw)
        if (!ids || !ids.size) return fail(`Unbekannte Block-ID(s): ${raw}`)
        const S = schema.nodes
        const levels: Record<string, number> = { heading1: 1, heading2: 2, heading3: 3, heading4: 4, heading5: 5, heading6: 6, title: 1 }
        if (!['standard', 'subtitle', 'caption', 'quote', 'code', ...Object.keys(levels)].includes(style)) return fail(`Unbekannter Stil: ${style}`)
        let n = 0
        // Text blocks of the given blocks (list items: their first paragraph).
        const targets: number[] = []
        forEachIdBlock(doc, (node, pos) => {
          if (!ids.has(node.attrs.bid)) return
          if (node.isTextblock) targets.push(pos)
          else if (ITEM.has(node.type.name) && node.firstChild?.isTextblock) targets.push(pos + 1)
        })
        for (const pos of targets.reverse()) {
          const node = tr.doc.nodeAt(tr.mapping.map(pos))
          if (!node?.isTextblock) continue
          const p = tr.mapping.map(pos)
          if (ITEM.has(tr.doc.resolve(p).parent.type.name) && !['standard', 'subtitle'].includes(style)) return fail(`In einem Listenpunkt geht nur „standard“ (Block ${node.attrs.bid ?? ''}).`)
          const keep = { bid: node.attrs.bid, textAlign: node.attrs.textAlign ?? null, indent: node.attrs.indent ?? 0 }
          if (style === 'quote') {
            const range = tr.doc.resolve(p + 1).blockRange()
            if (range) tr.wrap(range, [{ type: S.blockquote }])
          } else if (style === 'code') tr.setNodeMarkup(p, S.codeBlock, { bid: node.attrs.bid })
          else if (levels[style]) tr.setNodeMarkup(p, S.heading, { ...pickAttrs(node, S.heading), ...keep, level: levels[style], isTitle: style === 'title' })
          else tr.setNodeMarkup(p, S.paragraph, { ...pickAttrs(node, S.paragraph), ...keep, subtitle: style === 'subtitle', caption: style === 'caption' ? node.attrs.caption ?? 'figure' : null })
          n++
        }
        return `${n} Block/Blöcke auf „${style}“ gesetzt.`
      }),

    doc_insert_image: (a) =>
      change('doc_insert_image', (tr, doc) => {
        const given = String(a.ref ?? '')
        if (!given) return fail('ref fehlt.')
        if (/^data:/.test(given) && given.length > 7_000_000) return fail('Bild ist größer als 5 MB.')
        // Store ref, http(s), raster data URL within the size limits, or sanitised SVG.
        const ref = cleanImageSrc(given)
        if (!ref) return fail('Diese Bildquelle ist nicht erlaubt (nur Blob-Ref, http(s) oder Bild-Daten bis 16384 Pixel Kantenlänge).')
        const wrap = String(a.wrap ?? 'inline')
        if (!(IMAGE_WRAPS as string[]).includes(wrap)) return fail(`Unbekannter Umbruch: ${wrap}`)
        const img = schema.nodes.image.create({ src: ref, alt: a.alt ? String(a.alt) : null, width: a.width ? Math.max(16, Math.round(Number(a.width))) : null, wrap })
        const nodes: PMNode[] = [img]
        if (a.caption) nodes.push(schema.nodes.paragraph.create({ caption: 'figure' }, schema.text(String(a.caption))))
        const after = String(a.after ?? 'end')
        let pos: number
        if (after === 'end') pos = doc.content.size
        else if (after === 'start') pos = 0
        else {
          const r = findBlock(doc, after)
          if (!r) return fail(`Block ${after} nicht gefunden.`)
          pos = ITEM.has(r.node.type.name) ? doc.resolve(r.pos).after(1) : r.pos + r.node.nodeSize
        }
        tr.insert(pos, nodes)
        return `Bild${a.caption ? ' mit Beschriftung' : ''} eingefügt.${a.alt ? '' : ' Hinweis: Alternativtext fehlt.'}`
      }),

    doc_page_setup: (a) => {
      const cur = getSettings(ydoc).page
      const keys = ['size', 'orientation', 'margins', 'columns'].filter((k) => a[k] != null)
      const show = (p: PageSetup) => `Format ${p.size}, ${p.orientation === 'landscape' ? 'Querformat' : 'Hochformat'}, Ränder oben ${p.margins.top} / rechts ${p.margins.right} / unten ${p.margins.bottom} / links ${p.margins.left} cm, ${p.columns} Spalte(n).`
      if (!keys.length) return ok(show(cur))
      if (a.size && !['A4', 'A5', 'Letter', 'Legal'].includes(String(a.size))) return fail(`Unbekanntes Format: ${a.size}`)
      if (a.orientation && !['portrait', 'landscape'].includes(String(a.orientation))) return fail(`Unbekannte Ausrichtung: ${a.orientation}`)
      let margins = cur.margins
      if (typeof a.margins === 'string') {
        const m = MARGIN_PRESETS[a.margins as MarginPreset]
        if (!m) return fail(`Unbekannte Seitenränder: ${a.margins}`)
        margins = m
      } else if (a.margins && typeof a.margins === 'object') margins = { ...cur.margins, ...(a.margins as object) }
      const next = normalizePage({ ...cur, ...(a.size ? { size: a.size } : {}), ...(a.orientation ? { orientation: a.orientation } : {}), ...(a.columns != null ? { columns: a.columns } : {}), margins })
      setSettings(ydoc, { page: next }, originFor('doc_page_setup'))
      return { ...ok(`Seite eingerichtet: ${show(next)}`), change: { target: 'page', summary: show(next) } }
    },

    doc_check: () => {
      const { doc } = current()
      const issues = checkDocument(doc, ctx.measure?.() ?? null)
      return ok(formatIssues(issues))
    },
  }

  return {
    app: 'docs',
    tools: DOC_TOOLS,
    readView: (options) => readView(options ?? {}),
    async execute(name, args, callCtx) {
      const fn = tools[name]
      if (!fn) return fail(`Unbekanntes Werkzeug: ${name}`)
      runCtx = callCtx
      try {
        return await fn((args ?? {}) as Record<string, unknown>)
      } finally {
        runCtx = undefined
      }
    },
  }
}

function pickAttrs(node: PMNode, type: { spec: { attrs?: Record<string, unknown> } }) {
  const out: Record<string, unknown> = {}
  for (const k of Object.keys(type.spec.attrs ?? {})) if (k in node.attrs) out[k] = node.attrs[k]
  return out
}
