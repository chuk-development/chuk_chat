/*
 * Adapter for @office/crypto: share link fragments, key fingerprints.
 * Password links wrap the keys on the server through @office/sync
 * (Argon2id in this browser, the server only keeps the wrap).
 * Only files in src/integration/ import '@office/*'.
 */
import { decodeShareFragment, encodeShareFragment, fromB64u, keyFingerprint, newDocId, sha256 } from '@office/crypto'

import type { AppId, DocKeys } from './types'
import { hostConfig } from '@/bridge/host'

export type LinkRole = 'viewer' | 'commenter' | 'editor'

export interface ShareLinkInfo {
  id: string
  role: LinkRole
  url: string
  passwordProtected: boolean
  /** Server slot of a password link (for revoke). */
  slot?: string
  /** Epoch ms or null. */
  expiresAt: number | null
  createdAt: number
  /** Id of the link record on the server (protocol 3: expiry, single revoke). Absent for older links. */
  recordId?: string
}

/** Role of an own member key (protocol 3). */
export type MemberRole = 'owner' | 'edit' | 'comment' | 'view'

/** Keys as stored in the local index (base64url strings). */
export interface StoredKeys {
  docKey: string
  signKey?: string
  verifyKey: string
  /** Own Ed25519 member key (secret): writes are signed with it, so the history shows the real author. */
  memberKey?: string
  /** Role of `memberKey`. */
  role?: MemberRole
  /** Link credential `<id>.<secret>` of the link these keys came from (needed when the document allows only recorded links). */
  link?: string
}

