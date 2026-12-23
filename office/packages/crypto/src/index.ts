// @office/crypto: keys, AES-256-GCM, Argon2id key wrap, Ed25519, share links.
// Runs in browsers and in Node 22 (both have globalThis.crypto.subtle).

import { ed25519 } from '@noble/curves/ed25519.js';
import { argon2id } from 'hash-wasm';
import { concat, fromB64u, fromUtf8, own, randomBytes, toB64u, utf8 } from './bytes.js';

export * from './bytes.js';
export * from './messages.js';

const subtle = () => {
  const s = globalThis.crypto?.subtle;
  if (!s) throw new Error('WebCrypto (crypto.subtle) is not available');
  return s;
};

export class DecryptError extends Error {
  constructor(msg = 'decryption failed (wrong key, wrong context or tampered data)') {
    super(msg);
    this.name = 'DecryptError';
  }
}

// ---------------------------------------------------------------------------
// Document key (AES-256-GCM)

/** A raw doc key, a base64url string of it, or an extractable AES-GCM CryptoKey. */
export type DocKeyInput = CryptoKey | string | Uint8Array;

export async function generateDocKey(): Promise<CryptoKey> {
  return subtle().generateKey({ name: 'AES-GCM', length: 256 }, true, ['encrypt', 'decrypt']);
}

export async function exportDocKeyRaw(key: CryptoKey): Promise<Uint8Array> {
  return new Uint8Array(await subtle().exportKey('raw', key));
}

/** base64url of the 32 raw key bytes. */
export async function exportDocKey(key: CryptoKey): Promise<string> {
  return toB64u(await exportDocKeyRaw(key));
}

export async function importDocKey(input: DocKeyInput): Promise<CryptoKey> {
  if (typeof input === 'object' && 'algorithm' in input && 'type' in input) return input as CryptoKey;
  const raw = typeof input === 'string' ? fromB64u(input) : (input as Uint8Array);
  if (raw.length !== 32) throw new Error('doc key must be 32 bytes');
  return subtle().importKey('raw', own(raw), { name: 'AES-GCM' }, true, ['encrypt', 'decrypt']);
}

export async function docKeyRaw(input: DocKeyInput): Promise<Uint8Array> {
  if (typeof input === 'string') return fromB64u(input);
  if (input instanceof Uint8Array) return input;
  if (!input.extractable) throw new Error('doc key CryptoKey must be extractable');
  return exportDocKeyRaw(input);
}

// ---------------------------------------------------------------------------
// AEAD frames: [0x01][12-byte IV][ciphertext || 16-byte tag]

export const FRAME_VERSION = 1;
export const IV_BYTES = 12;
export const FRAME_OVERHEAD = 1 + IV_BYTES + 16;

const aadBytes = (aad: string | Uint8Array) => own(typeof aad === 'string' ? utf8(aad) : aad);

export async function encrypt(key: CryptoKey, plaintext: Uint8Array, aad: string | Uint8Array): Promise<Uint8Array> {
  const iv = randomBytes(IV_BYTES);
  const ct = new Uint8Array(
    await subtle().encrypt({ name: 'AES-GCM', iv: own(iv), additionalData: aadBytes(aad) }, key, own(plaintext)),
  );
  return concat(new Uint8Array([FRAME_VERSION]), iv, ct);
}

export async function decrypt(key: CryptoKey, frame: Uint8Array, aad: string | Uint8Array): Promise<Uint8Array> {
  if (frame.length < FRAME_OVERHEAD || frame[0] !== FRAME_VERSION) throw new DecryptError('bad frame');
  const iv = frame.subarray(1, 1 + IV_BYTES);
  try {
    return new Uint8Array(
      await subtle().decrypt(
        { name: 'AES-GCM', iv: own(iv), additionalData: aadBytes(aad) },
        key,
        own(frame.subarray(1 + IV_BYTES)),
      ),
    );
  } catch {
    throw new DecryptError();
  }
}

/** Associated data used by @office/sync: binds a frame to its kind and document. */
export function aadFor(kind: 'update' | 'snapshot' | 'awareness' | 'version-meta' | 'version-state', docId: string): string {
  return `office/${kind}/v1|${docId}`;
}

// ---------------------------------------------------------------------------
// Hashes and HKDF

export async function sha256(data: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await subtle().digest('SHA-256', own(data)));
}

export async function hkdf(ikm: Uint8Array, info: string, length = 32): Promise<Uint8Array> {
  const k = await subtle().importKey('raw', own(ikm), 'HKDF', false, ['deriveBits']);
  const bits = await subtle().deriveBits(
    { name: 'HKDF', hash: 'SHA-256', salt: new Uint8Array(0), info: own(utf8(info)) },
    k,
    length * 8,
  );
  return new Uint8Array(bits);
}

