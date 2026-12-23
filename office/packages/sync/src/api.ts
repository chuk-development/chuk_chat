// Public API of @office/sync (see office/ARCHITECTURE.md, "Sync").

import * as Y from 'yjs';
import type { Awareness } from 'y-protocols/awareness';
import {
  aadFor,
  createMessage,
  decrypt,
  docDeleteMessage,
  encrypt,
  fromUtf8,
  importDocKey,
  metaMessage,
  utf8,
  verifyAsync,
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
import {
  OfficeProvider,
  type DocKeys,
  type DocMeta,
  type IntegrityEvent,
  type IntegrityState,
  type OfficeUser,
  type RotationProof,
  type SyncError,
  type SyncStatus,
  type VersionInfo,
} from './provider.js';
import { defaultStore, type LocalStore } from './store.js';
import { SyncHttpError, bearer, call, httpBase, tokenOf, type TokenSource } from './http.js';
import type { BlobClient } from './blobs.js';
import type { AccountIndex } from './account.js';

export { SyncHttpError, httpBase };
export type { TokenSource };

export interface CreateOptions {
  /** Supabase access token (required when the server has accounts turned on). */
  accessToken?: TokenSource;
  /** Initial encrypted metadata record (title, type, owner name …). */
  meta?: Partial<DocMeta>;
}

/** Makes a new document: random id, doc key and sign key pair; registers the verify key on the server. */
export async function createDocument(
  serverUrl: string,
  opts: CreateOptions = {},
): Promise<{ docId: string; keys: DocKeys & { signKey: string; docKey: string } }> {
  const docId = newDocId();
  const docKey = await exportDocKey(await generateDocKey());
  const { signKey, verifyKey } = generateSigningKeys();
  const readHash = await readTokenHash(await deriveReadToken(docKey, docId));
  const sig = sign(signKey, createMessage(docId, readHash));
  await call(
    serverUrl,
    'POST',
    '/v1/docs',
    { docId, verifyKey, readHash: toB64u(readHash), sig: toB64u(sig) },
    bearer(await tokenOf(opts.accessToken)),
  );
  const keys = { docKey, signKey, verifyKey };
  if (opts.meta) {
    const now = Date.now();
    await setDocMeta({ serverUrl, docId, keys, meta: { title: '', type: '', ownerName: '', createdAt: now, updatedAt: now, ...opts.meta } });
  }
  return { docId, keys };
}

const metaAad = (docId: string, epoch: number) => `${aadFor('doc-meta', docId)}|${epoch}`;
const readHeader = async (keys: DocKeys, docId: string) => ({ 'x-office-read': toB64u(await deriveReadToken(keys.docKey as never, docId)) });

/** Reads and checks the encrypted metadata record without opening the document. Null = none. */
export async function getDocMeta(opts: { serverUrl: string; docId: string; keys: DocKeys }): Promise<(DocMeta & { rev: number; epoch: number }) | null> {
  const r = await call(opts.serverUrl, 'GET', `/v1/docs/${opts.docId}/meta`, undefined, await readHeader(opts.keys, opts.docId));
  if (!r.ct) return null;
  const rev = Number(r.rev);
  const epoch = Number(r.epoch);
  const ct = fromB64u(String(r.ct));
  if (!(await verifyAsync(opts.keys.verifyKey, metaMessage(opts.docId, epoch, rev, await sha256(ct)), fromB64u(String(r.sig))))) {
    throw new Error('metadata signature is not valid');
  }
  const m = JSON.parse(fromUtf8(await decrypt(await importDocKey(opts.keys.docKey as never), ct, metaAad(opts.docId, epoch))));
  if (m.v !== 1) throw new Error('unknown metadata version');
  delete m.v;
  return { ...m, rev, epoch };
}

/**
 * Writes the encrypted metadata record over HTTP (for an open document use
 * `opened.meta.set`, which also tells the other clients). `rev` defaults to
 * the server's rev + 1; `epoch` to the server's current epoch.
 */
export async function setDocMeta(opts: {
  serverUrl: string;
  docId: string;
  keys: DocKeys;
  meta: DocMeta;
  rev?: number;
  epoch?: number;
}): Promise<{ rev: number }> {
  if (!opts.keys.signKey) throw new Error('only an editor can change metadata');
  let rev = opts.rev;
  let epoch = opts.epoch;
  if (rev === undefined || epoch === undefined) {
    const cur = await call(opts.serverUrl, 'GET', `/v1/docs/${opts.docId}/meta`, undefined, await readHeader(opts.keys, opts.docId)).catch(
      (e) => {
        if (e instanceof SyncHttpError && e.status === 404) return { rev: 0, epoch: 0 };
        throw e;
      },
    );
    rev ??= Number(cur.rev ?? 0) + 1;
    epoch ??= Number(cur.epoch ?? 0);
  }
  const ct = await encrypt(await importDocKey(opts.keys.docKey as never), utf8(JSON.stringify({ v: 1, ...opts.meta })), metaAad(opts.docId, epoch));
  const sig = sign(opts.keys.signKey, metaMessage(opts.docId, epoch, rev, await sha256(ct)));
  await call(opts.serverUrl, 'PUT', `/v1/docs/${opts.docId}/meta`, { rev, ct: toB64u(ct), sig: toB64u(sig) });
  return { rev };
}

/** Deletes a document with all its versions, blobs and links (sign key; owner token when the server has accounts). */
export async function deleteDocument(opts: { serverUrl: string; docId: string; keys: DocKeys; accessToken?: TokenSource }): Promise<boolean> {
  if (!opts.keys.signKey) throw new Error('only an editor can delete a document');
  const ts = Date.now();
  const sig = sign(opts.keys.signKey, docDeleteMessage(opts.docId, ts));
  const r = await call(opts.serverUrl, 'DELETE', `/v1/docs/${opts.docId}`, { ts, sig: toB64u(sig) }, bearer(await tokenOf(opts.accessToken)));
  return !!r.deleted;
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
  /** On a history violation: 'halt' (default) stops syncing, 'warn' only reports. */
  integrity?: 'halt' | 'warn';
  /** Signed chain checkpoints in awareness (default true). */
  checkpoints?: boolean;
  /** Memory for checking snapshots against the history (bytes). */
  verifyBudget?: number;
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
    /** New name for a version (stored in the encrypted metadata record). */
    rename(id: string, label: string): Promise<void>;
  };
  destroy(): void;
  // extras beyond the contract
  readOnly: boolean;
  provider: OfficeProvider;
  whenSynced(): Promise<void>;
  onError(cb: (e: SyncError) => void): () => void;
  close(): Promise<void>;
  // protocol 2 additions
  /** Encrypted metadata record: get(), set(patch), onChange(cb). */
  meta: OfficeProvider['meta'];
  /** Encrypted blob store of this document. */
  blobs: BlobClient;
  /** Encrypts and uploads bytes; returns the ref string to store in the Y.Doc. */
  putBlob(bytes: Uint8Array | ArrayBuffer | Blob, mime: string): Promise<string>;
  /** Bytes of a blob ref (cached). */
  getBlob(ref: string): Promise<Uint8Array>;
  /** Object URL for a blob ref (cached until close). */
  blobUrl(ref: string): Promise<string>;
  /** History integrity: chain head, fingerprint, events. */
  integrity(): IntegrityState;
  onIntegrity(cb: (e: IntegrityEvent) => void): () => void;
  /** Revoke by key rotation (see rotateDocument). */
  rotate(opts?: RotateOptions): Promise<RotateResult>;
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
    integrity: opts.integrity,
    checkpoints: opts.checkpoints,
    verifyBudget: opts.verifyBudget,
  });
  await p.whenLoaded();
  const opened: OpenedDocument = {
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
    meta: p.meta,
    get blobs() {
      return p.blobs;
    },
    putBlob: (bytes, mime) => p.blobs.put(bytes, mime),
    getBlob: (ref) => p.blobs.get(ref),
    blobUrl: (ref) => p.blobs.url(ref),
    integrity: () => p.integrity(),
    onIntegrity: (cb) => p.onIntegrity(cb),
    rotate: (o) => rotateDocument(opened, o),
  };
  return opened;
}

