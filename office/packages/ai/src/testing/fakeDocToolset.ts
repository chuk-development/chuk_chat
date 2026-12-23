import * as Y from 'yjs'

import type { ReviewHooks } from '../review/changes'
import { createAiUndoTracker } from '../review/yjs-undo'
import type { OfficeToolset, ToolCallContext, ToolResult } from '../types'
import { aiOrigin } from '../types'

/**
 * A small in-memory "document" toolset for tests and the demo: text blocks
 * in a Y.Doc, the docs tool names from the proposal, optional suggest mode.
 * Not an editor; the real one lives in @office/docs.
 */
export type BlockKind = 'h1' | 'h2' | 'p' | 'li'

export interface FakeBlock {
  id: string
  kind: BlockKind
  text: string
  /** Suggested new text (suggest mode). */
  suggestion?: string
  /** Inserted as a suggestion (suggest mode). */
  pendingInsert?: boolean
}

export interface FakeDocToolset extends OfficeToolset {
  doc: Y.Doc
  blocks(): FakeBlock[]
  hooks: ReviewHooks
  setMode(mode: 'edit' | 'suggest'): void
  /** Called after every change (demo re-render). */
  onChange(cb: () => void): () => void
}

const PREFIX: Record<BlockKind, string> = { h1: '# ', h2: '## ', p: '', li: '- ' }

function parseMarkdown(md: string): { kind: BlockKind; text: string } {
  const t = md.trim()
  if (t.startsWith('## ')) return { kind: 'h2', text: t.slice(3) }
  if (t.startsWith('# ')) return { kind: 'h1', text: t.slice(2) }
  if (t.startsWith('- ')) return { kind: 'li', text: t.slice(2) }
  return { kind: 'p', text: t }
}

// 1x1 grey PNG for headless runs without a canvas.
const TINY_PNG =
  'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='

