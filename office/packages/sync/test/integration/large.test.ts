// A 30 MB document: one big change and one big snapshot, both larger than a
// WebSocket frame (8 MiB). They travel as fragments and the snapshot is
// stored in 1 MiB chunks.
import { afterEach, expect, it } from 'vitest';
import * as Y from 'yjs';
import { randomBytes } from '@office/crypto';
import { createDocument, type OpenedDocument } from '../../src/index';
import { client, testServer, waitFor } from '../helpers';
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

it('a 30 MB document syncs, compacts into a chunked snapshot and loads on a new client', async () => {
  const srv = await testServer('large', { byteBurst: 1 << 30, byteRate: 1 << 30 });
  servers.push(srv);
  const { docId, keys } = await createDocument(srv.url);
  const a = track(await client(srv, docId, keys, { compactEvery: 0 }));
  const b = track(await client(srv, docId, keys, { compactEvery: 0 }));
  await Promise.all([a.whenSynced(), b.whenSynced()]);
  const MB = 1024 * 1024;
  const blobs = [randomBytes(10 * MB), randomBytes(10 * MB), randomBytes(10 * MB)];
  const t0 = performance.now();
  a.doc.transact(() => {
    const m = a.doc.getMap('files');
    blobs.forEach((b, i) => m.set(`part${i}`, b));
    a.doc.getText('t').insert(0, 'Grosses Dokument');
  });
  await a.whenSynced();
  const tUpload = performance.now() - t0;
  await waitFor(() => (b.doc.getMap('files').get('part2') as Uint8Array | undefined)?.length === 10 * MB, 60000, 'b has the data');
  const tRelay = performance.now() - t0;
  expect(Y.encodeStateAsUpdate(a.doc).length).toBeGreaterThan(30 * MB);

  const t1 = performance.now();
  expect(await a.provider.compact()).toBe(true);
  const tSnap = performance.now() - t1;
  await waitFor(() => b.provider.stats.snapshotsVerified === 1, 60000, 'b checked the snapshot');
  const row = srv.store.getDoc(docId)!;
  expect(row.snap_size).toBeGreaterThan(30 * MB);
  const chunks = (srv.store.db.prepare('SELECT COUNT(*) AS n, MAX(LENGTH(data)) AS mx FROM snap_chunks WHERE doc_id = ?').get(docId) as { n: number; mx: number });
  expect(chunks.n).toBeGreaterThanOrEqual(30);
  expect(chunks.mx).toBeLessThanOrEqual(MB);
  expect(srv.store.logEntries(docId)).toBe(0);

  const t2 = performance.now();
  const c = track(await client(srv, docId, keys));
  await c.whenSynced();
  const tLoad = performance.now() - t2;
  const files = c.doc.getMap('files');
  blobs.forEach((x, i) => expect((files.get(`part${i}`) as Uint8Array).length).toBe(x.length));
  expect(Buffer.compare(Buffer.from(files.get('part1') as Uint8Array), Buffer.from(blobs[1]))).toBe(0);
  expect(c.doc.getText('t').toString()).toBe('Grosses Dokument');
  for (const o of [a, b, c]) expect(o.integrity().events).toEqual([]);
  console.log('LARGE_RESULT ' + JSON.stringify({ mb: 30, uploadMs: Math.round(tUpload), relayMs: Math.round(tRelay), snapshotMs: Math.round(tSnap), loadMs: Math.round(tLoad), chunks: chunks.n }));
}, 180000);
