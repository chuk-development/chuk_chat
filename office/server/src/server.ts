// @office/server: blind relay and store for encrypted Yjs documents.
//
// The server sees document ids, ciphertext sizes, timing and client IPs. It
// never sees plaintext, document keys, sign keys or passwords. It checks
// Ed25519 signatures so only holders of the sign key can change a document,
// and it keeps the hash chain over the log that clients verify.

import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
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
  metaMessage,
  passwordDeleteMessage,
  passwordSetMessage,
  passwordWrapBody,
  rotateMessage,
  snapshotMessageV2,
} from '@office/crypto/messages';
import { fromB64u, toB64u } from '@office/crypto/bytes';
import {
  PROTOCOL_VERSION,
  ENTRY_OVERHEAD,
  Reassembler,
  decodeClient,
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
import { TokenBucket, WindowCounter, type LimitPersistence } from './limits.js';
import { createLogger, docTag, ipTag, type Logger } from './log.js';

export const SERVER_VERSION = '0.2.0';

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

/** WebSocket close codes the clients understand. */
export const CLOSE = { notFound: 4004, rotated: 4010, deleted: 4011, restart: 1012 } as const;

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
  const pwFailDocIp = new WindowCounter(cfg.pwWindowMs, persist('pw_doc_ip'));
  const pwFailDoc = new WindowCounter(cfg.pwWindowMs, persist('pw_doc'));
  const buckets = [msgBucket, byteBucket, httpBucket];
  const counters = [createCounter, helloFails, pwFailDocIp, pwFailDoc];

  const flushLimits = () => {
    for (const b of buckets) b.flush();
  };

  const sweeper = setInterval(() => {
    for (const b of buckets) b.sweep();
    for (const c of counters) c.sweep();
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

  const verifyKeyObj = (doc: DocRow) => {
    const cacheKey = doc.id + '|' + doc.epoch;
    let k = keyCache.get(cacheKey);
    if (!k) {
      k = crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: toB64u(doc.verify_key) }, format: 'jwk' });
      if (keyCache.size > 10000) keyCache.clear();
      keyCache.set(cacheKey, k);
    }
    return k;
  };
  const verifyWith = (pub: Uint8Array | crypto.KeyObject, msg: Uint8Array, sig: Uint8Array) => {
    if (sig.length !== 64) return false;
    try {
      const k = pub instanceof Uint8Array ? crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: toB64u(pub) }, format: 'jwk' }) : pub;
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

  const ipOf = (req: http.IncomingMessage) => {
    if (cfg.trustProxy) {
      const xff = req.headers['x-forwarded-for'];
      const first = (Array.isArray(xff) ? xff[0] : xff)?.split(',')[0]?.trim();
      if (first) return first;
    }
    return req.socket.remoteAddress ?? 'unknown';
  };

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
  };

  const metricsText = () => {
    const t = store.totals();
    const gauges: Record<string, number> = {
      uptime_seconds: Math.round((Date.now() - t0) / 1000),
      ws_connections: conns.size,
      rooms_open: rooms.size,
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
    res.setHeader('Access-Control-Allow-Headers', 'content-type, authorization, x-office-read, x-office-sig');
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
        if (cfg.metricsToken && bearer(req) !== cfg.metricsToken) throw new HttpError(401, 'auth_required');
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
          pub = crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: toB64u(verifyKey) }, format: 'jwk' });
        } catch {
          throw new HttpError(400, 'bad_key');
        }
        if (!crypto.verify(null, createMessage(docId, readHash), pub, sig)) throw new HttpError(403, 'bad_signature');
        if (acct && store.account(acct.sub).docs >= cfg.quotaDocs) {
          metrics.quota_rejects_total++;
          throw new HttpError(403, 'quota_exceeded', { quota: 'docs' });
        }
        createCounter.hit(ip);
        const genesis = sha256(chainGenesisInput(docId, verifyKey));
        if (!store.createDoc(docId, acct?.sub ?? null, verifyKey, readHash, genesis, ZERO32)) throw new HttpError(409, 'exists');
        metrics.docs_created_total++;
        log.info('doc_created', { doc: docTag(docId), account: !!acct, ip: ipTag(ip) });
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
          const body = await readJson(req);
          const ts = body.ts;
          if (typeof ts !== 'number' || Math.abs(Date.now() - ts) > 5 * 60 * 1000) throw new HttpError(400, 'bad_ts');
          if (!verifySig(doc, docDeleteMessage(docId, ts), b64(body.sig, 64))) throw new HttpError(403, 'bad_signature');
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
            send(200, { rev: doc.meta_rev, epoch: doc.meta_epoch, ct: toB64u(doc.meta_ct), sig: toB64u(doc.meta_sig) });
            return;
          }
          if (req.method === 'PUT') {
            const body = await readJson(req, 128 * 1024);
            const r = applyMeta(doc, Number(body.rev), b64(body.ct, undefined, (MAX_META * 4) / 3 + 8), b64(body.sig, 64));
            if (r) throw new HttpError(r === 'conflict' ? 409 : r === 'too_large' ? 413 : 403, r, r === 'conflict' ? { rev: doc.meta_rev } : {});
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
            const sig = b64(req.headers['x-office-sig'], 64);
            const size = Number(req.headers['content-length'] ?? -1);
            if (!Number.isSafeInteger(size) || size < 0) throw new HttpError(411, 'length_required');
            if (size > cfg.maxBlob) throw new HttpError(413, 'too_large', {}, true);
            if (!verifySig(doc, blobPutMessage(docId, blobId, size), sig)) throw new HttpError(403, 'bad_signature', {}, true);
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
          if (!verifySig(doc, blobGcMessage(docId, ts, sha256(blobKeepList(keep))), b64(body.sig, 64))) throw new HttpError(403, 'bad_signature');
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
            if (pwFailDocIp.count(keyDI) >= cfg.pwFailPerDocIp) {
              metrics.rate_limited_total++;
              throw new HttpError(429, 'rate_limited', { retryAfterMs: pwFailDocIp.retryAfter(keyDI) });
            }
            if (pwFailDoc.count(docId) >= cfg.pwFailPerDoc) {
              metrics.rate_limited_total++;
              throw new HttpError(429, 'rate_limited', { retryAfterMs: pwFailDoc.retryAfter(docId) });
            }
            const body = await readJson(req);
            const authKey = b64(body.auth, 32);
            const w = store.getWrap(docId, slot);
            if (!w) throw new HttpError(404, 'not_found');
            if (!eq(sha256(authKey), w.auth_hash)) {
              pwFailDocIp.hit(keyDI);
              pwFailDoc.hit(docId);
              throw new HttpError(403, 'wrong_password');
            }
            pwFailDocIp.reset(keyDI);
            send(200, { wrapped: toB64u(w.wrapped) });
            return;
          }
          if (req.method === 'PUT' && !unlock) {
            const body = await readJson(req);
            const salt = b64(body.salt, 16);
            const params = body.params;
            if (typeof params !== 'string' || !/^argon2id\$v=19\$m=\d{1,8},t=\d{1,3},p=\d{1,2}$/.test(params)) {
              throw new HttpError(400, 'bad_params');
            }
            const authHash = b64(body.authHash, 32);
            const wrapped = b64(body.wrapped, undefined, 16 * 1024);
            const sig = b64(body.sig, 64);
            const msg = passwordSetMessage(docId, slot, sha256(passwordWrapBody({ salt, params, authHash, wrapped })));
            if (!verifySig(doc, msg, sig)) throw new HttpError(403, 'bad_signature');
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
            if (!verifySig(doc, passwordDeleteMessage(docId, slot, ts), sig)) throw new HttpError(403, 'bad_signature');
            send(200, { deleted: store.deleteWrap(docId, slot) });
            return;
          }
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
        const target = decodeURIComponent(km[1]);
        if (km[2] === 'box-key' && req.method === 'GET') {
          const row = store.account(target);
          if (!row.box_key) throw new HttpError(404, 'not_found');
          send(200, { publicKey: toB64u(row.box_key) });
          return;
        }
        if (km[2] === 'inbox' && req.method === 'POST') {
          const body = await readJson(req, 64 * 1024);
          const ct = b64(body.ct, undefined, 32 * 1024);
          if (store.inboxCount(target) >= MAX_INBOX) throw new HttpError(429, 'inbox_full');
          send(201, { id: store.inboxPut(target, a.sub, ct) });
          return;
        }
      }
      if (p === '/v1/account/inbox' && req.method === 'GET') {
        const a = (await accountOf(req, true))!;
        send(200, { messages: store.inboxList(a.sub).map((m) => ({ ...m, ct: toB64u(m.ct) })) });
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
  function applyMeta(doc: DocRow, rev: number, ct: Uint8Array, sig: Uint8Array, from?: Conn): string {
    if (!Number.isSafeInteger(rev) || rev < 1) return 'bad_message';
    if (ct.length > MAX_META) return 'too_large';
    if (!verifySig(doc, metaMessage(doc.id, doc.epoch, rev, sha256(ct)), sig)) return 'bad_signature';
    if (rev <= doc.meta_rev) return 'conflict';
    store.setMeta(doc, rev, ct, sig);
    metrics.meta_updates_total++;
    broadcast(from ?? null, doc.id, { t: 'meta', rev, epoch: doc.epoch, ct, sig });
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
    if ((connsPerIp.get(ip) ?? 0) >= cfg.maxConnPerIp || helloFails.count(ip) >= cfg.helloFailPerMin) {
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
    if (doc.meta_ct && doc.meta_sig) sendMsg(c, { t: 'meta', rev: doc.meta_rev, epoch: doc.meta_epoch, ct: doc.meta_ct, sig: doc.meta_sig });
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

  const append = (c: Conn, doc: DocRow, kind: number, baseSeq: number, baseHash: Uint8Array, body: Uint8Array, bodyHash: Uint8Array, sig: Uint8Array, extra?: (seq: number) => void) => {
    const seq = doc.head_seq + 1;
    const hash = sha256(chainLinkInput(doc.head_hash, seq, kind, baseSeq, baseHash, bodyHash, sig));
    store.appendEntry(doc, { kind, baseSeq, baseHash, bodyHash, sig, body }, hash, extra ? () => extra(seq) : undefined);
    metrics.entries_appended_total++;
    broadcast(c, doc.id, { t: 'updates', entries: [{ seq, kind, baseSeq, baseHash, body, sig }] });
    return seq;
  };

  const handle = (c: Conn, m: ClientMsg) => {
    if (m.t === 'hello') {
      if (c.doc) return sendErr(c, 0, 'bad_message', 'already joined');
      if (m.proto !== PROTOCOL_VERSION) return sendErr(c, 0, 'bad_proto', `server speaks ${PROTOCOL_VERSION}`);
      const doc = DOC_ID_RE.test(m.docId) ? loadDoc(m.docId) : undefined;
      if (!doc || !eq(sha256(m.readToken), doc.read_hash)) {
        helloFails.hit(c.ip);
        sendErr(c, 0, 'not_found', 'unknown document or wrong key');
        c.ws.close(CLOSE.notFound, 'not_found');
        return;
      }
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
        if (!verifySig(doc, entryMessage(ENTRY_KIND.update, doc.id, doc.epoch, m.baseSeq, m.baseHash, bodyHash), m.sig)) {
          return sendErr(c, m.req, 'bad_signature', 'update not signed with the document sign key');
        }
        const dup = store.hasBody(doc.id, bodyHash);
        if (dup !== undefined) return sendErr(c, m.req, 'duplicate', String(dup));
        if (doc.bytes + m.ct.length > cfg.maxDoc) return sendErr(c, m.req, 'doc_too_large', 'compact or split the document');
        if (m.ct.length > quotaLeft(doc)) return sendErr(c, m.req, 'quota_exceeded', 'account storage full');
        const seq = append(c, doc, ENTRY_KIND.update, m.baseSeq, m.baseHash, m.ct, bodyHash, m.sig);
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
        if (!verifySig(doc, snapshotMessageV2(doc.id, doc.epoch, m.uptoSeq, m.chainHash, m.versionHead, m.digest, ctHash), m.sig)) {
          return sendErr(c, m.req, 'bad_signature', 'snapshot not signed');
        }
        let after = 0;
        for (const e of store.entriesAfter(doc.id, m.uptoSeq)) after += e.body.length;
        if (m.ct.length + after > cfg.maxDoc) return sendErr(c, m.req, 'doc_too_large', 'snapshot too large');
        if (m.ct.length + after - doc.bytes > quotaLeft(doc)) return sendErr(c, m.req, 'quota_exceeded', 'account storage full');
        store.compact(doc, { epoch: doc.epoch, uptoSeq: m.uptoSeq, chainHash: m.chainHash, versionHead: m.versionHead, digest: m.digest, ct: m.ct, sig: m.sig, ctHash }, cfg.chainKeep);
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
        if (!verifySig(doc, entryMessage(ENTRY_KIND.version, doc.id, doc.epoch, m.baseSeq, m.baseHash, bodyHash), m.sig)) {
          return sendErr(c, m.req, 'bad_signature', 'version not signed');
        }
        const size = m.meta.length + m.state.length;
        if (doc.version_count >= cfg.maxVersions) return sendErr(c, m.req, 'doc_too_large', 'too many versions');
        if (doc.version_bytes + size > cfg.maxVersionBytes) return sendErr(c, m.req, 'doc_too_large', 'versions too large');
        if (size > quotaLeft(doc)) return sendErr(c, m.req, 'quota_exceeded', 'account storage full');
        let createdAt = 0;
        const seq = append(c, doc, ENTRY_KIND.version, m.baseSeq, m.baseHash, m.record, bodyHash, m.sig, (s) => {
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
        const r = applyMeta(doc, m.rev, m.ct, m.sig, c);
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
        if (!verifyWith(m.newVerifyKey, rmsg, m.sigNew)) return sendErr(c, m.req, 'bad_signature', 'rotation not signed by the new key');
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
    }
  };

  const onConnection = (ws: WebSocket, ip: string) => {
    const c: Conn = { ws, ip, alive: true, strikes: 0, frags: new Reassembler(Math.max(cfg.maxSnapshot, cfg.maxEntry) + 1024 * 1024) };
    connsPerIp.set(ip, (connsPerIp.get(ip) ?? 0) + 1);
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
    close: async () => {
      if (closing) return;
      closing = true;
      clearInterval(sweeper);
      clearInterval(pinger);
      clearInterval(maint);
      const closed = new Promise<void>((r) => server.close(() => r()));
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
