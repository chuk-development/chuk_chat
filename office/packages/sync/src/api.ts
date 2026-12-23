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
  encodeShareFragment,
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
  ENTRY_KIND,
  chainGenesis,
  decodeLinkToken,
  decodeRoster,
  encodeCredential,
  encodeLinkToken,
  encodeRoster,
  entryMessage,
  joinMessage,
  linkPolicyMessage,
  linkPutMessage,
  linkRecordBody,
  linkRevokeMessage,
  ownerClaimMessage,
  randomBytes,
  rosterStep,
  sealRosterInfo,
  signAsync,
  verifyKeyFromSignKey,
  type Argon2Params,
  type MemberRole,
  type RosterState,
} from '@office/crypto';
import {
  OfficeProvider,
  REG_PREFIX,
  RemoteOrigin,
  type DocKeys,
  type DocMeta,
  type EntryAuthor,
  type MemberInfo,
  type IntegrityEvent,
  type IntegrityState,
  type OfficeUser,
  type RotationProof,
  type SyncError,
  type SyncStatus,
  type VersionInfo,
} from './provider.js';
import { defaultStore, type LocalStore } from './store.js';
import { configure, getConfig, memoryRegistrations, onConfig, onRegistration, registrationError, registrationState, setRegistrationState, type RegistrationState, type SyncConfig } from './registry.js';
import { DEFAULT_COMMENT_ROOTS } from './roots.js';
import { SyncHttpError, bearer, call, httpBase, tokenOf, type TokenSource } from './http.js';
import type { BlobClient } from './blobs.js';
import type { AccountIndex, IndexEntry, IndexKeys } from './account.js';

export { SyncHttpError, httpBase, RemoteOrigin, DEFAULT_COMMENT_ROOTS, configure, getConfig, onConfig, onRegistration, registrationState, registrationError };
export type { TokenSource, RegistrationState, SyncConfig, EntryAuthor, MemberInfo, MemberRole };

export interface CreateOptions {
  /** Supabase access token (required when the server has accounts turned on). */
  accessToken?: TokenSource;
  /** Initial encrypted metadata record (title, type, owner name …). */
  meta?: Partial<DocMeta>;
  /**
   * Protocol 3: also make a member list with an own owner key (keys.memberKey,
   * keys.role = 'owner'), so writes are signed by the real author. Default
   * false here (old behaviour), true in createLocalDocument.
   */
  roster?: boolean;
  /**
   * Link policy from the start: 'open' or 'strict' (joins need a link or
   * member credential). Default: 'open' in prepareDocument/createDocument,
   * 'strict' in createLocalDocument (protocol 4, SEC-08).
   */
  policy?: 'open' | 'strict';
  /** Who makes it (owner name in the member list; encrypted). */
  user?: { id: string; name: string };
}

const metaAadFor = (docId: string, epoch: number) => `${aadFor('doc-meta', docId)}|${epoch}`;

/**
 * Makes everything a new document needs, offline: random id, doc key, sign
 * key pair, optionally the owner key and the first member list, the first
 * metadata record. `body` is the signed registration for POST /v1/docs.
 */
export async function prepareDocument(
  opts: Omit<CreateOptions, 'accessToken'> = {},
): Promise<{ docId: string; keys: DocKeys & { signKey: string; docKey: string }; body: Record<string, unknown> }> {
  const docId = newDocId();
  const docKey = await exportDocKey(await generateDocKey());
  const { signKey, verifyKey } = generateSigningKeys();
  const readHash = await readTokenHash(await deriveReadToken(docKey, docId));
  const sig = sign(signKey, createMessage(docId, readHash));
  const body: Record<string, unknown> = { docId, verifyKey, readHash: toB64u(readHash), sig: toB64u(sig) };
  const keys: DocKeys & { signKey: string; docKey: string } = { docKey, signKey, verifyKey };
  if (opts.roster) {
    const own = generateSigningKeys();
    const claim = toB64u(sign(signKey, ownerClaimMessage(docId, 0, fromB64u(own.verifyKey))));
    const ownerName = opts.user?.name ?? (typeof opts.meta?.ownerName === 'string' ? opts.meta.ownerName : '');
    const info = await sealRosterInfo(docKey, docId, 0, 1, { m: { [own.verifyKey]: { ...(opts.user?.id ? { id: opts.user.id } : {}), ...(ownerName ? { name: ownerName } : {}) } } });
    const rb = encodeRoster({ v: 1, op: 'set', rev: 1, owner: own.verifyKey, members: [{ k: own.verifyKey, r: 'owner' }], claim, info });
    const rsig = sign(own.signKey, entryMessage(ENTRY_KIND.roster, docId, 0, 0, chainGenesis(docId, verifyKey), await sha256(rb)));
    body.roster = { body: toB64u(rb), sig: toB64u(rsig) };
    keys.memberKey = own.signKey;
    keys.role = 'owner';
  }
  if (opts.meta) {
    const now = Date.now();
    const meta = { title: '', type: '', ownerName: '', createdAt: now, updatedAt: now, ...opts.meta };
    const ct = await encrypt(await importDocKey(docKey), utf8(JSON.stringify({ v: 1, ...meta })), metaAadFor(docId, 0));
    body.meta = { rev: 1, ct: toB64u(ct), sig: toB64u(sign(signKey, metaMessage(docId, 0, 1, await sha256(ct)))) };
  }
  if (opts.policy) body.policy = opts.policy;
  return { docId, keys, body };
}

