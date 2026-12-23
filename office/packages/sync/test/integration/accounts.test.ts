import { afterEach, describe, expect, it } from 'vitest';
import { randomBytes, shareUrl, encodeShareFragment, sealToPublicKey, utf8 } from '@office/crypto';
import {
  AccountIndex,
  MemoryStore,
  SyncHttpError,
  createDocument,
  keysFromFragment,
  setPasswordLink,
  unlockPasswordLink,
  type DocKeys,
  type OpenedDocument,
} from '../../src/index';
import { client, dbBytes, hs256, sleep, testServer, waitFor } from '../helpers';
import type { RunningServer } from '@office/server';

const SECRET = 'jwt-secret-for-the-office-tests-0123456789';
let servers: RunningServer[] = [];
let opened: OpenedDocument[] = [];
afterEach(async () => {
  await Promise.all(opened.map((o) => o.close()));
  opened = [];
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});
const track = <T extends OpenedDocument>(o: T) => (opened.push(o), o);
const text = (o: OpenedDocument) => o.doc.getText('t').toString();
const tok = (sub: string) => hs256(SECRET, { sub });
const FAST = { m: 64, t: 1, p: 1 };

async function accountServer(name: string, cfg = {}) {
  const srv = await testServer(name, { jwtSecret: SECRET, ...cfg });
  servers.push(srv);
  return srv;
}

describe('accounts and quotas', () => {
  it('creating needs an account; opening a shared link does not', async () => {
    const srv = await accountServer('acct-create');
    await expect(createDocument(srv.url)).rejects.toMatchObject({ status: 401, code: 'auth_required' });
    const { docId, keys } = await createDocument(srv.url, { accessToken: () => tok('alice') });
    // someone with only the link (no account) opens and edits
    const anon = track(await client(srv, docId, keys));
    await anon.whenSynced();
    anon.doc.getText('t').insert(0, 'ohne Konto');
    await anon.whenSynced();
    expect(srv.store.getDoc(docId)!.owner).toBe('alice');
    const acc = await new AccountIndex({ serverUrl: srv.url, accessToken: tok('alice'), secret: randomBytes(32) }).account();
    expect(acc.docs).toBe(1);
    expect(acc.bytes).toBeGreaterThan(0);
  });

  it('per-account storage quota: edits and blobs beyond it are refused, other accounts are not affected', async () => {
    const srv = await accountServer('acct-quota', { quotaBytes: 64 * 1024 });
    const { docId, keys } = await createDocument(srv.url, { accessToken: tok('alice') });
    const errors: string[] = [];
    const a = track(await client(srv, docId, keys, { compactEvery: 0 }));
    a.onError((e) => errors.push(e.code));
    await a.whenSynced();
    a.doc.getText('t').insert(0, 'x'.repeat(30 * 1024));
    await a.whenSynced();
    a.doc.getText('t').insert(0, 'y'.repeat(40 * 1024));
    await waitFor(() => errors.includes('quota_exceeded'));
    await expect(a.putBlob(randomBytes(50 * 1024), 'image/png')).rejects.toMatchObject({ status: 403, code: 'quota_exceeded' });
    const other = await createDocument(srv.url, { accessToken: tok('bob') });
    const b = track(await client(srv, other.docId, other.keys));
    await b.whenSynced();
    b.doc.getText('t').insert(0, 'z'.repeat(30 * 1024));
    await b.whenSynced();
    expect(srv.metrics.quota_rejects_total).toBeGreaterThanOrEqual(2);
  });
});

