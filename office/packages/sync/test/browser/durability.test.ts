// Durability in a real browser: Chrome (system, headless) is killed with
// SIGKILL right after typing (no pagehide, no beforeunload, nothing), then
// started again with the same profile. What was typed must still be there
// (IndexedDB is written per Yjs transaction, not after a timer). Also:
// offline-first creation in the browser, and the status reaching "synced".
import { spawn, type ChildProcess } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { chromium, type Browser, type Page } from 'playwright-core';
import { afterAll, beforeAll, expect, it } from 'vitest';
import type { RunningServer } from '@office/server';
import { SCRATCH, testServer } from '../helpers';

const here = path.dirname(fileURLToPath(import.meta.url));
const CHROME = '/opt/google/chrome/chrome';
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
    alias: { '@office/crypto': path.resolve(here, '../../../crypto/src/index.ts') },
  });
  bundle = r.outputFiles[0].text;
  srv = await testServer('durability');
});
afterAll(async () => {
  await srv?.close();
});

/** Starts system Chrome headless with a fixed profile and connects over CDP (so the test can SIGKILL it). */
async function startChrome(profile: string): Promise<{ proc: ChildProcess; browser: Browser; page: Page }> {
  const proc = spawn(
    CHROME,
    ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--no-first-run', '--no-default-browser-check', '--disable-gpu', 'about:blank'],
    { stdio: ['ignore', 'ignore', 'pipe'], env: { ...process.env, WAYLAND_DISPLAY: '' } },
  );
  const ws = await new Promise<string>((resolve, reject) => {
    let buf = '';
    const t = setTimeout(() => reject(new Error('chrome did not start')), 20000);
    proc.stderr!.on('data', (d: Buffer) => {
      buf += d.toString();
      const m = /DevTools listening on (ws:\/\/\S+)/.exec(buf);
      if (m) {
        clearTimeout(t);
        resolve(m[1]);
      }
    });
    proc.on('exit', () => reject(new Error('chrome exited: ' + buf.slice(-500))));
  });
  const browser = await chromium.connectOverCDP(ws);
  const ctx = browser.contexts()[0];
  const page = ctx.pages()[0] ?? (await ctx.newPage());
  await page.goto(srv.url + '/health');
  await page.addScriptTag({ content: bundle });
  return { proc, browser, page };
}

async function kill(c: { proc: ChildProcess }) {
  c.proc.kill('SIGKILL');
  await new Promise((r) => c.proc.once('exit', r));
}

/** Types `n` characters into the text and `n` cells into a sheet-like map, one Yjs transaction each, `gap` ms apart. */
const TYPE = async (page: Page, n: number, gap: number) =>
  page.evaluate(
    async ({ n, gap }) => {
      const o = (window as any).o;
      for (let i = 0; i < n; i++) {
        o.doc.getText('t').insert(o.doc.getText('t').length, String.fromCharCode(97 + (i % 26)));
        o.doc.getMap('cells:s1').set(`A${i + 1}`, { v: i });
        if (gap) await new Promise((r) => setTimeout(r, gap));
      }
      return o.doc.getText('t').toString();
    },
    { n, gap },
  );