/** Makes a new document and registers it on the server at once (needs a connection; see createLocalDocument for offline-first). */
export async function createDocument(
  serverUrl: string,
  opts: CreateOptions = {},
): Promise<{ docId: string; keys: DocKeys & { signKey: string; docKey: string } }> {
  const { docId, keys, body } = await prepareDocument(opts);
  await call(serverUrl, 'POST', '/v1/docs', body, bearer(await tokenOf(opts.accessToken)));
  return { docId, keys };
}

export interface LocalCreateOptions extends CreateOptions {
  /** Server to register on (default: configure().serverUrl). */
  serverUrl?: string;
  /** Where the registration waits (default: the default store, IndexedDB in browsers). */
  store?: LocalStore;
  /** Try to register right away in the background (default true). */
  register?: boolean;
}

/**
 * Offline-first: makes a new document on this device and returns at once. The
 * signed registration waits in the local store and is sent when the document
 * is opened with a connection, by registerPending(), or by ensureRegistered()
 * (for example before sharing). It is idempotent and cannot collide: the id is
 * 16 random bytes and everything is signed. Default: with a member list
 * (owner key in keys.memberKey).
 */
export async function createLocalDocument(
  opts: LocalCreateOptions = {},
): Promise<{ docId: string; keys: DocKeys & { signKey: string; docKey: string }; registered: Promise<RegistrationState> }> {
  // SEC-08: new documents are 'strict' by default, so link expiry and single revoke really end access
  const { docId, keys, body } = await prepareDocument({ roster: true, ...opts, policy: opts.policy ?? 'strict' });
  const store = opts.store ?? defaultStore();
  const rec = { v: 1 as const, docId, body, createdAt: Date.now() };
  if (store.kvPut) await store.kvPut(REG_PREFIX + docId, rec);
  else memoryRegistrations.set(docId, rec);
  setRegistrationState(docId, 'local');
  const serverUrl = opts.serverUrl ?? getConfig().serverUrl;
  const registered =
    opts.register === false || !serverUrl
      ? Promise.resolve<RegistrationState>('local')
      : registerDocument(docId, { serverUrl, accessToken: opts.accessToken, store }).catch(() => registrationState(docId));
  return { docId, keys, registered };
}

const regInflight = new Map<string, Promise<RegistrationState>>();

/**
 * Sends the registration of a document made offline (idempotent). Resolves
 * with the new state: 'registered', 'local' (no connection: try later),
 * 'auth_required' (sign in, then call again) or 'failed'.
 */
export async function registerDocument(docId: string, opts: { serverUrl?: string; accessToken?: TokenSource; store?: LocalStore } = {}): Promise<RegistrationState> {
  const store = opts.store ?? defaultStore();
  const cur = regInflight.get(docId);
  if (cur) return cur;
  const p = (async (): Promise<RegistrationState> => {
    const rec = (store.kvGet ? await store.kvGet(REG_PREFIX + docId) : memoryRegistrations.get(docId)) as { body?: Record<string, unknown> } | undefined;
    if (!rec?.body) {
      if (registrationState(docId) !== 'registered') setRegistrationState(docId, 'registered');
      return 'registered';
    }
    const serverUrl = opts.serverUrl ?? getConfig().serverUrl;
    if (!serverUrl) return 'local';
    setRegistrationState(docId, 'registering');
    try {
      await call(serverUrl, 'POST', '/v1/docs', rec.body, bearer(await tokenOf(opts.accessToken ?? getConfig().accessToken).catch(() => undefined)));
      await store.kvDelete?.(REG_PREFIX + docId);
      memoryRegistrations.delete(docId);
      setRegistrationState(docId, 'registered');
      return 'registered';
    } catch (e) {
      if (e instanceof SyncHttpError) {
        const st: RegistrationState = e.status === 401 ? 'auth_required' : e.status === 429 || e.status >= 500 ? 'local' : 'failed';
        setRegistrationState(docId, st, e.code);
        return st;
      }
      setRegistrationState(docId, 'local', 'offline');
      return 'local';
    }
  })().finally(() => regInflight.delete(docId));
  regInflight.set(docId, p);
  return p;
}

