// Regression tests for the security review of 2026-12-23
// (_scratch/office/security/REPORT.md), server side: SEC-05, SEC-06, SEC-14,
// SEC-18, SEC-21, SEC-23. The sync package tests the flows that need clients
// (SEC-01, SEC-07, SEC-08, SEC-11, SEC-13, SEC-15, SEC-22).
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
  passwordSetMessage,
  passwordWrapBody,
  readTokenHash,
  sha256,
  sign,
  toB64u,
} from '@office/crypto';
import { PROTOCOL_VERSION, encodeClient } from '@office/protocol';
import { Backoff } from '../src/limits';
import { startServer, type RunningServer } from '../src/server';
import { makeVectors } from '../../packages/crypto/test/ed25519-vectors';

const DATA = path.resolve(fileURLToPath(new URL('.', import.meta.url)), '../../../_scratch/office/security/fixes/data');
let n = 0;
const dir = () => path.join(DATA, `server-sec-${process.pid}-${Date.now()}-${n++}`);
let servers: RunningServer[] = [];
afterEach(async () => {
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});
const start = async (cfg = {}) => {
  const s = await startServer({ port: 0, host: '127.0.0.1', dataDir: dir(), logLevel: 'silent', pingMs: 60000, ...cfg });
  servers.push(s);
  return s;
};
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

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

/** A password slot with a known auth key (no Argon2 needed for the server tests). */
async function slot(url: string, d: Awaited<ReturnType<typeof newDoc>>, auth: Uint8Array, params = 'argon2id$v=19$m=65536,t=3,p=1') {
  const salt = new Uint8Array(16).fill(3);
  const authHash = await sha256(auth);
  const wrapped = new Uint8Array(60).fill(9);
  const sig = sign(d.signKey, passwordSetMessage(d.docId, 'default', await sha256(passwordWrapBody({ salt, params, authHash, wrapped }))));
  return fetch(`${url}/v1/docs/${d.docId}/passwords/default`, {
    method: 'PUT',
    body: JSON.stringify({ salt: toB64u(salt), params, authHash: toB64u(authHash), wrapped: toB64u(wrapped), sig: toB64u(sig) }),
  });
}

const unlock = (url: string, docId: string, auth: Uint8Array, headers: Record<string, string> = {}) =>
  fetch(`${url}/v1/docs/${docId}/passwords/default/unlock`, { method: 'POST', headers, body: JSON.stringify({ auth: toB64u(auth) }) });

