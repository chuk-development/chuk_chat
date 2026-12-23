// @office/server: blind relay and store for encrypted Yjs documents.
//
// The server sees document ids, ciphertext sizes, timing and client IPs. It
// never sees plaintext, document keys, sign keys or passwords. It checks
// Ed25519 signatures so only holders of the sign key can change a document.

import crypto from 'node:crypto';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { WebSocketServer, type WebSocket } from 'ws';
import {
  createMessage,
  passwordDeleteMessage,
  passwordSetMessage,
  passwordWrapBody,
  snapshotMessage,
  updateMessage,
  versionMessage,
} from '@office/crypto/messages';
import { fromB64u, toB64u } from '@office/crypto/bytes';
import { PROTOCOL_VERSION, decodeClient, encodeServer, ENTRY_OVERHEAD, type ClientMsg, type ServerMsg, type LogEntry } from '@office/protocol';
import { configFromEnv, type Config } from './config.js';
import { Store, type DocRow } from './db.js';
import { TokenBucket, WindowCounter } from './limits.js';

export const SERVER_VERSION = '0.1.0';

const DOC_ID_RE = /^[A-Za-z0-9_-]{16,64}$/;
const SLOT_RE = /^[A-Za-z0-9_-]{1,64}$/;
const MAX_SLOTS = 16;
const HISTORY_BATCH = 1024 * 1024;

const sha256 = (b: Uint8Array) => new Uint8Array(crypto.createHash('sha256').update(b).digest());
const safeEq = (a: Uint8Array, b: Uint8Array) => a.length === b.length && crypto.timingSafeEqual(a, b);

interface Conn {
  ws: WebSocket;
  ip: string;
  doc?: DocRow;
  alive: boolean;
  strikes: number;
}