describe('encrypted account index', () => {
  it('two devices of one account see the same list; the server sees neither titles nor doc ids', async () => {
    const srv = await accountServer('acct-index');
    const secret = randomBytes(32); // e.g. derived from the chuk_chat user key
    const laptop = new AccountIndex({ serverUrl: srv.url, accessToken: () => tok('alice'), secret });
    const phone = new AccountIndex({ serverUrl: srv.url, accessToken: () => tok('alice'), secret });
    const d1 = await createDocument(srv.url, { accessToken: tok('alice') });
    const d2 = await createDocument(srv.url, { accessToken: tok('alice') });
    const T1 = 'Steuererklaerung-GEHEIM-2026';
    await laptop.put({ docId: d1.docId, keys: d1.keys, title: T1, type: 'sheets', role: 'owner', addedAt: Date.now() });
    await laptop.put({ docId: d2.docId, keys: d2.keys, title: 'Brief', type: 'docs', role: 'owner', addedAt: Date.now() });
    const list = await phone.sync();
    expect(list.map((e) => e.title).sort()).toEqual(['Brief', T1].sort());
    const e1 = list.find((e) => e.docId === d1.docId)!;
    expect(e1.keys).toEqual(d1.keys);
    // the phone renames, the laptop sees it; the laptop removes one, the phone sees it
    await phone.put({ ...e1, title: 'Steuer 2026', starred: true });
    expect((await laptop.sync()).find((e) => e.docId === d1.docId)).toMatchObject({ title: 'Steuer 2026', starred: true });
    await laptop.remove(d2.docId);
    expect((await phone.sync()).map((e) => e.docId)).toEqual([d1.docId]);
    // the keys from the index open the document
    const o = track(await client(srv, e1.docId, e1.keys as DocKeys));
    await o.whenSynced();
    // another account (or a wrong secret) sees nothing
    expect(await new AccountIndex({ serverUrl: srv.url, accessToken: tok('mallory'), secret }).sync()).toEqual([]);
    expect(await new AccountIndex({ serverUrl: srv.url, accessToken: tok('alice'), secret: randomBytes(32) }).sync()).toEqual([]);
    srv.store.checkpoint();
    const raw = dbBytes(srv.store.file);
    for (const s of [T1, 'Steuer 2026', 'GEHEIM', d1.keys.docKey, d1.keys.signKey]) expect(raw.includes(Buffer.from(s))).toBe(false);
    const rows = srv.store.db.prepare('SELECT entry_id FROM index_entries').all() as { entry_id: string }[];
    for (const r of rows) expect([d1.docId, d2.docId]).not.toContain(r.entry_id);
  });
});

