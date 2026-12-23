import crypto from 'node:crypto';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterAll, afterEach, beforeAll, describe, expect, it } from 'vitest';
import {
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
import { AuthError, JwtVerifier } from '../src/auth';
import { startServer, type RunningServer } from '../src/server';

const DATA = path.resolve(fileURLToPath(new URL('.', import.meta.url)), '../../../_scratch/office/sync/data');
let n = 0;
const dir = () => path.join(DATA, `auth-${process.pid}-${Date.now()}-${n++}`);

const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
const now = () => Math.floor(Date.now() / 1000);
const claims = (c: Record<string, unknown> = {}) => ({ sub: 'user-1', aud: 'authenticated', role: 'authenticated', iat: now(), exp: now() + 600, ...c });

function hs256(secret: string, c: Record<string, unknown>, header: Record<string, unknown> = {}) {
  const h = b64({ alg: 'HS256', typ: 'JWT', ...header });
  const p = b64(c);
  return `${h}.${p}.${crypto.createHmac('sha256', secret).update(`${h}.${p}`).digest('base64url')}`;
}

function asym(alg: 'ES256' | 'RS256' | 'EdDSA', key: crypto.KeyObject, kid: string, c: Record<string, unknown>) {
  const h = b64({ alg, typ: 'JWT', kid });
  const p = b64(c);
  const data = Buffer.from(`${h}.${p}`);
  const sig =
    alg === 'ES256'
      ? crypto.sign('sha256', data, { key, dsaEncoding: 'ieee-p1363' })
      : alg === 'RS256'
        ? crypto.sign('sha256', data, key)
        : crypto.sign(null, data, key);
  return `${h}.${p}.${sig.toString('base64url')}`;
}

// --- a local mock of Supabase's JWKS endpoint ------------------------------
const ec = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const rsa = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const ed = crypto.generateKeyPairSync('ed25519');
const ec2 = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
let jwks: Record<string, unknown>[] = [];
let jwksHits = 0;
let mock: http.Server;
let mockUrl = '';
const jwk = (k: crypto.KeyObject, kid: string, alg: string) => ({ ...k.export({ format: 'jwk' }), kid, alg, use: 'sig' });

beforeAll(async () => {
  jwks = [jwk(ec.publicKey, 'ec-1', 'ES256'), jwk(rsa.publicKey, 'rsa-1', 'RS256'), jwk(ed.publicKey, 'ed-1', 'EdDSA')];
  mock = http.createServer((req, res) => {
    if (req.url === '/auth/v1/.well-known/jwks.json') {
      jwksHits++;
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ keys: jwks }));
    } else {
      res.writeHead(404);
      res.end();
    }
  });
  await new Promise<void>((r) => mock.listen(0, '127.0.0.1', () => r()));
  mockUrl = `http://127.0.0.1:${(mock.address() as AddressInfo).port}`;
});
afterAll(() => new Promise<void>((r) => mock.close(() => r())));

let servers: RunningServer[] = [];
afterEach(async () => {
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});

