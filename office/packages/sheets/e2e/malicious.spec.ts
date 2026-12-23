// Hostile xlsx/csv in a real (headless) Chrome: no script may run, the import worker stops bombs.
import { expect, test, type Page } from '@playwright/test';
import fs from 'node:fs';
import { openDemo } from './helpers';

const MAL = new URL('../test/fixtures/malicious/', import.meta.url).pathname;
const b64 = (n: string) => fs.readFileSync(MAL + n).toString('base64');

async function importB64(page: Page, data: string, format: string) {
  return page.evaluate(async ([d, f]) => {
    const bin = atob(d);
    const u = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
    try { await window.__sheets.a!.importFile(u.buffer, f); return 'ok'; } catch (e) { return 'error: ' + (e as Error).message; }
  }, [data, format] as const);
}

test('hostile xlsx and csv run no script; DTD files fail with a German message', async ({ page }) => {
  test.setTimeout(300_000);
  await openDemo(page, '?seed=none');
  expect(await importB64(page, b64('javascript-link.xlsx'), 'xlsx')).toBe('ok');
  expect(await importB64(page, b64('dde.csv'), 'csv')).toBe('ok');
  for (const f of ['billion-laughs.xlsx', 'billion-laughs-sst.xlsx', 'malformed.xlsx', 'not-a-zip.xlsx']) expect(await importB64(page, b64(f), 'xlsx'), f).toMatch(/^error: [A-ZÄÖÜ]/);
  await page.waitForTimeout(800);
  expect(await page.evaluate(() => (window as unknown as { __pwned?: unknown }).__pwned)).toBeUndefined();
  const csv = await page.evaluate(async () => (await window.__sheets.a!.exportFile('csv')).text());
  expect(csv).toContain("'=cmd|");
});
