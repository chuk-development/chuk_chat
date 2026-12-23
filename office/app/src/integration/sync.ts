/*
 * Adapter for @office/sync: create and open documents against the blind relay
 * (office/server), password links, version history.
 *
 * Protocol 3 (2026-12-23): documents are made offline-first (no server
 * needed, the registration is queued); the sync URL and token can change at
 * run time (setSyncConfig, or window.__chukOfficeServer from the bridge);
 * share links with a record (role incl. "Kann kommentieren", expiry, revoke
 * one link); invites by account; members and signed authors.
 *
 * Extras the shell keeps in the shared (encrypted) Y.Doc itself, so every
 * person with access sees them and the server never does:
 *   map "officeMeta"      app, title
 *   map "officeVersions"  version id -> { label?, summary?, auto? }
 *                         (names for existing versions; the server API only
 *                         takes a label on create, see INTEGRATION_REQUESTS.md)
 */
import {
  AccountIndex,
  acceptInvite as syncAcceptInvite,
  configure,
  createLink,
  createLocalDocument,
  ensureRegistered as syncEnsureRegistered,
  getDocMeta,
  listLinks,
  onRegistration,
  openDocument as syncOpen,
  registerPending,
  registrationState,
  removePasswordLink,
  revokeLink,
  setLinkPolicy,
  setPasswordLink,
  SyncHttpError,
  unlockPasswordLink,
  WrongPasswordError,
  type EntryAuthor,
  type Invite,
  type MemberInfo,
  type OpenedDocument as SyncOpened,
  type RegistrationState,
  type VersionInfo as SyncVersion,
} from '@office/sync'
import * as Y from 'yjs'

import { getAccessTokenOrNull, onAccessToken } from './auth'
import { canComment, linkOrigin, newSlot, passwordFragment, publicKeyFingerprint, randomId, recordFragment, toStoredKeys, type LinkRole, type ShareLinkInfo, type StoredKeys } from './crypto'
import type { AppId, EditorBlobs, OfficeUser, OpenedDocument, SyncStatus, VersionInfo } from './types'

/** The adapters are real. (Kept for the info pane and older code paths.) */
export const PLACEHOLDER = false

declare global {
  interface Window {
    /** Test and host override of the server URL (e2e builds, Flutter host). */
    __chukOfficeServer?: string
  }
}

let configuredUrl: string | null = null

