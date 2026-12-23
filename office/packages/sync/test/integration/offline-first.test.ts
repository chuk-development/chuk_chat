import { afterEach, describe, expect, it } from 'vitest';
import type { AddressInfo } from 'node:net';
import { createRequire } from 'node:module';
import {
  MemoryStore,
  configure,
  createLink,
  createLocalDocument,
  ensureRegistered,
  getDocMeta,
  onRegistration,
  openDocument,
  pendingRegistrations,
  registerPending,
  registrationState,
  type OpenedDocument,
} from '../../src/index';
import { Writer } from '../../src/protocol';
import { hs256, sleep, testServer, waitFor } from '../helpers';
import type { RunningServer } from '@office/server';

let servers: RunningServer[] = [];
let opened: OpenedDocument[] = [];
let others: { close(): void }[] = [];
afterEach(async () => {
  await Promise.all(opened.map((o) => o.close()));
  opened = [];
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
  for (const o of others) o.close();
  others = [];
  configure({ accessToken: undefined });
});
// `ws` is a dependency of the server package, not of this one
interface MiniWs {
  on(ev: 'message', cb: () => void): void;
  send(b: Uint8Array): void;
}
interface MiniWss {
  on(ev: 'connection', cb: (ws: MiniWs) => void): void;
  once(ev: 'listening', cb: () => void): void;
  address(): unknown;
  close(): void;
}
const { WebSocketServer } = createRequire(new URL('../../../../server/package.json', import.meta.url))('ws') as {
  WebSocketServer: new (o: { port: number; host: string }) => MiniWss;
};
const track = <T extends OpenedDocument>(o: T) => (opened.push(o), o);
const text = (o: OpenedDocument) => o.doc.getText('t').toString();
const user = (i: number) => ({ id: `u${i}`, name: `User ${i}`, color: '#3366ff' });
const SECRET = 'jwt-secret-for-the-office-tests-0123456789';

/** A URL where nothing listens (connection refused at once). */
const DEAD = 'http://127.0.0.1:9';

describe('offline-first creation', () => {
  it('a new document works at once without a server; it registers later and syncs', async () => {
    const store = new MemoryStore();
    const t0 = Date.now();
    const { docId, keys, registered } = await createLocalDocument({ serverUrl: DEAD, store, meta: { title: 'Offline', type: 'docs', ownerName: 'Anna' }, user: { id: 'anna', name: 'Anna' } });
    expect(Date.now() - t0).toBeLessThan(2000);
    expect(await registered).toBe('local');
    expect(keys.memberKey).toBeTruthy();
    expect(keys.role).toBe('owner');
    expect(await pendingRegistrations(store)).toEqual([docId]);

    // edit locally, title from the local record, no server
    const a = track(await openDocument({ serverUrl: DEAD, docId, keys, user: user(1), store }));
    expect(a.meta.get()?.title).toBe('Offline');
    a.doc.getText('t').insert(0, 'written before any server existed');
    await a.meta.set({ title: 'Offline umbenannt' });
    expect(a.meta.get()?.title).toBe('Offline umbenannt');
    expect(a.status()).not.toBe('synced');
    await a.close();

    // later a server appears: reopen against it, registration and sync run in the background
    const srv = await testServer('offline-create');
    servers.push(srv);
    expect(srv.store.getDoc(docId)).toBeUndefined();
    const a2 = track(await openDocument({ serverUrl: srv.url, docId, keys, user: user(1), store }));
    expect(text(a2)).toBe('written before any server existed');
    await a2.whenSynced();
    expect(a2.status()).toBe('synced');
    expect(srv.store.getDoc(docId)).toBeTruthy();
    expect(registrationState(docId)).toBe('registered');
    expect(await pendingRegistrations(store)).toEqual([]);

    // a second person gets the content and the renamed title (through a link record: new documents are strict)
    const view = await createLink({ serverUrl: srv.url, docId, keys, role: 'view' });
    const b = track(await openDocument({ serverUrl: srv.url, docId, keys: view.keys, user: user(2), store: new MemoryStore() }));
    await b.whenSynced();
    await waitFor(() => text(b) === 'written before any server existed');
    expect((await getDocMeta({ serverUrl: srv.url, docId, keys }))!.title).toBe('Offline umbenannt');
    expect(b.provider.memberList.map((m) => m.role)).toEqual(['owner']);
  });

  it('registration is queued, idempotent and survives being sent twice', async () => {
    const srv = await testServer('offline-queue');
    servers.push(srv);
    const store = new MemoryStore();
    const states: string[] = [];
    const off = onRegistration((_, s) => states.push(s));
    const docs = await Promise.all([0, 1, 2].map(() => createLocalDocument({ store, register: false, meta: { title: 'x', type: 'sheets' } })));
    expect((await pendingRegistrations(store)).length).toBe(3);
    const bodies = await Promise.all(docs.map((d) => store.kvGet!(`reg:${d.docId}`) as Promise<{ body: unknown }>));
    const res = await registerPending({ serverUrl: srv.url, store });
    expect(Object.values(res)).toEqual(['registered', 'registered', 'registered']);
    // sent again (another tab, a retry after a lost answer): still fine, nothing changes
    for (const b of bodies) {
      const r = await fetch(`${srv.url}/v1/docs`, { method: 'POST', body: JSON.stringify(b.body) });
      expect(r.status).toBe(200);
      expect(await r.json()).toMatchObject({ existing: true });
    }
    off();
    expect(states).toContain('registering');
    expect(states.filter((s) => s === 'registered').length).toBe(3);
    for (const d of docs) expect(srv.store.getDoc(d.docId)?.roster_rev).toBe(1);
  });

  it('sharing a document that is not registered: ensureRegistered gives a clear state', async () => {
    const store = new MemoryStore();
    const { docId } = await createLocalDocument({ store, register: false });
    await expect(ensureRegistered(docId, { serverUrl: DEAD, store })).rejects.toMatchObject({ code: 'offline' });
    expect(registrationState(docId)).toBe('local');
    const srv = await testServer('offline-share');
    servers.push(srv);
    await ensureRegistered(docId, { serverUrl: srv.url, store });
    expect(registrationState(docId)).toBe('registered');
  });

  it('a server with accounts: the registration waits for a sign-in, then goes through (runtime token)', async () => {
    const srv = await testServer('offline-auth', { jwtSecret: SECRET });
    servers.push(srv);
    const store = new MemoryStore();
    const { docId, keys } = await createLocalDocument({ store, register: false });
    const errors: string[] = [];
    const a = track(await openDocument({ docId, keys, user: user(1), store, serverUrl: srv.url, followConfig: true }));
    a.onError((e) => errors.push(e.code));
    a.doc.getText('t').insert(0, 'needs an account');
    await waitFor(() => errors.includes('auth_required'));
    expect(registrationState(docId)).toBe('auth_required');
    expect(a.status()).toBe('offline');
    configure({ accessToken: () => hs256(SECRET, { sub: 'alice' }) });
    await a.whenSynced();
    expect(srv.store.getDoc(docId)!.owner).toBe('alice');
  });
});