// ---------------------------------------------------------------------------
// Revoke by key rotation

export interface RotateOptions {
  serverUrl?: string;
  /** Account members who keep access: they get the new keys in their inbox (sealed to their box key). */
  members?: { sub: string; role: 'edit' | 'view' }[];
  /** The rotating user's own account index: its entry for this document gets the new keys. */
  index?: AccountIndex;
}

export interface RotateResult {
  docId: string;
  epoch: number;
  keys: DocKeys & { signKey: string; docKey: string };
  rotation: RotationProof;
  /** Members whose inbox got the new keys / could not be reached (no box key). */
  delivered: string[];
  failed: string[];
}

/**
 * Revokes access without a new document id: new doc key, new sign key, the
 * current state re-encrypted as the first snapshot of the new key epoch.
 * Old links (key and password links) stop working at once; open sockets of
 * the document are closed. Remaining members get the new keys through their
 * account inbox (`members`), or through a new link. The opened document is
 * closed; open it again with `result.keys`.
 */
export async function rotateDocument(opened: OpenedDocument, opts: RotateOptions = {}): Promise<RotateResult> {
  const p = opened.provider;
  const r = await p.rotate();
  const delivered: string[] = [];
  const failed: string[] = [];
  if (opts.index) {
    const cur = await opts.index.get(p.docId).catch(() => null);
    await opts.index.put({ ...(cur ?? { addedAt: Date.now(), role: 'owner' as const }), docId: p.docId, keys: r.keys, epoch: r.epoch });
    for (const m of opts.members ?? []) {
      const keys = m.role === 'edit' ? r.keys : { docKey: r.keys.docKey, verifyKey: r.keys.verifyKey };
      try {
        await opts.index.sendKeyGrant(m.sub, { docId: p.docId, epoch: r.epoch, keys, role: m.role, rotation: r.rotation });
        delivered.push(m.sub);
      } catch {
        failed.push(m.sub);
      }
    }
  } else if (opts.members?.length) {
    failed.push(...opts.members.map((m) => m.sub));
  }
  await opened.close();
  return { docId: p.docId, epoch: r.epoch, keys: r.keys, rotation: r.rotation, delivered, failed };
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

export type { DocKeys, DocMeta, OfficeUser, SyncStatus, VersionInfo, SyncError, IntegrityEvent, IntegrityState, RotationProof };
