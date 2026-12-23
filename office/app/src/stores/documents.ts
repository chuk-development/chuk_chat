/*
 * Local document index (IndexedDB, mirrored in memory for rendering).
 * Holds title, type, owner, sharing state and the local key set per document.
 * The encrypted index sync (all devices of one account) comes later with @office/sync.
 */
import { del, get, getAll, put } from '@/db/idb'
import { createDocument } from '@/integration/sync'
import type { LinkRole, ShareLinkInfo, StoredKeys } from '@/integration/crypto'
import type { AppId } from '@/integration/types'
import { APPS } from '@/lib/apps'
import { findTemplate } from '@/lib/templates'
import { createStore, useStore } from '@/lib/store'

import { settingsStore } from './settings'

export interface Person {
  id: string
  name: string
  email?: string
  color: string
}

export type MemberRole = 'owner' | LinkRole

export interface Member {
  person: Person
  role: MemberRole
}

export interface DocEntry {
  id: string
  app: AppId
  title: string
  owner: Person
  createdAt: number
  updatedAt: number
  lastOpenedAt: number | null
  starred: boolean
  trashedAt: number | null
  folderId: string | null
  /** People with access besides the owner. */
  members: Member[]
  links: ShareLinkInfo[]
  template: string
  keys: StoredKeys
  /** Format of a pending import (the bytes are in the "imports" store). */
  pendingImport?: string | null
  /** Template the creator still has to write into the new document. */
  pendingTemplate?: string | null
}

export interface Folder {
  id: string
  name: string
  createdAt: number
}

export interface IndexState {
  loaded: boolean
  docs: DocEntry[]
  folders: Folder[]
}

export const indexStore = createStore<IndexState>({ loaded: false, docs: [], folders: [] })

export function useIndex<S>(selector: (s: IndexState) => S): S {
  return useStore(indexStore, selector)
}

export function me(): Person {
  const u = settingsStore.get().user
  return { id: u.id, name: u.name, color: u.color }
}

export function isMine(d: DocEntry, meId = me().id) {
  return d.owner.id === meId
}

export function isShared(d: DocEntry) {
  return d.members.length > 0 || d.links.length > 0
}

/* Query (pure, tested) */

export type HomeView = 'home' | 'starred' | 'shared' | 'trash' | 'folder'

export interface DocQuery {
  view: HomeView
  folderId?: string | null
  search?: string
  type?: AppId | 'all'
  owner?: 'any' | 'me' | 'others'
}

export function queryDocs(docs: DocEntry[], q: DocQuery, meId: string): DocEntry[] {
  const s = (q.search ?? '').trim().toLocaleLowerCase('de')
  return docs
    .filter((d) => {
      if (q.view === 'trash') {
        if (d.trashedAt == null) return false
      } else if (d.trashedAt != null) return false
      if (q.view === 'starred' && !d.starred) return false
      if (q.view === 'shared' && d.owner.id === meId) return false
      if (q.view === 'folder' && d.folderId !== (q.folderId ?? null)) return false
      if (q.type && q.type !== 'all' && d.app !== q.type) return false
      if (q.owner === 'me' && d.owner.id !== meId) return false
      if (q.owner === 'others' && d.owner.id === meId) return false
      if (s) {
        const hay = `${d.title} ${d.owner.name} ${APPS[d.app].label}`.toLocaleLowerCase('de')
        if (!s.split(/\s+/).every((w) => hay.includes(w))) return false
      }
      return true
    })
    .sort((a, b) => (q.view === 'trash' ? (b.trashedAt ?? 0) - (a.trashedAt ?? 0) : b.updatedAt - a.updatedAt))
}

/* Persistence */

function replaceDoc(next: DocEntry) {
  indexStore.set((s) => ({ docs: s.docs.some((d) => d.id === next.id) ? s.docs.map((d) => (d.id === next.id ? next : d)) : [next, ...s.docs] }))
  return put('documents', next)
}

