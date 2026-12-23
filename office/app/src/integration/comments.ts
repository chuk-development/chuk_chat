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
      set({ id, anchor, author, text, createdAt, resolved: false, replies: [] })
      return id
    },
    reply(id, text, author) {
      const t = map.get(id)
      if (!t) return
      set({ ...t, replies: [...t.replies, { id: rid(), author, text, createdAt: Date.now() }] })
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

/** @deprecated name kept for the unit tests: same as shellComments. */
export const commentsOf = (doc: Y.Doc) => shellComments(doc)