function serverUrl(): string {
  if (configuredUrl) return configuredUrl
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

/* Runtime config: the Flutter host sends the sync URL and the access token after the page loaded. */

const syncToken = async () => getAccessTokenOrNull() ?? ''

/**
 * Sets the sync server and/or the token source at run time. Open documents
 * move to the new server (they reconnect); documents made offline that wait
 * for a sign-in are registered with the new token. `accessToken: null` keeps
 * the token from integration/auth.ts (setAccessToken) as the source.
 */
export function setSyncConfig(c: { syncUrl?: string; accessToken?: (() => string | Promise<string>) | null }): void {
  if (c.syncUrl) {
    configuredUrl = c.syncUrl
    if (typeof window !== 'undefined') windowUrl = c.syncUrl
  }
  configure({ ...(c.syncUrl ? { serverUrl: c.syncUrl } : {}), ...('accessToken' in c ? { accessToken: c.accessToken ?? syncToken } : {}) })
  if (c.syncUrl || c.accessToken !== undefined) void registerPendingDocuments()
}

let windowUrl: string | undefined
// The bridge (src/bridge/host.ts, setConfig) and the e2e tests set window.__chukOfficeServer:
// follow it at run time, so open documents move too.
if (typeof window !== 'undefined') {
  const desc = Object.getOwnPropertyDescriptor(window, '__chukOfficeServer')
  if (!desc || desc.configurable) {
    windowUrl = window.__chukOfficeServer
    try {
      Object.defineProperty(window, '__chukOfficeServer', {
        configurable: true,
        get: () => windowUrl,
        set: (v: string | undefined) => {
          windowUrl = v
          if (v) {
            configuredUrl = null
            configure({ serverUrl: v })
            void registerPendingDocuments()
          }
        },
      })
    } catch {
      /* a frozen window: read at call time only */
    }
  }
}
configure({ accessToken: syncToken })
onAccessToken(() => {
  configure({ accessToken: syncToken })
  void registerPendingDocuments()
})
if (typeof window !== 'undefined') window.addEventListener('online', () => void registerPendingDocuments())

/** Registers every document made offline on this device (on start, when the network or the sign-in comes back). */
export async function registerPendingDocuments(): Promise<Record<string, RegistrationState>> {
  try {
    return await registerPending({ serverUrl: serverUrl(), accessToken: syncToken })
  } catch {
    return {}
  }
}
if (typeof window !== 'undefined') setTimeout(() => void registerPendingDocuments(), 1000)

/** Share readiness of a document: 'ready' (on the server), else why not yet. */
export type ShareReadiness = 'ready' | 'local' | 'registering' | 'auth_required' | 'failed'

export function shareReadiness(docId: string): ShareReadiness {
  const s = registrationState(docId)
  return s === 'registered' ? 'ready' : s
}

/** Called on every change of a document's share readiness. */
export function onShareReadiness(cb: (docId: string, state: ShareReadiness) => void): () => void {
  return onRegistration((id, s) => cb(id, s === 'registered' ? 'ready' : s))
}

/** German text for the UI, per readiness state. */
export const SHARE_READINESS_TEXT: Record<ShareReadiness, string> = {
  ready: 'Bereit zum Teilen.',
  local: 'Nur auf diesem Gerät. Zum Teilen wird das Dokument hochgeladen, sobald eine Verbindung besteht.',
  registering: 'Wird auf dem Server angelegt …',
  auth_required: 'Zum Teilen bitte in der Chuk-App anmelden.',
  failed: 'Das Dokument konnte nicht auf dem Server angelegt werden.',
}

/** Registers a document made offline now (before sharing). Throws an Error with `code` ('offline', 'auth_required', 'failed') and a German message. */
export async function ensureRegistered(docId: string): Promise<void> {
  try {
    await syncEnsureRegistered(docId, { serverUrl: serverUrl(), accessToken: syncToken })
  } catch (e) {
    const code = (e as { code?: string }).code ?? 'failed'
    const st: ShareReadiness = code === 'offline' ? 'local' : code === 'auth_required' ? 'auth_required' : 'failed'
    throw Object.assign(new Error(SHARE_READINESS_TEXT[st]), { code })
  }
}

export class OfflineError extends Error {
  constructor() {
    super('Keine Verbindung zum Server. Neue Dokumente brauchen eine Verbindung.')
    this.name = 'OfflineError'
  }
}

/**
 * Makes a new document offline-first: id, all keys, the owner key and the
 * first member list are made on this device and the call returns at once (no
 * server needed). The signed registration waits in IndexedDB and is sent in
 * the background (now if there is a connection, else when the document is
 * opened online, on `online`, on a new token or sync URL). The encrypted
 * metadata record (title, type, owner name) travels with it.
 */
export async function createDocument(meta?: { app: AppId; title: string; ownerName: string; ownerId?: string }): Promise<{ docId: string; keys: StoredKeys }> {
  const r = await createLocalDocument({
    serverUrl: serverUrl(),
    accessToken: syncToken,
    ...(meta ? { meta: { title: meta.title, type: meta.app, ownerName: meta.ownerName }, user: { id: meta.ownerId ?? '', name: meta.ownerName } } : {}),
  })
  void r.registered.catch(() => {})
  return { docId: r.docId, keys: toStoredKeys(r.keys) }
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
  // protocol 3: the signed author (member list) wins over the name the writer put into the version
  const signed = v.signedBy
  const authorName = signed?.name || v.author || (signed === null ? 'Jemand mit Bearbeiten-Link' : 'Unbekannt')
  return {
    id: v.id,
    createdAt: v.createdAt,
    label,
    author: { id: signed?.id || v.authorId, name: authorName, ai: v.authorId === 'ai' },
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
  // protocol 3 (all additive)
  /** May add comments (editors and the comment role). */
  canComment: boolean
  /** Own role: owner, edit, comment, view; 'link' = edit link without own key; null = view link. */
  role(): 'owner' | 'edit' | 'comment' | 'view' | 'link' | null
  /** Share readiness (a document made offline is 'local' until the server has it). */
  readiness(): ShareReadiness
  /** Verified member list with names. */
  members(): MemberInfo[]
  onMembers(cb: () => void): () => void
  /** Who wrote the entries between two log positions (version history "who changed what"). */
  authors(fromSeq: number, toSeq: number): Promise<{ authors: (EntryAuthor & { entries: number })[]; linked: boolean }>
  /** Authors of the changes up to a version (since the version before). */
  versionAuthors(id: string): Promise<(EntryAuthor & { entries: number })[]>
}

/** Open handles by document id (comment links and invites need the open document: they change the member list). */
const liveHandles = new Map<string, Set<RealOpened>>()
const live = {
  /** The best open handle of a document: the owner's, else a writer's, else any. */
  get(docId: string): RealOpened | undefined {
    const all = [...(liveHandles.get(docId) ?? [])]
    return all.find((h) => h.role() === 'owner') ?? all.find((h) => !h.readOnly) ?? all[0]
  },
  add(docId: string, h: RealOpened) {
    let set = liveHandles.get(docId)
    if (!set) liveHandles.set(docId, (set = new Set()))
    set.add(h)
  },
  remove(docId: string, h: RealOpened) {
    const set = liveHandles.get(docId)
    set?.delete(h)
    if (set && !set.size) liveHandles.delete(docId)
  },
}

export async function openDocument(opts: OpenOptions): Promise<RealOpened> {
  const o = await syncOpen({
    docId: opts.docId,
    keys: opts.keys,
    user: opts.user,
    offline: opts.offline ?? true,
    serverUrl: serverUrl(),
    // follow setSyncConfig / the bridge at run time
    followConfig: true,
    accessToken: syncToken,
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
    destroy: () => {
      live.remove(opts.docId, handle)
      o.destroy()
    },
    readOnly: o.readOnly,
    whenSynced: () => o.whenSynced(),
    onError: (cb) => o.onError(cb),
    pending: () => o.provider.pendingCount,
    raw: o,
    get canComment() {
      return o.canComment
    },
    role: () => o.role(),
    readiness: () => shareReadiness(opts.docId),
    members: () => o.members.list(),
    onMembers: (cb) => o.members.onChange(cb),
    authors: (from, to) => o.authors(from, to),
    versionAuthors: async (id) => (await o.versions.changes(id)).authors,
  }
  live.add(opts.docId, handle)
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
  await ensureRegistered(opts.docId)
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

/* Share links with a record (protocol 3): role, expiry, revoke one link alone */

/** Our link role names -> the server's. */
const SERVER_ROLE: Record<LinkRole, 'view' | 'comment' | 'edit'> = { viewer: 'view', commenter: 'comment', editor: 'edit' }

/**
 * Makes a share link with its own record on the server: role (also
 * "Kann kommentieren"), optional expiry date, optional password, revocable
 * on its own. Registers a document made offline first (throws with a German
 * message and `code` when that is not possible now). A comment link adds its
 * own comment key to the member list, so it needs the owner's open document
 * (or opens it for a moment).
 */
export async function createShareLink(opts: {
  doc: { id: string; keys: StoredKeys; app: AppId }
  role: LinkRole
  expiresAt?: number | null
  password?: string
  user?: OfficeUser
  /** Also stop older links without a record (only links with a record and members can join from now on). */
  strict?: boolean
}): Promise<ShareLinkInfo> {
  const { doc } = opts
  await ensureRegistered(doc.id)
  let keys: StoredKeys
  let recordId: string
  if (opts.role === 'commenter') {
    const h = live.get(doc.id) ?? null
    const tmp = h ? null : await openDocument({ docId: doc.id, keys: doc.keys, user: opts.user ?? { id: 'owner', name: 'Besitzer', color: '#52525b' }, offline: true })
    const handle = h ?? tmp!
    try {
      await Promise.race([handle.whenSynced(), new Promise((_, rej) => setTimeout(() => rej(Object.assign(new Error(SHARE_READINESS_TEXT.local), { code: 'offline' })), 15000))])
      const r = await handle.raw.links.create({ role: 'comment', expiresAt: opts.expiresAt ?? null, label: 'Kommentar-Link' })
      keys = toStoredKeys(r.keys as never)
      recordId = r.id
    } finally {
      tmp?.destroy()
    }
  } else {
    const r = await createLink({ serverUrl: serverUrl(), docId: doc.id, keys: doc.keys, role: SERVER_ROLE[opts.role], expiresAt: opts.expiresAt ?? null })
    keys = toStoredKeys(r.keys as never)
    recordId = r.id
  }
  let url: string
  let slot: string | undefined
  if (opts.password) {
    slot = newSlot()
    await setPasswordLink({ serverUrl: serverUrl(), docId: doc.id, keys: doc.keys, password: opts.password, slot, linkKeys: keys })
    url = `${linkOrigin()}/d/${doc.id}${passwordFragment(slot, doc.app)}`
  } else {
    url = `${linkOrigin()}/d/${doc.id}${recordFragment(keys, doc.app)}`
  }
  if (opts.strict) await setStrictLinks(doc, true)
  return { id: randomId(6), role: opts.role, url, passwordProtected: !!opts.password, ...(slot ? { slot } : {}), expiresAt: opts.expiresAt ?? null, createdAt: Date.now(), recordId }
}

/**
 * Revokes one link: its record (holders are out at once, nothing else
 * changes) and its password slot. Older links without a record can only be
 * stopped all together (setStrictLinks) or by "Alle Links widerrufen".
 */
export async function revokeShareLink(opts: { doc: { id: string; keys: StoredKeys }; link: ShareLinkInfo }): Promise<void> {
  const { doc, link } = opts
  if (link.recordId) {
    if (link.role === 'commenter') {
      // the comment key also leaves the member list (else it could still write comments on an 'open' document)
      const h = live.get(doc.id)
      const tmp = h && h.role() === 'owner' ? null : await openDocument({ docId: doc.id, keys: doc.keys, user: { id: 'owner', name: 'Besitzer', color: '#52525b' } })
      const handle = tmp ?? h!
      try {
        await Promise.race([handle.whenSynced(), new Promise((_, rej) => setTimeout(() => rej(Object.assign(new Error(SHARE_READINESS_TEXT.local), { code: 'offline' })), 15000))])
        await handle.raw.links.revoke(link.recordId)
      } finally {
        tmp?.destroy()
      }
    } else await revokeLink({ serverUrl: serverUrl(), docId: doc.id, keys: doc.keys, id: link.recordId })
  }
  if (link.slot) await removePasswordLink({ serverUrl: serverUrl(), docId: doc.id, keys: doc.keys, slot: link.slot }).catch(() => {})
}

/** Server view of the links: policy and every record (role, expiry, revoked). */
export async function listShareLinks(doc: { id: string; keys: StoredKeys }) {
  return listLinks({ serverUrl: serverUrl(), docId: doc.id, keys: doc.keys })
}

/**
 * strict = only links with a record (and members) can join; older links
 * without one stop working (their holders keep what they downloaded). Owner
 * only.
 */
export async function setStrictLinks(doc: { id: string; keys: StoredKeys }, strict: boolean): Promise<void> {
  await setLinkPolicy({ serverUrl: serverUrl(), docId: doc.id, keys: doc.keys, policy: strict ? 'strict' : 'open' })
}

/** True when a link's expiry date has passed. */
export function isExpired(link: ShareLinkInfo, now = Date.now()): boolean {
  return link.expiresAt != null && link.expiresAt <= now
}

/* Invite by account (AccountIndex inbox). Needs the account secret from the host (derived from the chuk_chat user key) and a token. */

let account: AccountIndex | null = null

/** Turns on the account features (invites, the same document list on every device). `secret` >= 32 bytes, the same on all devices. */
export function configureAccount(opts: { secret: Uint8Array | string } | null): void {
  account = opts ? new AccountIndex({ serverUrl: serverUrl(), accessToken: syncToken, secret: opts.secret }) : null
  if (account) void account.publishBoxKey().catch(() => {})
}

export function hasAccount(): boolean {
  return !!account
}

function needAccount(): AccountIndex {
  if (!account) throw Object.assign(new Error('Einladen mit Konto braucht die Anmeldung in der Chuk-App.'), { code: 'no_account' })
  return account
}

/**
 * The fingerprint of the key the server hands out for an account. The server
 * could hand out its own key and read the invitation: show this value and
 * let both people compare it (the other person sees its own in ownFingerprint()).
 */
export async function accountFingerprint(userId: string): Promise<string> {
  return (await needAccount().lookup(userId)).fingerprint
}

export async function ownFingerprint(): Promise<string> {
  return needAccount().ownFingerprint()
}

/**
 * Invites a Chuk Chat account (user id; the app resolves names) with a role.
 * The owner's open document adds a member key; the keys go sealed to the
 * account's box key into its inbox. `expectFingerprint`: refuse when the
 * server hands out another key than the one compared out of band.
 */
export async function inviteAccount(opts: {
  doc: { id: string; title: string; app: AppId }
  userId: string
  role: LinkRole
  name?: string
  fromName?: string
  expectFingerprint?: string
}): Promise<{ fingerprint: string; memberKey: string }> {
  const h = live.get(opts.doc.id)
  if (!h) throw Object.assign(new Error('Das Dokument muss geöffnet sein.'), { code: 'not_open' })
  await ensureRegistered(opts.doc.id)
  const r = await needAccount().invite({
    source: h.raw,
    to: opts.userId,
    role: SERVER_ROLE[opts.role],
    name: opts.name,
    title: opts.doc.title,
    type: opts.doc.app,
    fromName: opts.fromName,
    expectFingerprint: opts.expectFingerprint,
  })
  return { fingerprint: r.boxFingerprint, memberKey: r.inviteKey }
}

/** Invitations waiting for this account. */
export async function listInvitations(): Promise<Invite[]> {
  const a = needAccount()
  await a.sync()
  return a.invites()
}

/** Accepts: the document joins the account index with a fresh own member key (needs a connection). Returns id, app, title and keys for the local index. */
export async function acceptInvitation(id: number, user: OfficeUser): Promise<{ docId: string; app?: AppId; title?: string; keys: StoredKeys }> {
  const e = await syncAcceptInvite(needAccount(), id, { serverUrl: serverUrl(), user })
  const app = e.type === 'docs' || e.type === 'sheets' || e.type === 'slides' ? e.type : undefined
  return { docId: e.docId, app, title: e.title, keys: toStoredKeys(e.keys as never) }
}

export async function declineInvitation(id: number): Promise<void> {
  await needAccount().declineInvite(id)
}

/** Fingerprint of a member key in the member list ("who is this"), to compare out of band. */
export function memberFingerprint(key: string): string {
  return publicKeyFingerprint(key)
}

/** True when these keys may comment (re-exported for the panes). */
export { canComment }

/**
 * The encrypted blob store of an open document, in the shape the editors take
 * (`EditorProps.blobs`): pictures and videos go there, the Y.Doc keeps the ref.
 */
export function blobStore(o: RealOpened): EditorBlobs {
  const b = o.raw.blobs
  return {
    put: (bytes, mime) => b.put(bytes, mime),
    url: (ref) => b.url(ref),
    get: (ref) => b.get(ref),
  }
}
