// Runs @office/sync inside headless system Chrome (two contexts = two users):
// IndexedDB store, native WebCrypto Ed25519, browser WebSocket.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { chromium, type Browser } from 'playwright-core';
import { afterAll, beforeAll, expect, it } from 'vitest';
import type { RunningServer } from '@office/server';
import { SCRATCH, testServer } from '../helpers';

const here = path.dirname(fileURLToPath(import.meta.url));
let browser: Browser;
let srv: RunningServer;
let bundle: string;

beforeAll(async () => {
  const r = await build({
    entryPoints: [path.join(here, 'entry.ts')],
    bundle: true,
    format: 'iife',
    platform: 'browser',
    target: 'es2022',
    write: false,
    alias: {
      '@office/crypto': path.resolve(here, '../../../crypto/src/index.ts'),
    },
  });
  bundle = r.outputFiles[0].text;
  srv = await testServer('browser');
  browser = await chromium.launch({ channel: 'chrome', headless: true });
});
afterAll(async () => {
  await browser?.close();
  await srv?.close();
});

it('two Chrome users edit, see presence, and the IndexedDB copy works offline', async () => {
  const ctxA = await browser.newContext();
  const ctxB = await browser.newContext();
  const a = await ctxA.newPage();
  const b = await ctxB.newPage();
  for (const p of [a, b]) {
    await p.goto(srv.url + '/health');
    await p.addScriptTag({ content: bundle });
  }
  const { docId, keys } = await a.evaluate(async (url) => {
    const s = (window as any).officeSync;
    const created = await s.createDocument(url);
    const o = await s.openDocument({ serverUrl: url, docId: created.docId, keys: created.keys, user: { id: 'a', name: 'Anna', color: '#e11d48' } });
    (window as any).o = o;
    await o.whenSynced();
    o.doc.getText('t').insert(0, 'Hallo aus Chrome A');
    o.awareness.setLocalStateField('cursor', { pos: 5 });
    await o.whenSynced();
    return created;
  }, srv.url);

  const seen = await b.evaluate(
    async ({ url, docId, keys }) => {
      const s = (window as any).officeSync;
      const o = await s.openDocument({ serverUrl: url, docId, keys, user: { id: 'b', name: 'Ben', color: '#2563eb' } });
      (window as any).o = o;
      await o.whenSynced();
      for (let i = 0; i < 200; i++) {
        const st = [...o.awareness.getStates().values()].find((x: any) => x.user?.name === 'Anna') as any;
        if (o.doc.getText('t').toString() === 'Hallo aus Chrome A' && st?.cursor?.pos === 5) break;
        await new Promise((r) => setTimeout(r, 25));
      }
      o.doc.getText('t').insert(o.doc.getText('t').length, ' und B');
      await o.whenSynced();
      const anna = [...o.awareness.getStates().values()].find((x: any) => x.user?.name === 'Anna') as any;
      return { text: o.doc.getText('t').toString(), anna: anna?.user, cursor: anna?.cursor, status: o.status() };
    },
    { url: srv.url, docId, keys },
  );
  expect(seen).toEqual({ text: 'Hallo aus Chrome A und B', anna: { id: 'a', name: 'Anna', color: '#e11d48' }, cursor: { pos: 5 }, status: 'synced' });

  await a.waitForFunction(() => (window as any).o.doc.getText('t').toString() === 'Hallo aus Chrome A und B');

  // both see the same history head; nothing was reported
  const fpA = await a.evaluate(() => (window as any).o.integrity());
  const fpB = await b.evaluate(() => (window as any).o.integrity());
  expect(fpA.ok && fpB.ok).toBe(true);
  expect(fpA.fingerprint).toBe(fpB.fingerprint);

  // the browser 'offline' event drops the socket at once; 'online' brings it back
  const net = await b.evaluate(async () => {
    const o = (window as any).o;
    window.dispatchEvent(new Event('offline'));
    const right = o.status();
    window.dispatchEvent(new Event('online'));
    await o.whenSynced();
    return { right, after: o.status() };
  });
  expect(net).toEqual({ right: 'offline', after: 'synced' });

  // closing the page removes our presence at once (no 30 s timeout); coming back restores it
  await b.evaluate(() => window.dispatchEvent(new Event('pagehide')));
  await a.waitForFunction(() => ![...(window as any).o.awareness.getStates().values()].some((x: any) => x?.user?.name === 'Ben'), null, { timeout: 3000 });
  await b.evaluate(() => window.dispatchEvent(new Event('pageshow')));
  await a.waitForFunction(() => [...(window as any).o.awareness.getStates().values()].some((x: any) => x?.user?.name === 'Ben'), null, { timeout: 3000 });

  // reload page B and open without network: the IndexedDB copy has the text
  await b.evaluate(() => (window as any).o.close());
  await b.reload();
  await b.addScriptTag({ content: bundle });
  const offline = await b.evaluate(
    async ({ url, docId, keys }) => {
      const s = (window as any).officeSync;
      const o = await s.openDocument({ serverUrl: url, docId, keys, user: { id: 'b', name: 'Ben', color: '#2563eb' }, connect: false });
      return { text: o.doc.getText('t').toString(), status: o.status(), idb: typeof indexedDB };
    },
    { url: srv.url, docId, keys },
  );
  expect(offline).toEqual({ text: 'Hallo aus Chrome A und B', status: 'offline', idb: 'object' });

  // Chrome has native Ed25519 in WebCrypto
  const native = await a.evaluate(async () => {
    try {
      await crypto.subtle.generateKey({ name: 'Ed25519' }, false, ['sign', 'verify']);
      return true;
    } catch {
      return false;
    }
  });
  fs.mkdirSync(SCRATCH, { recursive: true });
  fs.writeFileSync(path.join(SCRATCH, 'browser-result.json'), JSON.stringify({ seen, offline, nativeEd25519: native, chrome: browser.version() }, null, 2));
  await ctxA.close();
  await ctxB.close();
});
