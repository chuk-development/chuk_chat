import * as Y from 'yjs'

import type { OfficeUser } from '../types'

/*
 * Comment threads of a deck, anchored to an element id (or to a slide).
 * Same Yjs shape as @office/docs (map "comments", one Y.Map per thread,
 * replies in a Y.Array) with `slideId` and `elementId` instead of text
 * positions. The marker follows the element because it is drawn from the
 * element's current box. Comments are not part of the user's undo stack.
 */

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
  slideId: string
  /** Element the thread is attached to; null = the slide itself. */
  elementId: string | null
  /** Short label of the anchor ("Titel: Roadmap 2027", "Folie 2"). */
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
/** Origin of comment transactions (not tracked by the undo manager). */
export const COMMENT_ORIGIN = { kind: 'comments' } as const

export function commentsMap(doc: Y.Doc): Y.Map<Y.Map<unknown>> {
  return doc.getMap<Y.Map<unknown>>(COMMENTS_KEY)
}

export function threadFromY(m: Y.Map<unknown>): CommentThread {
  const replies = (m.get('replies') as Y.Array<CommentReply> | undefined)?.toArray() ?? []
  return {
    id: m.get('id') as string,
    slideId: (m.get('slideId') as string) ?? '',
    elementId: (m.get('elementId') as string | null) ?? null,
    quote: (m.get('quote') as string) ?? '',
    authorId: m.get('authorId') as string,
    author: m.get('author') as string,
    color: m.get('color') as string,
    text: (m.get('text') as string) ?? '',
    mentions: (m.get('mentions') as string[]) ?? [],
    createdAt: (m.get('createdAt') as number) ?? 0,
    resolved: Boolean(m.get('resolved')),
    resolvedBy: (m.get('resolvedBy') as string) ?? null,
    replies: [...replies].sort((a, b) => a.createdAt - b.createdAt || (a.id < b.id ? -1 : 1)),
  }
}

/** All threads, oldest first (ties by id, so every peer sees the same order). */
export function listComments(doc: Y.Doc): CommentThread[] {
  const out: CommentThread[] = []
  commentsMap(doc).forEach((m) => out.push(threadFromY(m)))
  return out.sort((a, b) => a.createdAt - b.createdAt || (a.id < b.id ? -1 : 1))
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
  const a = new Uint8Array(6)
  globalThis.crypto.getRandomValues(a)
  return prefix + Array.from(a, (b) => (b % 36).toString(36)).join('')
}

export interface NewComment {
  slideId: string
  elementId?: string | null
  quote: string
  user: OfficeUser
  text: string
  known?: string[]
  id?: string
  createdAt?: number
}

export function addCommentThread(doc: Y.Doc, c: NewComment, origin: unknown = COMMENT_ORIGIN): string {
  const id = c.id ?? rid('c')
  doc.transact(() => {
    const m = new Y.Map<unknown>()
    commentsMap(doc).set(id, m)
    m.set('id', id)
    m.set('slideId', c.slideId)
    m.set('elementId', c.elementId ?? null)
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
  }, origin)
  return id
}

export function replyToComment(doc: Y.Doc, id: string, user: OfficeUser, text: string, known: string[] = [], origin: unknown = COMMENT_ORIGIN): string {
  const m = commentsMap(doc).get(id)
  if (!m) throw new Error(`Kommentar ${id} nicht gefunden`)
  const rId = rid('r')
  doc.transact(() => {
    let arr = m.get('replies') as Y.Array<CommentReply> | undefined
    if (!arr) {
      arr = new Y.Array<CommentReply>()
      m.set('replies', arr)
    }
    arr.push([{ id: rId, authorId: user.id, author: user.name, color: user.color, text, mentions: parseMentions(text, known), createdAt: Date.now() }])
    // A reply reopens a resolved thread (like Google Slides).
    if (m.get('resolved')) {
      m.set('resolved', false)
      m.set('resolvedBy', null)
    }
  }, origin)
  return rId
}

export function editComment(doc: Y.Doc, id: string, text: string, known: string[] = [], origin: unknown = COMMENT_ORIGIN): void {
  const m = commentsMap(doc).get(id)
  if (!m) throw new Error(`Kommentar ${id} nicht gefunden`)
  doc.transact(() => {
    m.set('text', text)
    m.set('mentions', parseMentions(text, known))
  }, origin)
}

export function setCommentResolved(doc: Y.Doc, id: string, resolved: boolean, user: OfficeUser | null, origin: unknown = COMMENT_ORIGIN): void {
  const m = commentsMap(doc).get(id)
  if (!m) throw new Error(`Kommentar ${id} nicht gefunden`)
  doc.transact(() => {
    m.set('resolved', resolved)
    m.set('resolvedBy', resolved ? (user?.name ?? null) : null)
  }, origin)
}

export function deleteCommentThread(doc: Y.Doc, id: string, origin: unknown = COMMENT_ORIGIN): void {
  doc.transact(() => commentsMap(doc).delete(id), origin)
}

/**
 * Move the threads the app shell kept in map "officeComments" (anchor
 * "Folie n", plain objects) into this model as slide comments. Returns the
 * number of moved threads. The old entries are removed.
 */
export function importShellComments(doc: Y.Doc, slideIds: string[], origin: unknown = COMMENT_ORIGIN): number {
  const old = doc.getMap<{
    id: string
    anchor: string
    author: { id: string; name: string; color: string }
    text: string
    createdAt: number
    resolved: boolean
    replies: { id: string; author: { id: string; name: string; color: string }; text: string; createdAt: number }[]
  }>('officeComments')
  if (!old.size) return 0
  let n = 0
  doc.transact(() => {
    for (const [key, t] of [...old.entries()]) {
      const num = Number(/(\d+)/.exec(t.anchor ?? '')?.[1] ?? 1)
      const slideId = slideIds[Math.max(0, Math.min(slideIds.length - 1, num - 1))] ?? ''
      if (commentsMap(doc).has(t.id)) {
        old.delete(key)
        continue
      }
      addCommentThread(doc, { id: t.id, slideId, elementId: null, quote: t.anchor ?? `Folie ${num}`, user: t.author, text: t.text, createdAt: t.createdAt }, origin)
      const m = commentsMap(doc).get(t.id)!
      const arr = m.get('replies') as Y.Array<CommentReply>
      arr.push(t.replies.map((r) => ({ id: r.id, authorId: r.author.id, author: r.author.name, color: r.author.color, text: r.text, mentions: parseMentions(r.text), createdAt: r.createdAt })))
      if (t.resolved) m.set('resolved', true)
      old.delete(key)
      n++
    }
  }, origin)
  return n
}
