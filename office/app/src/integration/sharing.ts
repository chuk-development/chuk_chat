/*
 * Sharing with people: contacts, invites, roles, link expiry, single-link
 * revoke, safety numbers.
 *
 * The functions that need the server (key wrap for an account, server-side
 * expiry, per-link keys) come from the sync adapter (`./sync`) when it has
 * them; their names and shapes are in office/INTEGRATION_REQUESTS.md (item 8).
 * Each is looked up at run time, so the UI can ask `capabilities()` and show
 * "Folgt" only for what is really missing. e2e builds can put a test backend
 * on `window.__chukOfficeSharing` (the same names).
 */
import { sha256 } from '@office/crypto'

import type { LinkRole, ShareLinkInfo, StoredKeys } from './crypto'
import * as sync from './sync'
import type { AppId, OfficeUser } from './types'

/** A function of the sync adapter that may not be there (looked up by name, so a rename only turns a feature off). */
function fromSync<F>(name: string): F | undefined {
  const mod: Record<string, unknown> = sync as never
  const v = mod[name]
  return typeof v === 'function' ? (v as F) : undefined
}

/* Protocol 3 functions of the sync adapter (office/app/src/integration/sync.ts). */

export type ShareReadiness = 'ready' | 'local' | 'registering' | 'auth_required' | 'failed'

export const links3 = {
  /** Link with its own server record: role (also comment), expiry, password, single revoke. */
  create: () => fromSync<(o: { doc: { id: string; keys: StoredKeys; app: AppId }; role: LinkRole; expiresAt?: number | null; password?: string; user?: OfficeUser }) => Promise<ShareLinkInfo>>('createShareLink'),
  revoke: () => fromSync<(o: { doc: { id: string; keys: StoredKeys }; link: ShareLinkInfo }) => Promise<void>>('revokeShareLink'),
  readiness: (docId: string): ShareReadiness => fromSync<(id: string) => ShareReadiness>('shareReadiness')?.(docId) ?? 'ready',
  onReadiness: (cb: (docId: string, s: ShareReadiness) => void): (() => void) => fromSync<(cb: (docId: string, s: ShareReadiness) => void) => () => void>('onShareReadiness')?.(cb) ?? (() => {}),
}

export const account3 = {
  /** Signed in with an account (host app): invites can go out. */
  ready: () => fromSync<() => boolean>('hasAccount')?.() === true,
  invite: () => fromSync<(o: { doc: { id: string; title: string; app: AppId }; userId: string; role: LinkRole; name?: string; fromName?: string; expectFingerprint?: string }) => Promise<{ fingerprint: string; memberKey: string }>>('inviteAccount'),
  own: () => fromSync<() => Promise<string>>('ownFingerprint'),
  of: () => fromSync<(userId: string) => Promise<string>>('accountFingerprint'),
}

export interface Contact {
  id: string
  name: string
  email?: string
  color?: string
  /** Account public key (base64url), when the source knows it. */
  publicKey?: string
}

/** Where the share dialog finds people. Several sources can be registered. */
export interface ContactsSource {
  id: string
  label: string
  search(query: string): Promise<Contact[]> | Contact[]
}

const sources = new Map<string, ContactsSource>()

export function registerContactsSource(src: ContactsSource): () => void {
  sources.set(src.id, src)
  return () => {
    if (sources.get(src.id) === src) sources.delete(src.id)
  }
}

/** A fixed list as a source (host app list, settings, tests). */
export function listSource(id: string, label: string, list: () => Contact[]): ContactsSource {
  return { id, label, search: (q) => filterContacts(list(), q) }
}

export function filterContacts(list: Contact[], query: string): Contact[] {
  const q = query.trim().toLocaleLowerCase('de')
  const words = q.split(/\s+/).filter(Boolean)
  return list.filter((c) => {
    const hay = `${c.name} ${c.email ?? ''}`.toLocaleLowerCase('de')
    return words.every((w) => hay.includes(w))
  })
}

/** Search every source; one entry per person (id, else e-mail), in source order. */
export async function searchContacts(query: string, exclude: string[] = []): Promise<Contact[]> {
  const out: Contact[] = []
  const seen = new Set(exclude.map((x) => x.toLowerCase()))
  for (const src of sources.values()) {
    let found: Contact[] = []
    try {
      found = await src.search(query)
    } catch {
      continue
    }
    for (const c of found) {
      const keys = [c.id, c.email].filter(Boolean).map((x) => x!.toLowerCase())
      const dup = keys.some((k) => seen.has(k))
      keys.forEach((k) => seen.add(k))
      if (!dup) out.push(c)
    }
  }
  return out
}

