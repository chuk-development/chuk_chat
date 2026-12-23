import { expect, test, type Browser, type Page } from '@playwright/test';
import { cellXY, clickCell, openDemo, shown, waitShown } from './helpers';

const R2 = new URL('../../../../_scratch/office/sheets/round2/', import.meta.url).pathname;
const run = (page: Page, c: string, a?: unknown, who: 'a' | 'b' = 'a') => page.evaluate(([c, a, who]) => (window.__sheets as Record<string, any>)[who as string].run(c, a), [c, a, who] as const);

/** Two browser contexts = two users (relay of Yjs and awareness updates, like collab.spec). */
async function peers(browser: Browser) {
  const ctxA = await browser.newContext({ viewport: { width: 1100, height: 760 } });
  const ctxB = await browser.newContext({ viewport: { width: 1100, height: 760 } });
  const pa = await ctxA.newPage(), pb = await ctxB.newPage();
  const relay = async (from: Page, to: Page) => {
    await from.exposeFunction('__sendUpdate', (u: number[]) => to.evaluate((x) => (window as unknown as { __applyUpdate?: (u: number[]) => void }).__applyUpdate?.(x), u).catch(() => {}));
    await from.exposeFunction('__sendAwareness', (u: number[]) => to.evaluate((x) => (window as unknown as { __applyAwareness?: (u: number[]) => void }).__applyAwareness?.(x), u).catch(() => {}));
  };
  await relay(pa, pb);
  await relay(pb, pa);
  await pa.goto('/?peer=anna&seed=budget');
  await pa.waitForFunction(() => typeof (window as unknown as { __start?: unknown }).__start === 'function');
  await pa.evaluate(() => (window as unknown as { __start: () => void }).__start());
  await pa.waitForFunction(() => !!window.__sheets?.a && window.__sheets.a.wb.sheetIds().length === 3);
  const state = await pa.evaluate(() => (window as unknown as { __state: () => number[] }).__state());
  await pb.goto('/?peer=jonas');
  await pb.waitForFunction(() => typeof (window as unknown as { __start?: unknown }).__start === 'function');
  await pb.evaluate((s) => (window as unknown as { __start: (s: number[]) => void }).__start(s), state);
  await pb.waitForFunction(() => !!window.__sheets?.a);
  const awA = await pa.evaluate(() => (window as unknown as { __awState: () => number[] }).__awState());
  await pb.evaluate((u) => (window as unknown as { __applyAwareness: (u: number[]) => void }).__applyAwareness(u), awA);
  const awB = await pb.evaluate(() => (window as unknown as { __awState: () => number[] }).__awState());
  await pa.evaluate((u) => (window as unknown as { __applyAwareness: (u: number[]) => void }).__applyAwareness(u), awB);
  return { pa, pb, close: async () => { await ctxA.close(); await ctxB.close(); } };
}

test('two users: a comment thread with a mention, reply, resolve; anchors follow a row insert', async ({ browser }) => {
  const { pa, pb, close } = await peers(browser);
  // Anna comments through the context menu.
  const p = await cellXY(pa, 'a', 6, 1);
  await pa.mouse.click(p.x, p.y, { button: 'right' });
  await pa.getByRole('menuitem', { name: /Kommentar/ }).click();
  await pa.locator('[data-comment-input]').fill('Juni prüfen, @Jonas Keller');
  await pa.locator('[data-comment-submit]').click();
  await expect.poll(() => pb.evaluate(() => window.__sheets.a!.ops.listComments().map((c) => [c.quote, c.author, c.mentions]))).toEqual([["'Budget 2027'!B7", 'Anna Berg', ['Jonas Keller']]]);
  // Jonas opens it by hovering the cell and replies.
  const q = await cellXY(pb, 'a', 6, 1);
  await pb.mouse.move(q.x, q.y);
  await expect(pb.locator('[data-comment-card="thread"]')).toBeVisible();
  await pb.locator('[data-comment-card="thread"] [data-comment-input]').click();
  await pb.keyboard.type('Erledigt, Zahl stimmt.');
  await pb.locator('[data-reply-submit]').click();
  await expect.poll(() => pa.evaluate(() => window.__sheets.a!.ops.listComments()[0].replies.map((r) => r.text))).toEqual(['Erledigt, Zahl stimmt.']);
  await pb.waitForTimeout(150);
  await pb.screenshot({ path: R2 + 'e2e_comment_jonas.png' });
  // Anna inserts two rows above: the thread moves with its cell for both.
  await pa.evaluate(() => { const c = window.__sheets.a!; c.run('select', { range: 'A2:A3' }); c.run('insertRowsAbove'); });
  await expect.poll(() => pb.evaluate(() => window.__sheets.a!.ops.listComments()[0].quote)).toBe("'Budget 2027'!B9");
  await waitShown(pb, 'a', 'B9', '35.100 €');
  // Jonas resolves; the mark disappears for Anna.
  await pb.evaluate(() => { const c = window.__sheets.a!; c.run('resolveComment', { id: c.ops.listComments()[0].id }); });
  await expect.poll(() => pa.evaluate(() => window.__sheets.a!.ops.listComments()[0].resolved)).toBe(true);
  await close();
});