describe('JwtVerifier', () => {
  const SECRET = 'super-secret-jwt-token-with-at-least-32-characters';

  it('legacy HS256: accepts a valid token, rejects tampering, expiry, audience, roles and alg tricks', async () => {
    const v = new JwtVerifier({ supabaseUrl: '', jwtSecret: SECRET, jwtAudience: 'authenticated', jwtIssuer: '', jwksUrl: '' });
    expect(await v.verify(hs256(SECRET, claims()))).toMatchObject({ sub: 'user-1', role: 'authenticated' });
    const code = (p: Promise<unknown>) => p.then(() => 'ok', (e) => (e instanceof AuthError ? e.code : 'other'));
    expect(await code(v.verify(hs256('wrong-secret', claims())))).toBe('bad_signature');
    expect(await code(v.verify(hs256(SECRET, claims({ exp: now() - 120 }))))).toBe('expired');
    expect(await code(v.verify(hs256(SECRET, claims({ nbf: now() + 600 }))))).toBe('not_yet_valid');
    expect(await code(v.verify(hs256(SECRET, claims({ aud: 'other' }))))).toBe('bad_audience');
    expect(await code(v.verify(hs256(SECRET, claims({ role: 'anon', sub: undefined }))))).toBe('no_subject');
    expect(await code(v.verify(hs256(SECRET, claims({ role: 'anon' }))))).toBe('not_a_user');
    expect(await code(v.verify(hs256(SECRET, claims({ role: 'service_role' }))))).toBe('not_a_user');
    expect(await code(v.verify(hs256(SECRET, claims({ exp: undefined }))))).toBe('expired');
    // alg none and garbage
    const p = b64(claims());
    expect(await code(v.verify(`${b64({ alg: 'none' })}.${p}.`))).toBe('bad_alg');
    expect(await code(v.verify('a.b'))).toBe('bad_token');
    expect(await code(v.verify(`${b64({ alg: 'HS256' })}.notjson.x`))).toBe('bad_token');
    // an asymmetric token is not accepted when only the secret is configured
    expect(await code(v.verify(asym('ES256', ec.privateKey, 'ec-1', claims())))).toBe('bad_alg');
    // a list audience works
    expect((await v.verify(hs256(SECRET, claims({ aud: ['x', 'authenticated'] })))).sub).toBe('user-1');
  });

  it('JWKS (new Supabase projects): ES256, RS256 and EdDSA keys, issuer check, key rotation, no algorithm confusion', async () => {
    jwksHits = 0;
    const v = new JwtVerifier({ supabaseUrl: mockUrl, jwtSecret: '', jwtAudience: 'authenticated', jwtIssuer: '', jwksUrl: '' });
    const iss = `${mockUrl}/auth/v1`;
    const code = (p: Promise<unknown>) => p.then(() => 'ok', (e) => (e instanceof AuthError ? e.code : 'other'));
    expect((await v.verify(asym('ES256', ec.privateKey, 'ec-1', claims({ iss })))).sub).toBe('user-1');
    expect((await v.verify(asym('RS256', rsa.privateKey, 'rsa-1', claims({ iss, sub: 'u2' })))).sub).toBe('u2');
    expect((await v.verify(asym('EdDSA', ed.privateKey, 'ed-1', claims({ iss, sub: 'u3' })))).sub).toBe('u3');
    expect(jwksHits).toBe(1); // cached
    expect(await code(v.verify(asym('ES256', ec.privateKey, 'ec-1', claims({ iss: 'https://evil/auth/v1' }))))).toBe('bad_issuer');
    // signed by a key that is not in the JWKS
    expect(await code(v.verify(asym('ES256', ec2.privateKey, 'ec-1', claims({ iss }))))).toBe('bad_signature');
    // kid of an EC key with RS256 in the header: refused (alg must match the key)
    expect(await code(v.verify(asym('RS256', rsa.privateKey, 'ec-1', claims({ iss }))))).toBe('unknown_key');
    // HS256 with the public key as HMAC secret (classic confusion): refused, no secret configured
    const pubPem = rsa.publicKey.export({ format: 'pem', type: 'spki' }).toString();
    expect(await code(v.verify(hs256(pubPem, claims({ iss }), { kid: 'rsa-1' })))).toBe('bad_alg');
    // Supabase rotates keys: a new kid triggers one refetch
    jwks = [...jwks, jwk(ec2.publicKey, 'ec-2', 'ES256')];
    await new Promise((r) => setTimeout(r, 0));
    // the minimal refetch interval is 30 s; force it by moving the cache time back
    (v as unknown as { fetchedAt: number }).fetchedAt -= 60_000;
    expect((await v.verify(asym('ES256', ec2.privateKey, 'ec-2', claims({ iss })))).sub).toBe('user-1');
    expect(jwksHits).toBe(2);
    // an unknown kid within 30 s does not hammer the endpoint
    expect(await code(v.verify(asym('ES256', ec2.privateKey, 'nope', claims({ iss }))))).toBe('unknown_key');
    expect(jwksHits).toBe(2);
    // JWKS down
    const down = new JwtVerifier({ supabaseUrl: 'http://127.0.0.1:1', jwtSecret: '', jwtAudience: 'authenticated', jwtIssuer: '', jwksUrl: '' });
    expect(await code(down.verify(asym('ES256', ec.privateKey, 'ec-1', claims())))).toBe('jwks_unavailable');
  });
});

