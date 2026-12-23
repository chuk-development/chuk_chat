import * as Y from 'yjs'
import { Extension } from '@tiptap/core'
import { Plugin, PluginKey, type EditorState } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import { absolutePositionToRelativePosition, relativePositionToAbsolutePosition, ySyncPluginKey, type ProsemirrorMapping } from '@tiptap/y-tiptap'
import type { OfficeUser } from '../types'

export interface CommentReply {
  id: string
  authorId: string
  author: string
  color: string
  text: string
  mentions: string[]
  createdAt: number
}

export interface CommentThread {
  id: string
  from: unknown // Y.RelativePosition as JSON
  to: unknown
  quote: string
  authorId: string
  author: string
  color: string
  text: string
  mentions: string[]
  createdAt: number
  resolved: boolean
  resolvedBy: string | null
  replies: CommentReply[]
}

export const COMMENTS_KEY = 'comments'

export function commentsMap(doc: Y.Doc): Y.Map<Y.Map<unknown>> {
  return doc.getMap<Y.Map<unknown>>(COMMENTS_KEY)
}

export function threadFromY(m: Y.Map<unknown>): CommentThread {
  const replies = (m.get('replies') as Y.Array<CommentReply> | undefined)?.toArray() ?? []
  return {
    id: m.get('id') as string,
    from: m.get('from'),
    to: m.get('to'),
    quote: (m.get('quote') as string) ?? '',
    authorId: m.get('authorId') as string,
    author: m.get('author') as string,
    color: m.get('color') as string,
    text: m.get('text') as string,
    mentions: (m.get('mentions') as string[]) ?? [],
    createdAt: m.get('createdAt') as number,
    resolved: !!m.get('resolved'),
    resolvedBy: (m.get('resolvedBy') as string) ?? null,
    replies,
  }
}

export function listComments(doc: Y.Doc): CommentThread[] {
  const out: CommentThread[] = []
  commentsMap(doc).forEach((m) => out.push(threadFromY(m)))
  return out.sort((a, b) => a.createdAt - b.createdAt)
}

/** `@Name` mentions. Known names win (they may contain spaces); otherwise one word. */
export function parseMentions(text: string, known: string[] = []): string[] {
  const out = new Set<string>()
  const sorted = [...known].sort((a, b) => b.length - a.length)
  const re = /@([\p{L}\p{N}_.-]+)/gu
  let m: RegExpExecArray | null
  while ((m = re.exec(text))) {
    const rest = text.slice(m.index + 1)
    const full = sorted.find((n) => rest.toLowerCase().startsWith(n.toLowerCase()))
    out.add(full ?? m[1])
  }
  return [...out]
}

function rid(prefix: string) {
  return prefix + Math.random().toString(36).slice(2, 10)
}

export interface NewComment {
  from: Y.RelativePosition
  to: Y.RelativePosition
  quote: string
  user: OfficeUser
  text: string
  known?: string[]
  id?: string
  createdAt?: number
}

export function addCommentThread(doc: Y.Doc, c: NewComment, origin: unknown = null): string {
  const id = c.id ?? rid('c')
  doc.transact(() => {
    const m = new Y.Map<unknown>()
    m.set('id', id)
    m.set('from', Y.relativePositionToJSON(c.from))
    m.set('to', Y.relativePositionToJSON(c.to))
    m.set('quote', c.quote)
    m.set('authorId', c.user.id)
    m.set('author', c.user.name)
    m.set('color', c.user.color)
    m.set('text', c.text)
    m.set('mentions', parseMentions(c.text, c.known))
    m.set('createdAt', c.createdAt ?? Date.now())
    m.set('resolved', false)
    m.set('resolvedBy', null)
    m.set('replies', new Y.Array<CommentReply>())
    commentsMap(doc).set(id, m)
  }, origin)
  return id
}

export function replyToComment(doc: Y.Doc, id: string, user: OfficeUser, text: string, known: string[] = [], origin: unknown = null) {
  const m = commentsMap(doc).get(id)
  if (!m) throw new Error(`Kommentar ${id} nicht gefunden`)
  doc.transact(() => {
    ;(m.get('replies') as Y.Array<CommentReply>).push([
      { id: rid('r'), authorId: user.id, author: user.name, color: user.color, text, mentions: parseMentions(text, known), createdAt: Date.now() },
    ])
  }, origin)
}

export function setCommentResolved(doc: Y.Doc, id: string, resolved: boolean, user: OfficeUser | null, origin: unknown = null) {
  const m = commentsMap(doc).get(id)
  if (!m) throw new Error(`Kommentar ${id} nicht gefunden`)
  doc.transact(() => {
    m.set('resolved', resolved)
    m.set('resolvedBy', resolved ? user?.name ?? null : null)
  }, origin)
}