export function createFakeDocToolset(initial: Omit<FakeBlock, 'suggestion' | 'pendingInsert'>[], opts: { mode?: 'edit' | 'suggest' } = {}): FakeDocToolset {
  const doc = new Y.Doc()
  const arr = doc.getArray<Y.Map<unknown>>('blocks')
  let mode = opts.mode ?? 'edit'
  let nextId = 1 + Math.max(0, ...initial.map((b) => Number(b.id.replace(/\D/g, '')) || 0))
  doc.transact(() => {
    for (const b of initial) {
      const m = new Y.Map<unknown>()
      m.set('id', b.id)
      m.set('kind', b.kind)
      m.set('text', b.text)
      arr.push([m])
    }
  }, 'init')
  const tracker = createAiUndoTracker(doc, [arr])
  const listeners = new Set<() => void>()
  doc.on('afterTransaction', () => listeners.forEach((l) => l()))

  const toBlock = (m: Y.Map<unknown>): FakeBlock => ({
    id: m.get('id') as string,
    kind: m.get('kind') as BlockKind,
    text: m.get('text') as string,
    suggestion: (m.get('suggestion') as string | undefined) ?? undefined,
    pendingInsert: (m.get('pendingInsert') as boolean | undefined) ?? undefined,
  })
  const indexOf = (id: string) => arr.toArray().findIndex((m) => m.get('id') === id)
  const notFound = (id: string): ToolResult => ({
    ok: false,
    result: `Block "${id}" gibt es nicht. Vorhandene Ids: ${arr.toArray().map((m) => m.get('id')).join(', ')}.`,
  })
  const str = (v: unknown) => (typeof v === 'string' ? v : undefined)

  const execute = async (name: string, args: unknown, ctx?: ToolCallContext): Promise<ToolResult> => {
    const a = (args ?? {}) as Record<string, unknown>
    const origin = ctx ? aiOrigin(ctx) : 'local'
    switch (name) {
      case 'doc_replace_block': {
        const id = str(a.id)
        const md = str(a.markdown)
        if (!id || md === undefined) return { ok: false, result: 'Benötigt "id" und "markdown".' }
        const i = indexOf(id)
        if (i < 0) return notFound(id)
        const p = parseMarkdown(md)
        doc.transact(() => {
          const m = arr.get(i)
          if (mode === 'suggest') m.set('suggestion', p.text)
          else {
            m.set('kind', p.kind)
            m.set('text', p.text)
          }
        }, origin)
        return {
          ok: true,
          result: `Block ${id} ${mode === 'suggest' ? 'als Vorschlag geändert' : 'ersetzt'}.`,
          change: { target: id, suggestionId: mode === 'suggest' ? `s-${id}` : undefined },
        }
      }
      case 'doc_insert_after': {
        const id = str(a.id)
        const md = str(a.markdown)
        if (!id || md === undefined) return { ok: false, result: 'Benötigt "id" und "markdown".' }
        const i = indexOf(id)
        if (i < 0) return notFound(id)
        const p = parseMarkdown(md)
        const newId = `b${nextId++}`
        doc.transact(() => {
          const m = new Y.Map<unknown>()
          m.set('id', newId)
          m.set('kind', p.kind)
          m.set('text', p.text)
          if (mode === 'suggest') m.set('pendingInsert', true)
          arr.insert(i + 1, [m])
        }, origin)
        return {
          ok: true,
          result: `Neuer Block ${newId} nach ${id} eingefügt.`,
          change: { target: id, suggestionId: mode === 'suggest' ? `i-${newId}` : undefined },
        }
      }
      case 'doc_find_replace': {
        const find = str(a.find)
        const replace = str(a.replace) ?? ''
        if (!find) return { ok: false, result: 'Benötigt "find".' }
        let n = 0
        doc.transact(() => {
          for (const m of arr.toArray()) {
            const t = m.get('text') as string
            if (t.includes(find)) {
              n += t.split(find).length - 1
              m.set('text', t.split(find).join(replace))
            }
          }
        }, origin)
        return { ok: true, result: `${n} Stelle(n) ersetzt.`, change: { target: find } }
      }
      case 'doc_check': {
        const problems: string[] = []
        for (const b of arr.toArray().map(toBlock)) {
          if (b.text.trim() === '') problems.push(`${b.id}: leerer Block`)
          if (/TODO|\?\?\?/.test(b.text)) problems.push(`${b.id}: Platzhalter im Text`)
          if (b.text.length > 600) problems.push(`${b.id}: sehr langer Absatz (${b.text.length} Zeichen)`)
        }
        return { ok: true, result: problems.length ? problems.join('\n') : 'Keine Probleme gefunden.' }
      }
      case 'doc_render':
        return { ok: true, result: 'Seite 1 gerendert.', image: renderPng(arr.toArray().map(toBlock)) }
      default:
        throw new Error(`Unbekanntes Werkzeug ${name}`)
    }
  }

  const findSuggestion = (sid: string) => {
    const id = sid.slice(2)
    const i = indexOf(id)
    return { i, kind: sid[0] }
  }

  const toolset: FakeDocToolset = {
    app: 'docs',
    doc,
    tools: [
      {
        name: 'doc_replace_block',
        description: 'Ersetzt einen Block durch neues Markdown (ein Block).',
        parameters: {
          type: 'object',
          properties: { id: { type: 'string' }, markdown: { type: 'string' } },
          required: ['id', 'markdown'],
        },
      },
      {
        name: 'doc_insert_after',
        description: 'Fügt nach dem Block einen neuen Block (Markdown) ein.',
        parameters: {
          type: 'object',
          properties: { id: { type: 'string' }, markdown: { type: 'string' } },
          required: ['id', 'markdown'],
        },
      },
      {
        name: 'doc_find_replace',
        description: 'Ersetzt jeden Fund eines Textes im Dokument.',
        parameters: {
          type: 'object',
          properties: { find: { type: 'string' }, replace: { type: 'string' } },
          required: ['find', 'replace'],
        },
      },
      {
        name: 'doc_check',
        description: 'Prüft das Dokument: leere Blöcke, Platzhalter, zu lange Absätze.',
        parameters: { type: 'object', properties: {} },
        readOnly: true,
      },
      {
        name: 'doc_render',
        description: 'Rendert eine Seite als Bild (nur wenn das Layout wichtig ist).',
        parameters: { type: 'object', properties: { page: { type: 'integer' } } },
        readOnly: true,
      },
    ],
    readView() {
      return arr
        .toArray()
        .map(toBlock)
        .map((b) => `[${b.id}] ${PREFIX[b.kind]}${b.suggestion ?? b.text}`)
        .join('\n')
    },
    execute,
    blocks: () => arr.toArray().map(toBlock),
    setMode(m) {
      mode = m
    },
    onChange(cb) {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    hooks: {
      undo: (_ids, runId) => {
        tracker.undoRun(runId)
      },
      acceptSuggestion: (sid) => {
        const { i, kind } = findSuggestion(sid)
        if (i < 0) return
        doc.transact(() => {
          const m = arr.get(i)
          if (kind === 's') {
            m.set('text', m.get('suggestion') as string)
            m.delete('suggestion')
          } else m.delete('pendingInsert')
        }, 'review')
      },
      rejectSuggestion: (sid) => {
        const { i, kind } = findSuggestion(sid)
        if (i < 0) return
        doc.transact(() => {
          if (kind === 's') arr.get(i).delete('suggestion')
          else arr.delete(i, 1)
        }, 'review')
      },
    },
  }
  return toolset
}

function renderPng(blocks: FakeBlock[]): string {
  if (typeof document === 'undefined') return TINY_PNG
  const c = document.createElement('canvas')
  c.width = 240
  c.height = 340
  const g = c.getContext('2d')
  if (!g) return TINY_PNG
  g.fillStyle = '#ffffff'
  g.fillRect(0, 0, c.width, c.height)
  let y = 28
  for (const b of blocks) {
    const size = b.kind === 'h1' ? 15 : b.kind === 'h2' ? 12 : 8
    g.fillStyle = b.kind === 'p' || b.kind === 'li' ? '#3f3f46' : '#09090b'
    g.font = `${b.kind.startsWith('h') ? 600 : 400} ${size}px sans-serif`
    const words = (b.suggestion ?? b.text).split(' ')
    let line = b.kind === 'li' ? '• ' : ''
    for (const w of words) {
      if (g.measureText(line + w).width > 200) {
        g.fillText(line, 20, y)
        y += size + 3
        line = ''
      }
      line += w + ' '
    }
    g.fillText(line, 20, y)
    y += size + 9
    if (y > 330) break
  }
  return c.toDataURL('image/png')
}