export interface RunningServer {
  url: string;
  port: number;
  store: Store;
  config: Config;
  close(): Promise<void>;
  /** For tests: number of open sockets per doc. */
  roomSize(docId: string): number;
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

export async function startServer(overrides: Partial<Config> = {}): Promise<RunningServer> {
  const cfg: Config = { ...configFromEnv(), ...overrides };
  const store = new Store(cfg.dataDir);
  const rooms = new Map<string, Set<Conn>>();
  const docs = new Map<string, DocRow>(); // live doc rows of open rooms (the single writer is this process)
  const keyCache = new Map<string, crypto.KeyObject>();
  const connsPerIp = new Map<string, number>();
  const conns = new Set<Conn>();

  const msgBucket = new TokenBucket(cfg.msgRate, cfg.msgBurst);
  const byteBucket = new TokenBucket(cfg.byteRate, cfg.byteBurst);
  const httpBucket = new TokenBucket(cfg.httpPerMin / 60, cfg.httpPerMin);
  const createCounter = new WindowCounter(60 * 60 * 1000);
  const helloFails = new WindowCounter(60 * 1000);
  const pwFailDocIp = new WindowCounter(cfg.pwWindowMs);
  const pwFailDoc = new WindowCounter(cfg.pwWindowMs);

  const sweeper = setInterval(() => {
    msgBucket.sweep();
    byteBucket.sweep();
    httpBucket.sweep();
    createCounter.sweep();
    helloFails.sweep();
    pwFailDocIp.sweep();
    pwFailDoc.sweep();
  }, 60_000);
  sweeper.unref();

  const verifyKeyObj = (doc: DocRow) => {
    let k = keyCache.get(doc.id);
    if (!k) {
      k = crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: toB64u(doc.verify_key) }, format: 'jwk' });
      if (keyCache.size > 10000) keyCache.clear();
      keyCache.set(doc.id, k);
    }
    return k;
  };
  const verifySig = (doc: DocRow, msg: Uint8Array, sig: Uint8Array) => {
    if (sig.length !== 64) return false;
    try {
      return crypto.verify(null, msg, verifyKeyObj(doc), sig);
    } catch {
      return false;
    }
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

  const handleHttp = async (req: http.IncomingMessage, res: http.ServerResponse) => {
    res.setHeader('Access-Control-Allow-Origin', cfg.corsOrigin);
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, DELETE, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'content-type');
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    const send = (status: number, body: unknown) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    try {
      if (req.method === 'OPTIONS') {
        res.writeHead(204);
        res.end();
        return;
      }
      const url = new URL(req.url ?? '/', 'http://x');
      if (req.method === 'GET' && (url.pathname === '/health' || url.pathname === '/v1/health')) {
        send(200, { ok: true, service: 'office-server', version: SERVER_VERSION, protocol: PROTOCOL_VERSION });
        return;
      }
      const ip = ipOf(req);
      if (!httpBucket.take(ip)) throw new HttpError(429, 'rate_limited');

      if (req.method === 'POST' && url.pathname === '/v1/docs') {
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
        createCounter.hit(ip);
        if (!store.createDoc(docId, verifyKey, readHash)) throw new HttpError(409, 'exists');
        send(201, { docId });
        return;
      }

      const pm = /^\/v1\/docs\/([A-Za-z0-9_-]{16,64})\/passwords\/([A-Za-z0-9_-]{1,64})(\/unlock)?$/.exec(url.pathname);
      if (pm) {
        const [, docId, slot, unlock] = pm;
        const doc = loadDoc(docId);
        if (!doc) throw new HttpError(404, 'not_found');
        const keyDI = `${docId}|${ip}`;
        if (req.method === 'GET' && !unlock) {
          const w = store.getWrap(docId, slot);
          if (!w) throw new HttpError(404, 'not_found');
          send(200, { salt: toB64u(w.salt), params: w.params });
          return;
        }
        if (req.method === 'POST' && unlock) {
          if (pwFailDocIp.count(keyDI) >= cfg.pwFailPerDocIp) {
            throw new HttpError(429, 'rate_limited', { retryAfterMs: pwFailDocIp.retryAfter(keyDI) });
          }
          if (pwFailDoc.count(docId) >= cfg.pwFailPerDoc) {
            throw new HttpError(429, 'rate_limited', { retryAfterMs: pwFailDoc.retryAfter(docId) });
          }
          const body = await readJson(req);
          const auth = b64(body.auth, 32);
          const w = store.getWrap(docId, slot);
          if (!w) throw new HttpError(404, 'not_found');
          if (!safeEq(sha256(auth), w.auth_hash)) {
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
    } catch (e) {
      if (e instanceof HttpError) {
        if (e.closeConn) res.setHeader('Connection', 'close');
        send(e.status, { error: e.code, ...e.extra });
        if (e.closeConn) res.on('finish', () => setTimeout(() => req.destroy(), 1000).unref());
      }
      else {
        console.error('http error', (e as Error).message);
        send(500, { error: 'internal' });
      }
    }
  };

  // -------------------------------------------------------------------------
  // WebSocket relay

  const server = http.createServer((req, res) => void handleHttp(req, res));
  const wss = new WebSocketServer({ noServer: true, maxPayload: cfg.maxMessage + 1024, perMessageDeflate: false });

  server.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url ?? '/', 'http://x');
    const ip = ipOf(req);
    if (url.pathname !== '/v1/ws') {
      socket.end('HTTP/1.1 404 Not Found\r\n\r\n');
      return;
    }
    if ((connsPerIp.get(ip) ?? 0) >= cfg.maxConnPerIp || helloFails.count(ip) >= cfg.helloFailPerMin) {
      socket.end('HTTP/1.1 429 Too Many Requests\r\n\r\n');
      return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => onConnection(ws, ip));
  });

  const sendMsg = (c: Conn, m: ServerMsg) => {
    if (c.ws.readyState === c.ws.OPEN) c.ws.send(encodeServer(m));
  };
  const sendErr = (c: Conn, req: number, code: string, message = '') => sendMsg(c, { t: 'error', req, code, message });
  const broadcast = (c: Conn, m: ServerMsg) => {
    const room = c.doc && rooms.get(c.doc.id);
    if (!room) return;
    const data = encodeServer(m);
    for (const o of room) if (o !== c && o.ws.readyState === o.ws.OPEN) o.ws.send(data);
  };

  const sendHistory = (c: Conn, doc: DocRow, sinceSeq: number) => {
    let from = sinceSeq;
    if (sinceSeq > doc.head_seq) from = 0; // client knows more than we do (restore from backup): send all
    if (from < doc.snap_seq && doc.snap_ct && doc.snap_sig) {
      sendMsg(c, { t: 'snapshotData', uptoSeq: doc.snap_seq, ct: doc.snap_ct, sig: doc.snap_sig });
      from = doc.snap_seq;
    }
    let batch: LogEntry[] = [];
    let size = 0;
    const limit = Math.min(HISTORY_BATCH, cfg.maxMessage);
    for (const e of store.updatesAfter(doc.id, from)) {
      if (batch.length && size + e.ct.length + ENTRY_OVERHEAD > limit) {
        sendMsg(c, { t: 'updates', entries: batch });
        batch = [];
        size = 0;
      }
      batch.push(e);
      size += e.ct.length + ENTRY_OVERHEAD;
    }
    if (batch.length) sendMsg(c, { t: 'updates', entries: batch });
    sendMsg(c, { t: 'syncDone', headSeq: doc.head_seq });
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

  const handle = (c: Conn, m: ClientMsg) => {
    if (m.t === 'hello') {
      if (c.doc) return sendErr(c, 0, 'bad_message', 'already joined');
      if (m.proto !== PROTOCOL_VERSION) return sendErr(c, 0, 'bad_proto', `server speaks ${PROTOCOL_VERSION}`);
      const doc = DOC_ID_RE.test(m.docId) ? loadDoc(m.docId) : undefined;
      if (!doc || !safeEq(sha256(m.readToken), doc.read_hash)) {
        helloFails.hit(c.ip);
        sendErr(c, 0, 'not_found', 'unknown document or wrong key');
        c.ws.close(4004, 'not_found');
        return;
      }
      docs.set(doc.id, doc);
      c.doc = doc;
      let room = rooms.get(doc.id);
      if (!room) rooms.set(doc.id, (room = new Set()));
      room.add(c);
      sendMsg(c, {
        t: 'welcome',
        headSeq: doc.head_seq,
        snapSeq: doc.snap_seq,
        maxMessage: cfg.maxMessage,
        maxDoc: cfg.maxDoc,
        docBytes: doc.bytes,
      });
      sendHistory(c, doc, m.sinceSeq);
      broadcast(c, { t: 'peerJoined' });
      return;
    }
    const doc = c.doc;
    if (!doc) return sendErr(c, 'req' in m ? m.req : 0, 'not_ready', 'send HELLO first');

    switch (m.t) {
      case 'update': {
        if (m.baseSeq > doc.head_seq) return sendErr(c, m.req, 'bad_message', 'baseSeq ahead of head');
        const hash = sha256(m.ct);
        if (!verifySig(doc, updateMessage(doc.id, m.baseSeq, hash), m.sig)) {
          return sendErr(c, m.req, 'bad_signature', 'update not signed with the document sign key');
        }
        const dup = store.hasHash(doc.id, hash);
        if (dup !== undefined) return sendErr(c, m.req, 'duplicate', String(dup));
        if (doc.bytes + m.ct.length > cfg.maxDoc) return sendErr(c, m.req, 'doc_too_large', 'compact or split the document');
        const seq = store.appendUpdate(doc, m.baseSeq, m.ct, m.sig, hash);
        broadcast(c, { t: 'updates', entries: [{ seq, baseSeq: m.baseSeq, ct: m.ct, sig: m.sig }] });
        sendMsg(c, { t: 'ack', req: m.req, seq });
        return;
      }
      case 'awareness': {
        if (m.ct.length > cfg.maxAwareness) return sendErr(c, 0, 'too_large', 'awareness frame too large');
        broadcast(c, { t: 'awareness', ct: m.ct });
        return;
      }
      case 'snapshot': {
        if (m.uptoSeq > doc.head_seq) return sendErr(c, m.req, 'bad_message', 'uptoSeq ahead of head');
        if (!verifySig(doc, snapshotMessage(doc.id, m.uptoSeq, sha256(m.ct)), m.sig)) {
          return sendErr(c, m.req, 'bad_signature', 'snapshot not signed');
        }
        if (m.uptoSeq <= doc.snap_seq) return sendErr(c, m.req, 'conflict', 'a newer snapshot exists');
        let after = 0;
        for (const e of store.updatesAfter(doc.id, m.uptoSeq)) after += e.ct.length;
        if (m.ct.length + after > cfg.maxDoc) return sendErr(c, m.req, 'doc_too_large', 'snapshot too large');
        store.compact(doc, m.uptoSeq, m.ct, m.sig);
        sendMsg(c, { t: 'ack', req: m.req, seq: m.uptoSeq });
        return;
      }
      case 'versionCreate': {
        if (!verifySig(doc, versionMessage(doc.id, sha256(m.meta), sha256(m.state)), m.sig)) {
          return sendErr(c, m.req, 'bad_signature', 'version not signed');
        }
        if (doc.version_count >= cfg.maxVersions) return sendErr(c, m.req, 'doc_too_large', 'too many versions');
        if (doc.version_bytes + m.meta.length + m.state.length > cfg.maxVersionBytes) {
          return sendErr(c, m.req, 'doc_too_large', 'versions too large');
        }
        const id = toB64u(crypto.randomBytes(12));
        const createdAt = store.addVersion(doc, id, m.meta, m.state, m.sig);
        sendMsg(c, { t: 'versionCreated', req: m.req, id, createdAt });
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
    }
  };

  const onConnection = (ws: WebSocket, ip: string) => {
    const c: Conn = { ws, ip, alive: true, strikes: 0 };
    connsPerIp.set(ip, (connsPerIp.get(ip) ?? 0) + 1);
    conns.add(c);
    ws.on('pong', () => (c.alive = true));
    ws.on('message', (data, isBinary) => {
      const buf = data as Buffer;
      if (!isBinary) {
        c.ws.close(1003, 'binary only');
        return;
      }
      if (!msgBucket.take(ip) || !byteBucket.take(ip, buf.length)) {
        c.strikes++;
        let req = 0;
        try {
          const m = decodeClient(new Uint8Array(buf.buffer, buf.byteOffset, buf.length));
          if ('req' in m) req = m.req;
        } catch {
          /* ignore */
        }
        sendErr(c, req, 'rate_limited', 'slow down');
        if (c.strikes > 200) c.ws.close(1008, 'rate_limited');
        return;
      }
      c.strikes = 0;
      let m: ClientMsg;
      try {
        m = decodeClient(new Uint8Array(buf.buffer, buf.byteOffset, buf.length));
      } catch (e) {
        sendErr(c, 0, 'bad_message', (e as Error).message);
        return;
      }
      try {
        handle(c, m);
      } catch (e) {
        console.error('relay error', (e as Error).message);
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

  return {
    url: `http://${hostForUrl}:${port}`,
    port,
    store,
    config: cfg,
    roomSize: (id) => rooms.get(id)?.size ?? 0,
    close: async () => {
      clearInterval(sweeper);
      clearInterval(pinger);
      for (const ws of wss.clients) ws.terminate();
      await new Promise<void>((r) => wss.close(() => r()));
      server.closeAllConnections?.();
      await new Promise<void>((r) => server.close(() => r()));
      store.close();
    },
  };
}
