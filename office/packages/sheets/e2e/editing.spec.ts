import { expect, test } from '@playwright/test';
import { cellXY, clickCell, openDemo, SHOTS, typeInto, waitShown } from './helpers';

test.beforeEach(async ({ page }) => { await openDemo(page, '?seed=none'); });

test('typing, German numbers and formulas recalc', async ({ page }) => {
  await typeInto(page, 'a', 0, 0, '1234,5');
  await typeInto(page, 'a', 0, 1, '=A1*2');
  await waitShown(page, 'a', 'B1', '2469');
  await typeInto(page, 'a', 0, 0, '10');
  await waitShown(page, 'a', 'B1', '20');
  await typeInto(page, 'a', 1, 0, '12,5 %');
  await waitShown(page, 'a', 'A2', '12,50 %');
  await typeInto(page, 'a', 2, 0, '1.234,56 €');
  await waitShown(page, 'a', 'A3', '1.234,56 €');
  await typeInto(page, 'a', 3, 0, '24.12.2026');
  await waitShown(page, 'a', 'A4', '24.12.2026');
  // The other user's document gets the same values.
  await waitShown(page, 'b', 'B1', '20');
  // Formula bar shows the formula in German.
  await clickCell(page, 'a', 0, 1);
  await expect(page.locator('[data-pane="anna"] [data-formula-input]')).toHaveValue('=A1*2');
  await page.screenshot({ path: SHOTS + 'e2e_typing.png' });
});

test('formula bar editing with live range highlight and autocomplete', async ({ page }) => {
  await typeInto(page, 'a', 0, 0, '5');
  await typeInto(page, 'a', 1, 0, '7');
  await clickCell(page, 'a', 2, 0);
  await page.keyboard.type('=SUM');
  const list = page.locator('[data-pane="anna"] [data-completion]');
  await expect(list).toBeVisible();
  await expect(list.getByRole('option').first()).toHaveText('SUMME');
  await page.keyboard.press('Tab');
  await page.keyboard.type('A1:A2');
  await expect(page.locator('[data-pane="anna"] [data-signature]')).toContainText('SUMME(');
  await page.screenshot({ path: SHOTS + 'e2e_autocomplete.png' });
  await page.keyboard.press('Enter');
  await waitShown(page, 'a', 'A3', '12');
  // Edit in the formula bar
  await clickCell(page, 'a', 2, 0);
  const bar = page.locator('[data-pane="anna"] [data-formula-input]');
  await bar.click();
  await page.keyboard.press('End');
  await page.keyboard.type('*10');
  await page.keyboard.press('Enter');
  await waitShown(page, 'a', 'A3', '120');
});

test('pointing with the mouse inserts a reference', async ({ page }) => {
  await typeInto(page, 'a', 0, 0, '3');
  await typeInto(page, 'a', 1, 0, '4');
  await clickCell(page, 'a', 0, 2);
  await page.keyboard.type('=');
  const p1 = await cellXY(page, 'a', 0, 0), p2 = await cellXY(page, 'a', 1, 0);
  await page.mouse.move(p1.x, p1.y);
  await page.mouse.down();
  await page.mouse.move(p2.x, p2.y, { steps: 4 });
  await page.mouse.up();
  await page.screenshot({ path: SHOTS + 'e2e_pointing.png' });
  await page.keyboard.press('Enter');
  expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 0, 2))).toBe('=A1:A2');
});

test('keyboard navigation like Excel', async ({ page }) => {
  for (let r = 0; r < 5; r++) await typeInto(page, 'a', r, 0, String(r + 1));
  await clickCell(page, 'a', 0, 0);
  await page.keyboard.press('Control+ArrowDown');
  expect(await page.evaluate(() => window.__sheets.a!.sel.active.row)).toBe(4);
  await page.keyboard.press('Shift+ArrowUp');
  await page.keyboard.press('Shift+ArrowUp');
  expect(await page.evaluate(() => window.__sheets.a!.getState().selection)).toBe('A3:A5');
  await page.keyboard.press('Tab');
  expect(await page.evaluate(() => window.__sheets.a!.getState().activeCell)).toBe('A3');
  await clickCell(page, 'a', 0, 0);
  await page.keyboard.press('F2');
  await page.keyboard.type('0');
  await page.keyboard.press('Enter');
  await waitShown(page, 'a', 'A1', '10');
  await clickCell(page, 'a', 1, 0);
  await page.keyboard.type('99');
  await page.keyboard.press('Escape');
  await waitShown(page, 'a', 'A2', '2');
  await page.keyboard.press('Delete');
  await waitShown(page, 'a', 'A2', '');
  await page.keyboard.press('Control+z');
  await waitShown(page, 'a', 'A2', '2');
});