describe('revoke by key rotation', () => {
  it('old links stop working, the new link works, members keep access through their inbox, history stays', async () => {
    const srv = await accountServer('rotate');
    const ownerIdx = new AccountIndex({ serverUrl: srv.url, accessToken: () => tok('owner'), secret: randomBytes(32) });
    const memberIdx = new AccountIndex({ serverUrl: srv.url, accessToken: () => tok('member'), secret: randomBytes(32) });
    const leaverIdx = new AccountIndex({ serverUrl: srv.url, accessToken: () => tok('leaver'), secret: randomBytes(32) });
    await memberIdx.publishBoxKey();
    await leaverIdx.publishBoxKey();
    const { docId, keys } = await createDocument(srv.url, { accessToken: tok('owner'), meta: { title: 'Plan', type: 'docs' } });
    const viewKeys = { docKey: keys.docKey, verifyKey: keys.verifyKey };
    await ownerIdx.put({ docId, keys, role: 'owner', title: 'Plan', addedAt: Date.now() });
    await memberIdx.put({ docId, keys, role: 'edit', title: 'Plan', addedAt: Date.now() });
    await leaverIdx.put({ docId, keys: viewKeys, role: 'view', title: 'Plan', addedAt: Date.now() });

    const ownerStore = new MemoryStore();
    const owner = track(await client(srv, docId, keys, { store: ownerStore }));
    const member = track(await client(srv, docId, keys));
    const leaver = track(await client(srv, docId, viewKeys));
    await Promise.all([owner, member, leaver].map((o) => o.whenSynced()));
    owner.doc.getText('t').insert(0, 'Version eins. ');
    await owner.whenSynced();
    const v1 = await owner.versions.create('vor dem Entzug');
    member.doc.getText('t').insert(text(member).length, 'Vom Mitglied. ');
    await member.whenSynced();
    await setPasswordLink({ serverUrl: srv.url, docId, keys, password: 'pw', params: FAST, allowWeak: true });
    await waitFor(() => text(owner) === 'Version eins. Vom Mitglied. ' && text(leaver) === text(owner));
    const oldFragment = encodeShareFragment({ kind: 'key', docKey: keys.docKey, verifyKey: keys.verifyKey });

    const errs = { member: [] as string[], leaver: [] as string[] };
    member.onError((e) => errs.member.push(e.code));
    leaver.onError((e) => errs.leaver.push(e.code));
    const res = await owner.rotate({ index: ownerIdx, members: [{ sub: 'member', role: 'edit' }] });
    expect(res.epoch).toBe(1);
    expect(res.delivered).toEqual(['member']);
    expect(res.keys.docKey).not.toBe(keys.docKey);
    expect(res.keys.verifyKey).not.toBe(keys.verifyKey);
    // everyone who had the document open is disconnected
    await waitFor(() => errs.member.includes('rotated') && errs.leaver.includes('rotated'), 5000, 'rotated');

    // old links: key link and password link are dead
    const errors: string[] = [];
    const old = track(await client(srv, docId, keysFromFragment(oldFragment) as DocKeys));
    old.onError((e) => errors.push(e.code));
    await waitFor(() => errors.includes('not_found'), 5000, 'old link refused');
    await expect(unlockPasswordLink({ serverUrl: srv.url, docId, password: 'pw' })).rejects.toMatchObject({ status: 404 });
    // the leaver's old view keys are dead too (and a reconnect does not help)
    const again = track(await client(srv, docId, viewKeys));
    const e2: string[] = [];
    again.onError((e) => e2.push(e.code));
    await waitFor(() => e2.includes('not_found'));

    // the owner: index has the new keys; reopening with the same local store links the chain through the epoch record
    const ownEntry = await ownerIdx.get(docId);
    expect(ownEntry).toMatchObject({ epoch: 1, keys: res.keys });
    const owner2 = track(await client(srv, docId, res.keys, { store: ownerStore }));
    await owner2.whenSynced();
    expect(text(owner2)).toBe('Version eins. Vom Mitglied. ');
    expect(owner2.integrity().events).toEqual([]);
    expect(owner2.integrity().epoch).toBe(1);
    expect(owner2.meta.get()?.title).toBe('Plan');

    // the member gets the new keys from the inbox and keeps editing
    const mList = await memberIdx.sync();
    const mEntry = mList.find((e) => e.docId === docId)!;
    expect(mEntry).toMatchObject({ epoch: 1, role: 'edit' });
    expect(mEntry.keys.signKey).toBe(res.keys.signKey);
    const member2 = track(await client(srv, docId, mEntry.keys as DocKeys));
    await member2.whenSynced();
    member2.doc.getText('t').insert(text(member2).length, 'Nach dem Entzug.');
    await member2.whenSynced();
    await waitFor(() => text(owner2).endsWith('Nach dem Entzug.'));
    // the leaver got nothing
    expect((await leaverIdx.sync()).find((e) => e.docId === docId)!.epoch ?? 0).toBe(0);

    // versions from before the rotation stay readable (key history)
    const versions = await member2.versions.list();
    expect(versions.map((v) => v.id)).toContain(v1.id);
    expect(versions.find((v) => v.id === v1.id)).toMatchObject({ label: 'vor dem Entzug', epoch: 0 });
    expect((await member2.versions.load(v1.id)).getText('t').toString()).toBe('Version eins. ');
    expect(member2.integrity().events).toEqual([]);

    // a brand new link for the new keys works
    const link = shareUrl('https://office.chuk.chat', docId, { kind: 'key', docKey: res.keys.docKey, verifyKey: res.keys.verifyKey });
    const fresh = track(await client(srv, docId, keysFromFragment(link) as DocKeys));
    await fresh.whenSynced();
    expect(text(fresh)).toBe(text(owner2));
    expect(fresh.integrity().events).toEqual([]);
  });

  it('a forged key grant in the inbox is ignored', async () => {
    const srv = await accountServer('rotate-forge');
    const memberIdx = new AccountIndex({ serverUrl: srv.url, accessToken: () => tok('member'), secret: randomBytes(32) });
    const evilIdx = new AccountIndex({ serverUrl: srv.url, accessToken: () => tok('evil'), secret: randomBytes(32) });
    await memberIdx.publishBoxKey();
    const { docId, keys } = await createDocument(srv.url, { accessToken: tok('member') });
    await memberIdx.put({ docId, keys, role: 'edit', addedAt: Date.now() });
    const other = await createDocument(srv.url, { accessToken: tok('evil') });
    // the attacker sends its own document's keys, claiming a rotation of the member's doc
    const grant = {
      docId,
      epoch: 1,
      keys: other.keys,
      role: 'edit' as const,
      rotation: { docId, oldEpoch: 0, newEpoch: 1, startSeq: 0, prevHead: 'A'.repeat(43), newReadHash: 'A'.repeat(43), keyHistoryHash: 'A'.repeat(43), sigOld: 'A'.repeat(86), oldVerifyKey: keys.verifyKey },
    };
    // protocol 4 (SEC-11): the server already refuses it (no member proof for that document)
    await expect(evilIdx.sendKeyGrant('member', grant)).rejects.toMatchObject({ status: 403 });
    // a hostile server delivers it anyway: the client still refuses it
    const box = await evilIdx.lookup('member');
    const ct = await sealToPublicKey(box.publicKey, utf8(JSON.stringify({ v: 1, kind: 'doc-key', ...grant })), 'office/key-grant/v1|member');
    srv.store.inboxPut('member', 'evil', ct, docId);
    const res = await memberIdx.processInbox();
    expect(res.applied).toEqual([]);
    expect(res.rejected.length).toBe(1);
    expect((await memberIdx.get(docId))!.keys).toEqual(keys);
    await sleep(10);
  });
});