/**
 * Read token: proves to the server that a client knows the doc key, without
 * telling the server the key. The server stores only SHA-256(readToken).
 */
export async function deriveReadToken(docKey: DocKeyInput, docId: string): Promise<Uint8Array> {
  return hkdf(await docKeyRaw(docKey), `office/read-token/v1|${docId}`);
}

export async function readTokenHash(token: Uint8Array): Promise<Uint8Array> {
  return sha256(token);
}

// ---------------------------------------------------------------------------
// Ed25519 (write access)

export interface SigningKeys {
  /** base64url of the 32-byte Ed25519 secret seed. Only in edit links. */
  signKey: string;
  /** base64url of the 32-byte Ed25519 public key. */
  verifyKey: string;
}

export function generateSigningKeys(): SigningKeys {
  const sk = ed25519.utils.randomSecretKey();
  return { signKey: toB64u(sk), verifyKey: toB64u(ed25519.getPublicKey(sk)) };
}

export function verifyKeyFromSignKey(signKey: string): string {
  const sk = fromB64u(signKey);
  if (sk.length !== 32) throw new Error('sign key must be 32 bytes');
  return toB64u(ed25519.getPublicKey(sk));
}

export function sign(signKey: string, message: Uint8Array): Uint8Array {
  return ed25519.sign(message, fromB64u(signKey));
}

export function verify(verifyKey: string | Uint8Array, message: Uint8Array, signature: Uint8Array): boolean {
  try {
    const pk = typeof verifyKey === 'string' ? fromB64u(verifyKey) : verifyKey;
    if (pk.length !== 32 || signature.length !== 64) return false;
    return ed25519.verify(signature, message, pk);
  } catch {
    return false;
  }
}

const vkCache = new Map<string, Promise<CryptoKey | null>>();
let webEd25519: boolean | undefined;

/**
 * Same as verify(), but uses native WebCrypto Ed25519 when the platform has it
 * (Node 22, Chrome 137+, Firefox 129+, Safari 17+). Falls back to @noble/curves.
 * Native verify is about 10x faster and does not block the main thread.
 */
export async function verifyAsync(verifyKey: string, message: Uint8Array, signature: Uint8Array): Promise<boolean> {
  if (signature.length !== 64) return false;
  if (webEd25519 !== false) {
    let kp = vkCache.get(verifyKey);
    if (!kp) {
      kp = (async () => {
        try {
          const raw = fromB64u(verifyKey);
          if (raw.length !== 32) return null;
          return await subtle().importKey('raw', own(raw), { name: 'Ed25519' }, false, ['verify']);
        } catch {
          return null;
        }
      })();
      if (vkCache.size > 1000) vkCache.clear();
      vkCache.set(verifyKey, kp);
    }
    const key = await kp;
    if (key) {
      webEd25519 = true;
      try {
        return await subtle().verify({ name: 'Ed25519' }, key, own(signature), own(message));
      } catch {
        return false;
      }
    }
    if (webEd25519 === undefined) {
      vkCache.delete(verifyKey);
      webEd25519 = false;
    }
  }
  return verify(verifyKey, message, signature);
}

const skCache = new Map<string, Promise<CryptoKey | null>>();
let webEd25519Sign: boolean | undefined;

/** Same as sign(), with native WebCrypto Ed25519 when available (falls back to @noble/curves). */
export async function signAsync(signKey: string, message: Uint8Array): Promise<Uint8Array> {
  if (webEd25519Sign !== false) {
    let kp = skCache.get(signKey);
    if (!kp) {
      kp = (async () => {
        try {
          const jwk = { kty: 'OKP', crv: 'Ed25519', d: signKey, x: verifyKeyFromSignKey(signKey) };
          return await subtle().importKey('jwk', jwk, { name: 'Ed25519' }, false, ['sign']);
        } catch {
          return null;
        }
      })();
      if (skCache.size > 100) skCache.clear();
      skCache.set(signKey, kp);
    }
    const key = await kp;
    if (key) {
      webEd25519Sign = true;
      return new Uint8Array(await subtle().sign({ name: 'Ed25519' }, key, own(message)));
    }
    skCache.delete(signKey);
    webEd25519Sign = false;
  }
  return sign(signKey, message);
}

// ---------------------------------------------------------------------------
// Password wrap (Argon2id)

export interface Argon2Params {
  /** memory in KiB */
  m: number;
  /** iterations */
  t: number;
  /** parallelism (lanes) */
  p: number;
}

/**
 * Default cost: 64 MiB, 3 passes, 1 lane (RFC 9106 "second recommended"
 * memory with t=3; above the OWASP 2024 minimum of 19 MiB / t=2). About
 * 0.2-0.5 s on a laptop, 0.5-1.5 s on a mid-range phone.
 */
