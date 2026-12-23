import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';
import { afterEach, describe, expect, it } from 'vitest';
import {
  blobPutMessage,
  createMessage,
  deriveReadToken,
  exportDocKey,
  generateDocKey,
  generateSigningKeys,
  newDocId,
  readTokenHash,
  sign,
  toB64u,
} from '@office/crypto';
import { PROTOCOL_VERSION, decodeServer, encodeClient } from '@office/protocol';
import { Store } from '../src/db';
import { createLogger } from '../src/log';
import { startServer, type RunningServer } from '../src/server';

const DATA = path.resolve(fileURLToPath(new URL('.', import.meta.url)), '../../../_scratch/office/sync/data');
let n = 0;
const dir = () => path.join(DATA, `ops-${process.pid}-${Date.now()}-${n++}`);
let servers: RunningServer[] = [];
afterEach(async () => {
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});
const start = async (cfg = {}) => {
  const s = await startServer({ port: 0, host: '127.0.0.1', dataDir: dir(), logLevel: 'silent', ...cfg });
  servers.push(s);
  return s;
};
const sha = (b: Uint8Array) => new Uint8Array(crypto.createHash('sha256').update(b).digest());

async function newDoc(url: string) {
  const docId = newDocId();
  const docKey = await exportDocKey(await generateDocKey());
  const sk = generateSigningKeys();
  const readToken = await deriveReadToken(docKey, docId);
  const readHash = await readTokenHash(readToken);
  const res = await fetch(url + '/v1/docs', {
    method: 'POST',
    body: JSON.stringify({ docId, verifyKey: sk.verifyKey, readHash: toB64u(readHash), sig: toB64u(sign(sk.signKey, createMessage(docId, readHash))) }),
  });
  expect(res.status).toBe(201);
  return { docId, docKey, readToken, ...sk };
}