export const isEmail = (s: string) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s.trim())

/* Server side (sync adapter) */

export interface MemberRecord {
  memberId: string
  name: string
  email?: string
  role: LinkRole
  publicKey?: string
  addedAt: number
}

export interface SharingBackend {
  inviteMember?(o: { docId: string; keys: StoredKeys; contact: Contact; role: LinkRole }): Promise<{ memberId: string; publicKey?: string }>
  setMemberRole?(o: { docId: string; keys: StoredKeys; memberId: string; role: LinkRole }): Promise<void>
  removeMember?(o: { docId: string; keys: StoredKeys; memberId: string }): Promise<{ keys?: StoredKeys }>
  listMembers?(o: { docId: string; keys: StoredKeys }): Promise<MemberRecord[]>
  setLinkExpiry?(o: { docId: string; keys: StoredKeys; slot: string; expiresAt: number | null }): Promise<void>
  createKeyLink?(o: { docId: string; keys: StoredKeys; role: LinkRole; expiresAt?: number | null }): Promise<{ fragment: string; linkId: string }>
  revokeLink?(o: { docId: string; keys: StoredKeys; linkId: string }): Promise<void>
  commenterLinks?: boolean
}

declare global {
  interface Window {
    /** e2e builds: a test sharing backend (same names as the sync adapter). */
    __chukOfficeSharing?: SharingBackend
  }
}

const NAMES = ['inviteMember', 'setMemberRole', 'removeMember', 'listMembers', 'setLinkExpiry', 'createKeyLink', 'revokeLink'] as const

export function backend(): SharingBackend {
  const test = typeof window !== 'undefined' && (import.meta.env?.DEV || import.meta.env?.MODE === 'e2e') ? window.__chukOfficeSharing : undefined
  const src = (test ?? sync) as unknown as Record<string, unknown>
  const out: SharingBackend = {}
  for (const n of NAMES) if (typeof src[n] === 'function') (out as Record<string, unknown>)[n] = src[n]
  if (src.commenterLinks === true) out.commenterLinks = true
  return out
}

export interface Capabilities {
  invite: boolean
  roles: boolean
  commenter: boolean
  linkExpiry: boolean
  keyLinkExpiry: boolean
  revokeSingleKeyLink: boolean
  serverMembers: boolean
}

export function capabilities(b: SharingBackend = backend(), useSync = true): Capabilities {
  const records = useSync && !!links3.create()
  return {
    invite: !!b.inviteMember || (useSync && !!account3.invite() && account3.ready()),
    roles: !!b.setMemberRole,
    commenter: !!b.commenterLinks || records,
    linkExpiry: !!b.setLinkExpiry || records,
    keyLinkExpiry: !!b.createKeyLink || records,
    revokeSingleKeyLink: !!b.revokeLink || (useSync && !!links3.revoke()),
    serverMembers: !!b.listMembers,
  }
}

/* Safety numbers (like Signal): both people compare the same 60 digits. */

async function digits30(key: string, salt: string): Promise<string> {
  // 5 rounds of SHA-256 over salt + key, then 30 digits from 6 x 5 bytes.
  let h: Uint8Array = new TextEncoder().encode(`${salt}\u0000${key}`)
  for (let i = 0; i < 5; i++) h = await sha256(new Uint8Array([...h, ...new TextEncoder().encode(key)]))
  let out = ''
  for (let i = 0; i < 6; i++) {
    const n = h[i * 5] * 2 ** 32 + h[i * 5 + 1] * 2 ** 24 + h[i * 5 + 2] * 2 ** 16 + h[i * 5 + 3] * 2 ** 8 + h[i * 5 + 4]
    out += String(n % 100000).padStart(5, '0')
  }
  return out
}

/**
 * Safety number of two keys: 60 digits in 12 groups of 5. The same for
 * both sides (the two halves are sorted), so two people can read it to each
 * other or compare it on two screens. A different number means one side
 * sees another key than the other (a server put itself in between).
 */
export async function safetyNumber(a: string, b: string, context = 'chuk-office'): Promise<string[]> {
  const [x, y] = [await digits30(a, context), await digits30(b, context)].sort()
  return (x + y).match(/.{5}/g)!
}

/** Short form of one key (document fingerprint style): "A1B2 C3D4 E5F6 7890". */
export async function keyFingerprint(key: string): Promise<string> {
  const h = await sha256(new TextEncoder().encode(key))
  return Array.from(h.slice(0, 8), (b) => b.toString(16).padStart(2, '0'))
    .join('')
    .toUpperCase()
    .match(/.{4}/g)!
    .join(' ')
}
