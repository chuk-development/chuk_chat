/*
 * Adapter for @office/sync: create and open documents against the blind relay
 * (office/server), password links, version history.
 *
 * Extras the shell keeps in the shared (encrypted) Y.Doc itself, so every
 * person with access sees them and the server never does:
 *   map "officeMeta"      app, title
 *   map "officeVersions"  version id -> { label?, summary?, auto? }
 *                         (names for existing versions; the server API only
 *                         takes a label on create, see INTEGRATION_REQUESTS.md)
 */
import {
  createDocument as syncCreate,
  getDocMeta,
  openDocument as syncOpen,
  removePasswordLink,
  setPasswordLink,
  SyncHttpError,
  unlockPasswordLink,
  WrongPasswordError,
  type OpenedDocument as SyncOpened,
  type VersionInfo as SyncVersion,
} from '@office/sync'
import * as Y from 'yjs'

import { toStoredKeys, type StoredKeys } from './crypto'
import type { AppId, OfficeUser, OpenedDocument, SyncStatus, VersionInfo } from './types'

/** The adapters are real. (Kept for the info pane and older code paths.) */
export const PLACEHOLDER = false

declare global {
  interface Window {
    /** Test and host override of the server URL (e2e builds, Flutter host). */
    __chukOfficeServer?: string
  }
}

function serverUrl(): string {
  if (typeof window !== 'undefined') {
    if (window.__chukOfficeServer) return window.__chukOfficeServer
    try {
      const v = localStorage.getItem('chuk-office.server')
      if (v) return v
    } catch {
      /* private mode */
    }
  }
  return (import.meta.env?.VITE_OFFICE_SERVER as string | undefined) ?? 'ws://localhost:8787'
}

/** The server in use now (read at call time, so tests can point it elsewhere). */
export function getServerUrl(): string {
  return serverUrl()
}

export class OfflineError extends Error {
  constructor() {
    super('Keine Verbindung zum Server. Neue Dokumente brauchen eine Verbindung.')
    this.name = 'OfflineError'
  }
}

/**
 * Registers a new document on the server (verify key + read token hash only)
 * and stores the encrypted metadata record (title, type, owner name).
 */
export async function createDocument(meta?: { app: AppId; title: string; ownerName: string }): Promise<{ docId: string; keys: StoredKeys }> {
  try {
    const r = await syncCreate(serverUrl(), meta ? { meta: { title: meta.title, type: meta.app, ownerName: meta.ownerName } } : {})
    return { docId: r.docId, keys: toStoredKeys(r.keys) }
  } catch (e) {
    if (e instanceof TypeError) throw new OfflineError()
    throw e
  }
}

export interface OpenOptions {
  docId: string
  keys: StoredKeys
  user: OfficeUser
  offline?: boolean
}

export interface DocMeta {
  app?: AppId
  title?: string
}

/** Title, type and owner from the encrypted metadata record, before opening (needs only the keys). Null if none or offline. */
export async function fetchDocMeta(docId: string, keys: StoredKeys): Promise<{ app?: AppId; title?: string; ownerName?: string } | null> {
  try {
    const m = await getDocMeta({ serverUrl: serverUrl(), docId, keys })
    if (!m) return null
    const app = m.type === 'docs' || m.type === 'sheets' || m.type === 'slides' ? m.type : undefined
    return { app, title: m.title || undefined, ownerName: m.ownerName || undefined }
  } catch {
    return null
  }
}

/** Write the title into the encrypted metadata record too (editors only, needs a connection). */
export async function setTitleRecord(opened: OpenedDocument, title: string): Promise<void> {
  const meta = (opened as RealOpened).raw?.meta
  if (!meta || (opened as RealOpened).readOnly) return
  await meta.set({ title }).catch(() => {})
}

export function metaMap(doc: Y.Doc) {
  return doc.getMap<unknown>('officeMeta')
}

export function readMeta(doc: Y.Doc): DocMeta {
  const m = metaMap(doc)
  const app = m.get('app')
  const title = m.get('title')
  return { app: app === 'docs' || app === 'sheets' || app === 'slides' ? app : undefined, title: typeof title === 'string' ? title : undefined }
}

