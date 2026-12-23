/*
 * Notifications and activity (local for now): mentions, replies to my
 * threads, new comments in my documents, documents shared with me.
 *
 * Comment notifications are derived from the comment threads of a document
 * while it is open (the threads are end-to-end encrypted; nothing about them
 * reaches a server). The list lives in localStorage per person and is the
 * "seen" set at the same time: a notification id is never added twice, also
 * after it was cleared (ids of cleared entries are kept, capped).
 */
import type { CommentThread } from '@/integration/comments'
import type { AppId } from '@/integration/types'
import { createStore, useStore } from '@/lib/store'
import { mentionsPerson } from '@/lib/mentions'

export type NotificationKind = 'mention' | 'reply' | 'comment' | 'share'

export interface Actor {
  id: string
  name: string
  color: string
  ai?: boolean
}

export interface OfficeNotification {
  id: string
  kind: NotificationKind
  docId: string
  docTitle: string
  app: AppId
  actor: Actor
  /** Comment text, or empty for shares. */
  text: string
  threadId?: string
  createdAt: number
  read: boolean
}

interface State {
  userId: string | null
  items: OfficeNotification[]
  /** Ids already shown once (cleared ones included), newest last. */
  seen: string[]
}

const KEY = 'chuk-office.notifications.v1.'
const MAX_ITEMS = 200
const MAX_SEEN = 2000

export const notificationsStore = createStore<State>({ userId: null, items: [], seen: [] })

function persist() {
  const s = notificationsStore.get()
  if (!s.userId) return
  try {
    localStorage.setItem(KEY + s.userId, JSON.stringify({ items: s.items, seen: s.seen }))
  } catch {
    /* private mode */
  }
}

/** Load the list of one person (called when the person changes). */
export function loadNotifications(userId: string) {
  if (notificationsStore.get().userId === userId) return
  let items: OfficeNotification[] = []
  let seen: string[] = []
  try {
    const raw = localStorage.getItem(KEY + userId)
    if (raw) {
      const p = JSON.parse(raw) as { items?: OfficeNotification[]; seen?: string[] }
      items = Array.isArray(p.items) ? p.items : []
      seen = Array.isArray(p.seen) ? p.seen : []
    }
  } catch {
    /* broken entry: start empty */
  }
  notificationsStore.set({ userId, items, seen })
}

export function useNotifications<S>(sel: (s: State) => S): S {
  return useStore(notificationsStore, sel)
}

export function unreadCount(items: OfficeNotification[]) {
  return items.filter((n) => !n.read).length
}

/** Add notifications not seen before. Returns the ones that were new. */
export function addNotifications(list: OfficeNotification[]): OfficeNotification[] {
  const s = notificationsStore.get()
  const seen = new Set(s.seen)
  const fresh = list.filter((n) => !seen.has(n.id))
  if (fresh.length === 0) return []
  const items = [...fresh, ...s.items].sort((a, b) => b.createdAt - a.createdAt).slice(0, MAX_ITEMS)
  const nextSeen = [...s.seen, ...fresh.map((n) => n.id)].slice(-MAX_SEEN)
  notificationsStore.set({ items, seen: nextSeen })
  persist()
  return fresh
}

export function markRead(id: string) {
  notificationsStore.set((s) => ({ items: s.items.map((n) => (n.id === id ? { ...n, read: true } : n)) }))
  persist()
}

export function markAllRead() {
  notificationsStore.set((s) => ({ items: s.items.map((n) => (n.read ? n : { ...n, read: true })) }))
  persist()
}

/** Mark the notifications of one thread read (the person looked at it). */
export function markThreadRead(docId: string, threadId: string) {
  const s = notificationsStore.get()
  if (!s.items.some((n) => n.docId === docId && n.threadId === threadId && !n.read)) return
  notificationsStore.set({ items: s.items.map((n) => (n.docId === docId && n.threadId === threadId ? { ...n, read: true } : n)) })
  persist()
}

export function clearNotifications() {
  notificationsStore.set({ items: [] })
  persist()
}

/** For tests. */
export function resetNotificationsForTests() {
  notificationsStore.set({ userId: null, items: [], seen: [] })
}

export interface DocRef {
  id: string
  title: string
  app: AppId
  /** True when the person owns the document (new comments notify the owner). */
  mine: boolean
}

/**
 * Notifications for one person from the comment threads of one document.
 * Pure: the caller adds them (ids are stable, so this can run on every change).
 *
 *   mention  a thread or reply names the person (@Name, or the editor's mention list)
 *   reply    someone else answered in a thread the person started or answered in
 *   comment  someone else started a thread in a document the person owns
 */
export function deriveCommentNotifications(threads: CommentThread[], me: { id: string; name: string }, doc: DocRef): OfficeNotification[] {
  const out: OfficeNotification[] = []
  const base = { docId: doc.id, docTitle: doc.title, app: doc.app, read: false }
  const actorOf = (a: CommentThread['author']): Actor => ({ id: a.id, name: a.name, color: a.color, ...(a.ai ? { ai: true } : {}) })
  for (const t of threads) {
    const mineThread = t.author.id === me.id
    if (!mineThread) {
      if (mentionsPerson(t.text, me.name, t.mentions)) out.push({ ...base, id: `mention:${doc.id}:${t.id}`, kind: 'mention', actor: actorOf(t.author), text: t.text, threadId: t.id, createdAt: t.createdAt })
      else if (doc.mine) out.push({ ...base, id: `comment:${doc.id}:${t.id}`, kind: 'comment', actor: actorOf(t.author), text: t.text, threadId: t.id, createdAt: t.createdAt })
    }
    let involved = mineThread
    for (const r of t.replies) {
      if (r.author.id === me.id) {
        involved = true
        continue
      }
      if (mentionsPerson(r.text, me.name, r.mentions)) out.push({ ...base, id: `mention:${doc.id}:${t.id}:${r.id}`, kind: 'mention', actor: actorOf(r.author), text: r.text, threadId: t.id, createdAt: r.createdAt })
      else if (involved) out.push({ ...base, id: `reply:${doc.id}:${t.id}:${r.id}`, kind: 'reply', actor: actorOf(r.author), text: r.text, threadId: t.id, createdAt: r.createdAt })
    }
  }
  return out
}

/** A document someone shared with this person (opened through a link or the host app). */
export function shareNotification(doc: { id: string; title: string; app: AppId }, owner: Actor, at = Date.now()): OfficeNotification {
  return { id: `share:${doc.id}`, kind: 'share', docId: doc.id, docTitle: doc.title, app: doc.app, actor: owner, text: '', createdAt: at, read: false }
}