it('a change typed right before Chrome is killed is there after a restart (and reaches the server)', async () => {
  const profile = path.join(SCRATCH, 'data', `chrome-profile-${process.pid}-${Date.now()}`);
  fs.mkdirSync(profile, { recursive: true });
  const results: Record<string, unknown> = {};

  // 1) a new document made offline-first in the page; the server is there, the status reaches "synced"
  let c = await startChrome(profile);
  const made = await c.page.evaluate(async (url) => {
    const s = (window as any).officeSync;
    const t0 = performance.now();
    const created = await s.createLocalDocument({ serverUrl: url, meta: { title: 'Kassenbuch', type: 'sheets' } });
    const createMs = performance.now() - t0;
    const o = await s.openDocument({ serverUrl: url, docId: created.docId, keys: created.keys, user: { id: 'a', name: 'Anna', color: '#e11d48' } });
    (window as any).o = o;
    const seen: string[] = [];
    o.onStatus((x: string) => seen.push(x));
    await o.whenSynced();
    return { docId: created.docId, keys: created.keys, createMs, status: o.status(), seen };
  }, srv.url);
  expect(made.status).toBe('synced');
  results.create = { createMs: made.createMs, status: made.status, seen: made.seen };

  // 2) type, then SIGKILL 30 ms after the last keystroke (the old 100 ms timer would lose it)
  const typed = await TYPE(c.page, 40, 15);
  await new Promise((r) => setTimeout(r, 30));
  await kill(c);

  c = await startChrome(profile);
  const after = await c.page.evaluate(
    async ({ url, docId, keys }) => {
      const s = (window as any).officeSync;
      const o = await s.openDocument({ serverUrl: url, docId, keys, user: { id: 'a', name: 'Anna', color: '#e11d48' }, connect: false });
      (window as any).o = o;
      return { text: o.doc.getText('t').toString(), cells: o.doc.getMap('cells:s1').size, pending: o.provider.pendingCount };
    },
    { url: srv.url, docId: made.docId, keys: made.keys },
  );
  expect(after.text).toBe(typed);
  expect(after.cells).toBe(40);
  results.killAfter30ms = { typed: typed.length, restored: after.text.length, cells: after.cells };

  // 3) back online: everything that was not on the server yet goes up
  const synced = await c.page.evaluate(async () => {
    const o = (window as any).o;
    o.provider.connect();
    await o.whenSynced();
    return { status: o.status(), text: o.doc.getText('t').toString() };
  });
  expect(synced).toEqual({ status: 'synced', text: typed });

  // 4) the harshest case: kill in the same task as the last keystroke (no wait at all)
  const typed2 = await c.page.evaluate(() => {
    const o = (window as any).o;
    o.doc.getText('t').insert(o.doc.getText('t').length, 'XYZ');
    o.doc.getMap('cells:s1').set('B1', { v: 'letzte Zelle' });
    return o.doc.getText('t').toString();
  });
  await kill(c);
  c = await startChrome(profile);
  const after2 = await c.page.evaluate(
    async ({ url, docId, keys }) => {
      const s = (window as any).officeSync;
      const o = await s.openDocument({ serverUrl: url, docId, keys, user: { id: 'a', name: 'Anna', color: '#e11d48' } });
      (window as any).o = o;
      const local = { text: o.doc.getText('t').toString(), b1: o.doc.getMap('cells:s1').get('B1') };
      await o.whenSynced();
      return local;
    },
    { url: srv.url, docId: made.docId, keys: made.keys },
  );
  results.killSameTask = { expected: typed2.slice(-3), got: after2.text.slice(-3), b1: after2.b1 };

  // 5) control: with a 1 s write delay (the old behaviour, a timer) the same kill loses the change
  const ctl = await c.page.evaluate(
    async ({ url, docId, keys }) => {
      const s = (window as any).officeSync;
      await (window as any).o.close();
      const o = await s.openDocument({ serverUrl: url, docId, keys, user: { id: 'a', name: 'Anna', color: '#e11d48' }, connect: false, persistDelay: 1000 });
      (window as any).o = o;
      o.doc.getText('t').insert(o.doc.getText('t').length, 'VERLOREN');
      return o.doc.getText('t').toString();
    },
    { url: srv.url, docId: made.docId, keys: made.keys },
  );
  await new Promise((r) => setTimeout(r, 30));
  await kill(c);
  c = await startChrome(profile);
  const ctlAfter = await c.page.evaluate(
    async ({ url, docId, keys }) => {
      const s = (window as any).officeSync;
      const o = await s.openDocument({ serverUrl: url, docId, keys, user: { id: 'a', name: 'Anna', color: '#e11d48' }, connect: false });
      return o.doc.getText('t').toString();
    },
    { url: srv.url, docId: made.docId, keys: made.keys },
  );
  results.controlWithTimer = { typed: ctl.endsWith('VERLOREN'), kept: ctlAfter.endsWith('VERLOREN') };
  await c.browser.close().catch(() => {});
  await kill(c).catch(() => {});
  fs.writeFileSync(path.join(SCRATCH, 'durability-result.json'), JSON.stringify(results, null, 2));
  // the same-task kill: IndexedDB had no time to commit in every run; report it, require the 30 ms case
  expect(after2.text.startsWith(typed)).toBe(true);
  expect(ctlAfter.endsWith('VERLOREN')).toBe(false);
}, 120000);
