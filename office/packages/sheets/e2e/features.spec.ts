import { expect, test } from '@playwright/test';
import { cellXY, clickCell, openDemo, shown, SHOTS, waitShown } from './helpers';

test.beforeEach(async ({ page }) => { await openDemo(page, '?seed=budget'); });

const rowHidden = (page: import('@playwright/test').Page, row: number) => page.evaluate((r) => window.__sheets.a!.layout().rows.size(r) === 0, row);

test('filter hides rows; sort orders them', async ({ page }) => {
  await clickCell(page, 'a', 0, 0);
  await clickCell(page, 'a', 12, 4, { modifiers: ['Shift'] });
  await page.getByRole('button', { name: 'Filter', exact: true }).click();
  // open the filter menu of column A
  const p = await cellXY(page, 'a', 0, 0);
  await page.mouse.click(p.x + p.w / 2 - 12, p.y);
  const menu = page.locator('[data-filter-menu]');
  await expect(menu).toBeVisible();
  await page.screenshot({ path: SHOTS + 'e2e_filter_menu.png' });
  await menu.getByText('Feb', { exact: true }).click();
  await menu.getByText('Mär', { exact: true }).click();
  await menu.getByRole('button', { name: 'OK' }).click();
  await expect.poll(() => rowHidden(page, 2)).toBe(true);
  expect(await rowHidden(page, 3)).toBe(true);
  expect(await rowHidden(page, 4)).toBe(false);
  await page.screenshot({ path: SHOTS + 'e2e_filtered.png' });
  // sort descending by Umsatz via the filter menu of column B
  const pb = await cellXY(page, 'a', 0, 1);
  await page.mouse.click(pb.x + pb.w / 2 - 12, pb.y);
  await page.locator('[data-filter-menu]').getByText('Absteigend sortieren').click();
  await waitShown(page, 'a', 'A2', 'Dez');
  await waitShown(page, 'a', 'B2', '39.400 €');
  // formulas moved with their rows
  expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 1, 3))).toBe('=B2-C2');
  await waitShown(page, 'a', 'D2', '8.100 €');
  await waitShown(page, 'a', 'B14', '412.300 €');
  // the other user sees the same order
  await waitShown(page, 'b', 'A2', 'Dez');
});

test('chart appears over the grid and in the other view', async ({ page }) => {
  await clickCell(page, 'a', 0, 0);
  await clickCell(page, 'a', 12, 2, { modifiers: ['Shift'] });
  await page.getByRole('button', { name: 'Säulendiagramm' }).click();
  const chart = page.locator('[data-pane="anna"] [data-chart="column"]');
  await expect(chart).toBeVisible();
  await expect(page.locator('[data-pane="jonas"] [data-chart="column"]')).toBeVisible();
  // the chart canvas has drawn pixels
  const painted = await chart.locator('canvas').evaluate((c: HTMLCanvasElement) => {
    const d = c.getContext('2d')!.getImageData(0, 0, c.width, c.height).data;
    let n = 0; for (let i = 0; i < d.length; i += 4) if (d[i + 3] > 0) n++;
    return n;
  });
  expect(painted).toBeGreaterThan(1000);
  await page.waitForTimeout(200);
  await page.screenshot({ path: SHOTS + 'e2e_chart.png' });
  for (const type of ['line', 'pie', 'scatter'] as const) {
    await clickCell(page, 'a', 0, 0);
    await clickCell(page, 'a', 12, 1, { modifiers: ['Shift'] });
    await page.evaluate((t) => window.__sheets.a!.run('insertChart', { type: t }), type);
    await expect(page.locator(`[data-pane="anna"] [data-chart="${type}"]`)).toBeVisible();
  }
  expect(await page.evaluate(() => window.__sheets.b!.wb.charts(window.__sheets.b!.sid).size)).toBe(4);
});

test('formatting: merge, borders, fill, conditional format, validation, freeze', async ({ page }) => {
  const ctl = 'window.__sheets.a';
  await clickCell(page, 'a', 15, 0);
  await page.keyboard.type('Zusammenfassung');
  await page.keyboard.press('Enter');
  await clickCell(page, 'a', 15, 0);
  await clickCell(page, 'a', 15, 3, { modifiers: ['Shift'] });
  await page.getByRole('button', { name: 'Verbinden und zentrieren' }).click();
  await page.getByRole('button', { name: 'Füllfarbe' }).click();
  await page.getByRole('button', { name: 'Fett' }).click();
  await clickCell(page, 'a', 1, 4);
  await clickCell(page, 'a', 12, 4, { modifiers: ['Shift'] });
  await page.getByRole('button', { name: 'Farbskala' }).click();
  await clickCell(page, 'a', 0, 0);
  await clickCell(page, 'a', 13, 4, { modifiers: ['Shift'] });
  await page.getByRole('button', { name: 'Alle Rahmen' }).click();
  await page.getByRole('button', { name: 'Erste Zeile fixieren' }).click();
  await clickCell(page, 'a', 17, 1);
  await page.getByRole('button', { name: 'Dropdown-Liste' }).click();
  await clickCell(page, 'a', 17, 1);
  await page.keyboard.press('Alt+ArrowDown');
  const list = page.locator('[data-validation-menu]');
  await expect(list).toBeVisible();
  await page.screenshot({ path: SHOTS + 'e2e_formatting.png' });
  await list.getByRole('option', { name: 'Mittel' }).click();
  await waitShown(page, 'a', 'B18', 'Mittel');
  // strict validation refuses other input
  await clickCell(page, 'a', 17, 1);
  await page.keyboard.type('Quatsch');
  await page.keyboard.press('Enter');
  await expect(page.locator('[data-toast]').first()).toContainText('Ungültiger Wert');
  await page.keyboard.press('Escape');
  const st = await page.evaluate(`(() => { const c = ${ctl}; return { merged: c.ops.mergedAreas(c.sid), frozen: c.frozen(), cf: c.cf.effect(c.sid, 12, 4), fill: c.wb.getStyle(c.sid, 15, 0).fill }; })()`) as { merged: unknown[]; frozen: { rows: number }; cf: { fill: string } | null; fill: string };
  expect(st.merged).toEqual([{ r0: 15, c0: 0, r1: 15, c1: 3 }]);
  expect(st.frozen.rows).toBe(1);
  expect(st.cf?.fill).toBeTruthy();
  expect(st.fill).toBe('#dcfce7');
  // scrolling keeps the frozen header row
  await page.mouse.move(400, 500);
  await page.mouse.wheel(0, 600);
  await page.waitForTimeout(200);
  await page.screenshot({ path: SHOTS + 'e2e_frozen_scrolled.png' });
});