describe('status', () => {
  it('reaches synced against a real server (new document, reopen, second client)', async () => {
    const srv = await testServer('status-synced');
    servers.push(srv);
    const store = new MemoryStore();
    const { docId, keys } = await createLocalDocument({ serverUrl: srv.url, store });
    const seen: string[] = [];
    const a = track(await openDocument({ serverUrl: srv.url, docId, keys, user: user(1), store }));
    a.onStatus((s) => seen.push(s));
    await waitFor(() => a.status() === 'synced', 5000, 'synced');
    a.doc.getText('t').insert(0, 'x');
    await waitFor(() => a.status() === 'synced' && a.provider.pendingCount === 0, 5000);
    expect(seen).toContain('synced');
    const b = track(await openDocument({ serverUrl: srv.url, docId, keys, user: user(2), store: new MemoryStore() }));
    await waitFor(() => b.status() === 'synced', 5000, 'second synced');
  });

  it('a server with another protocol: status goes offline with bad_proto instead of hanging at connecting', async () => {
    // like the protocol 1 server the Flutter test ran: it answers HELLO with an error frame and keeps the socket open
    const wss = new WebSocketServer({ port: 0, host: '127.0.0.1' });
    others.push(wss);
    wss.on('connection', (ws) => ws.on('message', () => ws.send(new Writer().u8(0x4f).uint(0).str('bad_message').str('trailing bytes').done())));
    await new Promise<void>((r) => wss.once('listening', () => r()));
    const url = `http://127.0.0.1:${(wss.address() as AddressInfo).port}`;
    const store = new MemoryStore();
    const { docId, keys } = await createLocalDocument({ store, register: false });
    // pretend it is registered there
    await store.kvDelete!(`reg:${docId}`);
    const errors: string[] = [];
    const a = track(await openDocument({ serverUrl: url, docId, keys, user: user(1), store }));
    a.onError((e) => errors.push(e.code));
    await waitFor(() => errors.includes('bad_proto'), 5000, 'bad_proto');
    await waitFor(() => a.status() === 'offline', 2000);
    await sleep(300);
    expect(a.status()).toBe('offline');
  });

  it('a server that never answers HELLO: handshake timeout, then reconnect', async () => {
    const wss = new WebSocketServer({ port: 0, host: '127.0.0.1' });
    others.push(wss);
    let conns = 0;
    wss.on('connection', () => conns++);
    await new Promise<void>((r) => wss.once('listening', () => r()));
    const url = `http://127.0.0.1:${(wss.address() as AddressInfo).port}`;
    const errors: string[] = [];
    const store = new MemoryStore();
    const { docId, keys } = await createLocalDocument({ store, register: false });
    await store.kvDelete!(`reg:${docId}`);
    const a = track(await openDocument({ serverUrl: url, docId, keys, user: user(1), store, handshakeTimeout: 300 }));
    a.onError((e) => errors.push(e.code));
    await waitFor(() => errors.includes('handshake_timeout'), 3000);
    await waitFor(() => conns >= 2, 5000, 'reconnect');
  });

  it('runtime config: configure({ serverUrl }) moves open documents to another server', async () => {
    const s1 = await testServer('config-1');
    const s2 = await testServer('config-2');
    servers.push(s1, s2);
    configure({ serverUrl: s1.url });
    const store = new MemoryStore();
    const { docId, keys } = await createLocalDocument({ store });
    const a = track(await openDocument({ docId, keys, user: user(1), store }));
    a.doc.getText('t').insert(0, 'on server 1');
    await waitFor(() => a.status() === 'synced' && a.provider.pendingCount === 0, 5000);
    expect(s1.store.getDoc(docId)).toBeTruthy();
    // the host sends another URL (the doc is unknown there: not_found), then the right one again
    const errors: string[] = [];
    a.onError((e) => errors.push(e.code));
    configure({ serverUrl: s2.url });
    expect(a.provider.serverUrl).toBe(s2.url);
    await waitFor(() => errors.includes('not_found'), 5000);
    configure({ serverUrl: s1.url });
    await waitFor(() => a.status() === 'synced', 5000);
    a.doc.getText('t').insert(0, 'back ');
    await waitFor(() => a.status() === 'synced' && a.provider.pendingCount === 0, 5000);
    expect(s1.store.getDoc(docId)!.head_seq).toBeGreaterThanOrEqual(3);
  });
});