/** Ids of documents on this device that wait for their registration. */
export async function pendingRegistrations(store: LocalStore = defaultStore()): Promise<string[]> {
  if (store.kvKeys) return (await store.kvKeys(REG_PREFIX)).map((k) => k.slice(REG_PREFIX.length));
  return [...memoryRegistrations.keys()];
}

/** Registers every document that waits (call on start and when the connection or the sign-in comes back). */
export async function registerPending(opts: { serverUrl?: string; accessToken?: TokenSource; store?: LocalStore } = {}): Promise<Record<string, RegistrationState>> {
  const out: Record<string, RegistrationState> = {};
  for (const id of await pendingRegistrations(opts.store)) out[id] = await registerDocument(id, opts);
  return out;
}

/**
 * Makes sure the server has the document (sharing needs that). Throws an
 * Error with `code` 'offline', 'auth_required' or 'failed' when it cannot.
 */
export async function ensureRegistered(docId: string, opts: { serverUrl?: string; accessToken?: TokenSource; store?: LocalStore } = {}): Promise<void> {
  const st = await registerDocument(docId, opts);
  if (st === 'registered') return;
  throw Object.assign(new Error(st === 'local' ? 'offline: the document is not on the server yet' : st), { code: st === 'local' ? 'offline' : st });
}

// ---------------------------------------------------------------------------
// Access headers for HTTP calls (strict link policy: read token + credential)

async function accessHeaders(docId: string, keys: DocKeys): Promise<Record<string, string>> {
  const h: Record<string, string> = { 'x-office-read': toB64u(await deriveReadToken(keys.docKey as never, docId)) };
  if (keys.link) {
    try {
      const l = decodeLinkToken(keys.link);
      h['x-office-access'] = toB64u(encodeCredential({ kind: 'link', id: l.id, secret: l.secret }));
      return h;
    } catch {
      /* fall through */
    }
  }
  if (keys.memberKey) {
    const ts = Date.now();
    const sig = await signAsync(keys.memberKey, joinMessage(docId, ts));
    h['x-office-access'] = toB64u(encodeCredential({ kind: 'member', key: fromB64u(verifyKeyFromSignKey(keys.memberKey)), ts, sig }));
  }
  return h;
}

/** The key that signs an editor's HTTP write: own member key (role owner/edit), else the doc sign key. */
function httpWriter(keys: DocKeys): { signKey: string; signer?: string } | null {
  if (keys.memberKey && (keys.role === 'owner' || keys.role === 'edit')) return { signKey: keys.memberKey, signer: verifyKeyFromSignKey(keys.memberKey) };
  if (keys.signKey) return { signKey: keys.signKey };
  return null;
}

/**
 * The key for owner-only HTTP calls (protocol 4: links, password slots,
 * delete): the owner's member key, else the doc sign key (accepted only on a
 * document without a member list).
 */
function httpManager(keys: DocKeys): { signKey: string; signer?: string } | null {
  if (keys.memberKey && keys.role === 'owner') return { signKey: keys.memberKey, signer: verifyKeyFromSignKey(keys.memberKey) };
  if (keys.signKey) return { signKey: keys.signKey };
  return null;
}

const metaAad = metaAadFor;
const readHeader = (keys: DocKeys, docId: string) => accessHeaders(docId, keys);

/**
 * The member list over HTTP, checked: rev 1 … n, each change signed by the
 * owner (or the member itself for a key swap). The owner claim of rev 1 is
 * checked when it was made in the epoch of `keys`; an older one is trusted
 * (the full check runs in the provider, which has the key history).
 */
export async function fetchMembers(opts: { serverUrl: string; docId: string; keys: DocKeys }): Promise<RosterState | null> {
  return (await fetchMemberHistory(opts)).current;
}

