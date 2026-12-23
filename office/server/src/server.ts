// @office/server: blind relay and store for encrypted Yjs documents.
//
// The server sees document ids, ciphertext sizes, timing and client IPs. It
// never sees plaintext, document keys, sign keys or passwords. It checks
// Ed25519 signatures so only holders of the sign key can change a document,
// and it keeps the hash chain over the log that clients verify.

import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import net, { type AddressInfo } from 'node:net';
import path from 'node:path';
import { WebSocketServer, type WebSocket } from 'ws';
import {
  ENTRY_KIND,
  ZERO32,
  blobGcMessage,
  blobKeepList,
  blobPutMessage,
  chainEpochInput,
  chainGenesisInput,
  chainLinkInput,
  createMessage,
  decodeVersionRecord,
  docDeleteMessage,
  entryMessage,
  inboxSendMessage,
  joinMessage,
  linkPolicyMessage,
  linkPutMessage,
  linkRecordBody,
  linkRevokeMessage,
  metaMessage,
  passwordDeleteMessage,
  passwordSetMessage,
  passwordWrapBody,
  rotateMessage,
  snapshotMessageV2,
} from '@office/crypto/messages';
import { fromB64u, toB64u } from '@office/crypto/bytes';
// strict Ed25519 rules shared with the clients (SEC-23); relative import: no alias needed in any build
import { ed25519Precheck, isStrictPublicKey } from '../../packages/crypto/src/ed25519.js';
import {
  LINK_ID_RE,
  MAX_ROSTER_BYTES,
  decodeCredential,
  decodeRoster,
  roleCan,
  rosterStep,
  type MemberRole,
  type RosterState,
} from '@office/crypto/roster';
import {
  PROTOCOL_VERSION,
  SUPPORTED_PROTOCOLS,
  ENTRY_OVERHEAD,
  Reassembler,
  decodeClient,
  type FragmentBudget,
  encodeServer,
  fragment,
  isFragment,
  type ClientMsg,
  type LogEntry,
  type ServerMsg,
} from '@office/protocol';
import { AuthError, JwtVerifier, type Account } from './auth.js';
import { authEnabled, configFromEnv, type Config } from './config.js';
import { Store, type DocRow } from './db.js';
import { Backoff, TokenBucket, WindowCounter, type LimitPersistence } from './limits.js';
import { createLogger, docTag, ipTag, type Logger } from './log.js';

export const SERVER_VERSION = '0.4.0';

const DOC_ID_RE = /^[A-Za-z0-9_-]{16,64}$/;
const SLOT_RE = /^[A-Za-z0-9_-]{1,64}$/;
const BLOB_ID_RE = /^[A-Za-z0-9_-]{43}$/;
const ENTRY_ID_RE = /^[A-Za-z0-9_-]{16,64}$/;
const VERSION_ID_RE = /^[A-Za-z0-9_-]{16,32}$/;
const MAX_SLOTS = 16;
const HISTORY_BATCH = 1024 * 1024;
const MAX_META = 64 * 1024;
const MAX_INDEX_ENTRY = 16 * 1024;
const MAX_INBOX = 1000;
const MAX_LINKS = 200;
const TS_WINDOW_MS = 5 * 60 * 1000;
const EMPTY = new Uint8Array(0);
const LINK_ROLES = new Set(['view', 'comment', 'edit']);

/** WebSocket close codes the clients understand. */
export const CLOSE = { forbidden: 4003, notFound: 4004, rotated: 4010, deleted: 4011, restart: 1012 } as const;

/** How a connection or HTTP request got in (protocol 3). */
interface Access {
  kind: 'token' | 'link' | 'member';
  role: string;
  /** Member key (base64url) or link id. */
  key?: string;
  linkId?: string;
  /** Link expiry (ms, 0 = never). */
  expiresAt?: number;
}

const sha256 = (b: Uint8Array) => new Uint8Array(crypto.createHash('sha256').update(b).digest());
const eq = (a: Uint8Array | null | undefined, b: Uint8Array | null | undefined) =>
  !!a && !!b && a.length === b.length && crypto.timingSafeEqual(a, b);

interface Conn {
  ws: WebSocket;
  ip: string;
  doc?: DocRow;
  alive: boolean;
  strikes: number;
  frags: Reassembler;
  access?: Access;
  /** Still waiting for a valid HELLO (SEC-06: tiny frames only, no fragments, short timeout). */
  preHello: boolean;
  helloTimer?: ReturnType<typeof setTimeout>;
}

export interface Metrics {
  [name: string]: number;
}

export interface RunningServer {
  url: string;
  port: number;
  store: Store;
  config: Config;
  metrics: Metrics;
  /** Stops accepting, tells clients to reconnect (1012), saves rate limits, closes the database. */
  close(): Promise<void>;
  /** For tests: number of open sockets per doc. */
  roomSize(docId: string): number;
  /** For tests: the live row of a document (the one open rooms use). */
  liveDoc(docId: string): DocRow | undefined;
  /** Bytes held in open fragment sequences of all sockets (SEC-06 budget). */
  fragmentBytes(): number;
  log: Logger;
}

class HttpError extends Error {
  constructor(
    public status: number,
    public code: string,
    public extra: Record<string, unknown> = {},
    public closeConn = false,
  ) {
    super(code);
  }
}

