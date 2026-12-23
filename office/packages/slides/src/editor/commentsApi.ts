import { listComments } from '../model/comments'
import type { SlidesController } from './controller'

/** Comment threads for the app's comments pane (same shape as the app's CommentsApi). */
export interface SlidesCommentsApi {
  list(): { id: string; anchor: string; author: { id: string; name: string; color: string; ai?: boolean }; text: string; createdAt: number; resolved: boolean; replies: { id: string; author: { id: string; name: string; color: string; ai?: boolean }; text: string; createdAt: number }[]; slideId: string; elementId: string | null }[]
  subscribe(cb: () => void): () => void
  add(anchor: string, text: string): string
  reply(id: string, text: string): void
  setResolved(id: string, resolved: boolean): void
  remove(id: string): void
  focus(id: string): void
}

export function commentsApi(ctl: SlidesController): SlidesCommentsApi {
  const read = () =>
    listComments(ctl.model.doc).map((c) => ({
      id: c.id,
      anchor: c.quote,
      author: { id: c.authorId, name: c.author, color: c.color, ...(c.authorId === 'ai' ? { ai: true } : {}) },
      text: c.text,
      createdAt: c.createdAt,
      resolved: c.resolved,
      slideId: c.slideId,
      elementId: c.elementId,
      replies: c.replies.map((r) => ({ id: r.id, author: { id: r.authorId, name: r.author, color: r.color, ...(r.authorId === 'ai' ? { ai: true } : {}) }, text: r.text, createdAt: r.createdAt })),
    }))
  let cache = read()
  const listeners = new Set<() => void>()
  ctl.model.doc.getMap('comments').observeDeep(() => {
    cache = read()
    listeners.forEach((l) => l())
  })
  return {
    list: () => cache,
    subscribe(cb) {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    add(_anchor, text) {
      ctl.run('addComment', { text })
      return ctl.activeComment ?? ''
    },
    reply: (id, text) => ctl.run('replyComment', { id, text }),
    setResolved: (id, resolved) => ctl.run(resolved ? 'resolveComment' : 'reopenComment', { id }),
    remove: (id) => ctl.run('deleteComment', { id }),
    focus: (id) => ctl.run('setActiveComment', { id }),
  }
}