/** Like fetchMembers, plus every key that was an editor at some point (metadata records have no log position). */
export async function fetchMemberHistory(opts: { serverUrl: string; docId: string; keys: DocKeys }): Promise<{ current: RosterState | null; everEditors: Set<string> }> {
  const r = await call(opts.serverUrl, 'GET', `/v1/docs/${opts.docId}/roster`, undefined, await readHeader(opts.keys, opts.docId));
  const entries = (r.entries as { seq: number; epoch: number; baseSeq: number; baseHash: string; body: string; sig: string; signer: string }[]) ?? [];
  let st: RosterState | null = null;
  const ever = new Set<string>();
  const epochNow = Number(r.epoch ?? 0);
  for (const e of entries) {
    const body = fromB64u(e.body);
    const step = rosterStep(st, decodeRoster(body), { docId: opts.docId, epoch: e.epoch });
    if (e.signer !== step.signer) throw new Error('member list: wrong signer');
    if (!(await verifyAsync(step.signer, entryMessage(ENTRY_KIND.roster, opts.docId, e.epoch, e.baseSeq, fromB64u(e.baseHash), await sha256(body)), fromB64u(e.sig)))) {
      throw new Error('member list: bad signature');
    }
    for (const c of step.checks) {
      if (c.by === 'doc' && e.epoch !== epochNow) continue;
      if (!(await verifyAsync(c.by === 'doc' ? opts.keys.verifyKey : c.by, c.msg, c.sig))) throw new Error('member list: bad proof');
    }
    st = step.next;
    for (const [k, r] of st.members) if (r === 'owner' || r === 'edit') ever.add(k);
  }
  return { current: st, everEditors: ever };
}

