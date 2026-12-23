import 'fake-indexeddb/auto';
import { afterEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { IndexedDbStore, MemoryStore, createDocument, openDocument, type OpenedDocument } from '../../src/index';
import { client, sleep, testServer, waitFor } from '../helpers';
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
const same = (os: OpenedDocument[]) => {
  const s = os.map((o) => JSON.stringify(o.doc.getText('t').toString()) + JSON.stringify(Object.entries(o.doc.getMap('m').toJSON()).sort()));
  return s.every((x) => x === s[0]);
};

describe('sync over the real server', () => {
  it('concurrent edits of 5 clients converge', async () => {
    const srv = await testServer('converge');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const cs = await Promise.all([0, 1, 2, 3, 4].map(() => client(srv, docId, keys).then(track)));
    await Promise.all(cs.map((c) => c.whenSynced()));
    // everyone types at the same time
    await Promise.all(
      cs.map(async (c, i) => {
        for (let k = 0; k < 40; k++) {
          const t = c.doc.getText('t');
          t.insert(Math.floor(Math.random() * (t.length + 1)), `${i}`);
          c.doc.getMap('m').set(`k${k % 7}`, `${i}-${k}`);
          if (k % 5 === 0) await sleep(1);
        }
      }),
    );
    await waitFor(() => same(cs) && text(cs[0]).length === 200, 15000, 'convergence');
    for (let i = 0; i < 5; i++) expect(text(cs[0]).split(String(i)).length - 1).toBe(40);
    await Promise.all(cs.map((c) => c.whenSynced()));
    expect(cs.every((c) => c.status() === 'synced')).toBe(true);
  });

  it('a client goes offline, edits, comes back, and all converge', async () => {
    const srv = await testServer('offline');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const [a, b, c] = await Promise.all([0, 1, 2].map(() => client(srv, docId, keys).then(track)));
    await Promise.all([a, b, c].map((x) => x.whenSynced()));
    a.doc.getText('t').insert(0, 'base ');
    await waitFor(() => text(b) === 'base ' && text(c) === 'base ');

    const statuses: string[] = [];
    b.onStatus((s) => statuses.push(s));
    b.provider.disconnect();
    expect(b.status()).toBe('offline');
    b.doc.getText('t').insert(5, 'offline-edit ');
    b.doc.getMap('m').set('who', 'b');
    a.doc.getText('t').insert(0, 'online-edit ');
    c.doc.getMap('m').set('c', 1);
    await sleep(200);
    expect(text(a)).not.toContain('offline-edit');
    expect(b.provider.pendingCount).toBeGreaterThan(0);

    b.provider.connect();
    await waitFor(() => same([a, b, c]) && text(a).includes('offline-edit') && text(b).includes('online-edit'), 10000);
    await b.whenSynced();
    expect(b.doc.getMap('m').toJSON()).toEqual({ who: 'b', c: 1 });
    expect(statuses).toContain('connecting');
    expect(statuses[statuses.length - 1]).toBe('synced');
  });

  it('offline-first: IndexedDB keeps state and pending edits across a reload without network', async () => {
    const srv = await testServer('idb');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const store = new IndexedDbStore(indexedDB, 'idb-test-' + Date.now());
    const a = track(await client(srv, docId, keys, { store }));
    await a.whenSynced();
    a.doc.getText('t').insert(0, 'synced part. ');
    await a.whenSynced();
    a.provider.disconnect();
    a.doc.getText('t').insert(13, 'written offline.');
    await a.close();
    opened = opened.filter((o) => o !== a);

    const headBefore = a.integrity().head;
    // "reload": open again, not connected
    const a2 = track(await client(srv, docId, keys, { store, connect: false }));
    expect(text(a2)).toBe('synced part. written offline.');
    expect(a2.provider.pendingCount).toBe(1);
    // the chain position survives the reload (IndexedDB keeps it next to the state)
    expect(a2.integrity().head).toBe(headBefore);

    const b = track(await client(srv, docId, keys));
    await b.whenSynced();
    expect(text(b)).toBe('synced part. ');
    a2.provider.connect();
    await waitFor(() => text(b) === 'synced part. written offline.');
    await a2.whenSynced();
    expect(a2.provider.pendingCount).toBe(0);
    expect(a2.integrity().events).toEqual([]);
    expect(a2.integrity().head).toBe(b.integrity().head);
  });

  it('a late joiner gets the full state from snapshot + log', async () => {
    const srv = await testServer('late');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys, { compactEvery: 0, sendDelay: 0 }));
    await a.whenSynced();
    for (let i = 0; i < 30; i++) {
      a.doc.getText('t').insert(a.doc.getText('t').length, `a${i} `);
      await a.whenSynced();
    }
    expect(await a.provider.compact()).toBe(true);
    for (let i = 30; i < 40; i++) {
      a.doc.getText('t').insert(a.doc.getText('t').length, `a${i} `);
      await a.whenSynced();
    }
    const row = srv.store.getDoc(docId)!;
    expect(row.snap_seq).toBe(30);
    expect(row.head_seq).toBe(40);
    expect([...srv.store.updatesAfter(docId, 0)].length).toBe(10);

    const late = track(await client(srv, docId, keys));
    await late.whenSynced();
    expect(text(late)).toBe(text(a));
    expect(late.provider.seq).toBe(40);
  });

  it('automatic compaction keeps the state identical', async () => {
    const srv = await testServer('compact');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys, { compactEvery: 20, sendDelay: 0 }));
    const b = track(await client(srv, docId, keys, { compactEvery: 20, sendDelay: 0 }));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    for (let i = 0; i < 65; i++) {
      const w = i % 2 ? a : b;
      w.doc.getText('t').insert(0, `${i},`);
      w.doc.getMap('m').set(String(i % 3), i);
      await w.whenSynced();
    }
    await waitFor(() => same([a, b]));
    await waitFor(() => srv.store.getDoc(docId)!.snap_seq === 60, 5000, 'snapshot at 60');
    const before = { t: text(a), m: a.doc.getMap('m').toJSON() };
    expect(a.provider.stats.snapshots + b.provider.stats.snapshots).toBe(3);
    expect([...srv.store.updatesAfter(docId, 0)].length).toBe(5);

    const fresh = track(await client(srv, docId, keys));
    await fresh.whenSynced();
    expect({ t: text(fresh), m: fresh.doc.getMap('m').toJSON() }).toEqual(before);
  });

  it('server restart keeps all data and clients reconnect by themselves', async () => {
    const srv = await testServer('restart');
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    a.doc.getText('t').insert(0, 'before restart');
    await a.whenSynced();
    await a.provider.compact();
    a.doc.getMap('m').set('x', 1);
    await a.whenSynced();
    const v = await a.versions.create('vor dem Neustart');
    const { port, config } = srv;
    await srv.close();
    await waitFor(() => a.status() === 'offline', 5000);
    a.doc.getText('t').insert(0, 'during downtime, ');

    const srv2 = await testServer('restart2', { port, dataDir: config.dataDir });
    servers.push(srv2);
    await waitFor(() => a.status() === 'synced', 15000, 'reconnect');
    const b = track(await client(srv2, docId, keys));
    await b.whenSynced();
    expect(text(b)).toBe('during downtime, before restart');
    expect(b.doc.getMap('m').toJSON()).toEqual({ x: 1 });
    expect((await b.versions.list()).map((x) => x.id)).toEqual([v.id]);
  });

  it('a Y.Doc passed in by the caller is used as is', async () => {
    const srv = await testServer('doc');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const doc = new Y.Doc();
    doc.getText('t').insert(0, 'pre');
    const a = track(await client(srv, docId, keys, { doc }));
    expect(a.doc).toBe(doc);
    await a.whenSynced();
    const b = track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'x', name: 'X', color: '#000' }, store: new MemoryStore() }));
    await waitFor(() => text(b) === 'pre');
  });
});