describe('accounts on the server', () => {
  const SECRET = 'test-secret-for-hs256-tokens-0123456789';
  const start = async (cfg = {}) => {
    const s = await startServer({ port: 0, host: '127.0.0.1', dataDir: dir(), logLevel: 'silent', jwtSecret: SECRET, ...cfg });
    servers.push(s);
    return s;
  };
  async function docBody() {
    const docId = newDocId();
    const docKey = await exportDocKey(await generateDocKey());
    const sk = generateSigningKeys();
    const readHash = await readTokenHash(await deriveReadToken(docKey, docId));
    return { docId, body: JSON.stringify({ docId, verifyKey: sk.verifyKey, readHash: toB64u(readHash), sig: toB64u(sign(sk.signKey, createMessage(docId, readHash))) }) };
  }

  it('creating a document needs a valid token; the account owns it; the doc count quota holds', async () => {
    const s = await start({ quotaDocs: 2 });
    const t1 = hs256(SECRET, claims({ sub: 'alice' }));
    const a = await docBody();
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: a.body })).status).toBe(401);
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: a.body, headers: { authorization: 'Bearer junk' } })).status).toBe(401);
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: a.body, headers: { authorization: `Bearer ${t1}` } })).status).toBe(201);
    expect(s.store.getDoc(a.docId)!.owner).toBe('alice');
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: (await docBody()).body, headers: { authorization: `Bearer ${t1}` } })).status).toBe(201);
    const third = await fetch(s.url + '/v1/docs', { method: 'POST', body: (await docBody()).body, headers: { authorization: `Bearer ${t1}` } });
    expect(third.status).toBe(403);
    expect(await third.json()).toMatchObject({ error: 'quota_exceeded', quota: 'docs' });
    // another account has its own quota
    const t2 = hs256(SECRET, claims({ sub: 'bob' }));
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: (await docBody()).body, headers: { authorization: `Bearer ${t2}` } })).status).toBe(201);
    const acc = await (await fetch(s.url + '/v1/account', { headers: { authorization: `Bearer ${t1}` } })).json();
    expect(acc).toMatchObject({ sub: 'alice', docs: 2, quota: { docs: 2 } });
    expect((await fetch(s.url + '/v1/account')).status).toBe(401);
    expect(s.metrics.auth_failures_total).toBeGreaterThan(0);
  });

  it('without account settings the account endpoints are off and creation is open (tests, self-hosting)', async () => {
    const s = await startServer({ port: 0, host: '127.0.0.1', dataDir: dir(), logLevel: 'silent' });
    servers.push(s);
    expect((await fetch(s.url + '/v1/docs', { method: 'POST', body: (await docBody()).body })).status).toBe(201);
    expect((await fetch(s.url + '/v1/account')).status).toBe(501);
    expect(await (await fetch(s.url + '/health')).json()).toMatchObject({ accounts: false });
  });

  it('index entries: optimistic writes, tombstones, incremental sync, size and count limits', async () => {
    const s = await start({ quotaIndexEntries: 2 });
    const auth = { authorization: `Bearer ${hs256(SECRET, claims({ sub: 'alice' }))}` };
    const other = { authorization: `Bearer ${hs256(SECRET, claims({ sub: 'mallory' }))}` };
    const put = (id: string, body: unknown, h = auth) => fetch(`${s.url}/v1/account/index/${id}`, { method: 'PUT', headers: h, body: JSON.stringify(body) });
    const id1 = 'A'.repeat(32);
    const id2 = 'B'.repeat(32);
    expect((await put(id1, { ct: toB64u(new Uint8Array(40)), ifRev: 0 })).status).toBe(200);
    expect((await put(id1, { ct: toB64u(new Uint8Array(41)), ifRev: 0 })).status).toBe(409); // stale rev
    expect((await put(id2, { ct: toB64u(new Uint8Array(40)) })).status).toBe(200);
    expect((await put('C'.repeat(32), { ct: toB64u(new Uint8Array(40)) })).status).toBe(403); // count quota
    expect((await put(id1, { ct: toB64u(new Uint8Array(20000)) })).status).toBe(413);
    const all = await (await fetch(`${s.url}/v1/account/index?since=0`, { headers: auth })).json();
    expect(all.entries.map((e: { id: string }) => e.id)).toEqual([id1, id2]);
    expect((await fetch(`${s.url}/v1/account/index/${id1}`, { method: 'DELETE', headers: auth, body: '{}' })).status).toBe(200);
    const since = await (await fetch(`${s.url}/v1/account/index?since=${all.rev}`, { headers: auth })).json();
    expect(since.entries).toEqual([{ id: id1, rev: all.rev + 1, ct: null }]);
    // other accounts see nothing
    expect((await (await fetch(`${s.url}/v1/account/index?since=0`, { headers: other })).json()).entries).toEqual([]);
  });
});
