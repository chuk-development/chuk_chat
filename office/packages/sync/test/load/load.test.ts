import fs from 'node:fs';
import path from 'node:path';
import { afterEach, expect, it } from 'vitest';
import * as Y from 'yjs';
import { createDocument, type OpenedDocument } from '../../src/index';
import { client, dbBytes, SCRATCH, sleep, testServer, waitFor } from '../helpers';
import type { Config } from '../../../../server/src/config';

const CLIENTS = Number(process.env.LOAD_CLIENTS ?? 20);
const UPDATES = Number(process.env.LOAD_UPDATES ?? 2000);
const results: Record<string, unknown>[] = [];

let cleanup: (() => Promise<void>)[] = [];
afterEach(async () => {
  for (const f of cleanup) await f();
  cleanup = [];
  fs.mkdirSync(SCRATCH, { recursive: true });
  fs.writeFileSync(path.join(SCRATCH, 'load-result.json'), JSON.stringify(results, null, 2));
});

const cases: [string, Partial<Config>][] = [
  // all test clients share 127.0.0.1, so the per-IP limit (300 msg/s) applies to all 20 together
  ['default limits (one IP for all clients)', {}],
  ['per-IP limits raised', { msgRate: 1e6, msgBurst: 1e6, byteRate: 1e9, byteBurst: 1e9 }],
];

it.each(cases)(`load: ${CLIENTS} clients, ${UPDATES} updates, %s`, async (name, cfg) => {
  const srv = await testServer('load', cfg);
  const { docId, keys } = await createDocument(srv.url);
  const cs: OpenedDocument[] = await Promise.all(
    Array.from({ length: CLIENTS }, () => client(srv, docId, keys, { sendDelay: 0, compactEvery: 500, ...(process.env.LOAD_PERSIST_DELAY ? { persistDelay: Number(process.env.LOAD_PERSIST_DELAY) } : {}) })),
  );
  cleanup.push(async () => {
    await Promise.all(cs.map((c) => c.close()));
    await srv.close();
  });
  await Promise.all(cs.map((c) => c.whenSynced()));

  const per = Math.ceil(UPDATES / CLIENTS);
  const t0 = performance.now();
  await Promise.all(
    cs.map(async (c, i) => {
      for (let k = 0; k < per; k++) {
        const t = c.doc.getText('t');
        t.insert(Math.floor(Math.random() * (t.length + 1)), `<${i}:${k}>`);
        await sleep(2); // one Yjs update per edit, not merged locally
      }
    }),
  );
  const tWritten = performance.now() - t0;
  let expectedLen = 0;
  for (let i = 0; i < CLIENTS; i++) for (let k = 0; k < per; k++) expectedLen += `<${i}:${k}>`.length;
  await waitFor(() => cs.every((c) => c.doc.getText('t').length === expectedLen), 90000, 'all clients converged');
  const tConverged = performance.now() - t0;
  const ref = cs[0].doc.getText('t').toString();
  expect(cs.every((c) => c.doc.getText('t').toString() === ref)).toBe(true);
  await Promise.all(cs.map((c) => c.whenSynced()));

  const row = srv.store.getDoc(docId)!;
  const logEntries = [...srv.store.updatesAfter(docId, 0)].length;
  srv.store.checkpoint();
  const sum = (f: (c: OpenedDocument) => number) => cs.reduce((n, c) => n + f(c), 0);

  const t1 = performance.now();
  const late = await client(srv, docId, keys);
  cs.push(late);
  await late.whenSynced();
  const tLate = performance.now() - t1;
  expect(late.doc.getText('t').toString()).toBe(ref);
  expect(dbBytes(srv.store.file).includes(Buffer.from('<3:7>'))).toBe(false);

  const r = {
    case: name,
    date: new Date().toISOString(),
    node: process.version,
    clients: CLIENTS,
    edits: per * CLIENTS,
    serverLogEntries: row.head_seq,
    rateLimitedRetries: sum((c) => c.provider.stats.rateLimited),
    snapshotSeq: row.snap_seq,
    logEntriesAfterSnapshot: logEntries,
    snapshotsMade: sum((c) => c.provider.stats.snapshots),
    writeMs: Math.round(tWritten),
    convergeMs: Math.round(tConverged),
    editsPerSecEndToEnd: Math.round((per * CLIENTS) / (tConverged / 1000)),
    lateJoinerMs: Math.round(tLate),
    textChars: ref.length,
    yjsStateBytes: Y.encodeStateAsUpdate(cs[0].doc).length,
    docBytesOnServer: row.bytes,
    sqliteFileBytes: fs.statSync(srv.store.file).size,
    framesSentByClients: sum((c) => c.provider.stats.sent),
    bytesSentByClients: sum((c) => c.provider.stats.sentBytes),
  };
  results.push(r);
  console.log('LOAD_RESULT ' + JSON.stringify(r));
}, 180000);