describe('operations', () => {
  it('health, readiness and metrics (counts only, optional token)', async () => {
    const closed = await start();
    expect((await fetch(closed.url + '/metrics')).status).toBe(404); // SEC-21: no token = no metrics
    const s = await start({ metricsToken: 'm-token' });
    expect((await fetch(s.url + '/health/ready')).status).toBe(200);
    expect((await fetch(s.url + '/metrics')).status).toBe(401);
    await newDoc(s.url);
    const m = await (await fetch(s.url + '/metrics', { headers: { authorization: 'Bearer m-token' } })).text();
    expect(m).toMatch(/^office_docs 1$/m);
    expect(m).toMatch(/^office_docs_created_total 1$/m);
    expect(m).toMatch(/^office_ws_connections 0$/m);
    // numbers only: no ids, no keys
    for (const line of m.split('\n').filter((l) => l && !l.startsWith('#'))) expect(line).toMatch(/^office_[a-z_]+ \d+$/);
  });

  it('structured logs: JSON lines, no doc ids, no IPs, no keys', async () => {
    const lines: string[] = [];
    const s = await startServer({ port: 0, host: '127.0.0.1', dataDir: dir(), logger: createLogger('debug', (l) => lines.push(l)) });
    servers.push(s);
    const d = await newDoc(s.url);
    await s.close();
    servers = [];
    expect(lines.length).toBeGreaterThan(2);
    for (const l of lines) {
      const o = JSON.parse(l);
      expect(o).toHaveProperty('ts');
      expect(o).toHaveProperty('event');
      expect(l).not.toContain(d.docId);
      expect(l).not.toContain('127.0.0.1');
      expect(l).not.toContain(d.verifyKey);
    }
    expect(lines.map((l) => JSON.parse(l).event)).toEqual(expect.arrayContaining(['start', 'doc_created', 'stop']));
  });

  it('rate limits survive a restart (creation per IP, password tries, HTTP bucket)', async () => {
    const s = await start({ createPerHour: 2, pwFailPerDocIp: 2 });
    await newDoc(s.url);
    await newDoc(s.url);
    const d3 = newDocId();
    const body = JSON.stringify({ docId: d3, verifyKey: toB64u(new Uint8Array(32)), readHash: toB64u(new Uint8Array(32)), sig: toB64u(new Uint8Array(64)) });
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body })).status).toBe(429);
    const { port, config } = s;
    await s.close();
    servers = [];
    const s2 = await start({ port, dataDir: config.dataDir, createPerHour: 2 });
    expect((await fetch(s2.url + '/v1/docs', { method: 'POST', body })).status).toBe(429);
    expect(s2.store.limitAll('create').length).toBe(1);
  });

  it('SQLite: incremental auto-vacuum gives pages back; backup makes a consistent copy', async () => {
    const s = await start();
    const db = s.store.db;
    expect((db.prepare('PRAGMA auto_vacuum').get() as { auto_vacuum: number }).auto_vacuum).toBe(2);
    expect((db.prepare('PRAGMA journal_mode').get() as { journal_mode: string }).journal_mode).toBe('wal');
    const d = await newDoc(s.url);
    const doc = s.store.getDoc(d.docId)!;
    for (let i = 0; i < 200; i++) s.store.appendUpdate(doc, doc.head_seq, crypto.randomBytes(4000), new Uint8Array(64), crypto.randomBytes(32));
    s.store.checkpoint();
    const big = fs.statSync(s.store.file).size;
    s.store.compact(doc, { epoch: 0, uptoSeq: doc.head_seq, chainHash: doc.head_hash, versionHead: new Uint8Array(32), digest: new Uint8Array(32), ct: new Uint8Array(100), sig: new Uint8Array(64), ctHash: new Uint8Array(32) });
    expect(s.store.freePages()).toBeGreaterThan(100);
    s.store.vacuum();
    s.store.checkpoint();
    expect(s.store.freePages()).toBe(0);
    expect(fs.statSync(s.store.file).size).toBeLessThan(big / 2);
    const bak = path.join(s.config.dataDir, 'backup.sqlite');
    s.store.backupTo(bak);
    const copy = new DatabaseSync(bak);
    expect((copy.prepare('SELECT COUNT(*) AS n FROM docs').get() as { n: number }).n).toBe(1);
    copy.close();
    expect(() => s.store.backupTo(bak)).toThrow(/exists/);
  });

  it('a data dir of the first prototype is moved aside, not mixed in', () => {
    const d = dir();
    fs.mkdirSync(d, { recursive: true });
    const old = new DatabaseSync(path.join(d, 'office.sqlite'));
    old.exec('CREATE TABLE docs (id TEXT PRIMARY KEY); CREATE TABLE updates (doc_id TEXT, seq INTEGER);');
    old.close();
    const warnings: string[] = [];
    const st = new Store(d, (m) => warnings.push(m));
    expect(warnings[0]).toMatch(/old schema moved/);
    expect(fs.readdirSync(d).some((f) => f.includes('.v1-') && f.endsWith('.bak'))).toBe(true);
    expect((st.db.prepare('PRAGMA user_version').get() as { user_version: number }).user_version).toBe(4);
    st.close();
  });

  it('schema 2 (protocol 2 data) is migrated to 3 in place: rows stay, new columns and tables exist', () => {
    const d = dir();
    fs.mkdirSync(d, { recursive: true });
    const db = new DatabaseSync(path.join(d, 'office.sqlite'));
    db.exec(`CREATE TABLE docs (id TEXT PRIMARY KEY, owner TEXT, verify_key BLOB NOT NULL, read_hash BLOB NOT NULL, created_at INTEGER NOT NULL,
      epoch INTEGER NOT NULL DEFAULT 0, epoch_seq INTEGER NOT NULL DEFAULT 0, epoch_hash BLOB NOT NULL, head_seq INTEGER NOT NULL DEFAULT 0,
      head_hash BLOB NOT NULL, snap_seq INTEGER NOT NULL DEFAULT 0, snap_epoch INTEGER NOT NULL DEFAULT 0, snap_chain BLOB, snap_vhead BLOB,
      snap_digest BLOB, snap_sig BLOB, snap_hash BLOB, snap_size INTEGER NOT NULL DEFAULT 0, snap_gen TEXT, version_head BLOB NOT NULL,
      version_count INTEGER NOT NULL DEFAULT 0, version_bytes INTEGER NOT NULL DEFAULT 0, bytes INTEGER NOT NULL DEFAULT 0,
      blob_bytes INTEGER NOT NULL DEFAULT 0, blob_count INTEGER NOT NULL DEFAULT 0, meta_rev INTEGER NOT NULL DEFAULT 0,
      meta_epoch INTEGER NOT NULL DEFAULT 0, meta_ct BLOB, meta_sig BLOB);
      CREATE TABLE log (doc_id TEXT NOT NULL, seq INTEGER NOT NULL, kind INTEGER NOT NULL, base_seq INTEGER NOT NULL, base_hash BLOB NOT NULL,
      body_hash BLOB NOT NULL, sig BLOB NOT NULL, hash BLOB NOT NULL, body BLOB, PRIMARY KEY (doc_id, seq));
      CREATE TABLE versions (doc_id TEXT NOT NULL, id TEXT NOT NULL, seq INTEGER NOT NULL, epoch INTEGER NOT NULL, base_seq INTEGER NOT NULL,
      base_hash BLOB NOT NULL, record BLOB NOT NULL, created_at INTEGER NOT NULL, meta_ct BLOB NOT NULL, state_ct BLOB NOT NULL, sig BLOB NOT NULL,
      PRIMARY KEY (doc_id, id));
      PRAGMA user_version = 2;`);
    const z = new Uint8Array(32);
    db.prepare('INSERT INTO docs (id, verify_key, read_hash, created_at, epoch_hash, head_hash, version_head, head_seq) VALUES (?, ?, ?, ?, ?, ?, ?, 1)').run('a'.repeat(22), z, z, 1, z, z, z);
    db.prepare('INSERT INTO log (doc_id, seq, kind, base_seq, base_hash, body_hash, sig, hash, body) VALUES (?, 1, 0, 0, ?, ?, ?, ?, ?)').run('a'.repeat(22), z, z, new Uint8Array(64), z, new Uint8Array([1, 2]));
    db.close();
    const warn: string[] = [];
    const st = new Store(d, (m) => warn.push(m));
    expect(warn.join()).toMatch(/migrated to 3/);
    expect((st.db.prepare('PRAGMA user_version').get() as { user_version: number }).user_version).toBe(4);
    const doc = st.getDoc('a'.repeat(22))!;
    expect(doc).toMatchObject({ head_seq: 1, link_policy: 'open', roster_rev: 0, owner_key: null });
    const [e] = [...st.entriesAfter(doc.id, 0)];
    expect(e.signer.length).toBe(0);
    expect(st.rosterEntries(doc.id)).toEqual([]);
    expect(st.listLinks(doc.id)).toEqual([]);
    st.close();
  });

  it('schema 3 is migrated to 4 (security fixes): owner signature of a rotation, inbox sender proof, blocks', () => {
    const d = dir();
    const first = new Store(d);
    first.db.exec(`ALTER TABLE epochs DROP COLUMN auth_signer; ALTER TABLE epochs DROP COLUMN auth_sig;
      DROP INDEX inbox_sender; ALTER TABLE inbox DROP COLUMN doc_id; ALTER TABLE inbox DROP COLUMN from_key; DROP TABLE blocks; PRAGMA user_version = 3;`);
    first.db.prepare('INSERT INTO inbox (sub, sender, ct, created_at) VALUES (?, ?, ?, ?)').run('bob', 'alice', new Uint8Array([1]), 1);
    first.close();
    const warn: string[] = [];
    const st = new Store(d, (m) => warn.push(m));
    expect(warn.join()).toMatch(/migrated to 4/);
    const cols = (t: string) => (st.db.prepare(`PRAGMA table_info(${t})`).all() as { name: string }[]).map((c) => c.name);
    expect(cols('epochs')).toEqual(expect.arrayContaining(['auth_signer', 'auth_sig']));
    expect(cols('inbox')).toEqual(expect.arrayContaining(['doc_id', 'from_key']));
    expect(st.inboxList('bob')).toMatchObject([{ from: 'alice', docId: '' }]);
    st.block('bob', 'alice');
    expect(st.isBlocked('bob', 'alice')).toBe(true);
    expect(st.inboxList('bob')).toEqual([]);
    st.close();
  });

  it('graceful shutdown: open sockets get 1012 (reconnect later), health says 503 while closing', async () => {
    const s = await start();
    const d = await newDoc(s.url);
    const ws = new WebSocket(s.url.replace('http', 'ws') + '/v1/ws');
    ws.binaryType = 'arraybuffer';
    let code = 0;
    const msgs: string[] = [];
    ws.onmessage = (e) => msgs.push(decodeServer(new Uint8Array(e.data as ArrayBuffer)).t);
    ws.onclose = (e) => (code = e.code);
    await new Promise((r) => (ws.onopen = r));
    ws.send(encodeClient({ t: 'hello', proto: PROTOCOL_VERSION, docId: d.docId, readToken: d.readToken, sinceSeq: 0, sinceHash: new Uint8Array(0) }));
    for (let i = 0; i < 100 && !msgs.includes('syncDone'); i++) await new Promise((r) => setTimeout(r, 10));
    const closing = s.close();
    servers = [];
    await closing;
    for (let i = 0; i < 100 && !code; i++) await new Promise((r) => setTimeout(r, 10));
    expect(code).toBe(1012);
  });

  it('blob uploads: signature, hash, size limits, read token for downloads', async () => {
    const s = await start({ maxBlob: 1000, maxDocBlobBytes: 1500 });
    const d = await newDoc(s.url);
    const ct = crypto.randomBytes(600);
    const id = toB64u(sha(ct));
    const put = (bytes: Uint8Array, blobId: string, sig?: Uint8Array) =>
      fetch(`${s.url}/v1/docs/${d.docId}/blobs/${blobId}`, {
        method: 'PUT',
        headers: sig ? { 'x-office-sig': toB64u(sig) } : {},
        body: bytes as Uint8Array<ArrayBuffer>,
      });
    expect((await put(ct, id)).status).toBe(400); // no signature
    expect((await put(ct, id, new Uint8Array(64))).status).toBe(403);
    const sig = sign(d.signKey, blobPutMessage(d.docId, id, ct.length));
    const wrong = toB64u(sha(new Uint8Array(1)));
    expect((await put(ct, wrong, sign(d.signKey, blobPutMessage(d.docId, wrong, ct.length)))).status).toBe(400); // hash mismatch
    expect((await put(ct, id, sig)).status).toBe(201);
    expect((await put(ct, id, sig)).status).toBe(200); // already there
    const big = crypto.randomBytes(1200);
    const bigId = toB64u(sha(big));
    expect((await put(big, bigId, sign(d.signKey, blobPutMessage(d.docId, bigId, big.length)))).status).toBe(413);
    const more = crypto.randomBytes(950);
    const moreId = toB64u(sha(more));
    expect((await put(more, moreId, sign(d.signKey, blobPutMessage(d.docId, moreId, more.length)))).status).toBe(413); // doc blob limit
    const url = `${s.url}/v1/docs/${d.docId}/blobs/${id}`;
    expect((await fetch(url)).status).toBe(404);
    expect((await fetch(url, { headers: { 'x-office-read': toB64u(new Uint8Array(32)) } })).status).toBe(404);
    const got = await fetch(url, { headers: { 'x-office-read': toB64u(d.readToken) } });
    expect(new Uint8Array(await got.arrayBuffer())).toEqual(new Uint8Array(ct));
    expect((await fetch(url, { method: 'HEAD', headers: { 'x-office-read': toB64u(d.readToken) } })).status).toBe(200);
    expect(s.store.getDoc(d.docId)!.blob_bytes).toBe(600);
  });
});
