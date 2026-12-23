/*
 * Adapter for @office/crypto: share link fragments, key fingerprints.
 * Password links wrap the keys on the server through @office/sync
 * (Argon2id in this browser, the server only keeps the wrap).
 * Only files in src/integration/ import '@office/*'.
 */
import { decodeShareFragment, encodeShareFragment, fromB64u, newDocId, sha256 } from '@office/crypto'

import type { AppId, DocKeys } from './types'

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
}

/** Keys as stored in the local index (base64url strings). */
export interface StoredKeys {
  docKey: string
  signKey?: string
  verifyKey: string
}

export function randomId(bytes = 9): string {
  const b = crypto.getRandomValues(new Uint8Array(bytes))
  let s = ''
  for (const x of b) s += String.fromCharCode(x)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

export function toStoredKeys(k: DocKeys): StoredKeys {
  if (typeof k.docKey !== 'string') throw new Error('Der Dokumentschlüssel muss als Text vorliegen')
  return { docKey: k.docKey, ...(k.signKey ? { signKey: k.signKey } : {}), verifyKey: k.verifyKey }
}

/** True when these keys allow writing (an edit link or the owner). */
export function canWrite(keys: StoredKeys): boolean {
  return !!keys.signKey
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

export function linkOrigin(): string {
  return typeof location !== 'undefined' ? location.origin : 'https://office.chuk.chat'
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
    return { kind: 'keys', keys: { docKey: f.docKey, ...(f.signKey ? { signKey: f.signKey } : {}), verifyKey: f.verifyKey }, app }
  } catch (e) {
    return { kind: 'invalid', error: e instanceof Error ? e.message : String(e) }
  }
}

/** Display form of a link: the keys are masked. */
export function maskLink(url: string): string {
  return url.replace(/^https?:\/\//, '').replace(/#(k|p)=.*/, (_m, k: string) => (k === 'p' ? '#Passwort-Link' : '#k=••••••'))
}

/** New slot name for a password link. */
export function newSlot(): string {
  return newDocId().slice(0, 12).replace(/[^A-Za-z0-9_-]/g, 'x')
}