test('find and replace, sheets add/rename/delete', async ({ page }) => {
  await clickCell(page, 'a', 0, 0);
  await page.keyboard.press('Control+h');
  const dlg = page.locator('[data-find-dialog]');
  await expect(dlg).toBeVisible();
  await dlg.getByPlaceholder('Suchen nach').fill('Mai');
  await expect(dlg.locator('[data-find-count]')).toContainText('von 1');
  await dlg.getByPlaceholder('Ersetzen durch').fill('Mai 2027');
  await page.screenshot({ path: SHOTS + 'e2e_find.png' });
  await dlg.getByRole('button', { name: 'Alle ersetzen' }).click();
  await waitShown(page, 'a', 'A6', 'Mai 2027');
  await dlg.getByRole('button', { name: 'Schließen' }).click();
  // add a sheet, rename it by double click, give it a color, delete it
  await page.locator('[data-pane="anna"]').getByRole('button', { name: 'Neues Blatt' }).click();
  const tab = page.locator('[data-pane="anna"] [data-sheet-tab="Tabelle1"]');
  await expect(tab).toBeVisible();
  await tab.dblclick();
  await page.keyboard.press('Control+a');
  await page.keyboard.type('Planung');
  await page.keyboard.press('Enter');
  await expect(page.locator('[data-pane="jonas"] [data-sheet-tab="Planung"]')).toBeVisible();
  // the Enter that ends the rename must not start a cell edit
  expect(await page.evaluate(() => window.__sheets.a!.edit)).toBeNull();
  await page.locator('[data-pane="anna"] [data-sheet-tab="Planung"]').click({ button: 'right' });
  await page.getByRole('button', { name: 'Farbe #2563eb' }).click();
  expect(await page.evaluate(() => window.__sheets.b!.getState().sheets)).toContainEqual(expect.objectContaining({ name: 'Planung', color: '#2563eb' }));
  await page.screenshot({ path: SHOTS + 'e2e_sheets.png' });
  await page.locator('[data-pane="anna"] [data-sheet-tab="Planung"]').click({ button: 'right' });
  await page.getByRole('menuitem', { name: 'Löschen' }).click();
  await expect(page.locator('[data-pane="jonas"] [data-sheet-tab="Planung"]')).toHaveCount(0);
  expect(await shown(page, 'a', 'B14')).toBe('412.300 €');
});

test('row and column insert, delete, hide, resize', async ({ page }) => {
  await clickCell(page, 'a', 3, 0);
  await page.getByRole('button', { name: 'Zeile einfügen' }).click();
  await waitShown(page, 'a', 'A5', 'Mär');
  await waitShown(page, 'a', 'B15', '412.300 €');
  expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 14, 1))).toBe('=SUMME(B2:B14)');
  // context menu: delete the new row again
  const p = await cellXY(page, 'a', 3, 0);
  await page.mouse.click(p.x, p.y, { button: 'right' });
  await page.getByRole('menuitem', { name: 'Zeile löschen' }).click();
  await waitShown(page, 'a', 'A4', 'Mär');
  expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 13, 1))).toBe('=SUMME(B2:B13)');
  // delete the last data row (end of the sum range): the range shrinks like Excel
  await clickCell(page, 'a', 12, 0);
  await page.evaluate(() => window.__sheets.a!.run('deleteRows'));
  expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 12, 1))).toBe('=SUMME(B2:B12)');
  // column resize by dragging the header border
  const c = await cellXY(page, 'a', 0, 0);
  const grid = await page.locator('[data-pane="anna"] [data-grid]').boundingBox();
  const bx = c.x + c.w / 2, by = grid!.y + 12;
  await page.mouse.move(bx, by);
  await page.mouse.down();
  await page.mouse.move(bx + 60, by, { steps: 5 });
  await page.mouse.up();
  expect(await page.evaluate(() => window.__sheets.b!.layout().cols.size(0))).toBe(160);
  // hide column C
  await clickCell(page, 'a', 0, 2);
  await page.evaluate(() => window.__sheets.a!.run('hideCols'));
  expect(await page.evaluate(() => window.__sheets.b!.layout().cols.size(2))).toBe(0);
  await page.screenshot({ path: SHOTS + 'e2e_structure.png' });
});