test('two users: protected range blocks Jonas, the owner keeps editing', async ({ browser }) => {
  const { pa, pb, close } = await peers(browser);
  await pa.evaluate(() => { const c = window.__sheets.a!; c.run('select', { range: 'B2:C13' }); c.run('review.protectRange', { editors: [], description: 'Planzahlen' }); });
  await expect.poll(() => pb.evaluate(() => window.__sheets.a!.wb.protection(window.__sheets.a!.sid).size)).toBe(1);
  await clickCell(pb, 'a', 3, 1);
  await pb.keyboard.type('1');
  await expect(pb.locator('[data-toast]')).toContainText('Bearbeiten dürfen: Anna Berg');
  await pb.waitForTimeout(100);
  await pb.screenshot({ path: R2 + 'e2e_protected_jonas.png' });
  expect(await shown(pb, 'a', 'B4')).toBe('31.800 €');
  // Anna may edit
  await clickCell(pa, 'a', 3, 1);
  await pa.keyboard.type('40000');
  await pa.keyboard.press('Enter');
  await waitShown(pb, 'a', 'B4', '40.000 €');
  await close();
});

test.describe('single editor', () => {
  test.beforeEach(async ({ page }) => { await openDemo(page, '?single&seed=budget'); });

  test('spill: typed FILTER spills, typing into the area blocks it', async ({ page }) => {
    await clickCell(page, 'a', 0, 7);
    await page.keyboard.type('=FILTER(A2:A13;B2:B13>35000)');
    await page.keyboard.press('Enter');
    await waitShown(page, 'a', 'H1', 'Jun');
    await waitShown(page, 'a', 'H4', 'Nov');
    await waitShown(page, 'a', 'H5', 'Dez');
    await waitShown(page, 'a', 'H6', '');
    // the formula bar shows the anchor's formula in grey on a child
    await clickCell(page, 'a', 2, 7);
    await expect(page.locator('[data-spill-formula]')).toHaveText('=FILTER(A2:A13;B2:B13>35000)');
    await page.keyboard.type('x');
    await page.keyboard.press('Enter');
    await waitShown(page, 'a', 'H1', '#ÜBERLAUF!');
    await clickCell(page, 'a', 2, 7);
    await page.keyboard.press('Delete');
    await waitShown(page, 'a', 'H1', 'Jun');
  });

  test('checkbox click toggles; chip dropdown sets a value', async ({ page }) => {
    await run(page, 'select', { range: 'G2:G4' });
    await run(page, 'insert.checkbox');
    await run(page, 'select', { range: 'H2:H4' });
    await run(page, 'insert.dropdown', { items: ['Offen', 'Fertig'] });
    await run(page, 'select', { range: 'H2' });
    await page.evaluate(() => window.__sheets.a!.ops.setCellInput(window.__sheets.a!.sid, 1, 7, 'Offen', window.__sheets.a!.origin));
    const c = await cellXY(page, 'a', 2, 6);
    await page.mouse.click(c.x, c.y);
    await expect.poll(() => page.evaluate(() => window.__sheets.a!.engine.raw(window.__sheets.a!.sid, 2, 6))).toBe(true);
    const h = await cellXY(page, 'a', 1, 7);
    await page.mouse.click(h.x - h.w / 2 + 20, h.y);
    await expect(page.locator('[data-validation-menu]')).toBeVisible();
    await page.locator('[data-validation-menu]').getByRole('option', { name: 'Fertig' }).click();
    await waitShown(page, 'a', 'H2', 'Fertig');
  });

  test('insert function dialog (fx): search, German help, insert', async ({ page }) => {
    await clickCell(page, 'a', 15, 1);
    await page.locator('[data-fx]').click();
    await page.getByLabel('Funktion suchen').fill('sverweis');
    await expect(page.locator('[data-function-help]')).toContainText('Suchkriterium; Matrix; Spaltenindex');
    await page.locator('[data-insert-function]').click();
    await expect.poll(() => page.evaluate(() => window.__sheets.a!.edit?.text)).toBe('=SVERWEIS(');
    await page.keyboard.type('"Mai";A2:B13;2;FALSCH)');
    await page.keyboard.press('Enter');
    await waitShown(page, 'a', 'B16', '34500');
  });

  test('pivot table through the dialog updates when the source changes', async ({ page }) => {
    await clickCell(page, 'a', 3, 0);
    await run(page, 'insert.pivot');
    const dlg = page.locator('[data-dialog="PivotTable erstellen"]');
    await expect(dlg).toBeVisible();
    await dlg.getByLabel('Bereich für Monat').selectOption('row');
    await dlg.getByLabel('Bereich für Umsatz').selectOption('value');
    await dlg.locator('[data-pivot-ok]').click();
    await expect.poll(() => page.evaluate(() => window.__sheets.a!.getState().sheetName)).toBe('Pivot');
    await expect.poll(() => shown(page, 'a', 'B14')).toBe('412.300 €');
    await page.evaluate(() => { const c = window.__sheets.a!; c.ops.setCellInput(c.wb.sheetIds()[0], 1, 1, '28500', c.origin); });
    await expect.poll(() => shown(page, 'a', 'B14')).toBe('412.400 €');
    await page.waitForTimeout(200);
    await page.screenshot({ path: R2 + 'e2e_pivot.png' });
  });

  test('format cells dialog with a custom format code', async ({ page }) => {
    await clickCell(page, 'a', 1, 1);
    await run(page, 'cells.format');
    const dlg = page.locator('[data-dialog="Zellen formatieren"]');
    await dlg.getByRole('option', { name: 'Benutzerdefiniert' }).click();
    await dlg.locator('[data-format-code]').fill('#,##0 "Euro"');
    await expect(dlg.locator('[data-format-preview]')).toHaveText('28.400 Euro');
    await dlg.locator('[data-format-ok]').click();
    await waitShown(page, 'a', 'B2', '28.400 Euro');
  });

  test('zoom with Ctrl+wheel and the view commands', async ({ page }) => {
    const grid = await page.locator('[data-grid]').boundingBox();
    await page.mouse.move(grid!.x + 300, grid!.y + 200);
    await page.keyboard.down('Control');
    await page.mouse.wheel(0, -100);
    await page.keyboard.up('Control');
    await expect.poll(() => page.evaluate(() => window.__sheets.a!.zoom)).toBeGreaterThan(1);
    await run(page, 'view.zoom', { value: 100 });
    await run(page, 'view.headings', { value: false });
    expect(await page.evaluate(() => window.__sheets.a!.headerWidth())).toBe(0);
    await run(page, 'view.headings', { value: true });
  });
});