export const ARGON2_DEFAULT: Argon2Params = { m: 65536, t: 3, p: 1 };
/** Hard bounds a client accepts from the server (stops a hostile server from freezing the client). */
export const ARGON2_BOUNDS = { mMin: 8, mMax: 1048576, tMin: 1, tMax: 20, pMin: 1, pMax: 8 };
/** Smallest cost wrapWithPassword accepts unless `allowWeak` is set (tests only). */
export const ARGON2_MIN_CREATE: Argon2Params = { m: 19456, t: 2, p: 1 };

export function formatArgon2Params(p: Argon2Params): string {
  return `argon2id$v=19$m=${p.m},t=${p.t},p=${p.p}`;
}

export function parseArgon2Params(s: string): Argon2Params {
  const m = /^argon2id\$v=19\$m=(\d+),t=(\d+),p=(\d+)$/.exec(s);
  if (!m) throw new Error('unsupported password params');
  const p = { m: Number(m[1]), t: Number(m[2]), p: Number(m[3]) };
  const b = ARGON2_BOUNDS;
  if (p.m < b.mMin || p.m > b.mMax || p.t < b.tMin || p.t > b.tMax || p.p < b.pMin || p.p > b.pMax) {
    throw new Error('password params out of bounds');
  }
  if (p.m < 8 * p.p) throw new Error('password params out of bounds');
  return p;
}

/** What a password link unlocks. */
export interface WrapPayload {
  docKey: string;
  signKey?: string;
  verifyKey: string;
}

/** Stored by the server for one password slot. Everything is opaque to the server except params. */
export interface PasswordWrap {
  slot: string;
  salt: Uint8Array;
  params: string;
  /** SHA-256 of the auth key. The server releases `wrapped` only to whoever shows the auth key. */
  authHash: Uint8Array;
  /** AES-256-GCM frame of the JSON payload under the password KEK. */
  wrapped: Uint8Array;
}

export interface PasswordKeys {
  kek: CryptoKey;
  /** Shown to the server on unlock. Not enough to decrypt anything. */
  authKey: Uint8Array;
}

const pwAad = (docId: string, slot: string) => `office/pw-wrap/v1|${docId}|${slot}`;

export async function derivePasswordKeys(
  password: string,
  salt: Uint8Array,
  params: Argon2Params,
  docId: string,
  slot: string,
): Promise<PasswordKeys> {
  const ikm = await argon2id({
    password: utf8(password.normalize('NFKC')),
    salt,
    iterations: params.t,
    memorySize: params.m,
    parallelism: params.p,
    hashLength: 32,
    outputType: 'binary',
  });
  const kekRaw = await hkdf(ikm, `office/pw-kek/v1|${docId}|${slot}`);
  const authKey = await hkdf(ikm, `office/pw-auth/v1|${docId}|${slot}`);
  const kek = await subtle().importKey('raw', own(kekRaw), { name: 'AES-GCM' }, false, ['encrypt', 'decrypt']);
  return { kek, authKey };
}

export async function wrapWithPassword(opts: {
  docId: string;
  slot?: string;
  password: string;
  payload: WrapPayload;
  params?: Argon2Params;
  /** Allow cost below ARGON2_MIN_CREATE. Tests only. */
  allowWeak?: boolean;
}): Promise<PasswordWrap> {
  const slot = opts.slot ?? 'default';
  const params = opts.params ?? ARGON2_DEFAULT;
  const min = ARGON2_MIN_CREATE;
  if (!opts.allowWeak && (params.m < min.m || params.t < min.t)) throw new Error('Argon2 cost too low');
  if (!opts.password) throw new Error('empty password');
  const paramStr = formatArgon2Params(params);
  parseArgon2Params(paramStr);
  const salt = randomBytes(16);
  const { kek, authKey } = await derivePasswordKeys(opts.password, salt, params, opts.docId, slot);
  const wrapped = await encrypt(kek, utf8(JSON.stringify(opts.payload)), pwAad(opts.docId, slot));
  return { slot, salt, params: paramStr, authHash: await sha256(authKey), wrapped };
}

export async function unwrapWithPassword(opts: {
  docId: string;
  slot: string;
  kek: CryptoKey;
  wrapped: Uint8Array;
}): Promise<WrapPayload> {
  const pt = await decrypt(opts.kek, opts.wrapped, pwAad(opts.docId, opts.slot));
  const p = JSON.parse(fromUtf8(pt)) as WrapPayload;
  if (typeof p.docKey !== 'string' || typeof p.verifyKey !== 'string') throw new DecryptError('bad wrap payload');
  if (p.signKey && verifyKeyFromSignKey(p.signKey) !== p.verifyKey) throw new DecryptError('sign key mismatch');
  return p;
}