export function deleteCommentThread(doc: Y.Doc, id: string, origin: unknown = null) {
  doc.transact(() => commentsMap(doc).delete(id), origin)
}

export function toRelative(pos: number, fragment: Y.XmlFragment, mapping: ProsemirrorMapping): Y.RelativePosition {
  return absolutePositionToRelativePosition(pos, fragment, mapping)
}

export function resolveThreadRange(
  doc: Y.Doc,
  fragment: Y.XmlFragment,
  t: Pick<CommentThread, 'from' | 'to'>,
  mapping: ProsemirrorMapping,
): { from: number; to: number } | null {
  try {
    const from = relativePositionToAbsolutePosition(doc, fragment, Y.createRelativePositionFromJSON(t.from), mapping)
    const to = relativePositionToAbsolutePosition(doc, fragment, Y.createRelativePositionFromJSON(t.to), mapping)
    if (from == null || to == null) return null
    return { from: Math.min(from, to), to: Math.max(from, to) }
  } catch {
    return null
  }
}

// ---------------------------------------------------------------------------
// Highlight plugin

export interface CommentsPluginState {
  deco: DecorationSet
  active: string | null
}

export const commentsKey = new PluginKey<CommentsPluginState>('comments')

export interface CommentsOptions {
  doc: Y.Doc | null
  fragment: Y.XmlFragment | null
}

function buildDecorations(state: EditorState, opts: CommentsOptions, active: string | null): DecorationSet {
  const binding = ySyncPluginKey.getState(state)?.binding
  if (!opts.doc || !opts.fragment || !binding) return DecorationSet.empty
  const decos: Decoration[] = []
  for (const t of listComments(opts.doc)) {
    if (t.resolved) continue
    const r = resolveThreadRange(opts.doc, opts.fragment, t, binding.mapping)
    if (!r) continue
    const to = Math.min(r.to, state.doc.content.size)
    if (to <= r.from) {
      // Collapsed anchor: a widget keeps the place.
      decos.push(Decoration.widget(r.from, () => markerEl(t.id), { id: t.id, side: -1, key: 'cm-' + t.id }))
      continue
    }
    decos.push(
      Decoration.inline(r.from, to, { class: t.id === active ? 'od-comment od-comment-active' : 'od-comment', 'data-comment-id': t.id }, { id: t.id }),
    )
  }
  return DecorationSet.create(state.doc, decos)
}

function markerEl(id: string) {
  const s = document.createElement('span')
  s.className = 'od-comment-point'
  s.setAttribute('data-comment-id', id)
  return s
}

/** Ranges of the open comments in the current editor document, by comment id. */
export function commentRanges(state: EditorState): Map<string, { from: number; to: number }> {
  const out = new Map<string, { from: number; to: number }>()
  const ps = commentsKey.getState(state)
  if (!ps) return out
  for (const d of ps.deco.find()) {
    const id = (d.spec as { id?: string }).id
    if (!id) continue
    const prev = out.get(id)
    out.set(id, prev ? { from: Math.min(prev.from, d.from), to: Math.max(prev.to, d.to) } : { from: d.from, to: d.to })
  }
  return out
}

export const CommentsHighlight = Extension.create<CommentsOptions>({
  name: 'commentsHighlight',
  addOptions() {
    return { doc: null, fragment: null }
  },
  addProseMirrorPlugins() {
    const opts = this.options
    return [
      new Plugin<CommentsPluginState>({
        key: commentsKey,
        state: {
          init: () => ({ deco: DecorationSet.empty, active: null }),
          apply(tr, value, _old, state) {
            const meta = tr.getMeta(commentsKey) as { active?: string | null; recompute?: boolean } | undefined
            const active = meta && 'active' in meta ? meta.active ?? null : value.active
            const remote = !!tr.getMeta(ySyncPluginKey)?.isChangeOrigin
            if (meta || remote) return { deco: buildDecorations(state, opts, active), active }
            if (tr.docChanged) return { deco: value.deco.map(tr.mapping, tr.doc), active }
            return value
          },
        },
        props: {
          decorations: (state) => commentsKey.getState(state)?.deco ?? null,
        },
        view: (view) => {
          const recompute = () => {
            if (!view.isDestroyed) view.dispatch(view.state.tr.setMeta(commentsKey, { recompute: true }))
          }
          const observer = () => queueMicrotask(recompute)
          const map = opts.doc ? commentsMap(opts.doc) : null
          map?.observeDeep(observer)
          // The y binding is ready after the first render.
          const t = setTimeout(recompute, 0)
          return {
            destroy: () => {
              clearTimeout(t)
              map?.unobserveDeep(observer)
            },
          }
        },
      }),
    ]
  },
})