/** Reads and checks the encrypted metadata record without opening the document. Null = none. */
export async function getDocMeta(opts: { serverUrl: string; docId: string; keys: DocKeys }): Promise<(DocMeta & { rev: number; epoch: number }) | null> {
  const r = await call(opts.serverUrl, 'GET', `/v1/docs/${opts.docId}/meta`, undefined, await readHeader(opts.keys, opts.docId));
  if (!r.ct) return null;
  const rev = Number(r.rev);
  const epoch = Number(r.epoch);
  const ct = fromB64u(String(r.ct));
  const signer = typeof r.signer === 'string' ? r.signer : '';
  let vk = opts.keys.verifyKey;
  if (signer) {
    const { everEditors } = await fetchMemberHistory(opts);
    if (!everEditors.has(signer)) throw new Error('metadata signed by a key that is not an editor');
    vk = signer;
  }
  if (!(await verifyAsync(vk, metaMessage(opts.docId, epoch, rev, await sha256(ct)), fromB64u(String(r.sig))))) {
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
  const w = httpWriter(opts.keys);
  if (!w) throw new Error('only an editor can change metadata');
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
  const sig = await signAsync(w.signKey, metaMessage(opts.docId, epoch, rev, await sha256(ct)));
  await call(
    opts.serverUrl,
    'PUT',
    `/v1/docs/${opts.docId}/meta`,
    { rev, ct: toB64u(ct), sig: toB64u(sig), ...(w.signer ? { signer: w.signer } : {}) },
    await accessHeaders(opts.docId, opts.keys),
  );
  return { rev };
}

/**
 * Deletes a document with all its versions, blobs and links. Protocol 4: the
 * owner key on a document with a member list (the doc sign key only on one
 * without); plus the owner token when the server has accounts.
 */
export async function deleteDocument(opts: { serverUrl: string; docId: string; keys: DocKeys; accessToken?: TokenSource }): Promise<boolean> {
  const w = httpManager(opts.keys);
  if (!w) throw new Error('only the owner can delete a document');
  const ts = Date.now();
  const sig = await signAsync(w.signKey, docDeleteMessage(opts.docId, ts));
  const r = await call(opts.serverUrl, 'DELETE', `/v1/docs/${opts.docId}`, { ts, sig: toB64u(sig), ...(w.signer ? { signer: w.signer } : {}) }, {
    ...bearer(await tokenOf(opts.accessToken)),
    ...(await accessHeaders(opts.docId, opts.keys)),
  });
  return !!r.deleted;
}

// ---------------------------------------------------------------------------
// Link records (protocol 3): one record per share link, with role, expiry and
// a revoked flag. The link carries `l=<id>.<secret>`; the server keeps only
// SHA-256(secret). With the link policy 'strict' a join needs such a link (or
// a member key), so expiry and revoking one link work without key rotation.

export type LinkRole = 'view' | 'comment' | 'edit';

export interface LinkInfo {
  id: string;
  role: LinkRole;
  /** ms since epoch, null = never. */
  expiresAt: number | null;
  revoked: boolean;
  createdAt: number;
}

/**
 * Registers a link record. `linkKeys` are the keys the link gives (docKey,
 * verifyKey, signKey for edit, memberKey for comment). Returns the keys with
 * the link token added; put them into the fragment with encodeShareFragment.
 */
export async function createLink(opts: {
  serverUrl: string;
  docId: string;
  /** The creator's keys (an editor). */
  keys: DocKeys;
  role: LinkRole;
  expiresAt?: number | null;
  /** For a comment link: the comment member key (secret) already in the member list. */
  memberKey?: string;
  id?: string;
}): Promise<{ id: string; token: string; keys: DocKeys }> {
  // protocol 4 (SEC-07): only the owner makes link records
  const w = httpManager(opts.keys);
  if (!w) throw new Error('only the owner can make links');
  const id = opts.id ?? toB64u(randomBytes(12));
  const secret = randomBytes(32);
  const secretHash = await sha256(secret);
  const expiresAt = opts.expiresAt ?? 0;
  const sig = await signAsync(w.signKey, linkPutMessage(opts.docId, id, await sha256(linkRecordBody({ secretHash, role: opts.role, expiresAt }))));
  await call(
    opts.serverUrl,
    'PUT',
    `/v1/docs/${opts.docId}/links/${id}`,
    { secretHash: toB64u(secretHash), role: opts.role, expiresAt: expiresAt || null, sig: toB64u(sig), ...(w.signer ? { signer: w.signer } : {}) },
    await accessHeaders(opts.docId, opts.keys),
  );
  const token = encodeLinkToken(id, secret);
  const docKey = typeof opts.keys.docKey === 'string' ? opts.keys.docKey : await exportDocKey(opts.keys.docKey);
  const base = { docKey, verifyKey: opts.keys.verifyKey, link: token };
  const keys: DocKeys =
    opts.role === 'edit'
      ? { ...base, signKey: opts.keys.signKey, role: 'edit' }
      : opts.role === 'comment'
        ? { ...base, memberKey: opts.memberKey, role: 'comment' }
        : { ...base, role: 'view' };
  if (opts.role === 'edit' && !opts.keys.signKey) throw new Error('an edit link needs the document sign key');
  if (opts.role === 'comment' && !opts.memberKey) throw new Error('a comment link needs a comment key in the member list');
  return { id, token, keys };
}

export async function listLinks(opts: { serverUrl: string; docId: string; keys: DocKeys }): Promise<{ policy: 'open' | 'strict'; links: LinkInfo[] }> {
  const r = await call(opts.serverUrl, 'GET', `/v1/docs/${opts.docId}/links`, undefined, await accessHeaders(opts.docId, opts.keys));
  return { policy: r.policy === 'strict' ? 'strict' : 'open', links: (r.links as LinkInfo[]) ?? [] };
}

/** Revokes one link (open sockets that joined with it are closed; nothing else changes). */
export async function revokeLink(opts: { serverUrl: string; docId: string; keys: DocKeys; id: string }): Promise<boolean> {
  const w = httpManager(opts.keys);
  if (!w) throw new Error('only the owner can revoke links');
  const ts = Date.now();
  const sig = await signAsync(w.signKey, linkRevokeMessage(opts.docId, opts.id, ts));
  const r = await call(
    opts.serverUrl,
    'DELETE',
    `/v1/docs/${opts.docId}/links/${opts.id}`,
    { ts, sig: toB64u(sig), ...(w.signer ? { signer: w.signer } : {}) },
    await accessHeaders(opts.docId, opts.keys),
  );
  return !!r.revoked;
}

/**
 * 'strict': only links with a record (and members) can join; older links
 * without `l=` stop working (they can still read what they downloaded
 * before). 'open': the doc key alone is enough again. The owner decides (doc
 * sign key when the document has no member list).
 */
export async function setLinkPolicy(opts: { serverUrl: string; docId: string; keys: DocKeys; policy: 'open' | 'strict' }): Promise<void> {
  const ts = Date.now();
  const msg = linkPolicyMessage(opts.docId, opts.policy, ts);
  const owner = opts.keys.memberKey && opts.keys.role === 'owner' ? opts.keys.memberKey : null;
  const signKey = owner ?? opts.keys.signKey;
  if (!signKey) throw new Error('only the owner sets the link policy');
  const sig = await signAsync(signKey, msg);
  await call(
    opts.serverUrl,
    'PUT',
    `/v1/docs/${opts.docId}/policy`,
    { policy: opts.policy, ts, sig: toB64u(sig), ...(owner ? { signer: verifyKeyFromSignKey(owner) } : {}) },
    await accessHeaders(opts.docId, opts.keys),
  );
}

export interface OpenOptions {
  /** Server URL. May be left out with `followConfig` (then configure().serverUrl). */
  serverUrl?: string;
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
  // protocol 3
  /** Root names a commenter may change (default DEFAULT_COMMENT_ROOTS: "comments", "officeComments"). */
  commentRoots?: readonly string[];
  /** Delay before local changes go to the store (ms, default 0 = at once). */
  persistDelay?: number;
  /** No WELCOME within this time after the socket opened: reconnect and report `handshake_timeout` (default 10000). */
  handshakeTimeout?: number;
  /** Access token for registering a document made offline (servers with accounts). */
  accessToken?: TokenSource;
  /** Follow configure() at run time: new server URL (reconnect) and token. */
  followConfig?: boolean;
}

export interface MembersApi {
  /** Verified member list (empty = the document has none). */
  list(): MemberInfo[];
  onChange(cb: () => void): () => void;
  /** Owner only. */
  add(m: { key: string; role: 'edit' | 'comment' | 'view'; id?: string; name?: string }): Promise<void>;
  /** Owner only: the key's later writes are refused (rotate too, to stop reading). */
  remove(key: string): Promise<void>;
  /** Owner only: the whole list besides the owner. */
  set(list: { key: string; role: 'edit' | 'comment' | 'view'; id?: string; name?: string; link?: boolean }[]): Promise<void>;
  /** Document without a member list: become its owner (needs the sign key). Returns the new keys, store them. */
  claim(): Promise<DocKeys>;
  /** Swap the own member key for a fresh one (after accepting an invitation). Returns the new keys, store them. */
  rekey(): Promise<DocKeys>;
}

export interface LinksApi {
  /**
   * New share link with its own record (role, expiry, revocable alone). For
   * 'comment' a new comment key is added to the member list (owner only).
   * Returns the keys of the link and the URL fragment ("#k=…&l=…").
   */
  create(opts: { role: LinkRole; expiresAt?: number | null; label?: string }): Promise<{ id: string; keys: DocKeys; fragment: string }>;
  list(): Promise<{ policy: 'open' | 'strict'; links: LinkInfo[] }>;
  /** Revokes one link (a comment link's key also leaves the member list). */
  revoke(id: string): Promise<void>;
  /** 'strict' = only links with a record and members can join. */
  setPolicy(policy: 'open' | 'strict'): Promise<void>;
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
    /** Protocol 3: who changed what since the version before (signatures checked against the member list). */
    changes(id: string): Promise<{ authors: (EntryAuthor & { entries: number })[]; linked: boolean; entries: number }>;
  };
  destroy(): void;
  // extras beyond the contract
  readOnly: boolean;
  provider: OfficeProvider;
  whenSynced(): Promise<void>;
  onError(cb: (e: SyncError) => void): () => void;
  close(): Promise<void>;
  // protocol 2 additions
  /** Encrypted metadata record: get(), set(patch), onChange(cb). Offline, set() keeps the change and sends it later. */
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
  // protocol 3 additions
  /** May add comments (editors, and the comment role). */
  canComment: boolean;
  /** Own role: 'owner' | 'edit' | 'comment' | 'view', or 'link' (doc sign key only), or null (view link). */
  role(): MemberRole | 'link' | null;
  /** The current keys (change after members.claim() / members.rekey()). */
  keys(): DocKeys;
  members: MembersApi;
  links: LinksApi;
  /** Who wrote the entries in (fromSeq, toSeq]. */
  authors(fromSeq: number, toSeq: number): Promise<{ authors: (EntryAuthor & { entries: number })[]; linked: boolean; entries: number }>;
  /** 'registered', or 'local' / 'registering' / 'auth_required' / 'failed' for a document made offline. */
  registration(): RegistrationState;
  /** Registers a document made offline now (sharing needs it). Throws with code 'offline' / 'auth_required' / 'failed'. */
  ensureRegistered(): Promise<void>;
  /** Runtime config (Flutter host): another server (reconnects), another token source. */
  setServerUrl(url: string): void;
  setAccessToken(t: TokenSource | undefined): void;
  // protocol 4
  /**
   * SEC-15: who sent the presence (awareness) state of a Yjs client id:
   * verified member (key, role, name from the member list), verified edit
   * link (`link`), or unverified (view links; the name is sender text).
   */
  presence(clientId: number): ReturnType<OfficeProvider['presenceAuthor']>;
}