export function writeMeta(doc: Y.Doc, meta: DocMeta) {
  doc.transact(() => {
    const m = metaMap(doc)
    if (meta.app && m.get('app') !== meta.app) m.set('app', meta.app)
    if (meta.title !== undefined && m.get('title') !== meta.title) m.set('title', meta.title)
  }, { kind: 'meta' })
}

interface VersionExtra {
  label?: string
  summary?: string
  auto?: boolean
}

function versionMap(doc: Y.Doc) {
  return doc.getMap<VersionExtra>('officeVersions')
}

function mapVersion(doc: Y.Doc, v: SyncVersion): VersionInfo {
  const extra = versionMap(doc).get(v.id) ?? {}
  const label = extra.label ?? (v.label || undefined)
  return {
    id: v.id,
    createdAt: v.createdAt,
    label,
    author: { id: v.authorId, name: v.author || 'Unbekannt', ai: v.authorId === 'ai' },
    summary: extra.summary ?? (extra.auto ? 'Automatisch gespeichert' : label ? 'Benannte Version' : 'Manuell gespeichert'),
  }
}

export interface RealOpened extends OpenedDocument {
  readOnly: boolean
  whenSynced(): Promise<void>
  onError(cb: (e: { code: string; message: string }) => void): () => void
  /** Number of local changes the server has not confirmed. */
  pending(): number
  /** Raw handle (tests). */
  raw: SyncOpened
}

export async function openDocument(opts: OpenOptions): Promise<RealOpened> {
  const o = await syncOpen({
    serverUrl: serverUrl(),
    docId: opts.docId,
    keys: opts.keys,
    user: opts.user,
    offline: opts.offline ?? true,
  })
  const doc = o.doc
  const listVersions = async (): Promise<VersionInfo[]> => {
    const list = await o.versions.list()
    return list.map((v) => mapVersion(doc, v))
  }
  const create = async (label?: string, extra?: VersionExtra): Promise<VersionInfo> => {
    const v = await o.versions.create(label ?? '')
    if (extra && (extra.summary || extra.auto)) doc.transact(() => versionMap(doc).set(v.id, { ...extra, ...(label ? { label } : {}) }), { kind: 'meta' })
    return mapVersion(doc, v)
  }
  const handle: RealOpened = {
    doc,
    awareness: o.awareness,
    status: () => o.status() as SyncStatus,
    onStatus: (cb) => o.onStatus((s) => cb(s as SyncStatus)),
    versions: {
      list: listVersions,
      async create(label?: string) {
        await create(label)
      },
      async restore(id: string) {
        const all = await o.versions.list()
        const src = all.find((v) => v.id === id)
        await o.versions.restore(id)
        const when = src ? new Date(src.createdAt).toLocaleString('de-DE', { dateStyle: 'short', timeStyle: 'short' }) : ''
        await create('', { summary: `Wiederhergestellt: Version vom ${when}` }).catch(() => {})
      },
      load: (id: string) => o.versions.load(id),
    },
    destroy: () => o.destroy(),
    readOnly: o.readOnly,
    whenSynced: () => o.whenSynced(),
    onError: (cb) => o.onError(cb),
    pending: () => o.provider.pendingCount,
    raw: o,
  }
  exposeForTests(opts.docId, handle)
  return handle
}

/** Automatic version (marked as such in the history). */
export async function createAutoVersion(opened: OpenedDocument, summary?: string): Promise<void> {
  const o = opened as RealOpened
  const v = await o.raw.versions.create('')
  o.doc.transact(() => versionMap(o.doc).set(v.id, { auto: !summary, ...(summary ? { summary } : {}) }), { kind: 'meta' })
}