test('phone: tap selects without keyboard, handles extend the range, double tap edits', async ({ browser }) => {
  const ctx = await browser.newContext({ viewport: { width: 412, height: 860 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const page = await ctx.newPage();
  await page.goto('/?single&seed=budget');
  await page.waitForFunction(() => !!window.__sheets?.a);
  await page.evaluate(() => window.__sheets.a!.engine.idle());
  const p = await cellXY(page, 'a', 2, 1);
  await page.touchscreen.tap(p.x, p.y);
  await expect.poll(() => page.evaluate(() => window.__sheets.a!.getState().activeCell)).toBe('B3');
  expect(await page.locator('[data-grid-input]').getAttribute('inputmode')).toBe('none');
  const end = page.locator('[data-touch-handle="end"]');
  await expect(end).toBeVisible();
  // drag the end handle two rows down with touch pointer events
  const box = (await end.boundingBox())!;
  const target = await cellXY(page, 'a', 4, 2);
  await end.dispatchEvent('pointerdown', { pointerId: 7, pointerType: 'touch', clientX: box.x + box.width / 2, clientY: box.y + box.height / 2, button: 0, isPrimary: true });
  await page.evaluate(([x, y]) => window.dispatchEvent(new PointerEvent('pointermove', { pointerId: 7, pointerType: 'touch', clientX: x, clientY: y })), [target.x, target.y]);
  await page.evaluate(() => window.dispatchEvent(new PointerEvent('pointerup', { pointerId: 7, pointerType: 'touch' })));
  await expect.poll(() => page.evaluate(() => window.__sheets.a!.getState().selection)).toBe('B3:C5');
  await page.screenshot({ path: R2 + 'e2e_phone_handles.png' });
  // double tap opens the editor with the keyboard (input mode text, focused)
  // two taps inside 500 ms (retried: a loaded machine can be slower than the double-tap window)
  await expect.poll(async () => {
    await page.touchscreen.tap(p.x, p.y);
    await page.touchscreen.tap(p.x, p.y);
    return page.evaluate(() => !!window.__sheets.a!.edit);
  }, { timeout: 10_000 }).toBe(true);
  expect(await page.locator('[data-grid-input]').getAttribute('inputmode')).toBe('text');
  expect(await page.evaluate(() => document.activeElement?.hasAttribute('data-grid-input'))).toBe(true);
  await page.screenshot({ path: R2 + 'e2e_phone_edit.png' });
  await ctx.close();
});

test('sheet_render returns a PNG with the chart over the range', async ({ page }) => {
  await openDemo(page, '?single&seed=budget');
  const r = await page.evaluate(async () => {
    const c = window.__sheets.a!;
    c.ops.addChart(c.sid, { type: 'column', title: 'Umsatz', range: { r0: 0, c0: 0, r1: 12, c1: 1 }, at: { row: 1, col: 1 }, w: 300, h: 180 }, c.origin);
    return c.api.ai.execute('sheet_render', { range: 'A1:F14' });
  });
  expect(r.ok).toBe(true);
  expect(r.image?.startsWith('data:image/png;base64,')).toBe(true);
  const fs = await import('node:fs');
  fs.writeFileSync(R2 + 'e2e_sheet_render.png', Buffer.from(r.image!.split(',')[1], 'base64'));
});