export function randomId(bytes = 9): string {
  const b = crypto.getRandomValues(new Uint8Array(bytes))
  let s = ''
  for (const x of b) s += String.fromCharCode(x)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

export function toStoredKeys(k: DocKeys & { memberKey?: string; role?: MemberRole; link?: string }): StoredKeys {
  if (typeof k.docKey !== 'string') throw new Error('Der Dokumentschlüssel muss als Text vorliegen')
  return {
    docKey: k.docKey,
    ...(k.signKey ? { signKey: k.signKey } : {}),
    verifyKey: k.verifyKey,
    ...(k.memberKey ? { memberKey: k.memberKey } : {}),
    ...(k.role ? { role: k.role } : {}),
    ...(k.link ? { link: k.link } : {}),
  }
}

/** True when these keys allow writing (an edit link, the owner, or a member with role "edit"). */
export function canWrite(keys: StoredKeys): boolean {
  return !!keys.signKey || (!!keys.memberKey && (keys.role === 'owner' || keys.role === 'edit'))
}

/** True when these keys allow adding comments (writers and the comment role). */
export function canComment(keys: StoredKeys): boolean {
  return canWrite(keys) || (!!keys.memberKey && keys.role === 'comment')
}

/** The role these keys give, for labels ("Kann kommentieren" …). */
export function linkRoleOf(keys: StoredKeys): LinkRole {
  return canWrite(keys) ? 'editor' : canComment(keys) ? 'commenter' : 'viewer'
}

/** Short fingerprint of a public key (an account's box key, a member key) to compare out of band, e.g. "K3QF-9ZTA-M2XH-PW7C". */
export function publicKeyFingerprint(publicKey: string): string {
  return keyFingerprint(publicKey)
}

/**
 * Short, human readable fingerprint of the document's verify key
 * ("A1B2 C3D4 …"). Everyone with access sees the same value, so two people
 * can compare it to be sure they have the same document.
 */
export async function fingerprint(keys: StoredKeys): Promise<string> {
  let raw: Uint8Array
  try {
    raw = fromB64u(keys.verifyKey)
  } catch {
    raw = new TextEncoder().encode(keys.verifyKey)
  }
  const hash = await sha256(raw)
  const hex = Array.from(hash.slice(0, 8), (b) => b.toString(16).padStart(2, '0')).join('').toUpperCase()
  return hex.match(/.{4}/g)!.join(' ')
}

export const ENCRYPTION_DETAILS = {
  cipher: 'AES-256-GCM',
  keyWrap: 'Argon2id (Passwort-Links)',
  signature: 'Ed25519',
  keyLocation: 'Nur in diesem Browser und im Link-Fragment (#…), nie auf dem Server',
}

/** Link fragment with the keys (edit: sign key, view: verify key only) and the app hint. */
export function keyFragment(keys: StoredKeys, role: 'viewer' | 'editor', app: AppId): string {
  const f = role === 'editor' && keys.signKey ? { kind: 'key' as const, docKey: keys.docKey, signKey: keys.signKey, verifyKey: keys.verifyKey } : { kind: 'key' as const, docKey: keys.docKey, verifyKey: keys.verifyKey }
  return `${encodeShareFragment(f)}&a=${app}`
}

export function passwordFragment(slot: string, app: AppId): string {
  return `${encodeShareFragment({ kind: 'password', slot })}&a=${app}`
}

/** Origin for share links. Never a loopback or file: origin (SEC-02): inside
 *  the Flutter host the page runs on 127.0.0.1, so the host sends linkBase. */
export function linkOrigin(): string {
  const base = hostConfig.get().linkBase
  if (base) return base.replace(/\/$/, '')
  const o = typeof location !== 'undefined' ? location.origin : ''
  return /^https:\/\//.test(o) && !/\/\/(127\.|localhost|\[::1\])/.test(o) ? o : 'https://office.chuk.chat'
}

export type ParsedFragment =
  | { kind: 'none' }
  | { kind: 'invalid'; error: string }
  | { kind: 'keys'; keys: StoredKeys; app?: AppId }
  | { kind: 'password'; slot: string; app?: AppId }

/** Read a share link fragment: `#k=…&s=…`, `#k=…&v=…` or `#p=1&w=…`, each with an optional `&a=<app>`. */
export function parseShareFragment(hash: string): ParsedFragment {
  const h = hash.replace(/^#/, '')
  if (!h) return { kind: 'none' }
  const q = new URLSearchParams(h)
  const a = q.get('a')
  const app = a === 'docs' || a === 'sheets' || a === 'slides' ? a : undefined
  if (!q.has('k') && !q.has('p')) return { kind: 'none' }
  try {
    const f = decodeShareFragment(h)
    if (f.kind === 'password') return { kind: 'password', slot: f.slot, app }
    return {
      kind: 'keys',
      keys: {
        docKey: f.docKey,
        ...(f.signKey ? { signKey: f.signKey } : {}),
        verifyKey: f.verifyKey,
        ...(f.memberKey ? { memberKey: f.memberKey } : {}),
        ...(f.role ? { role: f.role } : {}),
        ...(f.link ? { link: f.link } : {}),
      },
      app,
    }
  } catch (e) {
    return { kind: 'invalid', error: e instanceof Error ? e.message : String(e) }
  }
}

/**
 * Link fragment for keys of a link record (from createShareLink): edit
 * (sign key), comment (comment member key) or view, plus `l=` and the app.
 */
export function recordFragment(keys: StoredKeys, app: AppId): string {
  // "#k=…&s=…" or "#k=…&v=…", then the record fields (m=, r=, l=), then "&a=<app>" last, like keyFragment
  return `${encodeShareFragment({
    kind: 'key',
    docKey: keys.docKey,
    verifyKey: keys.verifyKey,
    ...(keys.signKey ? { signKey: keys.signKey } : {}),
    ...(keys.memberKey ? { memberKey: keys.memberKey } : {}),
    // a view link needs no role: no sign key and no member key is a view link
    ...(keys.role && keys.role !== 'view' ? { role: keys.role } : {}),
    ...(keys.link ? { link: keys.link } : {}),
  })}&a=${app}`
}

/** Display form of a link: the keys are masked. */
export function maskLink(url: string): string {
  return url.replace(/^https?:\/\//, '').replace(/#(k|p)=.*/, (_m, k: string) => (k === 'p' ? '#Passwort-Link' : '#k=••••••'))
}

/** New slot name for a password link. */
export function newSlot(): string {
  return newDocId().slice(0, 12).replace(/[^A-Za-z0-9_-]/g, 'x')
}
