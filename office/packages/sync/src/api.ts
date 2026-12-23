// Public API of @office/sync (see office/ARCHITECTURE.md, "Sync").

import * as Y from 'yjs';
import type { Awareness } from 'y-protocols/awareness';
import {
  createMessage,
  decodeShareFragment,
  derivePasswordKeys,
  deriveReadToken,
  exportDocKey,
  fromB64u,
  generateDocKey,
  generateSigningKeys,
  newDocId,
  parseArgon2Params,
  passwordDeleteMessage,
  passwordSetMessage,
  passwordWrapBody,
  readTokenHash,
  sha256,
  sign,
  toB64u,
  unwrapWithPassword,
  wrapWithPassword,
  type Argon2Params,
} from '@office/crypto';
import { OfficeProvider, type DocKeys, type OfficeUser, type SyncError, type SyncStatus, type VersionInfo } from './provider.js';
import { defaultStore, type LocalStore } from './store.js';

export function httpBase(serverUrl: string): string {
  const u = new URL(serverUrl);
  if (u.protocol === 'ws:') u.protocol = 'http:';
  else if (u.protocol === 'wss:') u.protocol = 'https:';
  u.pathname = u.pathname.replace(/\/v1\/ws$/, '').replace(/\/+$/, '');
  u.search = '';
  u.hash = '';
  return u.toString().replace(/\/+$/, '');
}

export class SyncHttpError extends Error {
  constructor(
    public status: number,
    public code: string,
    public retryAfterMs?: number,
  ) {
    super(`${status} ${code}`);
    this.name = 'SyncHttpError';
  }
}

