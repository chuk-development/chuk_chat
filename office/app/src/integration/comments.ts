/*
 * Comment threads. Stored in the shared Y.Doc (map "comments"), so they sync
 * and stay end-to-end encrypted like the content. The anchor (the commented
 * range) belongs to the editor package; here it is a short quote for the list.
 *
 * Integration: if @office/docs (or sheets/slides) ships its own comment API,
 * map it here; the comments pane only uses `commentsOf(doc)`.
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

const rid = () => Math.random().toString(36).slice(2, 10)

export function commentsOf(doc: Y.Doc) {
  const map = doc.getMap<CommentThread>('comments')
  const list = () => [...map.values()].sort((a, b) => a.createdAt - b.createdAt)
  let cache = list()
  map.observe(() => {
    cache = list()
  })
  const set = (t: CommentThread) => doc.transact(() => map.set(t.id, t), { kind: 'comments' })
  return {
    list: () => cache,
    subscribe(cb: () => void) {
      const h = () => cb()
      map.observe(h)
      return () => map.unobserve(h)
    },
    add(anchor: string, text: string, author: CommentAuthor, createdAt = Date.now()): string {
      const id = rid()
      set({ id, anchor, author, text, createdAt, resolved: false, replies: [] })
      return id
    },
    reply(id: string, text: string, author: CommentAuthor) {
      const t = map.get(id)
      if (!t) return
      set({ ...t, replies: [...t.replies, { id: rid(), author, text, createdAt: Date.now() }] })
    },
    setResolved(id: string, resolved: boolean) {
      const t = map.get(id)
      if (t) set({ ...t, resolved })
    },
    remove(id: string) {
      doc.transact(() => map.delete(id), { kind: 'comments' })
    },
  }
}

export type CommentsApi = ReturnType<typeof commentsOf>
