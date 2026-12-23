// Review screenshots of the demo (headless Chrome, 1440x900).
// node scripts/shots.mjs  → _scratch/office/sheets/review_*.png
import { chromium } from '@playwright/test';
const OUT = new URL('../../../../_scratch/office/sheets/', import.meta.url).pathname;
const browser = await chromium.launch({ channel: 'chrome', headless: true });
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
page.on('pageerror', (e) => console.log('pageerror', e.message));
const ready = async (q) => {
  await page.goto('http://localhost:5182/' + q);
  await page.waitForFunction(() => !!window.__sheets?.a);
  await page.evaluate(() => window.__sheets.a.engine.idle());
  await page.waitForTimeout(400);
};
const run = (c, a) => page.evaluate(([c, a]) => window.__sheets.a.run(c, a), [c, a]);

await ready('?single&seed=budget');
await run('select', { range: 'C7' });
await page.locator('[data-grid-input]').focus();
await page.waitForTimeout(200);
await page.screenshot({ path: OUT + 'review_1_single_c7.png' });

await run('select', { range: 'B2:B13' });
await page.waitForTimeout(150);
await page.screenshot({ path: OUT + 'review_2_range_summary.png' });

// formats showcase
await page.evaluate(() => {
  const c = window.__sheets.a, sid = c.sid, o = c.origin;
  c.ops.setCells(sid, 16, 0, [['Format', 'Wert'], ['Währung', 1234.5], ['Prozent', 0.185], ['Datum', 46380], ['Wissenschaft', 12345678], ['Negativ rot', -42], ['Langer Text, der in die Nachbarzelle läuft', null], ['Umbruch', 'Ein langer Text mit Umbruch in der Zelle'], ['Fehler', '=1/0'], ['Wahrheitswert', true]], o, 'en');
  c.ops.applyStyle(sid, { r0: 17, c0: 1, r1: 17, c1: 1 }, { numFmt: '#,##0.00 "€"' }, o);
  c.ops.applyStyle(sid, { r0: 18, c0: 1, r1: 18, c1: 1 }, { numFmt: '0.0 %' }, o);
  c.ops.applyStyle(sid, { r0: 19, c0: 1, r1: 19, c1: 1 }, { numFmt: 'dd.mm.yyyy' }, o);
  c.ops.applyStyle(sid, { r0: 20, c0: 1, r1: 20, c1: 1 }, { numFmt: '0.00E+00' }, o);
  c.ops.applyStyle(sid, { r0: 21, c0: 1, r1: 21, c1: 1 }, { numFmt: '#,##0.00 "€";[Red]-#,##0.00 "€"' }, o);
  c.ops.applyStyle(sid, { r0: 23, c0: 1, r1: 23, c1: 1 }, { align: { wrap: true, v: 'top' } }, o);
  c.ops.setSize(sid, 'row', 23, 23, 44, o);
  c.ops.applyStyle(sid, { r0: 16, c0: 0, r1: 16, c1: 1 }, { font: { b: true }, fill: '#F4F4F5' }, o);
  c.ops.setBorders(sid, { r0: 16, c0: 0, r1: 25, c1: 1 }, 'all', { style: 'thin', color: '#A1A1AA' }, o);
  c.ops.applyStyle(sid, { r0: 0, c0: 0, r1: 0, c1: 4 }, { fill: '#DCFCE7' }, o);
  c.ops.addConditionalFormat(sid, { r0: 1, c0: 4, r1: 12, c1: 4 }, { kind: 'dataBar', color: '#16A34A' }, o);
  c.ops.addChart(sid, { type: 'column', title: 'Umsatz und Kosten', range: { r0: 0, c0: 0, r1: 12, c1: 2 }, at: { row: 1, col: 6 }, w: 520, h: 300 }, o);
  c.ops.freeze(sid, 1, 0, o);
});
await page.evaluate(() => window.__sheets.a.engine.idle());
await run('select', { range: 'B18' });
await page.waitForTimeout(300);
await page.screenshot({ path: OUT + 'review_3_formats_chart.png' });

// editing with autocomplete in the cell
await run('select', { range: 'F14' });
await page.locator('[data-grid-input]').focus();
await page.keyboard.type('=SUMME(B2:B13;C');
await page.waitForTimeout(200);
await page.screenshot({ path: OUT + 'review_4_editing.png' });
await page.keyboard.press('Escape');

// dark theme
await page.evaluate(() => document.documentElement.classList.add('dark'));
await page.waitForTimeout(300);
await page.screenshot({ path: OUT + 'review_5_dark.png' });
await page.evaluate(() => document.documentElement.classList.remove('dark'));

// context menu
const grid = await page.locator('[data-grid]').boundingBox();
await page.mouse.click(grid.x + 200, grid.y + 120, { button: 'right' });
await page.waitForTimeout(200);
await page.screenshot({ path: OUT + 'review_6_context_menu.png' });
await page.keyboard.press('Escape');
console.log('done');
await browser.close();