// ---------------------------------------------------------------------------
// Share links (URL fragment, never sent to the server)

export type ShareFragment =
  | { kind: 'key'; docKey: string; signKey?: string; verifyKey: string }
  | { kind: 'password'; slot: string };

/**
 * Edit link:  #k=<docKey>&s=<signKey>        (verify key is derived from s)
 * View link:  #k=<docKey>&v=<verifyKey>      (v lets the reader check signatures)
 * Password:   #p=1  or  #p=1&w=<slot>        (keys are fetched wrapped from the server)
 */
export function encodeShareFragment(f: ShareFragment): string {
  const q = new URLSearchParams();
  if (f.kind === 'password') {
    q.set('p', '1');
    if (f.slot !== 'default') q.set('w', f.slot);
  } else {
    if (fromB64u(f.docKey).length !== 32) throw new Error('doc key must be 32 bytes');
    q.set('k', f.docKey);
    if (f.signKey) q.set('s', f.signKey);
    else q.set('v', f.verifyKey);
  }
  return '#' + q.toString();
}

export function decodeShareFragment(fragment: string): ShareFragment {
  const hash = fragment.includes('#') ? fragment.slice(fragment.indexOf('#') + 1) : fragment;
  const q = new URLSearchParams(hash);
  if (q.get('p') === '1') {
    const slot = q.get('w') ?? 'default';
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(slot)) throw new Error('invalid share link');
    return { kind: 'password', slot };
  }
  const k = q.get('k');
  if (!k) throw new Error('invalid share link: no key');
  let docKey: Uint8Array;
  try {
    docKey = fromB64u(k);
  } catch {
    throw new Error('invalid share link: bad key');
  }
  if (docKey.length !== 32) throw new Error('invalid share link: bad key');
  const s = q.get('s') ?? undefined;
  const v = q.get('v') ?? undefined;
  if (s) {
    const derived = verifyKeyFromSignKey(s);
    if (v && v !== derived) throw new Error('invalid share link: key mismatch');
    return { kind: 'key', docKey: k, signKey: s, verifyKey: derived };
  }
  if (!v || fromB64u(v).length !== 32) throw new Error('invalid share link: no verify key');
  return { kind: 'key', docKey: k, verifyKey: v };
}

export function shareUrl(base: string, docId: string, f: ShareFragment): string {
  return `${base.replace(/\/+$/, '')}/d/${encodeURIComponent(docId)}${encodeShareFragment(f)}`;
}

// ---------------------------------------------------------------------------
// Key store export / import (the user's E2E key store keeps this record)

export interface DocKeyRecord {
  v: 1;
  docId: string;
  docKey: string;
  signKey?: string;
  verifyKey: string;
}

export async function exportKeyRecord(
  docId: string,
  keys: { docKey: DocKeyInput; signKey?: string; verifyKey: string },
): Promise<DocKeyRecord> {
  const rec: DocKeyRecord = { v: 1, docId, docKey: toB64u(await docKeyRaw(keys.docKey)), verifyKey: keys.verifyKey };
  if (keys.signKey) {
    if (verifyKeyFromSignKey(keys.signKey) !== keys.verifyKey) throw new Error('sign key does not match verify key');
    rec.signKey = keys.signKey;
  }
  return rec;
}

export function importKeyRecord(rec: unknown): DocKeyRecord {
  const r = (typeof rec === 'string' ? JSON.parse(rec) : rec) as DocKeyRecord;
  if (!r || r.v !== 1 || typeof r.docId !== 'string' || typeof r.verifyKey !== 'string') {
    throw new Error('invalid key record');
  }
  if (fromB64u(r.docKey).length !== 32) throw new Error('invalid key record');
  if (r.signKey && verifyKeyFromSignKey(r.signKey) !== r.verifyKey) throw new Error('invalid key record');
  return r;
}

/** Encrypts a key record with a key from the user's key store (AES-GCM, AAD binds docId). */
export async function sealKeyRecord(masterKey: CryptoKey, rec: DocKeyRecord): Promise<Uint8Array> {
  return encrypt(masterKey, utf8(JSON.stringify(rec)), `office/keystore/v1|${rec.docId}`);
}

export async function openKeyRecord(masterKey: CryptoKey, docId: string, sealed: Uint8Array): Promise<DocKeyRecord> {
  const r = importKeyRecord(fromUtf8(await decrypt(masterKey, sealed, `office/keystore/v1|${docId}`)));
  if (r.docId !== docId) throw new DecryptError('doc id mismatch');
  return r;
}

/** Random document id: 16 bytes, base64url (22 chars). */
export function newDocId(): string {
  return toB64u(randomBytes(16));
}