describe('SEC-05: client address behind proxies', () => {
  it('default: X-Forwarded-For is ignored (PoC: a new first XFF entry per try no longer gets past the lockout)', async () => {
    const s = await start({ pwFailPerDocIp: 5, pwBackoffMs: 60_000 });
    const d = await newDoc(s.url);
    expect((await slot(s.url, d, new Uint8Array(32).fill(1))).status).toBe(200);
    const codes: number[] = [];
    for (let i = 0; i < 12; i++) codes.push((await unlock(s.url, d.docId, new Uint8Array(32).fill(7), { 'x-forwarded-for': `10.0.${i}.1, 203.0.113.7` })).status);
    expect(codes.slice(0, 5)).toEqual([403, 403, 403, 403, 403]);
    expect(codes.slice(5).every((c) => c === 429)).toBe(true);
  });

  it('TRUST_PROXY_HOPS=1 takes the right-most entry (the one the proxy appended), never the first', async () => {
    const s = await start({ trustProxyHops: 1, pwFailPerDocIp: 3, pwBackoffMs: 60_000 });
    const d = await newDoc(s.url);
    await slot(s.url, d, new Uint8Array(32).fill(1));
    const codes: number[] = [];
    for (let i = 0; i < 8; i++) codes.push((await unlock(s.url, d.docId, new Uint8Array(32).fill(7), { 'x-forwarded-for': `10.0.${i}.1, 198.51.100.4` })).status);
    expect(codes).toEqual([403, 403, 403, 429, 429, 429, 429, 429]);
    // another real client (other right-most entry) is not affected
    expect((await unlock(s.url, d.docId, new Uint8Array(32).fill(1), { 'x-forwarded-for': '10.9.9.9, 198.51.100.5' })).status).toBe(200);
  });

  it('legacy TRUST_PROXY=1 means one hop (right-most), not the first entry', async () => {
    const s = await start({ trustProxy: true, pwFailPerDocIp: 2, pwBackoffMs: 60_000 });
    const d = await newDoc(s.url);
    await slot(s.url, d, new Uint8Array(32).fill(1));
    const codes: number[] = [];
    for (let i = 0; i < 5; i++) codes.push((await unlock(s.url, d.docId, new Uint8Array(32).fill(7), { 'x-forwarded-for': `10.1.${i}.1, 198.51.100.4` })).status);
    expect(codes).toEqual([403, 403, 429, 429, 429]);
  });

  it('TRUSTED_PROXIES walks from the right and skips trusted hops; CF-Connecting-IP only from Cloudflare ranges', async () => {
    const s = await start({ trustedProxies: ['127.0.0.1/32', '10.0.0.0/8'], trustCloudflare: true, pwFailPerDocIp: 2, pwBackoffMs: 60_000 });
    const d = await newDoc(s.url);
    await slot(s.url, d, new Uint8Array(32).fill(1));
    const bad = new Uint8Array(32).fill(7);
    // real client 198.51.100.9 behind an internal hop 10.0.0.5; the spoofed first entry changes every time
    const a: number[] = [];
    for (let i = 0; i < 4; i++) a.push((await unlock(s.url, d.docId, bad, { 'x-forwarded-for': `1.2.3.${i}, 198.51.100.9, 10.0.0.5` })).status);
    expect(a).toEqual([403, 403, 429, 429]);
    // through Cloudflare (edge 104.16.0.1): the client is CF-Connecting-IP
    const cf: number[] = [];
    for (let i = 0; i < 4; i++) cf.push((await unlock(s.url, d.docId, bad, { 'x-forwarded-for': `9.9.9.${i}, 104.16.0.1`, 'cf-connecting-ip': '192.0.2.77' })).status);
    expect(cf).toEqual([403, 403, 429, 429]);
    // CF-Connecting-IP from a non-Cloudflare address is ignored (cannot pick a fresh IP)
    const spoof: number[] = [];
    for (let i = 0; i < 4; i++) spoof.push((await unlock(s.url, d.docId, bad, { 'x-forwarded-for': '203.0.113.50', 'cf-connecting-ip': `192.0.2.${100 + i}` })).status);
    expect(spoof).toEqual([403, 403, 429, 429]);
  });
});

