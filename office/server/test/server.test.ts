import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterEach, describe, expect, it } from 'vitest';
import {
  createMessage,
  deriveReadToken,
  exportDocKey,
  generateDocKey,
  generateSigningKeys,
  newDocId,
  readTokenHash,
  sha256,
  sign,
  snapshotMessage,
  toB64u,
  updateMessage,
} from '@office/crypto';
import { decodeServer, encodeClient, type ClientMsg, type ServerMsg } from '@office/protocol';
import { TokenBucket, WindowCounter } from '../src/limits';
import { startServer, type RunningServer } from '../src/server';

const DATA = path.resolve(fileURLToPath(new URL('.', import.meta.url)), '../../../_scratch/office/sync/data');
let n = 0;
const dir = () => path.join(DATA, `server-${process.pid}-${Date.now()}-${n++}`);
let servers: RunningServer[] = [];
afterEach(async () => {
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});
const start = async (cfg = {}) => {
  const s = await startServer({ port: 0, host: '127.0.0.1', dataDir: dir(), ...cfg });
  servers.push(s);
  return s;
};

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

async function ws(url: string) {
  const s = new WebSocket(url.replace('http', 'ws') + '/v1/ws');
  s.binaryType = 'arraybuffer';
  const msgs: ServerMsg[] = [];
  let closeCode = 0;
  s.onmessage = (e) => msgs.push(decodeServer(new Uint8Array(e.data as ArrayBuffer)));
  s.onclose = (e) => (closeCode = e.code);
  await new Promise((r, j) => ((s.onopen = r), (s.onerror = j)));
  const until = async (f: () => boolean) => {
    for (let i = 0; i < 300 && !f(); i++) await new Promise((r) => setTimeout(r, 10));
    expect(f()).toBe(true);
  };
  return { s, msgs, until, code: () => closeCode, send: (m: ClientMsg) => s.send(encodeClient(m)) };
}

describe('limits', () => {
  it('token bucket refills over time', () => {
    const b = new TokenBucket(10, 5);
    for (let i = 0; i < 5; i++) expect(b.take('ip', 1, 0)).toBe(true);
    expect(b.take('ip', 1, 0)).toBe(false);
    expect(b.take('ip', 1, 100)).toBe(true);
    expect(b.take('other', 1, 0)).toBe(true);
  });
  it('window counter resets after the window', () => {
    const w = new WindowCounter(1000);
    w.hit('k', 0);
    w.hit('k', 10);
    expect(w.count('k', 20)).toBe(2);
    expect(w.retryAfter('k', 20)).toBe(980);
    expect(w.count('k', 1000)).toBe(0);
  });
});

describe('http', () => {
  it('health, CORS, validation', async () => {
    const s = await start();
    const h = await fetch(s.url + '/health');
    expect(h.status).toBe(200);
    expect(h.headers.get('access-control-allow-origin')).toBe('*');
    expect(await h.json()).toMatchObject({ ok: true });
    expect((await fetch(s.url + '/nope')).status).toBe(404);
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: 'x' })).status).toBe(400);
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: JSON.stringify({ docId: 'short' }) })).status).toBe(400);
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: 'x'.repeat(70000) })).status).toBe(413);
    const sk = generateSigningKeys();
    const docId = newDocId();
    const readHash = new Uint8Array(32);
    const bad = await fetch(s.url + '/v1/docs', {
      method: 'POST',
      body: JSON.stringify({ docId, verifyKey: sk.verifyKey, readHash: toB64u(readHash), sig: toB64u(new Uint8Array(64)) }),
    });
    expect(bad.status).toBe(403);
    const d = await newDoc(s.url);
    const dup = await fetch(s.url + '/v1/docs', {
      method: 'POST',
      body: JSON.stringify({ docId: d.docId, verifyKey: d.verifyKey, readHash: toB64u(await readTokenHash(d.readToken)), sig: toB64u(sign(d.signKey, createMessage(d.docId, await readTokenHash(d.readToken)))) }),
    });
    expect(dup.status).toBe(409);
    expect((await fetch(`${s.url}/v1/docs/${d.docId}/passwords/default`)).status).toBe(404);
  });

  it('HTTP requests per IP are rate limited', async () => {
    const s = await start({ httpPerMin: 5 });
    const codes: number[] = [];
    for (let i = 0; i < 8; i++) codes.push((await fetch(`${s.url}/v1/docs/${'a'.repeat(22)}/passwords/default`)).status);
    expect(codes.slice(0, 5).every((c) => c === 404)).toBe(true);
    expect(codes.slice(5).every((c) => c === 429)).toBe(true);
    expect((await fetch(s.url + '/health')).status).toBe(200); // health is never limited
  });
});

