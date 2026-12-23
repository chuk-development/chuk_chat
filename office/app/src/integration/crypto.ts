/*
 * Adapter for @office/crypto. PLACEHOLDER: random keys, no real wrapping.
 * Integration: replace the bodies with calls into '@office/crypto'
 * (keys, share link encode/decode, Argon2id wrap). Only this file may import it.
 */
import type { DocKeys } from './types'

export type LinkRole = 'viewer' | 'commenter' | 'editor'

export interface ShareLinkInfo {
  id: string
  role: LinkRole
  url: string
  passwordProtected: boolean
  /** Epoch ms or null. */
  expiresAt: number | null
  createdAt: number
}

export interface StoredKeys {
  docKey: string
  signKey?: string
  verifyKey: string
}

function b64url(bytes: Uint8Array): string {
  let s = ''
  for (const b of bytes) s += String.fromCharCode(b)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

export function randomId(bytes = 9): string {
  return b64url(crypto.getRandomValues(new Uint8Array(bytes)))
}

/** New key set for a document (placeholder: random strings). */
export async function generateDocKeys(): Promise<StoredKeys> {
  return { docKey: randomId(32), signKey: randomId(32), verifyKey: randomId(32) }
}

export function toStoredKeys(k: DocKeys): StoredKeys {
  return { docKey: typeof k.docKey === 'string' ? k.docKey : '[CryptoKey]', signKey: k.signKey, verifyKey: k.verifyKey }
}

/** Short, human readable key fingerprint for the info view ("A1B2 C3D4 …"). */
export async function fingerprint(keys: StoredKeys): Promise<string> {
  const data = new TextEncoder().encode(keys.verifyKey + ':' + keys.docKey)
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', data))
  const hex = Array.from(hash.slice(0, 8), (b) => b.toString(16).padStart(2, '0')).join('').toUpperCase()
  return hex.match(/.{4}/g)!.join(' ')
}

export const ENCRYPTION_DETAILS = {
  cipher: 'AES-256-GCM',
  keyWrap: 'Argon2id (Passwort-Links)',
  signature: 'Ed25519',
  keyLocation: 'Nur in diesem Browser und im Link-Fragment (#k=…), nie auf dem Server',
}

/** Create a share link. Password links carry no key in the URL. */
export async function createShareLink(opts: {
  docId: string
  keys: StoredKeys
  role: LinkRole
  password?: string
  expiresAt?: number | null
  origin?: string
}): Promise<ShareLinkInfo> {
  const origin = opts.origin ?? (typeof location !== 'undefined' ? location.origin : 'https://docs.chuk.chat')
  const linkKey = opts.role === 'editor' ? opts.keys.docKey : randomId(32)
  const fragment = opts.password ? 'pw' : `k=${linkKey}`
  return {
    id: randomId(6),
    role: opts.role,
    url: `${origin}/d/${opts.docId}#${fragment}`,
    passwordProtected: !!opts.password,
    expiresAt: opts.expiresAt ?? null,
    createdAt: Date.now(),
  }
}

/** Revoke a link (real: rotate the link key on the server). */
export async function revokeShareLink(_docId: string, _linkId: string): Promise<void> {
  void _docId
  void _linkId
}

/** Read `#k=…` or `#pw` from a share URL fragment. */
export function parseShareFragment(hash: string): { key?: string; password: boolean } {
  const h = hash.replace(/^#/, '')
  if (h === 'pw') return { password: true }
  const m = /(?:^|&)k=([A-Za-z0-9_-]+)/.exec(h)
  return { key: m?.[1], password: false }
}

/** Display form of a link: the key is masked. */
export function maskLink(url: string): string {
  return url.replace(/^https?:\/\//, '').replace(/#k=.*/, '#k=••••••')
}

/**
 * Give a person access: real flow wraps the document key for the
 * recipient's public key and stores the invite on the server.
 * Placeholder: checks the address and returns.
 */
export async function wrapKeyForRecipient(opts: { docId: string; keys: StoredKeys; email: string; role: LinkRole }): Promise<{ ok: true }> {
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(opts.email)) throw new Error('Ungültige E-Mail-Adresse')
  return { ok: true }
}

/** Remove a person: real flow rotates the document key. */
export async function revokeRecipient(_docId: string, _personId: string): Promise<void> {
  void _docId
  void _personId
}