describe('SEC-06: pre-HELLO limits', () => {
  const open = async (url: string) => {
    const ws = new WebSocket(url.replace('http', 'ws') + '/v1/ws');
    ws.binaryType = 'arraybuffer';
    const closed = new Promise<number>((r) => ws.addEventListener('close', (e) => r(e.code)));
    await new Promise<void>((r, j) => {
      ws.onopen = () => r();
      ws.onerror = () => j(new Error('ws'));
    });
    return { ws, closed };
  };
  const leb = (x: number) => {
    const o: number[] = [];
    do {
      let b = x & 0x7f;
      x = Math.floor(x / 128);
      if (x) b |= 0x80;
      o.push(b);
    } while (x);
    return o;
  };

  it('PoC: fragments before HELLO close the socket at once; no memory is held', async () => {
    const s = await start({ byteBurst: 1 << 30, byteRate: 1 << 30, msgBurst: 1e6, msgRate: 1e6 });
    const { ws, closed } = await open(s.url);
    const part = new Uint8Array(1024 * 1024);
    for (let i = 0; i < 120; i++) {
      if (ws.readyState !== ws.OPEN) break;
      const head = [0x7f, ...leb(1), ...leb(i), ...leb(1000), ...leb(part.length)];
      const f = new Uint8Array(head.length + part.length);
      f.set(head);
      f.set(part, head.length);
      ws.send(f);
    }
    expect([1006, 1008]).toContain(await closed);
    // before the fix the server held ~120 MiB in this socket's reassembler
    expect(s.fragmentBytes()).toBe(0);
  });

  it('the global fragment budget is shared by all sockets', async () => {
    const s = await start({ maxFragmentBytes: 256 * 1024, maxMessage: 64 * 1024 });
    const d = await newDoc(s.url);
    const { ws, closed } = await open(s.url);
    const errs: string[] = [];
    ws.onmessage = (e) => errs.push(new TextDecoder().decode(new Uint8Array(e.data as ArrayBuffer)));
    ws.send(encodeClient({ t: 'hello', proto: PROTOCOL_VERSION, docId: d.docId, readToken: d.readToken, sinceSeq: 0, sinceHash: new Uint8Array(0), auth: new Uint8Array(0) }));
    for (let i = 0; i < 200 && !errs.length; i++) await sleep(25); // welcome
    const part = new Uint8Array(60 * 1024);
    for (let i = 0; i < 8; i++) {
      const head = [0x7f, ...leb(9), ...leb(i), ...leb(100), ...leb(part.length)];
      const f = new Uint8Array(head.length + part.length);
      f.set(head);
      f.set(part, head.length);
      ws.send(f);
    }
    for (let i = 0; i < 200 && !errs.some((e) => e.includes('fragment memory full')); i++) await sleep(25);
    expect(errs.filter((e) => e.includes('memory full') || e.includes('HELLO')).map((e) => e.replace(/[^ -~]/g, ''))).toEqual([expect.stringContaining('fragment memory full')]);
    expect(s.fragmentBytes()).toBeLessThanOrEqual(256 * 1024);
    ws.close();
    await closed;
    expect(s.fragmentBytes()).toBe(0);
  });

  it('a big unfragmented frame before HELLO is refused', async () => {
    const s = await start();
    const { ws, closed } = await open(s.url);
    ws.send(new Uint8Array(64 * 1024).fill(3));
    expect([1006, 1008]).toContain(await closed);
  });

  it('no HELLO within the timeout: closed', async () => {
    const s = await start({ helloTimeoutMs: 300 });
    const { closed } = await open(s.url);
    expect(await closed).toBe(1008);
  });

  it('sockets without HELLO are limited per IP', async () => {
    const s = await start({ maxPreHelloPerIp: 3, helloTimeoutMs: 60_000 });
    const socks = [];
    for (let i = 0; i < 3; i++) socks.push(await open(s.url));
    await expect(open(s.url)).rejects.toThrow();
    for (const x of socks) x.ws.close();
  });

  it('a joined client may still send fragments (HELLO raises the limit by role)', async () => {
    const s = await start({ maxMessage: 64 * 1024 });
    const d = await newDoc(s.url);
    const { ws, closed } = await open(s.url);
    const got: number[] = [];
    ws.onmessage = (e) => got.push(new Uint8Array(e.data as ArrayBuffer)[0]);
    ws.send(encodeClient({ t: 'hello', proto: PROTOCOL_VERSION, docId: d.docId, readToken: d.readToken, sinceSeq: 0, sinceHash: new Uint8Array(0), auth: new Uint8Array(0) }));
    await sleep(300);
    // a 3-part fragmented awareness frame: accepted (no close)
    const body = encodeClient({ t: 'awareness', ct: new Uint8Array(30 * 1024) });
    const sz = Math.ceil(body.length / 3);
    for (let i = 0; i < 3; i++) {
      const data = body.subarray(i * sz, (i + 1) * sz);
      const head = [0x7f, ...leb(5), ...leb(i), ...leb(3), ...leb(data.length)];
      const f = new Uint8Array(head.length + data.length);
      f.set(head);
      f.set(data, head.length);
      ws.send(f);
    }
    await sleep(300);
    expect(ws.readyState).toBe(ws.OPEN);
    ws.close();
    await closed;
  });
});