/** Opens a document. Resolves once the local copy is loaded; network sync runs in the background. */
export async function openDocument(opts: OpenOptions): Promise<OpenedDocument> {
  const store = opts.store ?? (opts.offline === false ? null : defaultStore());
  const serverUrl = opts.serverUrl ?? getConfig().serverUrl;
  if (!serverUrl) throw new Error('no server URL (pass serverUrl or call configure({ serverUrl }))');
  const p = new OfficeProvider({
    serverUrl,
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
    commentRoots: opts.commentRoots,
    persistDelay: opts.persistDelay,
    handshakeTimeout: opts.handshakeTimeout,
    accessToken: opts.accessToken,
    followConfig: opts.followConfig ?? !opts.serverUrl,
  });
  await p.whenLoaded();
  const docId = opts.docId;
  const linkMember = (id: string) => p.memberList.find((m) => m.link && m.id === `link:${id}`);
  const opened: OpenedDocument = {
    doc: p.doc,
    awareness: p.awareness,
    status: () => p.status,
    onStatus: (cb) => p.onStatus(cb),
    versions: {
      ...p.versions,
      changes: async (id: string) => {
        const list = (await p.versions.list()).sort((a, b) => (a.seq ?? 0) - (b.seq ?? 0));
        const i = list.findIndex((v) => v.id === id);
        if (i < 0) throw new Error('no such version');
        return p.authorsBetween(i > 0 ? (list[i - 1].seq ?? 0) : 0, list[i].seq ?? 0);
      },
    },
    destroy: () => p.destroy(),
    get readOnly() {
      return !p.canWrite;
    },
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
    get canComment() {
      return p.canComment;
    },
    role: () => p.myRole() ?? (p.keys.signKey ? 'link' : null),
    keys: () => p.keys,
    members: {
      list: () => p.memberList,
      onChange: (cb) => p.onMembers(cb),
      add: (m) => p.addMember(m),
      remove: (key) => p.removeMember(key),
      set: (list) => p.setMembers(list),
      claim: () => p.claimOwnership(),
      rekey: () => p.rekey(),
    },
    links: {
      create: async ({ role, expiresAt, label }) => {
        await opened.ensureRegistered();
        let memberKey: string | undefined;
        let id: string | undefined;
        if (role === 'comment') {
          // own comment key per link: revoking the link also drops the key from the member list
          const k = generateSigningKeys();
          id = toB64u(randomBytes(12));
          await p.addMember({ key: k.verifyKey, role: 'comment', id: `link:${id}`, name: label ?? 'Kommentar-Link', link: true });
          memberKey = k.signKey;
        }
        const r = await createLink({ serverUrl: p.serverUrl, docId, keys: p.keys, role, expiresAt, memberKey, id });
        const fragment = encodeLinkFragment(r.keys);
        return { id: r.id, keys: r.keys, fragment };
      },
      list: () => listLinks({ serverUrl: p.serverUrl, docId, keys: p.keys }),
      revoke: async (id) => {
        await revokeLink({ serverUrl: p.serverUrl, docId, keys: p.keys, id });
        const m = linkMember(id);
        if (m) await p.removeMember(m.key);
      },
      setPolicy: (policy) => setLinkPolicy({ serverUrl: p.serverUrl, docId, keys: p.keys, policy }),
    },
    authors: (from, to) => p.authorsBetween(from, to),
    registration: () => registrationState(docId),
    ensureRegistered: async () => {
      if (p.registration === 'done' && registrationState(docId) === 'registered') return;
      const ok = await p.register();
      if (ok) return;
      const st = registrationState(docId);
      throw Object.assign(new Error(st), { code: st === 'local' || st === 'registering' ? 'offline' : st });
    },
    setServerUrl: (url) => p.setServerUrl(url),
    setAccessToken: (t) => p.setAccessToken(t),
    presence: (id) => p.presenceAuthor(id),
  };
  return opened;
}