async function call(serverUrl: string, method: string, path: string, body?: unknown): Promise<Record<string, unknown>> {
  const res = await fetch(httpBase(serverUrl) + path, {
    method,
    headers: body === undefined ? undefined : { 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const j = (await res.json().catch(() => ({}))) as Record<string, unknown>;
  if (!res.ok) throw new SyncHttpError(res.status, String(j.error ?? 'error'), j.retryAfterMs as number | undefined);
  return j;
}

/** Makes a new document: random id, doc key and sign key pair; registers the verify key on the server. */
export async function createDocument(serverUrl: string): Promise<{ docId: string; keys: DocKeys & { signKey: string; docKey: string } }> {
  const docId = newDocId();
  const docKey = await exportDocKey(await generateDocKey());
  const { signKey, verifyKey } = generateSigningKeys();
  const readHash = await readTokenHash(await deriveReadToken(docKey, docId));
  const sig = sign(signKey, createMessage(docId, readHash));
  await call(serverUrl, 'POST', '/v1/docs', { docId, verifyKey, readHash: toB64u(readHash), sig: toB64u(sig) });
  return { docId, keys: { docKey, signKey, verifyKey } };
}

export interface OpenOptions {
  serverUrl: string;
  docId: string;
  keys: DocKeys;
  user: OfficeUser;
  /** Local persistence (IndexedDB in browsers), default true. */
  offline?: boolean;
  /** Custom local store (overrides `offline`). */
  store?: LocalStore;
  doc?: Y.Doc;
  compactEvery?: number;
  sendDelay?: number;
  verifySignatures?: boolean;
  WebSocket?: typeof WebSocket;
  connect?: boolean;
}

export interface OpenedDocument {
  doc: Y.Doc;
  awareness: Awareness;
  status: () => SyncStatus;
  onStatus: (cb: (s: string) => void) => () => void;
  versions: {
    list(): Promise<VersionInfo[]>;
    create(label?: string): Promise<VersionInfo>;
    restore(id: string): Promise<void>;
    load(id: string): Promise<Y.Doc>;
  };
  destroy(): void;
  // extras beyond the contract
  readOnly: boolean;
  provider: OfficeProvider;
  whenSynced(): Promise<void>;
  onError(cb: (e: SyncError) => void): () => void;
  close(): Promise<void>;
}

/** Opens a document. Resolves once the local copy is loaded; network sync runs in the background. */
export async function openDocument(opts: OpenOptions): Promise<OpenedDocument> {
  const store = opts.store ?? (opts.offline === false ? null : defaultStore());
  const p = new OfficeProvider({
    serverUrl: opts.serverUrl,
    docId: opts.docId,
    keys: opts.keys,
    user: opts.user,
    doc: opts.doc,
    store,
    compactEvery: opts.compactEvery,
    sendDelay: opts.sendDelay,
    verifySignatures: opts.verifySignatures,
    WebSocket: opts.WebSocket,
    connect: opts.connect,
  });
  await p.whenLoaded();
  return {
    doc: p.doc,
    awareness: p.awareness,
    status: () => p.status,
    onStatus: (cb) => p.onStatus(cb),
    versions: p.versions,
    destroy: () => p.destroy(),
    readOnly: !p.canWrite,
    provider: p,
    whenSynced: () => p.whenSynced(),
    onError: (cb) => p.onError(cb),
    close: () => p.close(),
  };
}

// ---------------------------------------------------------------------------
// Share links

/** Keys from a `#k=…` fragment. Password fragments return { password: slot }. */
export function keysFromFragment(fragment: string): DocKeys | { password: string } {
  const f = decodeShareFragment(fragment);
  if (f.kind === 'password') return { password: f.slot };
  return { docKey: f.docKey, signKey: f.signKey, verifyKey: f.verifyKey };
}

/** Creates (or replaces) a password link. `edit` = the link also unlocks the sign key. */
export async function setPasswordLink(opts: {
  serverUrl: string;
  docId: string;
  keys: DocKeys;
  password: string;
  slot?: string;
  edit?: boolean;
  params?: Argon2Params;
  allowWeak?: boolean;
}): Promise<{ slot: string }> {
  if (!opts.keys.signKey) throw new Error('only an editor can create password links');
  const docKey = typeof opts.keys.docKey === 'string' ? opts.keys.docKey : await exportDocKey(opts.keys.docKey);
  const w = await wrapWithPassword({
    docId: opts.docId,
    slot: opts.slot,
    password: opts.password,
    params: opts.params,
    allowWeak: opts.allowWeak,
    payload: { docKey, verifyKey: opts.keys.verifyKey, ...(opts.edit ? { signKey: opts.keys.signKey } : {}) },
  });
  const bodyHash = await sha256(passwordWrapBody(w));
  const sig = sign(opts.keys.signKey, passwordSetMessage(opts.docId, w.slot, bodyHash));
  await call(opts.serverUrl, 'PUT', `/v1/docs/${opts.docId}/passwords/${w.slot}`, {
    salt: toB64u(w.salt),
    params: w.params,
    authHash: toB64u(w.authHash),
    wrapped: toB64u(w.wrapped),
    sig: toB64u(sig),
  });
  return { slot: w.slot };
}

export async function removePasswordLink(opts: { serverUrl: string; docId: string; keys: DocKeys; slot?: string }): Promise<boolean> {
  if (!opts.keys.signKey) throw new Error('only an editor can remove password links');
  const slot = opts.slot ?? 'default';
  const ts = Date.now();
  const sig = sign(opts.keys.signKey, passwordDeleteMessage(opts.docId, slot, ts));
  const r = await call(opts.serverUrl, 'DELETE', `/v1/docs/${opts.docId}/passwords/${slot}`, { ts, sig: toB64u(sig) });
  return !!r.deleted;
}

export class WrongPasswordError extends Error {
  constructor() {
    super('wrong password');
    this.name = 'WrongPasswordError';
  }
}

/**
 * Opens a password link: fetches salt and cost, runs Argon2id locally, shows
 * the server only the derived auth key, and unwraps the doc key locally.
 * Throws WrongPasswordError, or SyncHttpError 429 when the server locked the
 * doc for this IP after too many wrong tries.
 */
export async function unlockPasswordLink(opts: {
  serverUrl: string;
  docId: string;
  password: string;
  slot?: string;
}): Promise<DocKeys> {
  const slot = opts.slot ?? 'default';
  const info = await call(opts.serverUrl, 'GET', `/v1/docs/${opts.docId}/passwords/${slot}`);
  const params = parseArgon2Params(String(info.params));
  const salt = fromB64u(String(info.salt));
  const { kek, authKey } = await derivePasswordKeys(opts.password, salt, params, opts.docId, slot);
  let r: Record<string, unknown>;
  try {
    r = await call(opts.serverUrl, 'POST', `/v1/docs/${opts.docId}/passwords/${slot}/unlock`, { auth: toB64u(authKey) });
  } catch (e) {
    if (e instanceof SyncHttpError && e.status === 403) throw new WrongPasswordError();
    throw e;
  }
  const p = await unwrapWithPassword({ docId: opts.docId, slot, kek, wrapped: fromB64u(String(r.wrapped)) });
  return { docKey: p.docKey, signKey: p.signKey, verifyKey: p.verifyKey };
}

export type { DocKeys, OfficeUser, SyncStatus, VersionInfo, SyncError };
