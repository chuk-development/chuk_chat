// Regression tests for the security review of 2026-12-23
// (_scratch/office/security/REPORT.md). Each PoC of the report is repeated
// here and must now fail (SEC-01, SEC-07, SEC-08, SEC-11), plus SEC-13,
// SEC-15 and SEC-22. Server-only items: office/server/test/security.test.ts.
import crypto from 'node:crypto';
import { afterEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { Awareness, encodeAwarenessUpdate } from 'y-protocols/awareness';
import { aadFor, encrypt, randomBytes, sealToPublicKey, utf8 } from '@office/crypto';
import type { RunningServer } from '@office/server';
import {
  AccountIndex,
  BlobClient,
  MemoryStore,
  SyncHttpError,
  createDocument,
  createLink,
  createLocalDocument,
  deleteDocument,
  openDocument,
  revokeLink,
  setLinkPolicy,
  setPasswordLink,
  unlockPasswordLink,
  type DocKeys,
  type OpenedDocument,
} from '../../src/index';
import { client, testServer, waitFor, sleep } from '../helpers';

let servers: RunningServer[] = [];
let opened: OpenedDocument[] = [];
afterEach(async () => {
  await Promise.all(opened.map((o) => o.close().catch(() => {})));
  opened = [];
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});
const track = <T extends OpenedDocument>(o: T) => (opened.push(o), o);
const srvOf = async (name: string, cfg = {}) => {
  const s = await testServer(name, cfg);
  servers.push(s);
  return s;
};
const FAST = { m: 64, t: 1, p: 1 };

/** An owner with an open document (offline-first, so with a member list and the 'strict' default). */
async function ownerDoc(srv: RunningServer, extra: Record<string, unknown> = {}) {
  const store = new MemoryStore();
  const { docId, keys } = await createLocalDocument({ serverUrl: srv.url, store, user: { id: 'anna', name: 'Anna' }, ...extra });
  const owner = track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#111111' }, store }));
  await owner.whenSynced();
  return { docId, keys, owner };
}

const linkOnly = (k: DocKeys): DocKeys => ({ docKey: k.docKey, signKey: k.signKey, verifyKey: k.verifyKey, link: k.link });

describe('SEC-01: only the owner rotates and deletes', () => {
  it('PoC: an edit-link holder cannot rotate an owned document; the owner keeps access', async () => {
    const srv = await srvOf('sec01');
    const { docId, keys, owner } = await ownerDoc(srv);
    owner.doc.getText('t').insert(0, 'Vertrag v1');
    await waitFor(() => owner.provider.pendingCount === 0 && owner.status() === 'synced');
    const link = await createLink({ serverUrl: srv.url, docId, keys, role: 'edit' });
    const mallory = track(await client(srv, docId, linkOnly(link.keys)));
    await mallory.whenSynced();
    expect(mallory.role()).toBe('link');
    await expect(mallory.rotate({})).rejects.toMatchObject({ code: 'forbidden' });
    // even a hand-made rotation without the owner signature is refused by the server
    const p = mallory.provider as unknown as { roster: unknown };
    p.roster = null; // skip the client-side check
    await expect(mallory.rotate({})).rejects.toMatchObject({ code: 'forbidden' });
    expect(srv.liveDoc(docId)?.epoch).toBe(0);
    const again = track(await client(srv, docId, keys));
    await again.whenSynced();
    expect(again.doc.getText('t').toString()).toBe('Vertrag v1');
  });

  it('the owner rotates; members re-open with the new keys; the epoch record carries the owner signature', async () => {
    const srv = await srvOf('sec01-owner');
    const { docId, owner } = await ownerDoc(srv);
    owner.doc.getText('t').insert(0, 'geheim');
    await waitFor(() => owner.provider.pendingCount === 0);
    const r = await owner.rotate({});
    expect(r.epoch).toBe(1);
    const row = srv.store.db.prepare('SELECT LENGTH(auth_signer) AS a, LENGTH(auth_sig) AS s FROM epochs WHERE doc_id = ?').get(docId) as { a: number; s: number };
    expect(row).toEqual({ a: 32, s: 64 });
    const o2 = track(await client(srv, docId, r.keys));
    await o2.whenSynced();
    expect(o2.doc.getText('t').toString()).toBe('geheim');
    expect(o2.integrity().ok).toBe(true);
  });

  it('a client refuses a rotation record without the owner signature (hostile server)', async () => {
    const srv = await srvOf('sec01-client');
    const { docId, owner } = await ownerDoc(srv);
    owner.doc.getText('t').insert(0, 'x');
    await waitFor(() => owner.provider.pendingCount === 0);
    const r = await owner.rotate({});
    // the server "forgets" the owner signature
    srv.store.db.prepare("UPDATE epochs SET auth_signer = x'', auth_sig = x'' WHERE doc_id = ?").run(docId);
    const o2 = track(await client(srv, docId, r.keys));
    const errs: string[] = [];
    o2.onError((e) => errs.push(e.message));
    await waitFor(() => errs.length > 0, 10000, 'integrity error');
    expect(errs.join()).toMatch(/epoch: key epoch 1 was not started by the owner/);
  });

  it('delete: an edit-link holder gets not_owner, the owner deletes', async () => {
    const srv = await srvOf('sec01-del');
    const { docId, keys } = await ownerDoc(srv);
    const link = await createLink({ serverUrl: srv.url, docId, keys, role: 'edit' });
    await expect(deleteDocument({ serverUrl: srv.url, docId, keys: linkOnly(link.keys) })).rejects.toMatchObject({ status: 403, code: 'not_owner' });
    expect(srv.liveDoc(docId)).toBeTruthy();
    expect(await deleteDocument({ serverUrl: srv.url, docId, keys })).toBe(true);
    expect(srv.liveDoc(docId)).toBeUndefined();
  });

  it('old documents without a member list keep the sign-key rules', async () => {
    const srv = await srvOf('sec01-old');
    const { docId, keys } = await createDocument(srv.url);
    const o = track(await client(srv, docId, keys));
    await o.whenSynced();
    const r = await o.rotate({});
    expect(r.epoch).toBe(1);
  });
});

describe('SEC-07: link records and password slots are the owner\'s', () => {
  it('PoC: an edit-link holder cannot mint, revoke or set passwords; a revoked link is out (strict)', async () => {
    const srv = await srvOf('sec07');
    const { docId, keys, owner } = await ownerDoc(srv);
    const link = await createLink({ serverUrl: srv.url, docId, keys, role: 'edit', expiresAt: Date.now() + 3600_000 });
    const mKeys = linkOnly(link.keys);
    await expect(createLink({ serverUrl: srv.url, docId, keys: mKeys, role: 'edit', expiresAt: null })).rejects.toMatchObject({ status: 403 });
    await expect(revokeLink({ serverUrl: srv.url, docId, keys: mKeys, id: link.id })).rejects.toMatchObject({ status: 403 });
    await expect(setPasswordLink({ serverUrl: srv.url, docId, keys: mKeys, password: 'x', params: FAST, allowWeak: true, linkKeys: mKeys })).rejects.toMatchObject({ status: 403 });
    expect(await revokeLink({ serverUrl: srv.url, docId, keys, id: link.id })).toBe(true);
    await sleep(100);
    const m = track(await client(srv, docId, mKeys));
    const codes: string[] = [];
    m.onError((e) => codes.push(e.code));
    await waitFor(() => codes.length > 0, 5000, 'refused');
    expect(codes).toContain('access_revoked');
    // without l= it is not enough either (strict is the default now)
    const { link: _l, ...noLink } = mKeys;
    const m2 = track(await client(srv, docId, noLink as DocKeys));
    const c2: string[] = [];
    m2.onError((e) => c2.push(e.code));
    await waitFor(() => c2.length > 0, 5000, 'refused');
    expect(c2).toContain('forbidden');
    expect(owner.doc.getText('t').toString()).toBe('');
  });

  it('password links get their own record (they work on a strict document and can be revoked alone)', async () => {
    const srv = await srvOf('sec07-pw');
    const { docId, keys, owner } = await ownerDoc(srv);
    owner.doc.getText('t').insert(0, 'pw');
    await waitFor(() => owner.provider.pendingCount === 0);
    const r = await setPasswordLink({ serverUrl: srv.url, docId, keys, password: 'lang genug', params: FAST, allowWeak: true });
    expect(r.linkId).toBeTruthy();
    const k = await unlockPasswordLink({ serverUrl: srv.url, docId, password: 'lang genug', slot: r.slot });
    expect(k.link).toBeTruthy();
    const v = track(await client(srv, docId, k));
    await v.whenSynced();
    expect(v.doc.getText('t').toString()).toBe('pw');
  });
});

describe('SEC-08: strict by default', () => {
  it('PoC: an expired link is not bypassed by removing l=', async () => {
    const srv = await srvOf('sec08');
    const { docId, keys, owner } = await ownerDoc(srv);
    owner.doc.getText('t').insert(0, 'geheim');
    await waitFor(() => owner.provider.pendingCount === 0);
    expect(owner.provider.access.policy).toBe('strict');
    const link = await createLink({ serverUrl: srv.url, docId, keys, role: 'view', expiresAt: Date.now() + 300 });
    await sleep(600);
    const { link: _drop, ...stripped } = link.keys;
    const noLink = track(await client(srv, docId, stripped as DocKeys));
    const errs: string[] = [];
    noLink.onError((e) => errs.push(e.code));
    await waitFor(() => errs.length > 0, 5000, 'refused');
    expect(errs).toContain('forbidden');
    expect(noLink.doc.getText('t').toString()).toBe('');
  });

  it('old documents stay open until the owner switches (migration path)', async () => {
    const srv = await srvOf('sec08-old');
    const { docId, keys, owner } = await ownerDoc(srv, { policy: 'open' });
    owner.doc.getText('t').insert(0, 'alt');
    await waitFor(() => owner.provider.pendingCount === 0);
    const view = { docKey: keys.docKey, verifyKey: keys.verifyKey };
    const a = track(await client(srv, docId, view));
    await a.whenSynced();
    expect(a.doc.getText('t').toString()).toBe('alt');
    await setLinkPolicy({ serverUrl: srv.url, docId, keys, policy: 'strict' });
    const b = track(await client(srv, docId, view));
    const errs: string[] = [];
    b.onError((e) => errs.push(e.code));
    await waitFor(() => errs.length > 0, 5000, 'refused');
    expect(errs).toContain('forbidden');
  });
});

describe('SEC-13: editors add blobs, only the owner deletes', () => {
  it('an edit-link holder cannot collect garbage; the owner can', async () => {
    const srv = await srvOf('sec13', { blobGcGraceMs: 0 });
    const { docId, keys, owner } = await ownerDoc(srv);
    const link = await createLink({ serverUrl: srv.url, docId, keys, role: 'edit' });
    const m = track(await client(srv, docId, linkOnly(link.keys)));
    await m.whenSynced();
    const ref = await m.putBlob(new Uint8Array([1, 2, 3]), 'image/png');
    expect(ref).toMatch(/^office-blob:/);
    expect(await m.blobs.gc([])).toMatchObject({ deleted: 0, skipped: true });
    // by hand, with the doc sign key: refused by the server
    const raw = new BlobClient({ serverUrl: srv.url, docId, keys: linkOnly(link.keys) as never, access: () => (m.provider as unknown as { credential(): Promise<Uint8Array> }).credential() });
    await expect(raw.gc([])).rejects.toMatchObject({ status: 403 });
    expect(srv.store.listBlobs(docId).length).toBe(1);
    expect(await owner.blobs.gc([])).toMatchObject({ deleted: 1 });
  });
});

describe('SEC-15: signed presence', () => {
  it('a view-link holder cannot fake another member\'s presence; states show who signed them', async () => {
    const srv = await srvOf('sec15');
    const { docId, keys, owner } = await ownerDoc(srv);
    const view = await createLink({ serverUrl: srv.url, docId, keys, role: 'view' });
    const edit = await createLink({ serverUrl: srv.url, docId, keys, role: 'edit' });
    const v = track(await client(srv, docId, view.keys));
    const e = track(await client(srv, docId, edit.keys));
    await Promise.all([v.whenSynced(), e.whenSynced()]);
    const annaId = owner.awareness.clientID;
    await waitFor(() => (e.awareness.getStates().get(annaId)?.user as { name?: string } | undefined)?.name === 'Anna', 10000, 'anna seen');
    await waitFor(() => e.awareness.getStates().has(v.awareness.clientID), 10000, 'viewer seen');
    expect(e.presence(annaId)).toMatchObject({ verified: true, role: 'owner', name: 'Anna' });
    expect(e.presence(v.awareness.clientID)).toMatchObject({ verified: false });
    await waitFor(() => owner.presence(e.awareness.clientID).verified, 10000, 'edit link presence at the owner');
    expect(owner.presence(e.awareness.clientID)).toMatchObject({ verified: true, link: true });

    // the viewer forges a state for Anna's client id
    const fakeDoc = new Y.Doc();
    fakeDoc.clientID = annaId;
    const fake = new Awareness(fakeDoc);
    (fake.meta.get(annaId) as { clock: number }).clock = 1000;
    fake.setLocalState({ user: { name: 'Mallory', color: '#ff0000' } });
    const update = encodeAwarenessUpdate(fake, [annaId]);
    const vp = v.provider as unknown as { sealPresence(u: Uint8Array): Promise<Uint8Array>; key: CryptoKey; send(m: unknown): void };
    vp.send({ t: 'awareness', ct: await encrypt(vp.key, await vp.sealPresence(update), aadFor('awareness', docId)) });
    // and an old-style unsigned frame
    vp.send({ t: 'awareness', ct: await encrypt(vp.key, update, aadFor('awareness', docId)) });
    await sleep(800);
    expect((e.awareness.getStates().get(annaId)?.user as { name?: string }).name).toBe('Anna');
    expect(e.provider.stats.rejected).toBeGreaterThan(0);
  });
});

// --- accounts (HS256 test secret made here) ----------------------------------
const secret = crypto.randomBytes(32).toString('hex');
function token(sub: string) {
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const h = b64({ alg: 'HS256', typ: 'JWT' });
  const p = b64({ sub, aud: 'authenticated', role: 'authenticated', exp: Math.floor(Date.now() / 1000) + 600 });
  return `${h}.${p}.${crypto.createHmac('sha256', secret).update(`${h}.${p}`).digest('base64url')}`;
}
const acct = (srv: RunningServer, sub: string) => new AccountIndex({ serverUrl: srv.url, accessToken: () => token(sub), secret: randomBytes(32) });
const post = (srv: RunningServer, sub: string, to: string, body: Record<string, unknown>) =>
  fetch(`${srv.url}/v1/accounts/${encodeURIComponent(to)}/inbox`, { method: 'POST', headers: { authorization: `Bearer ${token(sub)}`, 'content-type': 'application/json' }, body: JSON.stringify(body) });

describe('SEC-11 / SEC-22: inbox', () => {
  it('PoC: messages to accounts without a box key, without a member proof, or from a stranger are refused', async () => {
    const srv = await srvOf('sec11', { jwtSecret: secret, jwtAudience: 'authenticated' });
    const ct = Buffer.alloc(24000, 1).toString('base64url');
    const codes = new Set<number>();
    for (let i = 0; i < 10; i++) codes.add((await post(srv, 'attacker', 'no-such-user-' + i, { ct })).status);
    expect([...codes]).toEqual([404]);
    const bob = acct(srv, 'bob');
    await bob.publishBoxKey();
    const r = await post(srv, 'attacker', 'bob', { ct });
    expect(r.status).toBe(400); // no document / proof
    const rows = srv.store.db.prepare('SELECT COUNT(*) AS n FROM inbox').get() as { n: number };
    const accounts = srv.store.db.prepare('SELECT COUNT(*) AS n FROM accounts').get() as { n: number };
    expect(rows.n).toBe(0);
    expect(accounts.n).toBe(1); // lookups of unknown ids no longer create rows
  });

  it('the inviter must be a member; rate and per-sender caps; the receiver can block', async () => {
    const srv = await srvOf('sec11-flow', { jwtSecret: secret, jwtAudience: 'authenticated', inboxPerSenderCap: 3, inboxPerPairDay: 50, inboxPerSenderHour: 50 });
    const alice = acct(srv, 'alice');
    const bob = acct(srv, 'bob');
    await bob.publishBoxKey();
    const { docId, keys, owner } = await ownerDoc(srv, { accessToken: () => token('alice') });
    // a stranger with only an edit link of the document cannot use it as proof
    const link = await createLink({ serverUrl: srv.url, docId, keys, role: 'edit' });
    const stranger = acct(srv, 'mallory') as unknown as { postInbox(to: string, docId: string, ct: Uint8Array, from: object): Promise<void> };
    await expect(stranger.postInbox('bob', docId, new Uint8Array(40), { signKey: link.keys.signKey })).rejects.toMatchObject({ status: 403, code: 'not_member' });
    // the owner invites: verified sender
    await alice.invite({ source: owner, to: 'bob', role: 'view', fromName: 'Alice' });
    await bob.sync();
    const [inv] = bob.invites();
    expect(inv.sender).toMatchObject({ verified: true, role: 'owner' });
    expect(inv.sender.key).toBe(owner.provider.memberList.find((m) => m.role === 'owner')!.key);
    // an invitation whose signature does not match is shown unverified
    const box = await alice.lookup('bob');
    const forged = await sealToPublicKey(
      box.publicKey,
      utf8(JSON.stringify({ v: 1, kind: 'invite', docId, role: 'edit', keys: inv.keys, fromName: 'Chef', from: { key: inv.sender.key, sig: 'A'.repeat(86) }, at: Date.now() })),
      'office/key-grant/v1|bob',
    );
    await (alice as unknown as { postInbox(to: string, d: string, ct: Uint8Array, f: object): Promise<void> }).postInbox('bob', docId, forged, { memberKey: keys.memberKey });
    await bob.sync();
    const fake = bob.invites().find((x) => x.id !== inv.id)!;
    expect(fake.sender).toMatchObject({ verified: false, reason: 'bad_signature' });
    // per-sender cap in one inbox (3)
    await expect(alice.invite({ source: owner, to: 'bob', role: 'view' })).resolves.toBeTruthy();
    await expect(alice.invite({ source: owner, to: 'bob', role: 'view' })).rejects.toMatchObject({ status: 429, code: 'inbox_full' });
    // block: waiting messages go, new ones are refused
    await bob.block('alice');
    expect(await bob.blocks()).toMatchObject([{ sub: 'alice' }]);
    expect(srv.store.inboxCount('bob')).toBe(0);
    await expect(alice.invite({ source: owner, to: 'bob', role: 'view' })).rejects.toMatchObject({ status: 403, code: 'blocked' });
    expect(await bob.unblock('alice')).toBe(true);
    expect(await alice.invite({ source: owner, to: 'bob', role: 'view' })).toBeTruthy();
    void SyncHttpError;
  });

  it('rate limit per sender account', async () => {
    const srv = await srvOf('sec11-rate', { jwtSecret: secret, jwtAudience: 'authenticated', inboxPerSenderHour: 2 });
    const alice = acct(srv, 'alice');
    for (const s of ['b1', 'b2', 'b3']) await acct(srv, s).publishBoxKey();
    const { owner } = await ownerDoc(srv, { accessToken: () => token('alice') });
    await alice.invite({ source: owner, to: 'b1', role: 'view' });
    await alice.invite({ source: owner, to: 'b2', role: 'view' });
    await expect(alice.invite({ source: owner, to: 'b3', role: 'view' })).rejects.toMatchObject({ status: 429, code: 'rate_limited' });
  });
});
