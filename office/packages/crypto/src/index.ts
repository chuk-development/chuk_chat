// @office/crypto: keys, AES-256-GCM, Argon2id key wrap, Ed25519, share links.
// Runs in browsers and in Node 22 (both have globalThis.crypto.subtle).

import { ed25519, x25519 } from '@noble/curves/ed25519.js';
import { sha256 as nobleSha256 } from '@noble/hashes/sha2.js';
import { argon2id } from 'hash-wasm';
import { concat, fromB64u, fromUtf8, own, randomBytes, toB64u, utf8 } from './bytes.js';
import { chainEpochInput, chainGenesisInput, chainLinkInput } from './messages.js';
import { LINK_ID_RE, MEMBER_ROLES, type MemberRole } from './roster.js';
import { ed25519Precheck, isPrimeOrderR } from './ed25519.js';

export * from './bytes.js';
export * from './ed25519.js';
export * from './messages.js';
export * from './roster.js';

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

/** The envelope has a version byte this code does not know (made by a newer client). */
export class UnsupportedVersionError extends DecryptError {
  constructor(public version: number) {
    super(`unsupported envelope version ${version}`);
    this.name = 'UnsupportedVersionError';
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
/**
 * Envelope versions this code can open. Every encrypted frame starts with its
 * version byte: 0x01 = AES-256-GCM, 96-bit IV, 128-bit tag. A new scheme gets
 * a new byte; old frames stay readable, unknown ones throw
 * UnsupportedVersionError (not a plain DecryptError), so the app can say
 * "update the app" instead of "wrong key".
 */
export const SUPPORTED_FRAME_VERSIONS: readonly number[] = [FRAME_VERSION];

/** The version byte of an envelope (0 for an empty input). */
export function envelopeVersion(frame: Uint8Array): number {
  return frame.length ? frame[0] : 0;
}

const aadBytes = (aad: string | Uint8Array) => own(typeof aad === 'string' ? utf8(aad) : aad);

export async function encrypt(key: CryptoKey, plaintext: Uint8Array, aad: string | Uint8Array): Promise<Uint8Array> {
  const iv = randomBytes(IV_BYTES);
  const ct = new Uint8Array(
    await subtle().encrypt({ name: 'AES-GCM', iv: own(iv), additionalData: aadBytes(aad) }, key, own(plaintext)),
  );
  return concat(new Uint8Array([FRAME_VERSION]), iv, ct);
}

async function encryptWithIv(key: CryptoKey, iv: Uint8Array, plaintext: Uint8Array, aad: string | Uint8Array): Promise<Uint8Array> {
  const ct = new Uint8Array(
    await subtle().encrypt({ name: 'AES-GCM', iv: own(iv), additionalData: aadBytes(aad) }, key, own(plaintext)),
  );
  return concat(new Uint8Array([FRAME_VERSION]), iv, ct);
}

export async function decrypt(key: CryptoKey, frame: Uint8Array, aad: string | Uint8Array): Promise<Uint8Array> {
  if (frame.length && !SUPPORTED_FRAME_VERSIONS.includes(frame[0])) throw new UnsupportedVersionError(frame[0]);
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
export type AadKind = 'update' | 'snapshot' | 'awareness' | 'version-meta' | 'version-state' | 'doc-meta' | 'key-history' | 'roster-info';
export function aadFor(kind: AadKind, docId: string): string {
  return `office/${kind}/v1|${docId}`;
}

// ---------------------------------------------------------------------------
// Hashes and HKDF

export async function sha256(data: Uint8Array): Promise<Uint8Array> {
  // Small inputs: the synchronous hash is many times faster than a WebCrypto round trip.
  if (data.length <= 64 * 1024) return nobleSha256(data);
  return new Uint8Array(await subtle().digest('SHA-256', own(data)));
}

/** Incremental SHA-256 (synchronous, @noble/hashes). For large inputs built piece by piece. */
export function createSha256(): { update(b: Uint8Array): unknown; digest(): Uint8Array } {
  return nobleSha256.create();
}

/** Synchronous SHA-256 (@noble/hashes). */
export function sha256Sync(data: Uint8Array): Uint8Array {
  return nobleSha256(data);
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

/**
 * Strict Ed25519 verification (SEC-23): the rules of ed25519.ts first
 * (canonical S and R, prime-order key), then @noble/curves in RFC 8032 mode.
 * noble checks the cofactored equation, so R must also be in the prime-order
 * subgroup; then it accepts exactly what node:crypto and WebCrypto accept.
 */
export function verify(verifyKey: string | Uint8Array, message: Uint8Array, signature: Uint8Array): boolean {
  try {
    const pk = typeof verifyKey === 'string' ? fromB64u(verifyKey) : verifyKey;
    if (!ed25519Precheck(pk, signature)) return false;
    if (!ed25519.verify(signature, message, pk, { zip215: false })) return false;
    return isPrimeOrderR(signature);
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
  try {
    if (!ed25519Precheck(fromB64u(verifyKey), signature)) return false;
  } catch {
    return false;
  }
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
/**
 * Hard bounds a client accepts from the server (stops a hostile server from
 * freezing the client, SEC-18): at most 256 MiB, 6 passes, 4 lanes.
 */
export const ARGON2_BOUNDS = { mMin: 8, mMax: 262144, tMin: 1, tMax: 6, pMin: 1, pMax: 4 };

/**
 * True when params cost more than the default (64 MiB, t 3): the app made
 * them with ARGON2_DEFAULT, so a higher cost from the server is suspect. Show
 * a warning before running them (they are still inside ARGON2_BOUNDS).
 */
export function argon2AboveDefault(p: Argon2Params): boolean {
  return p.m > ARGON2_DEFAULT.m || p.t > ARGON2_DEFAULT.t || p.p > ARGON2_DEFAULT.p;
}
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
  | {
      kind: 'key';
      docKey: string;
      signKey?: string;
      verifyKey: string;
      /** Ed25519 secret of a member key (comment links carry the document's comment key). */
      memberKey?: string;
      /** Role the link gives (informational; the keys decide what works). */
      role?: MemberRole;
      /** Link credential `<id>.<secret>` (protocol 3 link records: expiry, single revoke). */
      link?: string;
    }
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
    if (f.memberKey) {
      if (fromB64u(f.memberKey).length !== 32) throw new Error('member key must be 32 bytes');
      q.set('m', f.memberKey);
    }
    if (f.role) q.set('r', f.role);
    if (f.link) q.set('l', f.link);
  }
  return '#' + q.toString();
}

export function decodeShareFragment(fragment: string): ShareFragment {
  const hash = fragment.includes('#') ? fragment.slice(fragment.indexOf('#') + 1) : fragment;
  const q = new URLSearchParams(hash);
  // Link format version: absent = 1. A later format sets x=<n>; refuse what we do not know.
  const x = q.get('x');
  if (x !== null && x !== '1') throw new Error('unsupported share link version');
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
  const extra: { memberKey?: string; role?: MemberRole; link?: string } = {};
  const m = q.get('m');
  if (m !== null) {
    let ok = false;
    try {
      ok = fromB64u(m).length === 32;
    } catch {
      ok = false;
    }
    if (!ok) throw new Error('invalid share link: bad member key');
    extra.memberKey = m;
  }
  const r = q.get('r');
  if (r !== null) {
    if (!MEMBER_ROLES.includes(r as MemberRole)) throw new Error('invalid share link: bad role');
    extra.role = r as MemberRole;
  }
  const l = q.get('l');
  if (l !== null) {
    const i = l.indexOf('.');
    let ok = i > 0 && LINK_ID_RE.test(l.slice(0, i));
    try {
      ok = ok && fromB64u(l.slice(i + 1)).length === 32;
    } catch {
      ok = false;
    }
    if (!ok) throw new Error('invalid share link: bad link id');
    extra.link = l;
  }
  if (s) {
    const derived = verifyKeyFromSignKey(s);
    if (v && v !== derived) throw new Error('invalid share link: key mismatch');
    return { kind: 'key', docKey: k, signKey: s, verifyKey: derived, ...extra };
  }
  if (!v || fromB64u(v).length !== 32) throw new Error('invalid share link: no verify key');
  return { kind: 'key', docKey: k, verifyKey: v, ...extra };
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

// ---------------------------------------------------------------------------
// Hash chain over the update log (protocol 2). Server and clients compute the
// same values; see messages.ts for the exact inputs.

/** Chain hash before the first entry of epoch 0. */
export function chainGenesis(docId: string, verifyKey: string | Uint8Array): Uint8Array {
  const vk = typeof verifyKey === 'string' ? fromB64u(verifyKey) : verifyKey;
  return nobleSha256(chainGenesisInput(docId, vk));
}

/** Chain hash after one entry. */
export function chainLink(
  prev: Uint8Array,
  e: { seq: number; kind: number; baseSeq: number; baseHash: Uint8Array; bodyHash: Uint8Array; sig: Uint8Array },
): Uint8Array {
  return nobleSha256(chainLinkInput(prev, e.seq, e.kind, e.baseSeq, e.baseHash, e.bodyHash, e.sig));
}

/** Chain hash at `startSeq` when a new key epoch starts (key rotation). */
export function chainEpochStart(docId: string, epoch: number, verifyKey: string | Uint8Array, prevHead: Uint8Array, startSeq: number): Uint8Array {
  const vk = typeof verifyKey === 'string' ? fromB64u(verifyKey) : verifyKey;
  return nobleSha256(chainEpochInput(docId, epoch, vk, prevHead, startSeq));
}

/** Short, human-comparable form of a chain hash, e.g. "K3QF-9ZTA-M2XH-PW7C". */
export function chainFingerprint(hash: Uint8Array): string {
  const A = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  let bits = 0;
  let acc = 0;
  let s = '';
  for (const b of hash.subarray(0, 10)) {
    acc = (acc << 8) | b;
    bits += 8;
    while (bits >= 5 && s.length < 16) {
      bits -= 5;
      s += A[(acc >> bits) & 31];
    }
  }
  return s.match(/.{4}/g)!.join('-');
}

// ---------------------------------------------------------------------------
// Encrypted blobs (images, attachments)
//
// Each blob gets its own key, derived from the doc key and the hash of the
// plaintext (convergent within one document and one key epoch: the same image
// pasted twice is stored once). The key and IV are used for exactly one
// plaintext, so the deterministic IV is safe. The blob id is the SHA-256 of
// the ciphertext; the server checks it. The blob key travels inside the
// encrypted Y.Doc (in the blob ref), so blobs survive key rotation unchanged.

export interface BlobRef {
  /** base64url(SHA-256(ciphertext)), 43 chars. */
  id: string;
  /** base64url of the 32-byte blob key. */
  key: string;
  mime: string;
  /** Plaintext size in bytes. */
  size: number;
}

const BLOB_REF_PREFIX = 'office-blob:1:';
const MIME_RE = /^[a-z0-9][a-z0-9!#$&^_.+-]{0,126}\/[a-z0-9][a-z0-9!#$&^_.+-]{0,126}$/i;

const blobAad = (docId: string, mime: string) => `office/blob/v1|${docId}|${mime}`;

export async function encryptBlob(
  docKey: DocKeyInput,
  docId: string,
  bytes: Uint8Array,
  mime: string,
): Promise<{ ref: BlobRef; ct: Uint8Array }> {
  if (!MIME_RE.test(mime)) throw new Error('bad mime type');
  const ph = toB64u(await sha256(bytes));
  const raw = await docKeyRaw(docKey);
  const keyRaw = await hkdf(raw, `office/blob-key/v1|${docId}|${mime}|${ph}`);
  const iv = await hkdf(keyRaw, 'office/blob-iv/v1', IV_BYTES);
  const k = await subtle().importKey('raw', own(keyRaw), { name: 'AES-GCM' }, false, ['encrypt']);
  const ct = await encryptWithIv(k, iv, bytes, blobAad(docId, mime));
  return { ref: { id: toB64u(await sha256(ct)), key: toB64u(keyRaw), mime, size: bytes.length }, ct };
}

export async function decryptBlob(ref: BlobRef, docId: string, ct: Uint8Array): Promise<Uint8Array> {
  if (toB64u(await sha256(ct)) !== ref.id) throw new DecryptError('blob does not match its id');
  const keyRaw = fromB64u(ref.key);
  if (keyRaw.length !== 32) throw new DecryptError('bad blob key');
  const k = await subtle().importKey('raw', own(keyRaw), { name: 'AES-GCM' }, false, ['decrypt']);
  const pt = await decrypt(k, ct, blobAad(docId, ref.mime));
  if (pt.length !== ref.size) throw new DecryptError('blob size mismatch');
  return pt;
}

/** `office-blob:1:<id>.<key>.<size>.<mime>` — the string editors store in the Y.Doc. */
export function encodeBlobRef(ref: BlobRef): string {
  return `${BLOB_REF_PREFIX}${ref.id}.${ref.key}.${ref.size}.${encodeURIComponent(ref.mime).replace(/\./g, '%2E')}`;
}

export function isBlobRef(s: unknown): s is string {
  return typeof s === 'string' && s.startsWith(BLOB_REF_PREFIX);
}

export function decodeBlobRef(s: string): BlobRef {
  if (!isBlobRef(s)) throw new Error('not a blob ref');
  const m = /^([A-Za-z0-9_-]{43})\.([A-Za-z0-9_-]{43})\.(\d{1,15})\.([^.\s]{1,400})$/.exec(s.slice(BLOB_REF_PREFIX.length));
  if (!m) throw new Error('bad blob ref');
  const mime = decodeURIComponent(m[4]);
  if (!MIME_RE.test(mime)) throw new Error('bad blob ref');
  return { id: m[1], key: m[2], size: Number(m[3]), mime };
}

/** Finds every blob ref in a string (refs can sit inside HTML, JSON or plain text). */
export function findBlobRefs(s: string): string[] {
  return s.match(/office-blob:1:[A-Za-z0-9_-]{43}\.[A-Za-z0-9_-]{43}\.\d{1,15}\.[A-Za-z0-9%!#$&^_+*'()~-]+/g) ?? [];
}

// ---------------------------------------------------------------------------
// Account keys: the encrypted per-account document index and the inbox.
//
// One secret from the app (for example derived from the chuk_chat user key)
// gives three keys: an AES key for index entries, an HMAC key for opaque
// entry ids (the server never learns doc ids from the index), and an X25519
// key pair for the inbox (other members send new doc keys after a rotation).

export interface AccountKeys {
  indexKey: CryptoKey;
  /** HMAC key: entry id = HMAC(docId). */
  idKey: CryptoKey;
  /** X25519 secret (32 bytes). */
  boxSecret: Uint8Array;
  /** X25519 public key, base64url. Publish it with `PUT /v1/account/box-key`. */
  boxPublic: string;
}

export async function deriveAccountKeys(secret: Uint8Array | string): Promise<AccountKeys> {
  const s = typeof secret === 'string' ? fromB64u(secret) : secret;
  if (s.length < 32) throw new Error('account secret must be at least 32 bytes');
  const idx = await hkdf(s, 'office/account-index-key/v1');
  const id = await hkdf(s, 'office/account-index-id/v1');
  const box = await hkdf(s, 'office/account-box/v1');
  return {
    indexKey: await subtle().importKey('raw', own(idx), { name: 'AES-GCM' }, false, ['encrypt', 'decrypt']),
    idKey: await subtle().importKey('raw', own(id), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']),
    boxSecret: box,
    boxPublic: toB64u(x25519.getPublicKey(box)),
  };
}

/** Opaque id of a document in the account index (base64url, 32 chars). */
export async function indexEntryId(keys: AccountKeys, docId: string): Promise<string> {
  const mac = new Uint8Array(await subtle().sign('HMAC', keys.idKey, own(utf8(`office/index-id/v1|${docId}`))));
  return toB64u(mac).slice(0, 32);
}

export async function sealIndexEntry(keys: AccountKeys, entryId: string, payload: unknown): Promise<Uint8Array> {
  return encrypt(keys.indexKey, utf8(JSON.stringify(payload)), `office/account-index/v1|${entryId}`);
}

export async function openIndexEntry<T = unknown>(keys: AccountKeys, entryId: string, ct: Uint8Array): Promise<T> {
  return JSON.parse(fromUtf8(await decrypt(keys.indexKey, ct, `office/account-index/v1|${entryId}`))) as T;
}

/**
 * Sealed box to an X25519 public key: `[0x01][32-byte ephemeral public][AES-GCM frame]`.
 * Key = HKDF(X25519(eph, recipient), info binds both public keys and `context`).
 */
export async function sealToPublicKey(recipient: string, plaintext: Uint8Array, context: string): Promise<Uint8Array> {
  const pk = fromB64u(recipient);
  if (pk.length !== 32) throw new Error('bad public key');
  const eph = x25519.utils.randomSecretKey();
  const ephPub = x25519.getPublicKey(eph);
  const shared = x25519.getSharedSecret(eph, pk);
  const k = await hkdf(shared, `office/box/v1|${context}|${toB64u(ephPub)}|${recipient}`);
  const key = await subtle().importKey('raw', own(k), { name: 'AES-GCM' }, false, ['encrypt']);
  return concat(new Uint8Array([1]), ephPub, await encrypt(key, plaintext, `office/box/v1|${context}`));
}

export async function openSealed(keys: Pick<AccountKeys, 'boxSecret' | 'boxPublic'>, sealed: Uint8Array, context: string): Promise<Uint8Array> {
  if (sealed.length < 33 + FRAME_OVERHEAD) throw new DecryptError('bad sealed box');
  if (sealed[0] !== 1) throw new UnsupportedVersionError(sealed[0]);
  const ephPub = sealed.subarray(1, 33);
  let shared: Uint8Array;
  try {
    shared = x25519.getSharedSecret(keys.boxSecret, ephPub);
  } catch {
    throw new DecryptError('bad sealed box');
  }
  const k = await hkdf(shared, `office/box/v1|${context}|${toB64u(ephPub)}|${keys.boxPublic}`);
  const key = await subtle().importKey('raw', own(k), { name: 'AES-GCM' }, false, ['decrypt']);
  return decrypt(key, sealed.subarray(33), `office/box/v1|${context}`);
}

// ---------------------------------------------------------------------------
// Key history: after a rotation, the new doc key also unlocks the old keys
// (old versions are encrypted with them). Stored on the server, encrypted
// with the new doc key.

export interface KeyEpoch {
  epoch: number;
  docKey: string;
  verifyKey: string;
}

export async function sealKeyHistory(docKey: DocKeyInput, docId: string, epoch: number, history: KeyEpoch[]): Promise<Uint8Array> {
  return encrypt(await importDocKey(docKey), utf8(JSON.stringify({ v: 1, epoch, history })), `${aadFor('key-history', docId)}|${epoch}`);
}

export async function openKeyHistory(docKey: DocKeyInput, docId: string, epoch: number, ct: Uint8Array): Promise<KeyEpoch[]> {
  const o = JSON.parse(fromUtf8(await decrypt(await importDocKey(docKey), ct, `${aadFor('key-history', docId)}|${epoch}`)));
  if (o.v !== 1 || o.epoch !== epoch || !Array.isArray(o.history)) throw new DecryptError('bad key history');
  return o.history as KeyEpoch[];
}

// ---------------------------------------------------------------------------
// Members (protocol 3)

/** Short form of a public key (box key of an account, member key) for people to compare, e.g. "K3QF-9ZTA-M2XH-PW7C". */
export function keyFingerprint(publicKey: string | Uint8Array): string {
  const pk = typeof publicKey === 'string' ? fromB64u(publicKey) : publicKey;
  return chainFingerprint(nobleSha256(concat(utf8('office/key-fingerprint/v1'), pk)));
}

/** Display names of roster members, encrypted with the doc key of the entry's epoch. */
export interface RosterInfo {
  /** key -> who it is (account id and name, as the owner wrote them). */
  m: Record<string, { id?: string; name?: string; link?: boolean }>;
}

export async function sealRosterInfo(docKey: DocKeyInput, docId: string, epoch: number, rev: number, info: RosterInfo): Promise<string> {
  return toB64u(await encrypt(await importDocKey(docKey), utf8(JSON.stringify({ v: 1, ...info })), `${aadFor('roster-info', docId)}|${epoch}|${rev}`));
}

export async function openRosterInfo(docKey: DocKeyInput, docId: string, epoch: number, rev: number, ct: string): Promise<RosterInfo> {
  const o = JSON.parse(fromUtf8(await decrypt(await importDocKey(docKey), fromB64u(ct), `${aadFor('roster-info', docId)}|${epoch}|${rev}`)));
  if (o.v !== 1 || !o.m || typeof o.m !== 'object') throw new DecryptError('bad roster info');
  return { m: o.m };
}
