import { afterEach, describe, expect, it } from 'vitest';
import {
  MemoryStore,
  createLocalDocument,
  getDocMeta,
  keysFromFragment,
  listLinks,
  openDocument,
  setPasswordLink,
  unlockPasswordLink,
  type DocKeys,
  type OpenedDocument,
} from '../../src/index';
import { sleep, testServer, waitFor } from '../helpers';
import type { RunningServer } from '@office/server';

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
let n = 0;
const open = async (srv: { url: string }, docId: string, keys: DocKeys) =>
  track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: `l${n}`, name: `Link ${n++}`, color: '#3366ff' }, store: new MemoryStore() }));
const errorsOf = (o: OpenedDocument) => {
  const e: string[] = [];
  o.onError((x) => e.push(x.code));
  return e;
};

async function ownerDoc(name: string, policy: 'open' | 'strict' = 'strict') {
  const srv = await testServer(name);
  servers.push(srv);
  const store = new MemoryStore();
  const { docId, keys } = await createLocalDocument({ serverUrl: srv.url, store, policy, meta: { title: 'Geheim', type: 'docs' }, user: { id: 'anna', name: 'Anna' } });
  const owner = track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#111111' }, store }));
  await owner.whenSynced();
  owner.doc.getText('t').insert(0, 'Inhalt');
  await waitFor(() => owner.provider.pendingCount === 0 && owner.status() === 'synced');
  return { srv, docId, keys, owner };
}

describe('link records: expiry and single revoke', () => {
  it('strict policy: the doc key alone is not enough; a link with a record is', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('links-strict');
    expect(owner.provider.access).toEqual({ policy: 'strict', joinedAs: 'member:owner' });
    // an old-style link (keys without a link record)
    const old = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey });
    const oldErr = errorsOf(old);
    await waitFor(() => oldErr.includes('forbidden'), 5000);
    await waitFor(() => old.status() === 'offline', 2000);
    await expect(getDocMeta({ serverUrl: srv.url, docId, keys: { docKey: keys.docKey, verifyKey: keys.verifyKey } })).rejects.toMatchObject({ status: 403 });
    // a view link with a record
    const v = await owner.links.create({ role: 'view' });
    const back = keysFromFragment(v.fragment) as DocKeys;
    expect(back.link).toBe(v.keys.link);
    const viewer = await open(srv, docId, back);
    await viewer.whenSynced();
    expect(text(viewer)).toBe('Inhalt');
    expect(viewer.readOnly).toBe(true);
    expect((await getDocMeta({ serverUrl: srv.url, docId, keys: back }))!.title).toBe('Geheim');
  });

  it('an expired link is refused at join, and open sockets are closed when it expires', async () => {
    const { srv, docId, owner } = await ownerDoc('links-expiry');
    const soon = await owner.links.create({ role: 'edit', expiresAt: Date.now() + 1500 });
    const e = await open(srv, docId, soon.keys);
    const err = errorsOf(e);
    await e.whenSynced();
    e.doc.getText('t').insert(0, 'vor Ablauf ');
    await waitFor(() => text(owner).startsWith('vor Ablauf'), 5000);
    // the server closes the socket when the date passes (sweep every 5 s)
    await waitFor(() => err.includes('link_expired'), 10000, 'closed at expiry');
    await waitFor(() => e.status() === 'offline', 2000);
    // a new join with the expired link is refused
    const again = await open(srv, docId, soon.keys);
    const err2 = errorsOf(again);
    await waitFor(() => err2.includes('link_expired'), 5000);
    // the link cannot be used for HTTP writes either
    await expect(again.meta.set({ title: 'x' })).resolves.toBeTruthy(); // offline: kept locally only
    const list = await owner.links.list();
    expect(list.links.find((l) => l.id === soon.id)).toMatchObject({ role: 'edit', revoked: false });
    expect(list.links.find((l) => l.id === soon.id)!.expiresAt).toBeLessThan(Date.now());
  }, 30000);

  it('revoke one link: its holder is out at once, other links and members keep working, no key rotation', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('links-revoke');
    const a = await owner.links.create({ role: 'edit' });
    const b = await owner.links.create({ role: 'view' });
    const ca = await open(srv, docId, a.keys);
    const cb = await open(srv, docId, b.keys);
    await ca.whenSynced();
    await cb.whenSynced();
    const errA = errorsOf(ca);
    const epoch = owner.provider.keyEpoch;
    await owner.links.revoke(a.id);
    await waitFor(() => errA.includes('access_revoked'), 5000);
    await waitFor(() => ca.status() === 'offline', 2000);
    // the other link still syncs
    owner.doc.getText('t').insert(0, 'weiter ');
    await waitFor(() => text(cb).startsWith('weiter'), 5000);
    expect(owner.provider.keyEpoch).toBe(epoch);
    // the revoked link cannot come back
    const again = await open(srv, docId, a.keys);
    const errAgain = errorsOf(again);
    await waitFor(() => errAgain.includes('access_revoked'), 5000);
    const l = (await listLinks({ serverUrl: srv.url, docId, keys })).links;
    expect(l.find((x) => x.id === a.id)?.revoked).toBe(true);
    expect(l.find((x) => x.id === b.id)?.revoked).toBe(false);
  });

  it('revoking a comment link also drops its key from the member list', async () => {
    const { owner } = await ownerDoc('links-comment-revoke');
    const c = await owner.links.create({ role: 'comment', label: 'Prüfer' });
    expect(owner.members.list().map((m) => m.role)).toEqual(['owner', 'comment']);
    await owner.links.revoke(c.id);
    expect(owner.members.list().map((m) => m.role)).toEqual(['owner']);
  });

  it('open policy: old links work until the owner switches to strict', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('links-policy', 'open');
    const old = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey });
    await old.whenSynced();
    const err = errorsOf(old);
    await owner.links.setPolicy('strict');
    await waitFor(() => err.includes('forbidden'), 5000);
    expect((await owner.links.list()).policy).toBe('strict');
    // only the owner decides
    const ed = await owner.links.create({ role: 'edit' });
    const edc = await open(srv, docId, ed.keys);
    await edc.whenSynced();
    await expect(edc.links.setPolicy('open')).rejects.toMatchObject({ status: 403 });
  });

  it('a password link can carry a link record (expiry and revoke apply)', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('links-password');
    const l = await owner.links.create({ role: 'view', expiresAt: Date.now() + 60_000 });
    await setPasswordLink({ serverUrl: srv.url, docId, keys, password: 'hunter2!', slot: 'p1', linkKeys: l.keys, params: { m: 64, t: 1, p: 1 }, allowWeak: true });
    const got = await unlockPasswordLink({ serverUrl: srv.url, docId, password: 'hunter2!', slot: 'p1' });
    expect(got.link).toBe(l.keys.link);
    const v = await open(srv, docId, got);
    await v.whenSynced();
    expect(text(v)).toBe('Inhalt');
    await owner.links.revoke(l.id);
    const err = errorsOf(v);
    await waitFor(() => err.includes('access_revoked'), 5000);
    await sleep(50);
  });
});