test('fill handle continues a series and copies formulas', async ({ page }) => {
  await typeInto(page, 'a', 0, 0, '1');
  await typeInto(page, 'a', 1, 0, '2');
  await typeInto(page, 'a', 0, 1, '=A1*10');
  await clickCell(page, 'a', 0, 0);
  await clickCell(page, 'a', 1, 0, { modifiers: ['Shift'] });
  const src = await cellXY(page, 'a', 1, 0), dst = await cellXY(page, 'a', 4, 0);
  await page.mouse.move(src.x + src.w / 2 - 1, src.y + src.h / 2 - 1);
  await page.mouse.down();
  await page.mouse.move(dst.x, dst.y, { steps: 6 });
  await page.screenshot({ path: SHOTS + 'e2e_fill_drag.png' });
  await page.mouse.up();
  await waitShown(page, 'a', 'A5', '5');
  await clickCell(page, 'a', 0, 1);
  const f = await cellXY(page, 'a', 0, 1), f2 = await cellXY(page, 'a', 4, 1);
  await page.mouse.move(f.x + f.w / 2 - 1, f.y + f.h / 2 - 1);
  await page.mouse.down();
  await page.mouse.move(f2.x, f2.y, { steps: 6 });
  await page.mouse.up();
  await waitShown(page, 'a', 'B5', '50');
  expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 4, 1))).toBe('=A5*10');
});

test('copy and paste inside the grid and from Excel (TSV/HTML)', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await typeInto(page, 'a', 0, 0, '1');
  await typeInto(page, 'a', 0, 1, '=A1+1');
  await clickCell(page, 'a', 0, 0);
  await clickCell(page, 'a', 0, 1, { modifiers: ['Shift'] });
  await page.keyboard.press('Control+c');
  await clickCell(page, 'a', 2, 0);
  await page.keyboard.press('Control+v');
  await waitShown(page, 'a', 'B3', '2');
  expect(await page.evaluate(() => window.__sheets.a!.ops.editText(window.__sheets.a!.sid, 2, 1))).toBe('=A3+1');
  // External HTML table (like Excel/Google Sheets put on the clipboard)
  await clickCell(page, 'a', 5, 0);
  await page.evaluate(() => {
    const dt = new DataTransfer();
    dt.setData('text/plain', 'Name\tBetrag\nMiete\t1.200,50\nStrom\t80');
    dt.setData('text/html', '<table><tr><td style="font-weight:bold">Name</td><td><b>Betrag</b></td></tr><tr><td>Miete</td><td>1.200,50</td></tr><tr><td>Strom</td><td>80</td></tr></table>');
    document.querySelector('[data-pane="anna"] [data-grid-input]')!.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
  });
  await waitShown(page, 'a', 'B7', '1.200,50');
  expect(await page.evaluate(() => window.__sheets.a!.wb.getStyle(window.__sheets.a!.sid, 5, 1).font?.b)).toBe(true);
  // Plain TSV
  await clickCell(page, 'a', 10, 0);
  await page.evaluate(() => {
    const dt = new DataTransfer();
    dt.setData('text/plain', '3\t4\n5\t=A11+B11');
    document.querySelector('[data-pane="anna"] [data-grid-input]')!.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
  });
  await waitShown(page, 'a', 'B12', '7');
  // Cut moves
  await clickCell(page, 'a', 10, 0);
  await page.keyboard.press('Control+x');
  await clickCell(page, 'a', 15, 3);
  await page.keyboard.press('Control+v');
  await waitShown(page, 'a', 'D16', '3');
  await waitShown(page, 'a', 'A11', '');
});

test('undo and redo are per user', async ({ page }) => {
  await typeInto(page, 'a', 0, 0, 'Anna');
  await typeInto(page, 'b', 0, 1, 'Jonas');
  await waitShown(page, 'a', 'B1', 'Jonas');
  await page.locator('[data-pane="anna"] [data-grid-input]').focus();
  await page.keyboard.press('Control+z');
  await waitShown(page, 'a', 'A1', '');
  await waitShown(page, 'a', 'B1', 'Jonas');
  await page.keyboard.press('Control+y');
  await waitShown(page, 'b', 'A1', 'Anna');
});