export async function patchDoc(id: string, patch: Partial<DocEntry> | ((d: DocEntry) => Partial<DocEntry>)) {
  const cur = indexStore.get().docs.find((d) => d.id === id)
  if (!cur) throw new Error(`Dokument ${id} nicht gefunden`)
  const p = typeof patch === 'function' ? patch(cur) : patch
  await replaceDoc({ ...cur, ...p })
}

let loading: Promise<void> | null = null

/** Ids of the sample files the placeholder shell used to seed (removed on load). */
const OLD_DEMO_FOLDERS = new Set(['f-vertrieb', 'f-projekte', 'f-privat'])

/** Load the index once. Removes the old placeholder demo files. */
export function loadIndex(): Promise<void> {
  if (loading) return loading
  loading = (async () => {
    let [docs, folders] = await Promise.all([getAll<DocEntry>('documents'), getAll<Folder>('folders')])
    const demo = docs.filter((d) => d.id.startsWith('demo-'))
    if (demo.length) {
      for (const d of demo) await del('documents', d.id)
      docs = docs.filter((d) => !d.id.startsWith('demo-'))
      for (const f of folders.filter((x) => OLD_DEMO_FOLDERS.has(x.id) && !docs.some((d) => d.folderId === x.id))) await del('folders', f.id)
      folders = folders.filter((x) => !OLD_DEMO_FOLDERS.has(x.id) || docs.some((d) => d.folderId === x.id))
    }
    folders.sort((a, b) => a.name.localeCompare(b.name, 'de'))
    indexStore.set({ loaded: true, docs, folders })
  })()
  return loading
}

/** For tests. */
export function resetIndexForTests() {
  loading = null
  indexStore.set({ loaded: false, docs: [], folders: [] })
}

export async function createDoc(opts: { app: AppId; template?: string; title?: string; folderId?: string | null; pendingImport?: string | null }): Promise<DocEntry> {
  const title = opts.title?.trim() || (opts.template && !opts.template.endsWith('-blank') ? findTemplate(opts.template)?.name : undefined) || APPS[opts.app].untitled
  const { docId, keys } = await createDocument({ app: opts.app, title, ownerName: me().name })
  const now = Date.now()
  const entry: DocEntry = {
    id: docId,
    app: opts.app,
    title,
    owner: me(),
    createdAt: now,
    updatedAt: now,
    lastOpenedAt: null,
    starred: false,
    trashedAt: null,
    folderId: opts.folderId ?? null,
    members: [],
    links: [],
    template: opts.template ?? `${opts.app}-blank`,
    keys,
    pendingImport: opts.pendingImport ?? null,
    pendingTemplate: opts.template && !opts.template.endsWith('-blank') && opts.template !== 'import' ? opts.template : null,
  }
  await replaceDoc(entry)
  return entry
}

export const clearPendingTemplate = (id: string) => patchDoc(id, { pendingTemplate: null })

/** Create a document from an imported file; the editor reads the bytes on open. */
export async function importFile(file: { name: string; data: ArrayBuffer }, route: { app: AppId; format: string; title: string }, folderId?: string | null) {
  const entry = await createDoc({ app: route.app, title: route.title, folderId, pendingImport: route.format, template: 'import' })
  await put('imports', { name: file.name, format: route.format, data: file.data }, entry.id)
  return entry
}

export async function takePendingImport(id: string): Promise<{ name: string; format: string; data: ArrayBuffer } | null> {
  const v = await get<{ name: string; format: string; data: ArrayBuffer }>('imports', id)
  if (!v) return null
  await del('imports', id)
  await patchDoc(id, { pendingImport: null }).catch(() => {})
  return v
}

