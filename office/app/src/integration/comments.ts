/*
 * Comment threads, as the comments pane sees them.
 *
 * Docs: the threads of @office/docs itself (map "comments" of Y.Maps with
 * Y relative-position anchors); the pane calls the editor's comment
 * commands, so there is one store only (see integration/docs.tsx).
 * Sheets and Slides have no comment model in their packages yet; for them
 * the threads live in the shared Y.Doc too (map "officeComments", plain
 * objects), anchored to a cell reference or a slide number. Both sync and
 * are end-to-end encrypted like the content.
 */
import * as Y from 'yjs'

import { parseMentions } from '@/lib/mentions'

export interface CommentAuthor {
  id: string
  name: string
  color: string
  ai?: boolean
}

export interface CommentReply {
  id: string
  author: CommentAuthor
  text: string
  createdAt: number
  /** Names the editor recorded as mentioned (Docs); else parsed from the text. */
  mentions?: string[]
}

export interface CommentThread {
  id: string
  /** Quoted text or cell/slide reference the thread is attached to. */
  anchor: string
  author: CommentAuthor
  text: string
  createdAt: number
  resolved: boolean
  replies: CommentReply[]
  mentions?: string[]
}

export interface CommentsApi {
  list(): CommentThread[]
  subscribe(cb: () => void): () => void
  /** New thread on the editor's current selection. Returns the id; throws with a German message when there is nothing to comment on. */
  add(anchor: string, text: string, author: CommentAuthor, createdAt?: number): string
  reply(id: string, text: string, author: CommentAuthor): void
  setResolved(id: string, resolved: boolean): void
  remove(id: string): void
  /** Show the commented place in the editor (select text, cell or slide). */
  focus?(id: string): void
}

const rid = () => Math.random().toString(36).slice(2, 10)

export const SHELL_COMMENTS_KEY = 'officeComments'

/** Threads for editors without their own comment model (sheets, slides). */
export function shellComments(doc: Y.Doc, onFocus?: (anchor: string) => void): CommentsApi {
  const map = doc.getMap<CommentThread>(SHELL_COMMENTS_KEY)
  const read = () => [...map.values()].sort((a, b) => a.createdAt - b.createdAt)
  let cache = read()
  const listeners = new Set<() => void>()
  map.observe(() => {
    cache = read()
    listeners.forEach((l) => l())
  })
  const set = (t: CommentThread) => doc.transact(() => map.set(t.id, t), { kind: 'comments' })
  return {
    list: () => cache,
    subscribe(cb) {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    add(anchor, text, author, createdAt = Date.now()) {
      const id = rid()
      set({ id, anchor, author, text, createdAt, resolved: false, replies: [], mentions: parseMentions(text) })
      return id
    },
    reply(id, text, author) {
      const t = map.get(id)
      if (!t) return
      set({ ...t, replies: [...t.replies, { id: rid(), author, text, createdAt: Date.now(), mentions: parseMentions(text) }] })
    },
    setResolved(id, resolved) {
      const t = map.get(id)
      if (t) set({ ...t, resolved })
    },
    remove(id) {
      doc.transact(() => map.delete(id), { kind: 'comments' })
    },
    focus(id) {
      const t = map.get(id)
      if (t) onFocus?.(t.anchor)
    },
  }
}

/**
 * A thread as an editor package keeps it (the shape of @office/docs; Sheets
 * and Slides use the same shape when they have their own comment model).
 */
export interface PkgThread {
  id: string
  quote?: string
  anchor?: string
  authorId: string
  author: string
  color: string
  text: string
  mentions?: string[]
  createdAt: number
  resolved: boolean
  replies: { id: string; authorId: string; author: string; color: string; text: string; mentions?: string[]; createdAt: number }[]
}

export function fromPkgThread(c: PkgThread): CommentThread {
  return {
    id: c.id,
    anchor: c.quote ?? c.anchor ?? '',
    author: { id: c.authorId, name: c.author, color: c.color, ...(c.authorId === 'ai' ? { ai: true } : {}) },
    text: c.text,
    createdAt: c.createdAt,
    resolved: c.resolved,
    mentions: c.mentions,
    replies: (c.replies ?? []).map((r) => ({ id: r.id, author: { id: r.authorId, name: r.author, color: r.color, ...(r.authorId === 'ai' ? { ai: true } : {}) }, text: r.text, createdAt: r.createdAt, mentions: r.mentions })),
  }
}

/**
 * Comments API over an editor's own comment model: the editor commands
 * addComment, replyComment, resolveComment, reopenComment, deleteComment and
 * setActiveComment (the @office/docs names), threads read with `list`.
 */
export function editorComments(opts: { list: () => PkgThread[]; subscribe: (cb: () => void) => () => void; run: (command: string, args: Record<string, unknown>) => void; activeId: () => string | null }): CommentsApi {
  const read = () => opts.list().map(fromPkgThread).sort((a, b) => a.createdAt - b.createdAt)
  let cache = read()
  let key = JSON.stringify(cache)
  const listeners = new Set<() => void>()
  opts.subscribe(() => {
    const next = read()
    const k = JSON.stringify(next)
    if (k === key) return
    cache = next
    key = k
    listeners.forEach((l) => l())
  })
  return {
    list: () => cache,
    subscribe(cb) {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    add(_anchor, text) {
      opts.run('addComment', { text })
      return opts.activeId() ?? ''
    },
    reply: (id, text) => opts.run('replyComment', { id, text }),
    setResolved: (id, resolved) => opts.run(resolved ? 'resolveComment' : 'reopenComment', { id }),
    remove: (id) => opts.run('deleteComment', { id }),
    focus: (id) => opts.run('setActiveComment', { id }),
  }
}

/**
 * The editor's own threads plus older shell threads of the same document
 * (written before the editor had a model). New threads go to the editor;
 * every other call goes to the store that has the thread.
 */
export function mergedComments(primary: CommentsApi, legacy: CommentsApi): CommentsApi {
  let a = primary.list()
  let b = legacy.list()
  let cache = [...a, ...b].sort((x, y) => x.createdAt - y.createdAt)
  const listeners = new Set<() => void>()
  const update = () => {
    const na = primary.list()
    const nb = legacy.list()
    if (na === a && nb === b) return
    a = na
    b = nb
    cache = [...a, ...b].sort((x, y) => x.createdAt - y.createdAt)
    listeners.forEach((l) => l())
  }
  primary.subscribe(update)
  legacy.subscribe(update)
  const owner = (id: string) => (legacy.list().some((t) => t.id === id) ? legacy : primary)
  return {
    list: () => cache,
    subscribe(cb) {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    add: (anchor, text, author, createdAt) => primary.add(anchor, text, author, createdAt),
    reply: (id, text, author) => owner(id).reply(id, text, author),
    setResolved: (id, r) => owner(id).setResolved(id, r),
    remove: (id) => owner(id).remove(id),
    focus: (id) => owner(id).focus?.(id),
  }
}

/** @deprecated name kept for the unit tests: same as shellComments. */
export const commentsOf = (doc: Y.Doc) => shellComments(doc)