/** Name an existing version: signed metadata record of @office/sync when it has `rename`, else the Y.Doc map (see top of file). */
export async function nameVersion(opened: OpenedDocument, _docId: string, id: string, label: string): Promise<void> {
  const rename = ((opened as RealOpened).raw?.versions as { rename?: (id: string, label: string) => Promise<void> } | undefined)?.rename
  const map = versionMap(opened.doc)
  if (rename) {
    await rename(id, label)
    // Drop an older name from the fallback map, so the record wins.
    if (map.get(id)?.label !== undefined) opened.doc.transact(() => map.set(id, { ...map.get(id), label: undefined }), { kind: 'meta' })
    return
  }
  opened.doc.transact(() => map.set(id, { ...map.get(id), label }), { kind: 'meta' })
}

/* Password links */

export async function createPasswordLink(opts: { docId: string; keys: StoredKeys; password: string; slot: string; edit: boolean }): Promise<void> {
  await setPasswordLink({ serverUrl: serverUrl(), docId: opts.docId, keys: opts.keys, password: opts.password, slot: opts.slot, edit: opts.edit })
}

export async function deletePasswordLink(opts: { docId: string; keys: StoredKeys; slot: string }): Promise<void> {
  await removePasswordLink({ serverUrl: serverUrl(), docId: opts.docId, keys: opts.keys, slot: opts.slot })
}

export type UnlockResult = { ok: true; keys: StoredKeys } | { ok: false; error: string; retryAfterMs?: number }

export async function unlockWithPassword(opts: { docId: string; slot: string; password: string }): Promise<UnlockResult> {
  try {
    const k = await unlockPasswordLink({ serverUrl: serverUrl(), docId: opts.docId, password: opts.password, slot: opts.slot })
    return { ok: true, keys: toStoredKeys(k) }
  } catch (e) {
    if (e instanceof WrongPasswordError) return { ok: false, error: 'Falsches Passwort.' }
    if (e instanceof SyncHttpError && e.status === 429) return { ok: false, error: 'Zu viele Versuche. Bitte später erneut versuchen.', retryAfterMs: e.retryAfterMs }
    if (e instanceof SyncHttpError && e.status === 404) return { ok: false, error: 'Diesen Passwort-Link gibt es nicht mehr.' }
    if (e instanceof TypeError) return { ok: false, error: 'Keine Verbindung zum Server.' }
    return { ok: false, error: e instanceof Error ? e.message : String(e) }
  }
}

/* Test hooks (dev server and e2e builds only): the Yjs module, for tests that build updates. */
function exposeForTests(_docId: string, _h: RealOpened) {
  if (typeof window === 'undefined' || !(import.meta.env?.DEV || import.meta.env?.MODE === 'e2e')) return
  const w = window as unknown as { __chukOffice?: Record<string, unknown> }
  ;(w.__chukOffice ??= {}).Y = Y
}

/** Copy the content of one document into a new one (own keys; history and links stay behind). */
export async function copyContent(opts: { from: { id: string; keys: StoredKeys }; to: { id: string; keys: StoredKeys; title: string; app: AppId }; user: OfficeUser }): Promise<void> {
  const src = await openDocument({ docId: opts.from.id, keys: opts.from.keys, user: opts.user })
  try {
    await Promise.race([src.whenSynced(), new Promise((r) => setTimeout(r, 8000))])
    const tmp = new Y.Doc()
    Y.applyUpdate(tmp, Y.encodeStateAsUpdate(src.doc))
    tmp.getMap('officeVersions').clear()
    const state = Y.encodeStateAsUpdate(tmp)
    tmp.destroy()
    const dst = await openDocument({ docId: opts.to.id, keys: opts.to.keys, user: opts.user })
    try {
      Y.applyUpdate(dst.doc, state, { kind: 'copy' })
      writeMeta(dst.doc, { app: opts.to.app, title: opts.to.title })
      const until = Date.now() + 10_000
      while (Date.now() < until && (dst.status() !== 'synced' || dst.pending() > 0)) await new Promise((r) => setTimeout(r, 100))
      await (dst.raw.provider as unknown as { persistNow?: () => Promise<void> }).persistNow?.()
    } finally {
      dst.destroy()
    }
  } finally {
    src.destroy()
  }
}