/** URL fragment for link keys (`#k=…&s=…|v=…&m=…&r=…&l=…`). */
export function encodeLinkFragment(keys: DocKeys): string {
  if (typeof keys.docKey !== 'string') throw new Error('doc key must be a string here');
  return encodeShareFragment({
    kind: 'key',
    docKey: keys.docKey,
    verifyKey: keys.verifyKey,
    ...(keys.signKey ? { signKey: keys.signKey } : {}),
    ...(keys.memberKey ? { memberKey: keys.memberKey } : {}),
    ...(keys.role ? { role: keys.role } : {}),
    ...(keys.link ? { link: keys.link } : {}),
  });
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
        await opts.index.sendKeyGrant(m.sub, { docId: p.docId, epoch: r.epoch, keys, role: m.role, rotation: r.rotation }, { memberKey: r.keys.memberKey, signKey: r.keys.signKey });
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
  return {
    docKey: f.docKey,
    signKey: f.signKey,
    verifyKey: f.verifyKey,
    ...(f.memberKey ? { memberKey: f.memberKey } : {}),
    ...(f.role ? { role: f.role } : {}),
    ...(f.link ? { link: f.link } : {}),
  };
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
  /** Protocol 3: the keys of a link record (createLink) to wrap instead (adds expiry and single revoke). */
  linkKeys?: DocKeys;
}): Promise<{ slot: string; linkId?: string }> {
  const w0 = httpManager(opts.keys);
  if (!w0 || (!opts.keys.signKey && !opts.linkKeys)) throw new Error('only the owner can create password links');
  // Protocol 4: a password link always wraps a link record (role, expiry,
  // single revoke), so it also works on a 'strict' document (SEC-08).
  let linkKeys = opts.linkKeys;
  let linkId: string | undefined;
  if (!linkKeys) {
    const l = await createLink({ serverUrl: opts.serverUrl, docId: opts.docId, keys: opts.keys, role: opts.edit ? 'edit' : 'view' });
    linkKeys = l.keys;
    linkId = l.id;
  }
  const src = linkKeys;
  const docKey = typeof src.docKey === 'string' ? src.docKey : await exportDocKey(src.docKey);
  const payload = linkKeys
    ? {
        docKey,
        verifyKey: src.verifyKey,
        ...(src.signKey ? { signKey: src.signKey } : {}),
        ...(src.memberKey ? { memberKey: src.memberKey } : {}),
        ...(src.role ? { role: src.role } : {}),
        ...(src.link ? { link: src.link } : {}),
      }
    : { docKey, verifyKey: opts.keys.verifyKey, ...(opts.edit ? { signKey: opts.keys.signKey } : {}) };
  const w = await wrapWithPassword({ docId: opts.docId, slot: opts.slot, password: opts.password, params: opts.params, allowWeak: opts.allowWeak, payload });
  const bodyHash = await sha256(passwordWrapBody(w));
  const sig = await signAsync(w0.signKey, passwordSetMessage(opts.docId, w.slot, bodyHash));
  await call(
    opts.serverUrl,
    'PUT',
    `/v1/docs/${opts.docId}/passwords/${w.slot}`,
    {
      salt: toB64u(w.salt),
      params: w.params,
      authHash: toB64u(w.authHash),
      wrapped: toB64u(w.wrapped),
      sig: toB64u(sig),
      ...(w0.signer ? { signer: w0.signer } : {}),
    },
    await accessHeaders(opts.docId, opts.keys),
  );
  return { slot: w.slot, ...(linkId ? { linkId } : {}) };
}