describe('websocket relay', () => {
  it('refuses wrong read tokens, text frames, garbage and early messages', async () => {
    const s = await start();
    const d = await newDoc(s.url);
    const a = await ws(s.url);
    a.send({ t: 'update', req: 1, baseSeq: 0, ct: new Uint8Array(30), sig: new Uint8Array(64) });
    await a.until(() => a.msgs.some((m) => m.t === 'error' && m.code === 'not_ready'));
    a.s.send(new Uint8Array([0x99]));
    await a.until(() => a.msgs.some((m) => m.t === 'error' && m.code === 'bad_message'));
    a.send({ t: 'hello', proto: 1, docId: d.docId, readToken: new Uint8Array(32), sinceSeq: 0 });
    await a.until(() => a.code() === 4004);

    const b = await ws(s.url);
    b.send({ t: 'hello', proto: 2, docId: d.docId, readToken: d.readToken, sinceSeq: 0 });
    await b.until(() => b.msgs.some((m) => m.t === 'error' && m.code === 'bad_proto'));
    b.s.send('text');
    await b.until(() => b.code() === 1003);
  });

  it('stores signed updates in order, relays them, compacts, and keeps them across a restart', async () => {
    const s = await start();
    const d = await newDoc(s.url);
    const a = await ws(s.url);
    const b = await ws(s.url);
    for (const c of [a, b]) {
      c.send({ t: 'hello', proto: 1, docId: d.docId, readToken: d.readToken, sinceSeq: 0 });
      await c.until(() => c.msgs.some((m) => m.t === 'syncDone'));
    }
    expect(a.msgs[0]).toMatchObject({ t: 'welcome', headSeq: 0, snapSeq: 0 });
    for (let i = 1; i <= 5; i++) {
      const ct = new Uint8Array(40).fill(i); // opaque to the server
      a.send({ t: 'update', req: i, baseSeq: i - 1, ct, sig: sign(d.signKey, updateMessage(d.docId, i - 1, await sha256(ct))) });
    }
    await a.until(() => a.msgs.filter((m) => m.t === 'ack').length === 5);
    expect(a.msgs.filter((m) => m.t === 'ack').map((m) => (m as { seq: number }).seq)).toEqual([1, 2, 3, 4, 5]);
    await b.until(() => b.msgs.filter((m) => m.t === 'updates').length === 5);
    // baseSeq ahead of head is refused
    const ct9 = new Uint8Array(10);
    a.send({ t: 'update', req: 9, baseSeq: 99, ct: ct9, sig: sign(d.signKey, updateMessage(d.docId, 99, await sha256(ct9))) });
    await a.until(() => a.msgs.some((m) => m.t === 'error' && m.req === 9));

    const snap = new Uint8Array(50).fill(7);
    a.send({ t: 'snapshot', req: 10, uptoSeq: 3, ct: snap, sig: sign(d.signKey, snapshotMessage(d.docId, 3, await sha256(snap))) });
    await a.until(() => a.msgs.some((m) => m.t === 'ack' && m.req === 10));
    // an older snapshot is a conflict
    a.send({ t: 'snapshot', req: 11, uptoSeq: 2, ct: snap, sig: sign(d.signKey, snapshotMessage(d.docId, 2, await sha256(snap))) });
    await a.until(() => a.msgs.some((m) => m.t === 'error' && m.req === 11 && m.code === 'conflict'));
    expect(s.store.getDoc(d.docId)).toMatchObject({ head_seq: 5, snap_seq: 3, bytes: 50 + 80 });

    const { port, config } = s;
    await s.close();
    servers = [];
    const s2 = await start({ port, dataDir: config.dataDir });
    const c = await ws(s2.url);
    c.send({ t: 'hello', proto: 1, docId: d.docId, readToken: d.readToken, sinceSeq: 0 });
    await c.until(() => c.msgs.some((m) => m.t === 'syncDone'));
    const kinds = c.msgs.map((m) => m.t);
    expect(kinds).toEqual(['welcome', 'snapshotData', 'updates', 'syncDone']);
    expect((c.msgs[2] as { entries: { seq: number }[] }).entries.map((e) => e.seq)).toEqual([4, 5]);

    // a client that already has seq 4 gets only seq 5
    const e = await ws(s2.url);
    e.send({ t: 'hello', proto: 1, docId: d.docId, readToken: d.readToken, sinceSeq: 4 });
    await e.until(() => e.msgs.some((m) => m.t === 'syncDone'));
    expect(e.msgs.map((m) => m.t)).toEqual(['welcome', 'updates', 'syncDone']);
    // a client that claims more than the server has gets everything
    const f = await ws(s2.url);
    f.send({ t: 'hello', proto: 1, docId: d.docId, readToken: d.readToken, sinceSeq: 50 });
    await f.until(() => f.msgs.some((m) => m.t === 'syncDone'));
    expect(f.msgs.map((m) => m.t)).toEqual(['welcome', 'snapshotData', 'updates', 'syncDone']);
    expect(fs.existsSync(config.dataDir)).toBe(true);
  });
});