export async function startServer(overrides: Partial<Config> & { fetch?: typeof fetch; logger?: Logger } = {}): Promise<RunningServer> {
  const { fetch: fetchImpl, logger, ...rest } = overrides;
  const cfg: Config = { ...configFromEnv(), ...rest };
  const log = logger ?? createLogger(cfg.logLevel);
  const store = new Store(cfg.dataDir, (m) => log.warn('db_migrate', { message: m }));
  const auth = new JwtVerifier(cfg, fetchImpl ?? fetch);
  const authOn = authEnabled(cfg);
  const rooms = new Map<string, Set<Conn>>();
  const docs = new Map<string, DocRow>(); // live doc rows of open rooms (the single writer is this process)
  const keyCache = new Map<string, crypto.KeyObject>();
  const connsPerIp = new Map<string, number>();
  const conns = new Set<Conn>();
  const t0 = Date.now();
  let fragId = 1;
  let closing = false;

  const metrics: Metrics = {
    http_requests_total: 0,
    ws_connections_total: 0,
    ws_messages_total: 0,
    ws_bytes_in_total: 0,
    entries_appended_total: 0,
    snapshots_total: 0,
    versions_created_total: 0,
    meta_updates_total: 0,
    blobs_uploaded_total: 0,
    blob_bytes_uploaded_total: 0,
    blobs_deleted_total: 0,
    docs_created_total: 0,
    docs_deleted_total: 0,
    rotations_total: 0,
    rate_limited_total: 0,
    auth_failures_total: 0,
    bad_signature_total: 0,
    chain_rejects_total: 0,
    quota_rejects_total: 0,
    errors_total: 0,
  };

  const persist = (name: string) => ({ store: limitStore, name });
  const limitStore: LimitPersistence = {
    put: (n, k, a, b) => store.limitPut(n, k, a, b),
    del: (n, k) => store.limitDel(n, k),
    all: (n) => store.limitAll(n),
    replace: (n, rows) => store.limitReplace(n, rows),
  };
  const msgBucket = new TokenBucket(cfg.msgRate, cfg.msgBurst, persist('msg'));
  const byteBucket = new TokenBucket(cfg.byteRate, cfg.byteBurst, persist('bytes'));
  const httpBucket = new TokenBucket(cfg.httpPerMin / 60, cfg.httpPerMin, persist('http'));
  const createCounter = new WindowCounter(60 * 60 * 1000, persist('create'));
  const helloFails = new WindowCounter(60 * 1000, persist('hello_fail'));
  // SEC-14: per (doc, IP) exponential backoff; the per-doc counter only adds delay, it never locks
  const pwBackoff = new Backoff(cfg.pwFailPerDocIp, cfg.pwBackoffMs, cfg.pwBackoffMaxMs, cfg.pwWindowMs, persist('pw_backoff'));
  const pwFailDoc = new WindowCounter(cfg.pwWindowMs, persist('pw_doc'));
  // SEC-11: inbox senders
  const inboxSender = new WindowCounter(60 * 60 * 1000, persist('inbox_sender'));
  const inboxPair = new WindowCounter(24 * 60 * 60 * 1000, persist('inbox_pair'));
  const buckets = [msgBucket, byteBucket, httpBucket];
  const counters = [createCounter, helloFails, pwFailDoc, inboxSender, inboxPair];
  const fragBudget: FragmentBudget = { used: 0, max: cfg.maxFragmentBytes };
  const preHelloPerIp = new Map<string, number>();

  const flushLimits = () => {
    for (const b of buckets) b.flush();
  };

  const sweeper = setInterval(() => {
    for (const b of buckets) b.sweep();
    for (const c of counters) c.sweep();
    pwBackoff.sweep();
  }, 60_000);
  sweeper.unref();

  const maintenance = () => {
    try {
      flushLimits();
      store.checkpoint();
      const free = store.freePages();
      if (free > 256) store.vacuum(Math.min(free, 20000));
      log.debug('maintenance', { freePages: free });
    } catch (e) {
      log.error('maintenance_failed', { message: (e as Error).message });
    }
  };
  const maint = setInterval(maintenance, cfg.maintenanceMs);
  maint.unref();

  /** Raw 32 bytes behind each Ed25519 KeyObject (for the strict checks). */
  const rawOf = new WeakMap<crypto.KeyObject, Uint8Array>();
  const keyObj = (raw: Uint8Array) => {
    const k = crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: toB64u(raw) }, format: 'jwk' });
    rawOf.set(k, raw);
    return k;
  };
  const verifyKeyObj = (doc: DocRow) => {
    const cacheKey = doc.id + '|' + doc.epoch;
    let k = keyCache.get(cacheKey);
    if (!k) {
      k = keyObj(doc.verify_key);
      if (keyCache.size > 10000) keyCache.clear();
      keyCache.set(cacheKey, k);
    }
    return k;
  };
  /**
   * Ed25519 with the strict rules of @office/crypto ed25519.ts (canonical S
   * and R, prime-order key), then node:crypto (cofactorless, like WebCrypto).
   * Clients apply the same rules, so all accept the same signatures (SEC-23).
   */
  const verifyWith = (pub: Uint8Array | crypto.KeyObject, msg: Uint8Array, sig: Uint8Array) => {
    if (sig.length !== 64) return false;
    try {
      const raw = pub instanceof Uint8Array ? pub : (rawOf.get(pub) ?? fromB64u(String(pub.export({ format: 'jwk' }).x)));
      if (!ed25519Precheck(raw, sig)) return false;
      const k = pub instanceof Uint8Array ? keyObj(pub) : pub;
      return crypto.verify(null, msg, k, sig);
    } catch {
      return false;
    }
  };
  const verifySig = (doc: DocRow, msg: Uint8Array, sig: Uint8Array) => {
    const ok = verifyWith(verifyKeyObj(doc), msg, sig);
    if (!ok) metrics.bad_signature_total++;
    return ok;
  };
  const loadDoc = (id: string) => docs.get(id) ?? store.getDoc(id);

  // --- members, roles and access (protocol 3) ------------------------------
  const memberCache = new Map<string, Map<string, string>>();
  const pubKeyCache = new Map<string, crypto.KeyObject | null>();
  const pubKey = (b64: string): crypto.KeyObject | null => {
    let k = pubKeyCache.get(b64);
    if (k === undefined) {
      try {
        const raw = fromB64u(b64);
        k = raw.length === 32 && isStrictPublicKey(raw) ? keyObj(raw) : null;
      } catch {
        k = null;
      }
      if (pubKeyCache.size > 20000) pubKeyCache.clear();
      pubKeyCache.set(b64, k);
    }
    return k;
  };
  const membersOf = (doc: DocRow) => {
    let m = memberCache.get(doc.id);
    if (!m) {
      m = store.members(doc.id);
      if (memberCache.size > 5000) memberCache.clear();
      memberCache.set(doc.id, m);
    }
    return m;
  };
  const rosterOf = (doc: DocRow): RosterState | null =>
    doc.roster_rev > 0 && doc.owner_key
      ? { rev: doc.roster_rev, owner: toB64u(doc.owner_key), members: membersOf(doc) as Map<string, MemberRole> }
      : null;
  /** The key and role behind a signer field: empty = the document sign key of the epoch ("link" editor). */
  const writerOf = (doc: DocRow, signer: Uint8Array | undefined): { key: crypto.KeyObject; role: MemberRole | 'link' } | null => {
    if (!signer || signer.length === 0) return { key: verifyKeyObj(doc), role: 'link' };
    if (signer.length !== 32) return null;
    const b64 = toB64u(signer);
    const role = membersOf(doc).get(b64) as MemberRole | undefined;
    const key = role ? pubKey(b64) : null;
    return key && role ? { key, role } : null;
  };
  /** '' = signed by someone allowed to do `op`, else an error code. */
  const verifyBy = (doc: DocRow, signer: Uint8Array | undefined, op: 'update' | 'edit', msg: Uint8Array, sig: Uint8Array): string => {
    const w = writerOf(doc, signer);
    if (!w) {
      metrics.bad_signature_total++;
      return signer && signer.length ? 'forbidden' : 'bad_signature';
    }
    if (w.role !== 'link' && !(op === 'update' ? roleCan.update(w.role) : roleCan.edit(w.role))) return 'forbidden';
    if (!verifyWith(w.key, msg, sig)) {
      metrics.bad_signature_total++;
      return 'bad_signature';
    }
    return '';
  };
  /**
   * '' = signed by someone who may manage the document (SEC-01, SEC-07,
   * SEC-13): with a member list only the owner key (roleCan.manage); without
   * one the document sign key, as before.
   */
  const verifyManage = (doc: DocRow, signer: Uint8Array | undefined, msg: Uint8Array, sig: Uint8Array): string => {
    if (!doc.owner_key) return verifyBy(doc, signer, 'edit', msg, sig);
    if (!signer || signer.length !== 32) return 'forbidden';
    const b64k = toB64u(signer);
    if (!roleCan.manage(membersOf(doc).get(b64k) as MemberRole | undefined)) return 'forbidden';
    const k = pubKey(b64k);
    if (!k || !verifyWith(k, msg, sig)) {
      metrics.bad_signature_total++;
      return 'bad_signature';
    }
    return '';
  };
  const signerOf = (v: unknown): Uint8Array => {
    if (v === undefined || v === null || v === '') return EMPTY;
    const b = b64(v, 32);
    return b;
  };

  /**
   * Checks a join credential (HELLO `auth`, HTTP `x-office-access`). Returns
   * the access, or an error code: 'forbidden' (none / unknown), 'link_expired',
   * 'access_revoked'.
   */
  const checkAccess = (doc: DocRow, auth: Uint8Array | null): Access | string => {
    if (!auth || auth.length === 0) return doc.link_policy === 'strict' ? 'forbidden' : { kind: 'token', role: '' };
    let c;
    try {
      c = decodeCredential(auth);
    } catch {
      return 'forbidden';
    }
    if (c.kind === 'link') {
      const l = store.getLink(doc.id, c.id);
      if (!l || !eq(sha256(c.secret), l.secret_hash)) return 'forbidden';
      if (l.revoked) return 'access_revoked';
      if (l.expires_at > 0 && Date.now() >= l.expires_at) return 'link_expired';
      return { kind: 'link', role: l.role, linkId: l.id, expiresAt: l.expires_at };
    }
    if (Math.abs(Date.now() - c.ts) > TS_WINDOW_MS) return 'forbidden';
    const b64k = toB64u(c.key);
    const role = membersOf(doc).get(b64k);
    if (!role) return doc.owner_key ? 'access_revoked' : 'forbidden';
    const key = pubKey(b64k);
    if (!key || !verifyWith(key, joinMessage(doc.id, c.ts), c.sig)) return 'forbidden';
    return { kind: 'member', role, key: b64k };
  };

  /** Closes sockets whose access is gone (revoked link, removed member, policy now strict, expired link). */
  const enforceAccess = (docId: string) => {
    const doc = loadDoc(docId);
    for (const c of rooms.get(docId) ?? []) {
      const a = c.access;
      if (!doc || !a) continue;
      let why = '';
      if (a.kind === 'token' && doc.link_policy === 'strict') why = 'forbidden';
      else if (a.kind === 'member' && !membersOf(doc).has(a.key!)) why = 'access_revoked';
      else if (a.kind === 'link') {
        const l = store.getLink(docId, a.linkId!);
        if (!l || l.revoked) why = 'access_revoked';
        else if (l.expires_at > 0 && Date.now() >= l.expires_at) why = 'link_expired';
      }
      if (why) {
        sendErr(c, 0, why, 'access ended');
        c.ws.close(CLOSE.forbidden, why);
      }
    }
  };
  const expirySweep = setInterval(() => {
    const now = Date.now();
    for (const [id, room] of rooms) if ([...room].some((c) => c.access?.kind === 'link' && c.access.expiresAt && c.access.expiresAt <= now)) enforceAccess(id);
    // SEC-06: drop fragment sequences that stopped (their memory counts against the global budget)
    for (const c of conns) if (c.frags.busy && now - c.frags.lastAt > cfg.fragmentIdleMs) c.frags.reset();
  }, 5_000);
  expirySweep.unref();

  // --- client address (SEC-05) ---------------------------------------------
  const blockList = (cidrs: string[]) => {
    const b = new net.BlockList();
    for (const c of cidrs) {
      const [addr, len] = c.split('/');
      const type = net.isIPv6(addr) ? 'ipv6' : 'ipv4';
      try {
        if (len === undefined) b.addAddress(addr, type);
        else b.addSubnet(addr, Number(len), type);
      } catch {
        log.warn('bad_cidr', { cidr: c });
      }
    }
    return b;
  };
  const normIp = (a: string) => {
    const s = a.trim().replace(/^\[|\]$/g, '');
    return s.startsWith('::ffff:') && net.isIPv4(s.slice(7)) ? s.slice(7) : s;
  };
  const inList = (b: net.BlockList, a: string) => {
    if (net.isIPv4(a)) return b.check(a, 'ipv4');
    if (net.isIPv6(a)) return b.check(a, 'ipv6');
    return false;
  };
  const trusted = blockList(cfg.trustedProxies);
  const cloudflare = blockList(cfg.cloudflareIps);
  const hops = Math.max(0, Math.floor(cfg.trustProxyHops || (cfg.trustProxy ? 1 : 0)));
  if (cfg.trustProxy && !cfg.trustProxyHops) log.warn('trust_proxy_legacy', { message: 'TRUST_PROXY=1 now means TRUST_PROXY_HOPS=1 (right-most X-Forwarded-For entry)' });
  /** IPv6 addresses are keyed per /64 (cfg.ipv6Prefix): one host gets a whole prefix. */
  const ipKey = (a: string) => {
    if (!net.isIPv6(a) || a.includes('.')) return a;
    const parts = a.includes('::') ? expand6(a.toLowerCase()) : a.toLowerCase().split(':');
    const keep = Math.max(1, Math.min(8, Math.ceil(cfg.ipv6Prefix / 16)));
    return parts.slice(0, keep).map((x) => x.padStart(4, '0')).join(':') + `::/${keep * 16}`;
  };
  const expand6 = (a: string) => {
    const [l, r] = a.split('::');
    const left = l ? l.split(':') : [];
    const right = r ? r.split(':') : [];
    return [...left, ...Array(8 - left.length - right.length).fill('0'), ...right];
  };
  /**
   * The client address: the socket peer, unless trusted proxies are set up.
   * TRUSTED_PROXIES: walk X-Forwarded-For from the right, skip trusted
   * entries. TRUST_PROXY_HOPS = n: the n-th entry from the right (the one
   * the outermost of n proxies appended). Never the first, client-chosen one.
   * TRUST_CLOUDFLARE: when that address is a Cloudflare edge, CF-Connecting-IP.
   */
  const clientIp = (req: http.IncomingMessage): string => {
    const peer = normIp(req.socket.remoteAddress ?? 'unknown');
    let ip = peer;
    const raw = req.headers['x-forwarded-for'];
    const xff = (Array.isArray(raw) ? raw.join(',') : (raw ?? '')).split(',').map(normIp).filter(Boolean);
    if (cfg.trustedProxies.length) {
      if (inList(trusted, peer)) {
        const chain = [...xff, peer];
        let i = chain.length - 1;
        while (i > 0 && inList(trusted, chain[i])) i--;
        ip = chain[i];
      }
    } else if (hops > 0 && xff.length >= hops) {
      ip = xff[xff.length - hops];
    }
    if (cfg.trustCloudflare && inList(cloudflare, ip)) {
      const cf = req.headers['cf-connecting-ip'];
      const v = normIp(Array.isArray(cf) ? cf[0] : (cf ?? ''));
      if (net.isIP(v)) ip = v;
    }
    return net.isIP(ip) ? ip : peer;
  };
  const ipOf = (req: http.IncomingMessage) => ipKey(clientIp(req));

  /** Bytes still free in the owner's quota (Infinity without accounts or owner). */
  const quotaLeft = (doc: DocRow) => {
    if (!authOn || !doc.owner) return Infinity;
    return cfg.quotaBytes - store.account(doc.owner).bytes;
  };

  // -------------------------------------------------------------------------
  // HTTP

  const readJson = (req: http.IncomingMessage, limit = 64 * 1024): Promise<Record<string, unknown>> =>
    new Promise((resolve, reject) => {
      let n = 0;
      let over = false;
      const chunks: Buffer[] = [];
      req.on('data', (c: Buffer) => {
        if (over) return;
        n += c.length;
        if (n > limit) {
          over = true;
          chunks.length = 0;
          reject(new HttpError(413, 'too_large', {}, true));
        } else chunks.push(c);
      });
      req.on('end', () => {
        if (over) return;
        try {
          const v = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
          if (!v || typeof v !== 'object' || Array.isArray(v)) throw new Error();
          resolve(v);
        } catch {
          reject(new HttpError(400, 'bad_json'));
        }
      });
      req.on('error', reject);
    });

  /** Streams a raw body into a temp file, hashing it on the way. */
  const readRawToFile = (req: http.IncomingMessage, limit: number, file: string): Promise<{ size: number; hash: Uint8Array }> =>
    new Promise((resolve, reject) => {
      const h = crypto.createHash('sha256');
      let n = 0;
      let failed = false;
      const out = fs.createWriteStream(file, { flags: 'wx' });
      const fail = (e: Error) => {
        if (failed) return;
        failed = true;
        out.destroy();
        fs.rm(file, { force: true }, () => reject(e));
      };
      req.on('data', (c: Buffer) => {
        if (failed) return;
        n += c.length;
        if (n > limit) return fail(new HttpError(413, 'too_large', {}, true));
        h.update(c);
        if (!out.write(c)) {
          req.pause();
          out.once('drain', () => req.resume());
        }
      });
      req.on('end', () => {
        if (failed) return;
        out.end(() => {
          if (failed) return;
          fs.open(file, 'r', (err, fd) => {
            if (err) return fail(err);
            fs.fsync(fd, () => fs.close(fd, () => resolve({ size: n, hash: new Uint8Array(h.digest()) })));
          });
        });
      });
      req.on('error', (e) => fail(e));
      out.on('error', (e) => fail(e));
    });

  const b64 = (v: unknown, len?: number, max = 1 << 20): Uint8Array => {
    if (typeof v !== 'string' || v.length > max) throw new HttpError(400, 'bad_field');
    let b: Uint8Array;
    try {
      b = fromB64u(v);
    } catch {
      throw new HttpError(400, 'bad_field');
    }
    if (len !== undefined && b.length !== len) throw new HttpError(400, 'bad_field');
    return b;
  };

  const bearer = (req: http.IncomingMessage) => {
    const h = req.headers.authorization;
    return typeof h === 'string' && /^Bearer\s+/i.test(h) ? h.replace(/^Bearer\s+/i, '').trim() : '';
  };

  const accountOf = async (req: http.IncomingMessage, required: boolean): Promise<Account | null> => {
    if (!authOn) {
      if (required) throw new HttpError(501, 'auth_disabled');
      return null;
    }
    const t = bearer(req);
    if (!t) {
      if (required) throw new HttpError(401, 'auth_required');
      return null;
    }
    try {
      return await auth.verify(t);
    } catch (e) {
      metrics.auth_failures_total++;
      const code = e instanceof AuthError ? e.code : 'bad_token';
      if (code === 'jwks_unavailable') throw new HttpError(503, code);
      throw new HttpError(401, code);
    }
  };

  /** Read access over HTTP: the read token in `x-office-read` (base64url). */
  const requireRead = (req: http.IncomingMessage, doc: DocRow, ip: string) => {
    if (helloFails.count(ip) >= cfg.helloFailPerMin) throw new HttpError(429, 'rate_limited');
    const h = req.headers['x-office-read'];
    let tok: Uint8Array | null = null;
    try {
      tok = typeof h === 'string' ? fromB64u(h) : null;
    } catch {
      tok = null;
    }
    if (!tok || !eq(sha256(tok), doc.read_hash)) {
      helloFails.hit(ip);
      throw new HttpError(404, 'not_found');
    }
    const ah = req.headers['x-office-access'];
    let auth: Uint8Array | null = null;
    if (typeof ah === 'string' && ah) {
      try {
        auth = fromB64u(ah);
      } catch {
        auth = new Uint8Array([0]);
      }
    }
    const a = checkAccess(doc, auth);
    if (typeof a === 'string') {
      if (a === 'forbidden') helloFails.hit(ip);
      throw new HttpError(403, a);
    }
    return a;
  };
  /** Writes over HTTP: the signature decides; a strict document also needs read access (token + credential). */
  const requireWriteAccess = (req: http.IncomingMessage, doc: DocRow, ip: string) => {
    if (doc.link_policy === 'strict') requireRead(req, doc, ip);
  };

  const metricsText = () => {
    const t = store.totals();
    const gauges: Record<string, number> = {
      uptime_seconds: Math.round((Date.now() - t0) / 1000),
      ws_connections: conns.size,
      rooms_open: rooms.size,
      fragment_bytes: fragBudget.used,
      docs: t.docs,
      doc_bytes: t.bytes,
      versions: t.versions,
      version_bytes: t.version_bytes,
      blobs: t.blobs,
      blob_bytes: t.blob_bytes,
      db_file_bytes: fs.existsSync(store.file) ? fs.statSync(store.file).size : 0,
    };
    const lines: string[] = [];
    for (const [k, v] of Object.entries(gauges)) lines.push(`# TYPE office_${k} gauge`, `office_${k} ${v}`);
    for (const [k, v] of Object.entries(metrics)) lines.push(`# TYPE office_${k} counter`, `office_${k} ${v}`);
    return lines.join('\n') + '\n';
  };

  const handleHttp = async (req: http.IncomingMessage, res: http.ServerResponse) => {
    metrics.http_requests_total++;
    res.setHeader('Access-Control-Allow-Origin', cfg.corsOrigin);
    res.setHeader('Access-Control-Allow-Methods', 'GET, HEAD, POST, PUT, DELETE, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'content-type, authorization, x-office-read, x-office-sig, x-office-signer, x-office-access');
    res.setHeader('Access-Control-Max-Age', '600');
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    const send = (status: number, body: unknown) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    const ip = ipOf(req);
    try {
      if (req.method === 'OPTIONS') {
        res.writeHead(204);
        res.end();
        return;
      }
      const url = new URL(req.url ?? '/', 'http://x');
      const p = url.pathname;
      if (req.method === 'GET' && (p === '/health' || p === '/v1/health')) {
        send(closing ? 503 : 200, { ok: !closing, service: 'office-server', version: SERVER_VERSION, protocol: PROTOCOL_VERSION, accounts: authOn });
        return;
      }
      if (req.method === 'GET' && p === '/health/ready') {
        let ok = !closing;
        try {
          ok = ok && store.ping();
        } catch {
          ok = false;
        }
        send(ok ? 200 : 503, { ok });
        return;
      }
      if (req.method === 'GET' && p === '/metrics') {
        // SEC-21: closed without a token, unless METRICS_OPEN=1 (private network only)
        if (!cfg.metricsToken && !cfg.metricsOpen) throw new HttpError(404, 'not_found');
        if (cfg.metricsToken && !eq(Buffer.from(bearer(req)), Buffer.from(cfg.metricsToken))) throw new HttpError(401, 'auth_required');
        res.writeHead(200, { 'content-type': 'text/plain; version=0.0.4' });
        res.end(metricsText());
        return;
      }
      if (!httpBucket.take(ip)) {
        metrics.rate_limited_total++;
        throw new HttpError(429, 'rate_limited');
      }

      // --- documents ---------------------------------------------------------
      if (req.method === 'POST' && p === '/v1/docs') {
        const acct = await accountOf(req, authOn);
        if (createCounter.count(ip) >= cfg.createPerHour) throw new HttpError(429, 'rate_limited');
        const body = await readJson(req);
        const docId = body.docId;
        if (typeof docId !== 'string' || !DOC_ID_RE.test(docId)) throw new HttpError(400, 'bad_doc_id');
        const verifyKey = b64(body.verifyKey, 32);
        const readHash = b64(body.readHash, 32);
        const sig = b64(body.sig, 64);
        let pub: crypto.KeyObject;
        try {
          if (!isStrictPublicKey(verifyKey)) throw new Error('weak key');
          pub = keyObj(verifyKey);
        } catch {
          throw new HttpError(400, 'bad_key');
        }
        if (!verifyWith(pub, createMessage(docId, readHash), sig)) throw new HttpError(403, 'bad_signature');
        // Registration is idempotent: a client that registers a document it made offline may send it twice.
        const existing = store.getDoc(docId);
        if (existing) {
          if (eq(existing.read_hash, readHash) && (existing.epoch > 0 || eq(existing.verify_key, verifyKey))) {
            send(200, { docId, existing: true });
            return;
          }
          throw new HttpError(409, 'exists');
        }
        if (acct && store.account(acct.sub).docs >= cfg.quotaDocs) {
          metrics.quota_rejects_total++;
          throw new HttpError(403, 'quota_exceeded', { quota: 'docs' });
        }
        const genesis = sha256(chainGenesisInput(docId, verifyKey));
        // Optional first state, all signed offline by the creator: member list (seq 1), metadata record, link policy.
        const policy = body.policy === undefined ? 'open' : body.policy;
        if (policy !== 'open' && policy !== 'strict') throw new HttpError(400, 'bad_field');
        let roster: { body: Uint8Array; sig: Uint8Array; signer: Uint8Array; owner: Uint8Array; members: [Uint8Array, string][]; rev: number } | null = null;
        if (body.roster) {
          const r = body.roster as Record<string, unknown>;
          const rb = b64(r.body, undefined, MAX_ROSTER_BYTES * 2);
          const rsig = b64(r.sig, 64);
          let step;
          try {
            step = rosterStep(null, decodeRoster(rb), { docId, epoch: 0 });
          } catch (e) {
            throw new HttpError(400, 'bad_roster', { message: (e as Error).message });
          }
          const ownerKey = pubKey(step.signer);
          if (!ownerKey || !verifyWith(ownerKey, entryMessage(ENTRY_KIND.roster, docId, 0, 0, genesis, sha256(rb)), rsig)) throw new HttpError(403, 'bad_signature');
          for (const c of step.checks) {
            const k = c.by === 'doc' ? pub : pubKey(c.by);
            if (!k || !verifyWith(k, c.msg, c.sig)) throw new HttpError(403, 'bad_signature');
          }
          roster = {
            body: rb,
            sig: rsig,
            signer: fromB64u(step.signer),
            owner: fromB64u(step.next.owner),
            members: [...step.next.members].map(([k, role]) => [fromB64u(k), role]),
            rev: step.next.rev,
          };
        }
        let meta: { rev: number; ct: Uint8Array; sig: Uint8Array; signer: Uint8Array } | null = null;
        if (body.meta) {
          const mm = body.meta as Record<string, unknown>;
          const rev = Number(mm.rev);
          const ct = b64(mm.ct, undefined, (MAX_META * 4) / 3 + 8);
          const msig = b64(mm.sig, 64);
          const signer = signerOf(mm.signer);
          if (!Number.isSafeInteger(rev) || rev < 1 || ct.length > MAX_META) throw new HttpError(400, 'bad_field');
          const signerKey = signer.length ? (roster?.members.some(([k, role]) => eq(k, signer) && roleCan.edit(role as MemberRole)) ? pubKey(toB64u(signer)) : null) : pub;
          if (!signerKey || !verifyWith(signerKey, metaMessage(docId, 0, rev, sha256(ct)), msig)) throw new HttpError(403, 'bad_signature');
          meta = { rev, ct, sig: msig, signer };
        }
        createCounter.hit(ip);
        store.tx(() => {
          if (!store.createDoc(docId, acct?.sub ?? null, verifyKey, readHash, genesis, ZERO32)) throw new HttpError(409, 'exists');
          const doc = store.getDoc(docId)!;
          if (policy === 'strict') store.setPolicy(doc, 'strict');
          if (roster) {
            const rr = roster;
            const hash = sha256(chainLinkInput(doc.head_hash, 1, ENTRY_KIND.roster, 0, genesis, sha256(rr.body), rr.sig));
            store.appendEntry(doc, { kind: ENTRY_KIND.roster, baseSeq: 0, baseHash: genesis, bodyHash: sha256(rr.body), sig: rr.sig, body: rr.body, signer: rr.signer }, hash, () =>
              store.saveRoster(doc, rr.rev, { seq: 1, epoch: 0, baseSeq: 0, baseHash: genesis, body: rr.body, sig: rr.sig, signer: rr.signer }, rr.owner, rr.members),
            );
          }
          if (meta) store.setMeta(doc, meta.rev, meta.ct, meta.sig, meta.signer);
        });
        metrics.docs_created_total++;
        log.info('doc_created', { doc: docTag(docId), account: !!acct, ip: ipTag(ip), roster: !!roster });
        send(201, { docId });
        return;
      }

      const dm = /^\/v1\/docs\/([A-Za-z0-9_-]{16,64})(\/.*)?$/.exec(p);
      if (dm) {
        const docId = dm[1];
        const sub = dm[2] ?? '';
        const doc = loadDoc(docId);
        if (!doc) throw new HttpError(404, 'not_found');

        if (sub === '' && req.method === 'DELETE') {
          requireWriteAccess(req, doc, ip);
          const body = await readJson(req);
          const ts = body.ts;
          if (typeof ts !== 'number' || Math.abs(Date.now() - ts) > 5 * 60 * 1000) throw new HttpError(400, 'bad_ts');
          // SEC-01/SEC-13: with a member list only the owner key deletes (an edit link cannot)
          const dv = verifyManage(doc, signerOf(body.signer), docDeleteMessage(docId, ts), b64(body.sig, 64));
          if (dv) throw new HttpError(403, dv === 'forbidden' ? 'not_owner' : dv);
          if (authOn && doc.owner) {
            const acct = await accountOf(req, true);
            if (acct!.sub !== doc.owner) throw new HttpError(403, 'not_owner');
          }
          for (const c of rooms.get(docId) ?? []) c.ws.close(CLOSE.deleted, 'deleted');
          rooms.delete(docId);
          docs.delete(docId);
          store.deleteDoc(doc);
          metrics.docs_deleted_total++;
          log.info('doc_deleted', { doc: docTag(docId) });
          send(200, { deleted: true });
          return;
        }

        if (sub === '/meta') {
          if (req.method === 'GET') {
            requireRead(req, doc, ip);
            if (!doc.meta_ct || !doc.meta_sig) return send(200, { rev: doc.meta_rev, epoch: doc.epoch, ct: null, sig: null });
            send(200, { rev: doc.meta_rev, epoch: doc.meta_epoch, ct: toB64u(doc.meta_ct), sig: toB64u(doc.meta_sig), signer: toB64u(doc.meta_signer ?? EMPTY) });
            return;
          }
          if (req.method === 'PUT') {
            requireWriteAccess(req, doc, ip);
            const body = await readJson(req, 128 * 1024);
            const r = applyMeta(doc, Number(body.rev), b64(body.ct, undefined, (MAX_META * 4) / 3 + 8), b64(body.sig, 64), signerOf(body.signer));
            if (r) throw new HttpError(r === 'conflict' ? 409 : r === 'too_large' ? 413 : r === 'bad_message' ? 400 : 403, r, r === 'conflict' ? { rev: doc.meta_rev } : {});
            send(200, { rev: doc.meta_rev });
            return;
          }
        }

        const bm = /^\/blobs\/([A-Za-z0-9_-]{43})$/.exec(sub);
        if (bm) {
          const blobId = bm[1];
          if (req.method === 'GET' || req.method === 'HEAD') {
            requireRead(req, doc, ip);
            const b = store.getBlob(docId, blobId);
            const file = store.blobPath(docId, blobId);
            if (!b || !fs.existsSync(file)) throw new HttpError(404, 'not_found');
            res.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': String(b.size) });
            if (req.method === 'HEAD') return void res.end();
            fs.createReadStream(file).pipe(res);
            return;
          }
          if (req.method === 'PUT') {
            requireWriteAccess(req, doc, ip);
            const sig = b64(req.headers['x-office-sig'], 64);
            const size = Number(req.headers['content-length'] ?? -1);
            if (!Number.isSafeInteger(size) || size < 0) throw new HttpError(411, 'length_required');
            if (size > cfg.maxBlob) throw new HttpError(413, 'too_large', {}, true);
            const bv = verifyBy(doc, signerOf(req.headers['x-office-signer']), 'edit', blobPutMessage(docId, blobId, size), sig);
            if (bv) throw new HttpError(403, bv, {}, true);
            if (store.getBlob(docId, blobId)) {
              send(200, { id: blobId, exists: true });
              req.resume();
              return;
            }
            if (doc.blob_bytes + size > cfg.maxDocBlobBytes) throw new HttpError(413, 'doc_too_large', {}, true);
            if (size > quotaLeft(doc)) {
              metrics.quota_rejects_total++;
              throw new HttpError(403, 'quota_exceeded', { quota: 'bytes' }, true);
            }
            const dir = path.join(store.blobDir, docId);
            fs.mkdirSync(dir, { recursive: true });
            const tmp = path.join(dir, `.tmp-${crypto.randomBytes(8).toString('hex')}`);
            const got = await readRawToFile(req, cfg.maxBlob, tmp);
            if (got.size !== size || toB64u(got.hash) !== blobId) {
              fs.rmSync(tmp, { force: true });
              throw new HttpError(400, 'hash_mismatch');
            }
            fs.renameSync(tmp, store.blobPath(docId, blobId));
            if (!store.getBlob(docId, blobId)) store.addBlob(doc, blobId, size);
            metrics.blobs_uploaded_total++;
            metrics.blob_bytes_uploaded_total += size;
            send(201, { id: blobId });
            return;
          }
        }

        if (sub === '/blobs/gc' && req.method === 'POST') {
          const body = await readJson(req, 8 * 1024 * 1024);
          const ts = body.ts;
          if (typeof ts !== 'number' || Math.abs(Date.now() - ts) > 5 * 60 * 1000) throw new HttpError(400, 'bad_ts');
          const keep = body.keep;
          if (!Array.isArray(keep) || keep.length > 200000 || !keep.every((k) => typeof k === 'string' && BLOB_ID_RE.test(k))) {
            throw new HttpError(400, 'bad_field');
          }
          requireWriteAccess(req, doc, ip);
          // SEC-13: editors may only add blobs; deleting (GC) is for the owner
          const gv = verifyManage(doc, signerOf(body.signer), blobGcMessage(docId, ts, sha256(blobKeepList(keep))), b64(body.sig, 64));
          if (gv) throw new HttpError(403, gv);
          const keepSet = new Set<string>(keep);
          const pinned = store.versionBlobIds(docId);
          const cutoff = Date.now() - cfg.blobGcGraceMs;
          let deleted = 0;
          let kept = 0;
          for (const b of store.listBlobs(docId)) {
            if (keepSet.has(b.id) || pinned.has(b.id) || b.created_at > cutoff) {
              kept++;
              continue;
            }
            store.deleteBlob(doc, b.id, b.size);
            deleted++;
          }
          metrics.blobs_deleted_total += deleted;
          send(200, { deleted, kept });
          return;
        }

        const pm = /^\/passwords\/([A-Za-z0-9_-]{1,64})(\/unlock)?$/.exec(sub);
        if (pm) {
          const [, slot, unlock] = pm;
          if (!SLOT_RE.test(slot)) throw new HttpError(400, 'bad_slot');
          const keyDI = `${docId}|${ip}`;
          if (req.method === 'GET' && !unlock) {
            const w = store.getWrap(docId, slot);
            if (!w) throw new HttpError(404, 'not_found');
            send(200, { salt: toB64u(w.salt), params: w.params });
            return;
          }
          if (req.method === 'POST' && unlock) {
            // SEC-14: exponential backoff per (doc, IP). A document under attack
            // (many failures from all IPs) only slows every try down; it never
            // locks people with the right password out.
            const wait = pwBackoff.wait(keyDI);
            if (wait > 0) {
              metrics.rate_limited_total++;
              throw new HttpError(429, 'rate_limited', { retryAfterMs: wait });
            }
            const body = await readJson(req);
            const authKey = b64(body.auth, 32);
            if (pwFailDoc.count(docId) >= cfg.pwFailPerDoc && cfg.pwDocDelayMs > 0) await new Promise((r) => setTimeout(r, cfg.pwDocDelayMs));
            const w = store.getWrap(docId, slot);
            if (!w) throw new HttpError(404, 'not_found');
            if (!eq(sha256(authKey), w.auth_hash)) {
              pwBackoff.fail(keyDI);
              pwFailDoc.hit(docId);
              throw new HttpError(403, 'wrong_password', pwBackoff.wait(keyDI) > 0 ? { retryAfterMs: pwBackoff.wait(keyDI) } : {});
            }
            pwBackoff.reset(keyDI);
            send(200, { wrapped: toB64u(w.wrapped) });
            return;
          }
          if (req.method === 'PUT' && !unlock) {
            const body = await readJson(req);
            const salt = b64(body.salt, 16);
            const params = typeof body.params === 'string' ? body.params : '';
            const pm2 = params ? /^argon2id\$v=19\$m=(\d{1,8}),t=(\d{1,3}),p=(\d{1,2})$/.exec(params) : null;
            // SEC-18: the same bounds as the clients (ARGON2_BOUNDS): at most 256 MiB, 6 passes, 4 lanes
            if (!pm2 || +pm2[1] < 8 * +pm2[3] || +pm2[1] > 262144 || +pm2[2] < 1 || +pm2[2] > 6 || +pm2[3] < 1 || +pm2[3] > 4) {
              throw new HttpError(400, 'bad_params');
            }
            const authHash = b64(body.authHash, 32);
            const wrapped = b64(body.wrapped, undefined, 16 * 1024);
            const sig = b64(body.sig, 64);
            const msg = passwordSetMessage(docId, slot, sha256(passwordWrapBody({ salt, params, authHash, wrapped })));
            requireWriteAccess(req, doc, ip);
            // SEC-07: password slots only by the owner (doc sign key on documents without a member list)
            const pv = verifyManage(doc, signerOf(body.signer), msg, sig);
            if (pv) throw new HttpError(403, pv);
            if (!store.getWrap(docId, slot) && store.countWraps(docId) >= MAX_SLOTS) throw new HttpError(409, 'too_many_slots');
            store.putWrap({ doc_id: docId, slot, salt, params, auth_hash: authHash, wrapped });
            pwFailDoc.reset(docId);
            send(200, { ok: true });
            return;
          }
          if (req.method === 'DELETE' && !unlock) {
            const body = await readJson(req);
            const ts = body.ts;
            if (typeof ts !== 'number' || Math.abs(Date.now() - ts) > 5 * 60 * 1000) throw new HttpError(400, 'bad_ts');
            const sig = b64(body.sig, 64);
            requireWriteAccess(req, doc, ip);
            const dv = verifyManage(doc, signerOf(body.signer), passwordDeleteMessage(docId, slot, ts), sig);
            if (dv) throw new HttpError(403, dv);
            send(200, { deleted: store.deleteWrap(docId, slot) });
            return;
          }
        }
        if (sub === '/roster' && req.method === 'GET') {
          requireRead(req, doc, ip);
          send(200, {
            epoch: doc.epoch,
            entries: store.rosterEntries(docId).map((e) => ({
              seq: e.seq,
              epoch: e.epoch,
              baseSeq: e.baseSeq,
              baseHash: toB64u(e.baseHash),
              body: toB64u(e.body),
              sig: toB64u(e.sig),
              signer: toB64u(e.signer),
            })),
          });
          return;
        }
        // --- link records (expiry, single revoke) and link policy -----------
        if (sub === '/links' && req.method === 'GET') {
          requireRead(req, doc, ip);
          send(200, {
            policy: doc.link_policy,
            links: store.listLinks(docId).map((l) => ({ id: l.id, role: l.role, expiresAt: l.expires_at || null, revoked: !!l.revoked, createdAt: l.created_at })),
          });
          return;
        }
        const lm = /^\/links\/([A-Za-z0-9_-]{8,32})$/.exec(sub);
        if (lm && (req.method === 'PUT' || req.method === 'DELETE')) {
          const linkId = lm[1];
          if (!LINK_ID_RE.test(linkId)) throw new HttpError(400, 'bad_field');
          requireWriteAccess(req, doc, ip);
          const body = await readJson(req);
          const signer = signerOf(body.signer);
          if (req.method === 'PUT') {
            const secretHash = b64(body.secretHash, 32);
            const role = body.role;
            const expiresAt = body.expiresAt === null || body.expiresAt === undefined ? 0 : Number(body.expiresAt);
            if (typeof role !== 'string' || !LINK_ROLES.has(role) || !Number.isSafeInteger(expiresAt) || expiresAt < 0) throw new HttpError(400, 'bad_field');
            // SEC-07: link records only by the owner (an edit-link holder cannot mint its own links)
            const v = verifyManage(doc, signer, linkPutMessage(docId, linkId, sha256(linkRecordBody({ secretHash, role, expiresAt }))), b64(body.sig, 64));
            if (v) throw new HttpError(403, v);
            const cur = store.getLink(docId, linkId);
            if (cur?.revoked) throw new HttpError(409, 'revoked');
            if (!cur && store.countLinks(docId) >= MAX_LINKS) throw new HttpError(409, 'too_many_links');
            store.putLink(docId, linkId, secretHash, role, expiresAt);
            enforceAccess(docId);
            send(200, { id: linkId });
            return;
          }
          const ts = body.ts;
          if (typeof ts !== 'number' || Math.abs(Date.now() - ts) > TS_WINDOW_MS) throw new HttpError(400, 'bad_ts');
          const v = verifyManage(doc, signer, linkRevokeMessage(docId, linkId, ts), b64(body.sig, 64));
          if (v) throw new HttpError(403, v);
          const ok = store.revokeLink(docId, linkId);
          enforceAccess(docId);
          send(200, { revoked: ok });
          return;
        }
        if (sub === '/policy' && req.method === 'PUT') {
          requireWriteAccess(req, doc, ip);
          const body = await readJson(req);
          const policy = body.policy;
          const ts = body.ts;
          if ((policy !== 'open' && policy !== 'strict') || typeof ts !== 'number' || Math.abs(Date.now() - ts) > TS_WINDOW_MS) throw new HttpError(400, 'bad_field');
          // with a member list only the owner decides; without one, the document sign key
          const signer = signerOf(body.signer);
          const msg = linkPolicyMessage(docId, policy, ts);
          const sig = b64(body.sig, 64);
          if (doc.owner_key) {
            const k = signer.length === 32 ? pubKey(toB64u(signer)) : null;
            if (!eq(signer, doc.owner_key) || !k || !verifyWith(k, msg, sig)) throw new HttpError(403, 'not_owner');
          } else if (signer.length || !verifySig(doc, msg, sig)) throw new HttpError(403, 'bad_signature');
          store.setPolicy(doc, policy);
          enforceAccess(docId);
          send(200, { policy });
          return;
        }
        throw new HttpError(404, 'not_found');
      }

      // --- accounts ----------------------------------------------------------
      if (p === '/v1/account' && req.method === 'GET') {
        const a = (await accountOf(req, true))!;
        const row = store.account(a.sub);
        send(200, {
          sub: a.sub,
          docs: row.docs,
          bytes: row.bytes,
          indexEntries: store.countEntries(a.sub),
          quota: { docs: cfg.quotaDocs, bytes: cfg.quotaBytes, indexEntries: cfg.quotaIndexEntries },
          boxKey: row.box_key ? toB64u(row.box_key) : null,
        });
        return;
      }
      if (p === '/v1/account/index' && req.method === 'GET') {
        const a = (await accountOf(req, true))!;
        const since = Number(url.searchParams.get('since') ?? 0);
        if (!Number.isSafeInteger(since) || since < 0) throw new HttpError(400, 'bad_field');
        const entries = store.entriesSince(a.sub, since).map((e) => ({ id: e.id, rev: e.rev, ct: e.ct ? toB64u(e.ct) : null }));
        send(200, { rev: store.account(a.sub).index_rev, entries });
        return;
      }
      const im = /^\/v1\/account\/index\/([A-Za-z0-9_-]{16,64})$/.exec(p);
      if (im && (req.method === 'PUT' || req.method === 'DELETE')) {
        const a = (await accountOf(req, true))!;
        const entryId = im[1];
        if (!ENTRY_ID_RE.test(entryId)) throw new HttpError(400, 'bad_field');
        const body = await readJson(req, 64 * 1024);
        const cur = store.getEntry(a.sub, entryId);
        if (body.ifRev !== undefined && Number(body.ifRev) !== (cur?.rev ?? 0)) throw new HttpError(409, 'conflict', { rev: cur?.rev ?? 0 });
        if (req.method === 'PUT') {
          const ct = b64(body.ct, undefined, 64 * 1024);
          if (ct.length > MAX_INDEX_ENTRY) throw new HttpError(413, 'too_large');
          if (!cur?.ct && store.countEntries(a.sub) >= cfg.quotaIndexEntries) {
            metrics.quota_rejects_total++;
            throw new HttpError(403, 'quota_exceeded', { quota: 'indexEntries' });
          }
          send(200, { id: entryId, rev: store.putEntry(a.sub, entryId, ct) });
        } else {
          if (!cur) throw new HttpError(404, 'not_found');
          send(200, { id: entryId, rev: store.putEntry(a.sub, entryId, null) });
        }
        return;
      }
      if (p === '/v1/account/box-key' && req.method === 'PUT') {
        const a = (await accountOf(req, true))!;
        const body = await readJson(req);
        store.setBoxKey(a.sub, b64(body.publicKey, 32));
        send(200, { ok: true });
        return;
      }
      const km = /^\/v1\/accounts\/([^/]{1,128})\/(box-key|inbox)$/.exec(p);
      if (km) {
        const a = (await accountOf(req, true))!;
        let target: string;
        try {
          target = decodeURIComponent(km[1]);
        } catch {
          throw new HttpError(400, 'bad_field');
        }
        if (km[2] === 'box-key' && req.method === 'GET') {
          const row = store.accountIfExists(target);
          if (!row?.box_key) throw new HttpError(404, 'not_found');
          send(200, { publicKey: toB64u(row.box_key) });
          return;
        }
        if (km[2] === 'inbox' && req.method === 'POST') {
          // SEC-11: only to accounts that published a box key, only from a
          // member of the document the message is about (signed proof), per
          // sender rate limits and caps, and never from a blocked sender.
          const body = await readJson(req, 64 * 1024);
          const ct = b64(body.ct, undefined, 32 * 1024);
          const row = store.accountIfExists(target);
          if (!row?.box_key) throw new HttpError(404, 'no_box_key');
          if (store.isBlocked(target, a.sub)) throw new HttpError(403, 'blocked');
          const docId = body.docId;
          if (typeof docId !== 'string' || !DOC_ID_RE.test(docId)) throw new HttpError(400, 'bad_doc_id');
          const doc = loadDoc(docId);
          if (!doc) throw new HttpError(404, 'not_found');
          const ts = body.ts;
          if (typeof ts !== 'number' || Math.abs(Date.now() - ts) > TS_WINDOW_MS) throw new HttpError(400, 'bad_ts');
          const signer = signerOf(body.signer);
          const msg = inboxSendMessage(docId, target, sha256(ct), ts);
          const sig = b64(body.sig, 64);
          let fromKey: Uint8Array = EMPTY;
          if (doc.owner_key) {
            // with a member list: a member key with write rights (owner or edit), not an anonymous link key
            if (signer.length !== 32) throw new HttpError(403, 'not_member');
            const role = membersOf(doc).get(toB64u(signer)) as MemberRole | undefined;
            const k = role && roleCan.edit(role) ? pubKey(toB64u(signer)) : null;
            if (!k) throw new HttpError(403, 'not_member');
            if (!verifyWith(k, msg, sig)) throw new HttpError(403, 'bad_signature');
            fromKey = signer;
          } else if (signer.length || !verifySig(doc, msg, sig)) throw new HttpError(403, 'bad_signature');
          const pair = `${a.sub}|${target}`;
          if (inboxSender.count(a.sub) >= cfg.inboxPerSenderHour || inboxPair.count(pair) >= cfg.inboxPerPairDay) {
            metrics.rate_limited_total++;
            throw new HttpError(429, 'rate_limited', { retryAfterMs: Math.max(inboxSender.retryAfter(a.sub), inboxPair.retryAfter(pair)) });
          }
          if (store.inboxCount(target) >= MAX_INBOX || store.inboxCountFrom(target, a.sub) >= cfg.inboxPerSenderCap) throw new HttpError(429, 'inbox_full');
          inboxSender.hit(a.sub);
          inboxPair.hit(pair);
          send(201, { id: store.inboxPut(target, a.sub, ct, docId, fromKey) });
          return;
        }
      }
      if (p === '/v1/account/inbox' && req.method === 'GET') {
        const a = (await accountOf(req, true))!;
        send(200, { messages: store.inboxList(a.sub).map((m) => ({ ...m, ct: toB64u(m.ct), fromKey: m.fromKey.length ? toB64u(m.fromKey) : null })) });
        return;
      }
      // SEC-11: the receiver blocks a sender account
      if (p === '/v1/account/blocks' && req.method === 'GET') {
        const a = (await accountOf(req, true))!;
        send(200, { blocks: store.blocks(a.sub) });
        return;
      }
      const blm = /^\/v1\/account\/blocks\/([^/]{1,128})$/.exec(p);
      if (blm && (req.method === 'PUT' || req.method === 'DELETE')) {
        const a = (await accountOf(req, true))!;
        let other: string;
        try {
          other = decodeURIComponent(blm[1]);
        } catch {
          throw new HttpError(400, 'bad_field');
        }
        if (req.method === 'PUT') {
          store.block(a.sub, other);
          send(200, { blocked: true });
        } else send(200, { unblocked: store.unblock(a.sub, other) });
        return;
      }
      const ibm = /^\/v1\/account\/inbox\/(\d{1,15})$/.exec(p);
      if (ibm && req.method === 'DELETE') {
        const a = (await accountOf(req, true))!;
        send(200, { deleted: store.inboxDelete(a.sub, Number(ibm[1])) });
        return;
      }
      throw new HttpError(404, 'not_found');
    } catch (e) {
      if (e instanceof HttpError) {
        if (e.closeConn) res.setHeader('Connection', 'close');
        if (!res.headersSent) send(e.status, { error: e.code, ...e.extra });
        if (e.closeConn) res.on('finish', () => setTimeout(() => req.destroy(), 1000).unref());
      } else {
        metrics.errors_total++;
        log.error('http_error', { message: (e as Error).message });
        if (!res.headersSent) send(500, { error: 'internal' });
      }
    }
  };

  // -------------------------------------------------------------------------
  // shared write paths (WebSocket and HTTP)

  /** Returns an error code, or '' when stored. */
  function applyMeta(doc: DocRow, rev: number, ct: Uint8Array, sig: Uint8Array, signer: Uint8Array, from?: Conn): string {
    if (!Number.isSafeInteger(rev) || rev < 1) return 'bad_message';
    if (ct.length > MAX_META) return 'too_large';
    const v = verifyBy(doc, signer, 'edit', metaMessage(doc.id, doc.epoch, rev, sha256(ct)), sig);
    if (v) return v;
    if (rev <= doc.meta_rev) return 'conflict';
    store.setMeta(doc, rev, ct, sig, signer);
    metrics.meta_updates_total++;
    broadcast(from ?? null, doc.id, { t: 'meta', rev, epoch: doc.epoch, ct, sig, signer });
    return '';
  }

  // -------------------------------------------------------------------------
  // WebSocket relay

  const server = http.createServer((req, res) => void handleHttp(req, res));
  server.requestTimeout = 120_000;
  const wss = new WebSocketServer({ noServer: true, maxPayload: cfg.maxMessage + 1024, perMessageDeflate: false });

  server.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url ?? '/', 'http://x');
    const ip = ipOf(req);
    if (url.pathname !== '/v1/ws' || closing) {
      socket.end(closing ? 'HTTP/1.1 503 Service Unavailable\r\n\r\n' : 'HTTP/1.1 404 Not Found\r\n\r\n');
      return;
    }
    if ((connsPerIp.get(ip) ?? 0) >= cfg.maxConnPerIp || (preHelloPerIp.get(ip) ?? 0) >= cfg.maxPreHelloPerIp || helloFails.count(ip) >= cfg.helloFailPerMin) {
      metrics.rate_limited_total++;
      socket.end('HTTP/1.1 429 Too Many Requests\r\n\r\n');
      return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => onConnection(ws, ip));
  });

  const sendFrame = (c: Conn, data: Uint8Array) => {
    if (c.ws.readyState !== c.ws.OPEN) return;
    for (const part of fragment(data, fragId++, cfg.fragSize)) c.ws.send(part);
  };
  const sendMsg = (c: Conn, m: ServerMsg) => sendFrame(c, encodeServer(m));
  const sendErr = (c: Conn, req: number, code: string, message = '') => {
    if (code === 'rate_limited') metrics.rate_limited_total++;
    if (code === 'chain_mismatch' || code === 'stale_base') metrics.chain_rejects_total++;
    if (code === 'quota_exceeded') metrics.quota_rejects_total++;
    sendMsg(c, { t: 'error', req, code, message });
  };
  function broadcast(from: Conn | null, docId: string, m: ServerMsg) {
    const room = rooms.get(docId);
    if (!room) return;
    const parts = fragment(encodeServer(m), fragId++, cfg.fragSize);
    for (const o of room) if (o !== from && o.ws.readyState === o.ws.OPEN) for (const part of parts) o.ws.send(part);
  }

  const sendHistory = (c: Conn, doc: DocRow, sinceSeq: number) => {
    let from = sinceSeq > doc.head_seq ? 0 : sinceSeq; // client knows more than we do: send all
    for (const e of store.epochsAfter(doc, from)) sendMsg(c, { t: 'epoch', ...e });
    // every member list change (small, kept for ever): clients need them to check who signed what
    if (doc.roster_rev > 0) sendMsg(c, { t: 'rosters', entries: store.rosterEntries(doc.id) });
    if (from < doc.snap_seq && doc.snap_gen) {
      if (from > 0) {
        // headers of the entries the snapshot replaced, so the client can link its chain
        const headers = store.headersBetween(doc.id, from, doc.snap_seq);
        if (headers.length === doc.snap_seq - from) {
          for (let i = 0; i < headers.length; i += 4000) sendMsg(c, { t: 'chainProof', headers: headers.slice(i, i + 4000) });
        }
      }
      const ct = store.snapshotCt(doc);
      if (ct) {
        sendMsg(c, {
          t: 'snapshotData',
          epoch: doc.snap_epoch,
          uptoSeq: doc.snap_seq,
          chainHash: doc.snap_chain!,
          versionHead: doc.snap_vhead!,
          digest: doc.snap_digest!,
          ct,
          sig: doc.snap_sig!,
          signer: doc.snap_signer ?? EMPTY,
        });
      }
      from = doc.snap_seq;
    }
    let batch: LogEntry[] = [];
    let size = 0;
    for (const e of store.entriesAfter(doc.id, from)) {
      if (batch.length && size + e.body.length + ENTRY_OVERHEAD > HISTORY_BATCH) {
        sendMsg(c, { t: 'updates', entries: batch });
        batch = [];
        size = 0;
      }
      batch.push(e);
      size += e.body.length + ENTRY_OVERHEAD;
    }
    if (batch.length) sendMsg(c, { t: 'updates', entries: batch });
    if (doc.meta_ct && doc.meta_sig) sendMsg(c, { t: 'meta', rev: doc.meta_rev, epoch: doc.meta_epoch, ct: doc.meta_ct, sig: doc.meta_sig, signer: doc.meta_signer ?? EMPTY });
    sendMsg(c, { t: 'syncDone', headSeq: doc.head_seq, headHash: doc.head_hash });
  };

  const leave = (c: Conn) => {
    if (!c.doc) return;
    const room = rooms.get(c.doc.id);
    if (room) {
      room.delete(c);
      if (room.size === 0) {
        rooms.delete(c.doc.id);
        docs.delete(c.doc.id);
      }
    }
  };

  /** '' = base is fine, else an error code. */
  const checkBase = (doc: DocRow, baseSeq: number, baseHash: Uint8Array): string => {
    if (baseSeq > doc.head_seq) return 'bad_message';
    if (baseSeq < doc.epoch_seq) return 'stale_base';
    const h = store.chainAt(doc, baseSeq);
    if (h && !eq(h, baseHash)) return 'chain_mismatch';
    return '';
  };

  const append = (
    c: Conn,
    doc: DocRow,
    kind: number,
    baseSeq: number,
    baseHash: Uint8Array,
    body: Uint8Array,
    bodyHash: Uint8Array,
    sig: Uint8Array,
    signer: Uint8Array,
    extra?: (seq: number) => void,
  ) => {
    const seq = doc.head_seq + 1;
    const hash = sha256(chainLinkInput(doc.head_hash, seq, kind, baseSeq, baseHash, bodyHash, sig));
    store.appendEntry(doc, { kind, baseSeq, baseHash, bodyHash, sig, body, signer }, hash, extra ? () => extra(seq) : undefined);
    metrics.entries_appended_total++;
    broadcast(c, doc.id, { t: 'updates', entries: [{ seq, kind, baseSeq, baseHash, body, sig, signer }] });
    return seq;
  };

  const handle = (c: Conn, m: ClientMsg) => {
    if (m.t === 'hello') {
      if (c.doc) return sendErr(c, 0, 'bad_message', 'already joined');
      if (!SUPPORTED_PROTOCOLS.includes(m.proto)) {
        sendErr(c, 0, 'bad_proto', `server speaks protocol ${SUPPORTED_PROTOCOLS.join(', ')}`);
        c.ws.close(1002, 'bad_proto');
        return;
      }
      const doc = DOC_ID_RE.test(m.docId) ? loadDoc(m.docId) : undefined;
      if (!doc || !eq(sha256(m.readToken), doc.read_hash)) {
        helloFails.hit(c.ip);
        sendErr(c, 0, 'not_found', 'unknown document or wrong key');
        c.ws.close(CLOSE.notFound, 'not_found');
        return;
      }
      const access = checkAccess(doc, m.auth ?? null);
      if (typeof access === 'string') {
        if (access === 'forbidden') helloFails.hit(c.ip);
        sendErr(c, 0, access, access === 'link_expired' ? 'the link has expired' : access === 'access_revoked' ? 'access was revoked' : 'this document needs a link or member credential');
        c.ws.close(CLOSE.forbidden, access);
        return;
      }
      c.access = access;
      if (c.preHello) {
        c.preHello = false;
        if (c.helloTimer) clearTimeout(c.helloTimer);
        const n = (preHelloPerIp.get(c.ip) ?? 1) - 1;
        if (n <= 0) preHelloPerIp.delete(c.ip);
        else preHelloPerIp.set(c.ip, n);
      }
      // SEC-06: fragment buffer by role: readers never send big messages
      const role = access.kind === 'token' ? '' : access.role;
      c.frags.setMax(role === 'view' ? 1024 * 1024 : Math.max(cfg.maxSnapshot, cfg.maxEntry) + 1024 * 1024);
      docs.set(doc.id, doc);
      c.doc = doc;
      let room = rooms.get(doc.id);
      if (!room) rooms.set(doc.id, (room = new Set()));
      room.add(c);
      const sinceHash = m.sinceSeq <= doc.head_seq ? (store.chainAt(doc, m.sinceSeq) ?? new Uint8Array(0)) : new Uint8Array(0);
      sendMsg(c, {
        t: 'welcome',
        proto: PROTOCOL_VERSION,
        headSeq: doc.head_seq,
        snapSeq: doc.snap_seq,
        maxMessage: cfg.maxMessage,
        maxDoc: cfg.maxDoc,
        docBytes: doc.bytes,
        maxEntry: cfg.maxEntry,
        maxSnapshot: cfg.maxSnapshot,
        fragSize: cfg.fragSize,
        epoch: doc.epoch,
        epochSeq: doc.epoch_seq,
        headHash: doc.head_hash,
        sinceHash,
        versionHead: doc.version_head,
        policy: doc.link_policy ?? 'open',
        access: access.kind === 'token' ? 'token' : `${access.kind}:${access.role}`,
      });
      sendHistory(c, doc, m.sinceSeq);
      broadcast(c, doc.id, { t: 'peerJoined' });
      log.debug('join', { doc: docTag(doc.id), ip: ipTag(c.ip), since: m.sinceSeq });
      return;
    }
    const doc = c.doc;
    if (!doc) return sendErr(c, 'req' in m ? m.req : 0, 'not_ready', 'send HELLO first');

    switch (m.t) {
      case 'update': {
        if (m.ct.length > cfg.maxEntry) return sendErr(c, m.req, 'too_large', 'entry too large');
        const base = checkBase(doc, m.baseSeq, m.baseHash);
        if (base) return sendErr(c, m.req, base, 'base does not match the chain');
        const bodyHash = sha256(m.ct);
        const signer = m.signer ?? EMPTY;
        const uv = verifyBy(doc, signer, 'update', entryMessage(ENTRY_KIND.update, doc.id, doc.epoch, m.baseSeq, m.baseHash, bodyHash), m.sig);
        if (uv) return sendErr(c, m.req, uv, uv === 'forbidden' ? 'this key may not write' : 'update not signed by a writer of this document');
        const dup = store.hasBody(doc.id, bodyHash);
        if (dup !== undefined) return sendErr(c, m.req, 'duplicate', String(dup));
        if (doc.bytes + m.ct.length > cfg.maxDoc) return sendErr(c, m.req, 'doc_too_large', 'compact or split the document');
        if (m.ct.length > quotaLeft(doc)) return sendErr(c, m.req, 'quota_exceeded', 'account storage full');
        const seq = append(c, doc, ENTRY_KIND.update, m.baseSeq, m.baseHash, m.ct, bodyHash, m.sig, signer);
        sendMsg(c, { t: 'ack', req: m.req, seq });
        return;
      }
      case 'awareness': {
        if (m.ct.length > cfg.maxAwareness) return sendErr(c, 0, 'too_large', 'awareness frame too large');
        broadcast(c, doc.id, { t: 'awareness', ct: m.ct });
        return;
      }
      case 'snapshot': {
        if (m.ct.length > cfg.maxSnapshot) return sendErr(c, m.req, 'too_large', 'snapshot too large');
        if (m.uptoSeq > doc.head_seq || m.uptoSeq < doc.epoch_seq) return sendErr(c, m.req, 'bad_message', 'uptoSeq out of range');
        if (m.uptoSeq <= doc.snap_seq) return sendErr(c, m.req, 'conflict', 'a newer snapshot exists');
        const ch = store.chainAt(doc, m.uptoSeq);
        if (ch && !eq(ch, m.chainHash)) return sendErr(c, m.req, 'chain_mismatch', 'snapshot names another chain');
        const rec = store.versionHeadAt(doc.id, m.uptoSeq);
        if (!eq(rec ? sha256(rec) : ZERO32, m.versionHead)) return sendErr(c, m.req, 'chain_mismatch', 'snapshot names another version head');
        if (m.digest.length !== 32) return sendErr(c, m.req, 'bad_message', 'digest');
        const ctHash = sha256(m.ct);
        const snapSigner = m.signer ?? EMPTY;
        const sv = verifyBy(doc, snapSigner, 'edit', snapshotMessageV2(doc.id, doc.epoch, m.uptoSeq, m.chainHash, m.versionHead, m.digest, ctHash), m.sig);
        if (sv) return sendErr(c, m.req, sv, 'snapshot not signed by an editor');
        let after = 0;
        for (const e of store.entriesAfter(doc.id, m.uptoSeq)) after += e.body.length;
        if (m.ct.length + after > cfg.maxDoc) return sendErr(c, m.req, 'doc_too_large', 'snapshot too large');
        if (m.ct.length + after - doc.bytes > quotaLeft(doc)) return sendErr(c, m.req, 'quota_exceeded', 'account storage full');
        store.compact(
          doc,
          { epoch: doc.epoch, uptoSeq: m.uptoSeq, chainHash: m.chainHash, versionHead: m.versionHead, digest: m.digest, ct: m.ct, sig: m.sig, ctHash, signer: snapSigner },
          cfg.chainKeep,
        );
        metrics.snapshots_total++;
        sendMsg(c, { t: 'ack', req: m.req, seq: m.uptoSeq });
        broadcast(c, doc.id, {
          t: 'snapshotNotice',
          epoch: doc.epoch,
          uptoSeq: m.uptoSeq,
          chainHash: m.chainHash,
          versionHead: m.versionHead,
          digest: m.digest,
          ctHash,
          sig: m.sig,
          signer: snapSigner,
        });
        return;
      }
      case 'versionCreate': {
        let rec;
        try {
          rec = decodeVersionRecord(m.record);
        } catch {
          return sendErr(c, m.req, 'bad_message', 'bad version record');
        }
        if (!VERSION_ID_RE.test(rec.id)) return sendErr(c, m.req, 'bad_message', 'bad version id');
        if (!m.blobs.every((b) => BLOB_ID_RE.test(b))) return sendErr(c, m.req, 'bad_message', 'bad blob id');
        if (store.hasVersion(doc.id, rec.id)) return sendErr(c, m.req, 'duplicate', 'version id exists');
        if (!eq(rec.prev, doc.version_head)) return sendErr(c, m.req, 'conflict', 'another version was made first');
        if (!eq(sha256(m.meta), rec.metaHash) || !eq(sha256(m.state), rec.stateHash)) return sendErr(c, m.req, 'bad_message', 'hash mismatch');
        const base = checkBase(doc, m.baseSeq, m.baseHash);
        if (base) return sendErr(c, m.req, base, 'base does not match the chain');
        const bodyHash = sha256(m.record);
        const verSigner = m.signer ?? EMPTY;
        const vv = verifyBy(doc, verSigner, 'edit', entryMessage(ENTRY_KIND.version, doc.id, doc.epoch, m.baseSeq, m.baseHash, bodyHash), m.sig);
        if (vv) return sendErr(c, m.req, vv, 'version not signed by an editor');
        const size = m.meta.length + m.state.length;
        if (doc.version_count >= cfg.maxVersions) return sendErr(c, m.req, 'doc_too_large', 'too many versions');
        if (doc.version_bytes + size > cfg.maxVersionBytes) return sendErr(c, m.req, 'doc_too_large', 'versions too large');
        if (size > quotaLeft(doc)) return sendErr(c, m.req, 'quota_exceeded', 'account storage full');
        let createdAt = 0;
        const seq = append(c, doc, ENTRY_KIND.version, m.baseSeq, m.baseHash, m.record, bodyHash, m.sig, verSigner, (s) => {
          createdAt = store.addVersion(doc, {
            id: rec.id,
            seq: s,
            baseSeq: m.baseSeq,
            baseHash: m.baseHash,
            record: m.record,
            meta: m.meta,
            state: m.state,
            sig: m.sig,
            versionHash: bodyHash,
            blobs: m.blobs,
            signer: verSigner,
          });
        });
        metrics.versions_created_total++;
        sendMsg(c, { t: 'versionCreated', req: m.req, id: rec.id, seq, createdAt });
        return;
      }
      case 'versionList': {
        sendMsg(c, { t: 'versionList', req: m.req, versions: store.listVersions(doc.id) });
        return;
      }
      case 'versionGet': {
        const v = store.getVersion(doc.id, m.id);
        if (!v) return sendErr(c, m.req, 'not_found', 'no such version');
        sendMsg(c, { t: 'versionData', req: m.req, ...v });
        return;
      }
      case 'metaSet': {
        const r = applyMeta(doc, m.rev, m.ct, m.sig, m.signer ?? EMPTY, c);
        if (r) return sendErr(c, m.req, r, r === 'conflict' ? String(doc.meta_rev) : '');
        sendMsg(c, { t: 'ack', req: m.req, seq: m.rev });
        return;
      }
      case 'rotate': {
        if (m.newEpoch !== doc.epoch + 1) return sendErr(c, m.req, 'conflict', 'epoch');
        if (m.startSeq !== doc.head_seq || !eq(m.prevHead, doc.head_hash)) return sendErr(c, m.req, 'conflict', 'the log moved on');
        if (m.newVerifyKey.length !== 32 || m.newReadHash.length !== 32 || m.digest.length !== 32) return sendErr(c, m.req, 'bad_message', 'fields');
        if (m.snapshot.length > cfg.maxSnapshot) return sendErr(c, m.req, 'too_large', 'snapshot too large');
        if (m.keyHistory.length > 1024 * 1024) return sendErr(c, m.req, 'too_large', 'key history too large');
        const rmsg = rotateMessage({
          docId: doc.id,
          oldEpoch: doc.epoch,
          newEpoch: m.newEpoch,
          startSeq: m.startSeq,
          prevHead: m.prevHead,
          newVerifyKey: m.newVerifyKey,
          newReadHash: m.newReadHash,
          keyHistoryHash: sha256(m.keyHistory),
        });
        if (!verifySig(doc, rmsg, m.sigOld)) return sendErr(c, m.req, 'bad_signature', 'rotation not signed by the current key');
        if (!isStrictPublicKey(m.newVerifyKey) || !verifyWith(m.newVerifyKey, rmsg, m.sigNew)) return sendErr(c, m.req, 'bad_signature', 'rotation not signed by the new key');
        // SEC-01: on a document with a member list the owner must sign the rotation too;
        // the document sign key alone (an edit link) cannot lock the owner out
        let authSigner: Uint8Array = EMPTY;
        let authSig: Uint8Array = EMPTY;
        if (doc.owner_key) {
          const av = verifyManage(doc, m.authSigner, rmsg, m.authSig);
          if (av) return sendErr(c, m.req, av, av === 'forbidden' ? 'only the owner can rotate the keys' : 'rotation not signed by the owner');
          authSigner = m.authSigner;
          authSig = m.authSig;
        }
        const epochHash = sha256(chainEpochInput(doc.id, m.newEpoch, m.newVerifyKey, m.prevHead, m.startSeq));
        if (!eq(m.versionHead, doc.version_head)) return sendErr(c, m.req, 'chain_mismatch', 'version head');
        const ctHash = sha256(m.snapshot);
        const smsg = snapshotMessageV2(doc.id, m.newEpoch, m.startSeq, epochHash, m.versionHead, m.digest, ctHash);
        if (!verifyWith(m.newVerifyKey, smsg, m.snapshotSig)) return sendErr(c, m.req, 'bad_signature', 'snapshot not signed by the new key');
        let meta: { rev: number; ct: Uint8Array; sig: Uint8Array } | null = null;
        if (m.metaRev > 0) {
          if (m.metaRev <= doc.meta_rev || m.metaCt.length > MAX_META) return sendErr(c, m.req, 'conflict', 'meta rev');
          if (!verifyWith(m.newVerifyKey, metaMessage(doc.id, m.newEpoch, m.metaRev, sha256(m.metaCt)), m.metaSig)) {
            return sendErr(c, m.req, 'bad_signature', 'meta not signed by the new key');
          }
          meta = { rev: m.metaRev, ct: m.metaCt, sig: m.metaSig };
        }
        const prevVerifyKey = doc.verify_key;
        store.rotate(
          doc,
          {
            epoch: m.newEpoch,
            startSeq: m.startSeq,
            prevHead: m.prevHead,
            verifyKey: m.newVerifyKey,
            prevVerifyKey,
            readHash: m.newReadHash,
            keyHistory: m.keyHistory,
            sigOld: m.sigOld,
            sigNew: m.sigNew,
            authSigner,
            authSig,
            epochHash,
          },
          { epoch: m.newEpoch, uptoSeq: m.startSeq, chainHash: epochHash, versionHead: m.versionHead, digest: m.digest, ct: m.snapshot, sig: m.snapshotSig, ctHash },
          meta,
        );
        metrics.rotations_total++;
        log.info('doc_rotated', { doc: docTag(doc.id), epoch: m.newEpoch });
        sendMsg(c, { t: 'ack', req: m.req, seq: m.startSeq });
        // everyone (also the sender) holds old keys now: close the room
        const room = rooms.get(doc.id);
        rooms.delete(doc.id);
        docs.delete(doc.id);
        for (const o of room ?? []) {
          sendErr(o, 0, 'rotated', 'the document keys changed');
          o.doc = undefined;
          o.ws.close(CLOSE.rotated, 'rotated');
        }
        return;
      }
      case 'roster': {
        if (m.body.length > MAX_ROSTER_BYTES) return sendErr(c, m.req, 'too_large', 'member list too large');
        const base = checkBase(doc, m.baseSeq, m.baseHash);
        if (base) return sendErr(c, m.req, base, 'base does not match the chain');
        let step;
        try {
          step = rosterStep(rosterOf(doc), decodeRoster(m.body), { docId: doc.id, epoch: doc.epoch });
        } catch (e) {
          const msg = (e as Error).message;
          return sendErr(c, m.req, /rev/.test(msg) ? 'conflict' : 'forbidden', msg);
        }
        if (toB64u(m.signer) !== step.signer) return sendErr(c, m.req, 'forbidden', 'wrong signer for this change');
        const bodyHash = sha256(m.body);
        const ownerKey = pubKey(step.signer);
        if (!ownerKey || !verifyWith(ownerKey, entryMessage(ENTRY_KIND.roster, doc.id, doc.epoch, m.baseSeq, m.baseHash, bodyHash), m.sig)) {
          metrics.bad_signature_total++;
          return sendErr(c, m.req, 'bad_signature', 'member list change not signed');
        }
        for (const ch of step.checks) {
          const k = ch.by === 'doc' ? verifyKeyObj(doc) : pubKey(ch.by);
          if (!k || !verifyWith(k, ch.msg, ch.sig)) return sendErr(c, m.req, 'bad_signature', 'member list proof does not verify');
        }
        if (store.hasBody(doc.id, bodyHash) !== undefined) return sendErr(c, m.req, 'duplicate', 'known change');
        const next = step.next;
        const seq = append(c, doc, ENTRY_KIND.roster, m.baseSeq, m.baseHash, m.body, bodyHash, m.sig, m.signer, (sq) =>
          store.saveRoster(
            doc,
            next.rev,
            { seq: sq, epoch: doc.epoch, baseSeq: m.baseSeq, baseHash: m.baseHash, body: m.body, sig: m.sig, signer: m.signer },
            fromB64u(next.owner),
            [...next.members].map(([k, r]) => [fromB64u(k), r]),
          ),
        );
        memberCache.delete(doc.id);
        // a member that swapped its key keeps this connection (its other sockets joined with the old key close)
        const rec = decodeRoster(m.body);
        if (rec.op === 'rekey' && c.access?.kind === 'member' && c.access.key === rec.from) c.access = { ...c.access, key: rec.to };
        sendMsg(c, { t: 'ack', req: m.req, seq });
        log.info('roster', { doc: docTag(doc.id), rev: next.rev, members: next.members.size });
        enforceAccess(doc.id);
        return;
      }
      case 'headersGet': {
        if (m.from > m.to || m.to > doc.head_seq) return sendErr(c, m.req, 'bad_message', 'range');
        sendMsg(c, { t: 'headers', req: m.req, headers: store.headersBetween(doc.id, m.from, m.to, 20000) });
        return;
      }
    }
  };

  const onConnection = (ws: WebSocket, ip: string) => {
    // SEC-06: before HELLO a socket may send one small frame and no fragments; HELLO within helloTimeoutMs
    const c: Conn = { ws, ip, alive: true, strikes: 0, frags: new Reassembler(0, fragBudget), preHello: true };
    connsPerIp.set(ip, (connsPerIp.get(ip) ?? 0) + 1);
    preHelloPerIp.set(ip, (preHelloPerIp.get(ip) ?? 0) + 1);
    c.helloTimer = setTimeout(() => {
      if (!c.preHello) return;
      metrics.rate_limited_total++;
      sendErr(c, 0, 'hello_timeout', 'send HELLO first');
      c.ws.close(1008, 'hello_timeout');
    }, cfg.helloTimeoutMs);
    c.helloTimer.unref?.();
    conns.add(c);
    metrics.ws_connections_total++;
    ws.on('pong', () => (c.alive = true));
    ws.on('message', (data, isBinary) => {
      const buf = data as Buffer;
      if (!isBinary) {
        c.ws.close(1003, 'binary only');
        return;
      }
      metrics.ws_messages_total++;
      metrics.ws_bytes_in_total += buf.length;
      let frame = new Uint8Array(buf.buffer, buf.byteOffset, buf.length);
      if (c.preHello && (buf.length > cfg.preHelloMax || isFragment(frame))) {
        metrics.rate_limited_total++;
        // terminate, not close: a close handshake would keep reading what the peer still sends
        c.ws.terminate();
        return;
      }
      if (!msgBucket.take(ip) || !byteBucket.take(ip, buf.length)) {
        c.strikes++;
        let req = 0;
        try {
          if (!isFragment(frame)) {
            const m = decodeClient(frame);
            if ('req' in m) req = m.req;
          } else c.frags.reset();
        } catch {
          /* ignore */
        }
        sendErr(c, req, 'rate_limited', 'slow down');
        if (c.strikes > 200) c.ws.close(1008, 'rate_limited');
        return;
      }
      c.strikes = 0;
      if (isFragment(frame)) {
        try {
          const whole = c.frags.push(frame);
          if (!whole) return;
          frame = whole;
        } catch (e) {
          sendErr(c, 0, 'bad_message', (e as Error).message);
          return;
        }
      }
      let m: ClientMsg;
      try {
        m = decodeClient(frame);
      } catch (e) {
        sendErr(c, 0, 'bad_message', (e as Error).message);
        return;
      }
      try {
        handle(c, m);
      } catch (e) {
        metrics.errors_total++;
        log.error('relay_error', { message: (e as Error).message, type: m.t });
        sendErr(c, 'req' in m ? m.req : 0, 'internal', 'server error');
      }
    });
    ws.on('close', () => {
      conns.delete(c);
      leave(c);
      c.frags.reset();
      if (c.helloTimer) clearTimeout(c.helloTimer);
      if (c.preHello) {
        c.preHello = false;
        const m = (preHelloPerIp.get(ip) ?? 1) - 1;
        if (m <= 0) preHelloPerIp.delete(ip);
        else preHelloPerIp.set(ip, m);
      }
      const n = (connsPerIp.get(ip) ?? 1) - 1;
      if (n <= 0) connsPerIp.delete(ip);
      else connsPerIp.set(ip, n);
    });
    ws.on('error', () => ws.terminate());
  };

  const pinger = setInterval(() => {
    for (const c of conns) {
      if (!c.alive) {
        c.ws.terminate();
        continue;
      }
      c.alive = false;
      c.ws.ping();
    }
  }, cfg.pingMs);
  pinger.unref();

  await new Promise<void>((resolve, reject) => {
    server.once('error', reject);
    server.listen(cfg.port, cfg.host, () => resolve());
  });
  const port = (server.address() as AddressInfo).port;
  const hostForUrl = cfg.host === '0.0.0.0' || cfg.host === '::' ? '127.0.0.1' : cfg.host;
  log.info('start', { port, version: SERVER_VERSION, protocol: PROTOCOL_VERSION, accounts: authOn });

  return {
    url: `http://${hostForUrl}:${port}`,
    port,
    store,
    config: cfg,
    metrics,
    log,
    roomSize: (id) => rooms.get(id)?.size ?? 0,
    liveDoc: (id) => loadDoc(id),
    fragmentBytes: () => fragBudget.used,
    close: async () => {
      if (closing) return;
      closing = true;
      clearInterval(sweeper);
      clearInterval(pinger);
      clearInterval(maint);
      const closed = new Promise<void>((r) => server.close(() => r()));
      clearInterval(expirySweep);
      for (const c of conns) c.ws.close(CLOSE.restart, 'restart');
      await new Promise((r) => setTimeout(r, 50));
      for (const ws of wss.clients) ws.terminate();
      await new Promise<void>((r) => wss.close(() => r()));
      server.closeAllConnections?.();
      await closed;
      try {
        flushLimits();
      } catch (e) {
        log.error('flush_failed', { message: (e as Error).message });
      }
      store.close();
      log.info('stop', { uptimeS: Math.round((Date.now() - t0) / 1000) });
    },
  };
}