export async function removePasswordLink(opts: { serverUrl: string; docId: string; keys: DocKeys; slot?: string }): Promise<boolean> {
  const w = httpManager(opts.keys);
  if (!w) throw new Error('only the owner can remove password links');
  const slot = opts.slot ?? 'default';
  const ts = Date.now();
  const sig = await signAsync(w.signKey, passwordDeleteMessage(opts.docId, slot, ts));
  const r = await call(
    opts.serverUrl,
    'DELETE',
    `/v1/docs/${opts.docId}/passwords/${slot}`,
    { ts, sig: toB64u(sig), ...(w.signer ? { signer: w.signer } : {}) },
    await accessHeaders(opts.docId, opts.keys),
  );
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
  const p = (await unwrapWithPassword({ docId: opts.docId, slot, kek, wrapped: fromB64u(String(r.wrapped)) })) as Awaited<ReturnType<typeof unwrapWithPassword>> & {
    memberKey?: string;
    role?: MemberRole;
    link?: string;
  };
  return {
    docKey: p.docKey,
    signKey: p.signKey,
    verifyKey: p.verifyKey,
    ...(p.memberKey ? { memberKey: p.memberKey } : {}),
    ...(p.role ? { role: p.role } : {}),
    ...(p.link ? { link: p.link } : {}),
  };
}

export type { DocKeys, DocMeta, OfficeUser, SyncStatus, VersionInfo, SyncError, IntegrityEvent, IntegrityState, RotationProof };

// ---------------------------------------------------------------------------
// Invitations by account (AccountIndex inbox)

/**
 * Accepts an invitation and swaps the member key the inviter made for a
 * fresh own key (needs a connection: the swap is a member list change). The
 * index entry gets the new keys.
 */
export async function acceptInvite(
  index: AccountIndex,
  id: number,
  opts: { serverUrl?: string; user: OfficeUser; WebSocket?: typeof WebSocket; timeoutMs?: number; rekey?: boolean },
): Promise<IndexEntry> {
  const inv = index.invites().find((x) => x.id === id);
  if (!inv) throw new Error('no such invitation');
  if (opts.rekey === false) return index.acceptInvite(id);
  return index.acceptInvite(id, {
    rekey: async (keys) => {
      const o = await openDocument({ serverUrl: opts.serverUrl, docId: inv.docId, keys, user: opts.user, offline: false, WebSocket: opts.WebSocket, checkpoints: false });
      try {
        let timer: ReturnType<typeof setTimeout> | undefined;
        await Promise.race([
          o.whenSynced(),
          new Promise((_, rej) => (timer = setTimeout(() => rej(Object.assign(new Error('offline'), { code: 'offline' })), opts.timeoutMs ?? 15000))),
        ]).finally(() => clearTimeout(timer));
        const k = await o.members.rekey();
        return { docKey: String(k.docKey), verifyKey: k.verifyKey, memberKey: k.memberKey, role: k.role } as IndexKeys;
      } finally {
        await o.close();
      }
    },
  });
}