export const renameDoc = (id: string, title: string) => {
  const t = title.trim()
  if (!t) return Promise.resolve()
  return patchDoc(id, { title: t, updatedAt: Date.now() })
}
export const setStarred = (id: string, starred: boolean) => patchDoc(id, { starred })
export const trashDoc = (id: string) => patchDoc(id, { trashedAt: Date.now(), starred: false })
export const restoreDoc = (id: string) => patchDoc(id, { trashedAt: null })
export const moveToFolder = (id: string, folderId: string | null) => patchDoc(id, { folderId })
export const touchDoc = (id: string) => patchDoc(id, { lastOpenedAt: Date.now() })
export const markEdited = (id: string) => patchDoc(id, { updatedAt: Date.now() })
export const setMembers = (id: string, members: Member[]) => patchDoc(id, { members })
export const setLinks = (id: string, links: ShareLinkInfo[]) => patchDoc(id, { links })

export async function deleteForever(id: string) {
  indexStore.set((s) => ({ docs: s.docs.filter((d) => d.id !== id) }))
  await del('documents', id)
  await del('imports', id)
}

export async function emptyTrash() {
  const ids = indexStore.get().docs.filter((d) => d.trashedAt != null).map((d) => d.id)
  for (const id of ids) await deleteForever(id)
}

/** A copy with its own keys: the content (Y state) moves through the sync adapter. */
export async function duplicateDoc(id: string, opts: { title?: string; folderId?: string | null } = {}): Promise<DocEntry> {
  const src = indexStore.get().docs.find((d) => d.id === id)
  if (!src) throw new Error(`Dokument ${id} nicht gefunden`)
  const entry = await createDoc({ app: src.app, template: 'import', title: opts.title ?? `${src.title} (Kopie)`, folderId: opts.folderId ?? src.folderId })
  const { copyContent } = await import('@/integration/sync')
  await copyContent({ from: src, to: entry, user: me() })
  return entry
}

/** Add or update a document opened through a share link or the Flutter bridge. */
export async function upsertSharedDoc(opts: { id: string; app: AppId; title?: string; keys: StoredKeys; owner?: Person }): Promise<DocEntry> {
  const cur = indexStore.get().docs.find((d) => d.id === opts.id)
  if (cur) {
    const next = { ...cur, keys: opts.keys, title: opts.title ?? cur.title }
    await replaceDoc(next)
    return next
  }
  const now = Date.now()
  const entry: DocEntry = {
    id: opts.id,
    app: opts.app,
    title: opts.title ?? APPS[opts.app].untitled,
    owner: opts.owner ?? { id: 'unknown', name: 'Unbekannt', color: '#52525b' },
    createdAt: now,
    updatedAt: now,
    lastOpenedAt: now,
    starred: false,
    trashedAt: null,
    folderId: null,
    members: [],
    links: [],
    template: `${opts.app}-blank`,
    keys: opts.keys,
  }
  await replaceDoc(entry)
  return entry
}

/* Folders */

export async function createFolder(name: string): Promise<Folder> {
  const f: Folder = { id: crypto.randomUUID().slice(0, 8), name: name.trim() || 'Neuer Ordner', createdAt: Date.now() }
  indexStore.set((s) => ({ folders: [...s.folders, f].sort((a, b) => a.name.localeCompare(b.name, 'de')) }))
  await put('folders', f)
  return f
}

export async function renameFolder(id: string, name: string) {
  const f = indexStore.get().folders.find((x) => x.id === id)
  if (!f || !name.trim()) return
  const next = { ...f, name: name.trim() }
  indexStore.set((s) => ({ folders: s.folders.map((x) => (x.id === id ? next : x)) }))
  await put('folders', next)
}

/** Delete a folder; its documents move to the top level. */
export async function deleteFolder(id: string) {
  const docs = indexStore.get().docs.filter((d) => d.folderId === id)
  for (const d of docs) await moveToFolder(d.id, null)
  indexStore.set((s) => ({ folders: s.folders.filter((x) => x.id !== id) }))
  await del('folders', id)
}