describe('SEC-14: password tries back off per (doc, IP); the document is never locked for everybody', () => {
  it('Backoff: free tries, then doubling waits, reset on success', () => {
    const b = new Backoff(2, 1000, 8000, 60_000);
    const t = 1_000_000;
    b.fail('k', t);
    expect(b.wait('k', t)).toBe(0);
    b.fail('k', t);
    expect(b.wait('k', t)).toBe(1000);
    b.fail('k', t + 1000);
    expect(b.wait('k', t + 1000)).toBe(2000);
    for (let i = 0; i < 10; i++) b.fail('k', t + 5000);
    expect(b.wait('k', t + 5000)).toBe(8000);
    b.reset('k');
    expect(b.wait('k', t + 5000)).toBe(0);
  });

  it('many failures from many IPs only slow the right password down, never 429 for a fresh IP', async () => {
    const s = await start({ trustedProxies: ['127.0.0.1/32'], pwFailPerDocIp: 2, pwFailPerDoc: 5, pwDocDelayMs: 200, pwBackoffMs: 60_000 });
    const d = await newDoc(s.url);
    const good = new Uint8Array(32).fill(1);
    await slot(s.url, d, good);
    for (let i = 0; i < 20; i++) await unlock(s.url, d.docId, new Uint8Array(32).fill(7), { 'x-forwarded-for': `198.51.100.${i}` });
    const t0 = Date.now();
    const r = await unlock(s.url, d.docId, good, { 'x-forwarded-for': '192.0.2.1' });
    expect(r.status).toBe(200);
    expect(Date.now() - t0).toBeGreaterThanOrEqual(190);
  });
});

describe('SEC-18: Argon2 cost bounds on the server', () => {
  it('refuses password slots above 256 MiB, 6 passes or 4 lanes', async () => {
    const s = await start();
    const d = await newDoc(s.url);
    const a = new Uint8Array(32).fill(1);
    expect((await slot(s.url, d, a, 'argon2id$v=19$m=1048576,t=3,p=1')).status).toBe(400);
    expect((await slot(s.url, d, a, 'argon2id$v=19$m=65536,t=20,p=1')).status).toBe(400);
    expect((await slot(s.url, d, a, 'argon2id$v=19$m=65536,t=3,p=8')).status).toBe(400);
    expect((await slot(s.url, d, a, 'argon2id$v=19$m=262144,t=6,p=4')).status).toBe(200);
  });
});

describe('SEC-21: metrics', () => {
  it('closed without a token, open only with METRICS_OPEN', async () => {
    const a = await start();
    expect((await fetch(a.url + '/metrics')).status).toBe(404);
    const b = await start({ metricsOpen: true });
    expect((await fetch(b.url + '/metrics')).status).toBe(200);
    const c = await start({ metricsToken: 't0k' });
    expect((await fetch(c.url + '/metrics', { headers: { authorization: 'Bearer nope' } })).status).toBe(401);
    expect((await fetch(c.url + '/metrics', { headers: { authorization: 'Bearer t0k' } })).status).toBe(200);
  });
});

describe('SEC-23: the server applies the strict Ed25519 rules', () => {
  it('document registration: same verdict as the clients on every edge-case vector', async () => {
    const s = await start();
    for (let i = 0; ; i++) {
      const docId = newDocId();
      const readHash = new Uint8Array(32).fill(i + 1);
      const vs = makeVectors(createMessage(docId, readHash));
      if (i >= vs.length) break;
      const v = vs[i];
      if (v.name.startsWith('RFC 8032')) continue; // fixed message
      const res = await fetch(s.url + '/v1/docs', { method: 'POST', body: JSON.stringify({ docId, verifyKey: toB64u(v.pk), readHash: toB64u(readHash), sig: toB64u(v.sig) }) });
      expect([v.name, res.status === 201]).toEqual([v.name, v.valid]);
    }
  });
});

describe('SEC-21: JWKS failures are not retried on every request', () => {
  it('one fetch for many requests while the JWKS endpoint is down', async () => {
    let hits = 0;
    const s = await start({
      jwksUrl: 'http://127.0.0.1:9/jwks.json',
      fetch: (async () => {
        hits++;
        throw new TypeError('down');
      }) as unknown as typeof fetch,
    });
    const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
    const tok = `${b64({ alg: 'EdDSA', kid: 'k1' })}.${b64({ sub: 'x', aud: 'authenticated', exp: Math.floor(Date.now() / 1000) + 60 })}.${'A'.repeat(86)}`;
    for (let i = 0; i < 6; i++) {
      const r = await fetch(s.url + '/v1/account', { headers: { authorization: `Bearer ${tok}` } });
      expect(r.status).toBe(503);
    }
    expect(hits).toBe(1);
  });
});
