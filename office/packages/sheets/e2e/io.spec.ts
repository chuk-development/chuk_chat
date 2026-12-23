import { expect, test } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { openDemo, shown, SHOTS } from './helpers';

const FIX = new URL('../test/fixtures/', import.meta.url).pathname;
const OUT = path.join(SHOTS, 'io');

for (const f of ['budget_openpyxl.xlsx', 'budget_libreoffice.xlsx', 'budget_libreoffice.ods']) {
  test(`import ${f}`, async ({ page }) => {
    await openDemo(page, '?seed=none');
    await page.locator('[data-import-input]').setInputFiles(FIX + f);
    await expect.poll(() => page.evaluate(() => window.__sheets.a!.wb.sheetIds().length)).toBe(3);
    await expect.poll(() => shown(page, 'a', 'B14')).toBe('412.300 €');
    expect(await shown(page, 'a', 'E14')).toBe('18,5 %');
    const ods = f.endsWith('.ods');
    expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 13, 1))).toBe('=SUMME(B2:B13)');
    // the other user got the import too
    await expect.poll(() => shown(page, 'b', 'D14')).toBe('76.350 €');
    await page.screenshot({ path: SHOTS + `e2e_import_${f.replace(/\W/g, '_')}.png` });
    // Kosten sheet: merge, cross-sheet formula, date, named range
    await page.evaluate(() => { const c = window.__sheets.a!; c.setActiveSheet(c.wb.sheetIdByName('Kosten')!); });
    // ODS (SheetJS) drops column default styles, so only values are checked there.
    expect(await shown(page, 'a', 'C7')).toBe(ods ? '1740,74' : '1.740,74 €');
    expect(await shown(page, 'a', 'C8')).toBe('6,22 %');
    expect(await shown(page, 'a', 'C9')).toBe('24.12.2026');
    expect(await shown(page, 'a', 'C11')).toBe('412300');
    expect(await page.evaluate(() => window.__sheets.a!.ops.mergedAreas(window.__sheets.a!.sid).length)).toBe(1);
    await page.screenshot({ path: SHOTS + `e2e_import_${f.replace(/\W/g, '_')}_kosten.png` });
    if (f.endsWith('.xlsx')) {
      await page.evaluate(() => { const c = window.__sheets.a!; c.setActiveSheet(c.wb.sheetIdByName('Diagramme')!); });
      await expect(page.locator('[data-pane="anna"] [data-chart]')).toHaveCount(2);
      await page.waitForTimeout(200);
      await page.screenshot({ path: SHOTS + `e2e_import_${f.replace(/\W/g, '_')}_charts.png` });
    }
  });
}

test('export xlsx and ods open in LibreOffice with the same values', async ({ page }) => {
  fs.mkdirSync(OUT, { recursive: true });
  await openDemo(page, '?seed=budget');
  await page.evaluate(() => window.__sheets.a!.run('select', { range: 'A1:C13' }));
  await page.evaluate(() => window.__sheets.a!.run('insertChart', { type: 'column', title: 'Umsatz' }));
  for (const fmt of ['xlsx', 'ods']) {
    const [dl] = await Promise.all([page.waitForEvent('download'), page.getByRole('button', { name: fmt, exact: true }).click()]);
    const file = path.join(OUT, `export.${fmt}`);
    await dl.saveAs(file);
    const profile = path.join(SHOTS, 'lo-profile');
    const outDir = path.join(OUT, fmt);
    fs.rmSync(outDir, { recursive: true, force: true });
    fs.mkdirSync(outDir, { recursive: true });
    const env = { ...process.env };
    delete env.WAYLAND_DISPLAY;
    // csv of every sheet (-1), values as shown
    execFileSync('soffice', ['--headless', `-env:UserInstallation=file://${profile}`, '--convert-to', 'csv:Text - txt - csv (StarCalc):59,34,76,1,,1031,false,true,false,false,false,-1', '--outdir', outDir, file], { env, stdio: 'pipe', timeout: 60_000 });
    const csv = fs.readFileSync(path.join(outDir, `export-Budget 2027.csv`), 'utf8').trim().split(/\r?\n/).map((l) => l.split(';'));
    // Values computed by LibreOffice (raw, not formatted) equal ours.
    const ours = await page.evaluate(() => {
      const c = window.__sheets.a!;
      const out: (string | number | boolean | null)[][] = [];
      for (let r = 0; r < 14; r++) { const l: (string | number | boolean | null)[] = []; for (let k = 0; k < 5; k++) l.push(c.engine.raw(c.sid, r, k)); out.push(l); }
      return out;
    });
    const norm = (s: string) => s.replace(/"/g, '').trim();
    for (let r = 0; r < 14; r++) for (let k = 0; k < 5; k++) {
      const o = ours[r][k], t = norm(csv[r][k]);
      // LibreOffice writes percentages as "15.14%" even unformatted.
      if (typeof o === 'number') expect(t.endsWith('%') ? Number(t.slice(0, -1)) / 100 : Number(t), `${fmt} row ${r + 1} col ${k + 1}`).toBeCloseTo(o, 9);
      else expect(t, `${fmt} row ${r + 1} col ${k + 1}`).toBe(String(o ?? ''));
    }
    if (fmt === 'xlsx') {
      execFileSync('soffice', ['--headless', `-env:UserInstallation=file://${profile}`, '--convert-to', 'pdf', '--outdir', outDir, file], { env, stdio: 'pipe', timeout: 60_000 });
      expect(fs.statSync(path.join(outDir, 'export.pdf')).size).toBeGreaterThan(5000);
      // the chart is in the file
      const list = execFileSync('unzip', ['-l', file]).toString();
      expect(list).toContain('xl/charts/chart1.xml');
    }
  }
});

test('csv export and import', async ({ page }) => {
  await openDemo(page, '?seed=budget');
  const [dl] = await Promise.all([page.waitForEvent('download'), page.getByRole('button', { name: 'csv', exact: true }).click()]);
  fs.mkdirSync(OUT, { recursive: true });
  const file = path.join(OUT, 'export.csv');
  await dl.saveAs(file);
  const text = fs.readFileSync(file, 'utf8');
  expect(text).toContain('Summe;412.300 €;335.950 €;76.350 €;18,5 %');
  await page.locator('[data-import-input]').setInputFiles(file);
  await expect.poll(() => shown(page, 'a', 'B14')).toBe('412.300 €');
  expect(await page.evaluate(() => typeof window.__sheets.a!.engine.raw(window.__sheets.a!.sid, 13, 1))).toBe('number');
});
