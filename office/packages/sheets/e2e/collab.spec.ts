import { expect, test, type Page } from '@playwright/test';
import { clickCell, SHOTS, typeInto, waitShown } from './helpers';

/** Two browser contexts = two users; the test relays Yjs and awareness updates. */
async function peers(browser: import('@playwright/test').Browser) {
  const ctxA = await browser.newContext({ viewport: { width: 1000, height: 700 } });
  const ctxB = await browser.newContext({ viewport: { width: 1000, height: 700 } });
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
  // exchange presence once
  const awA = await pa.evaluate(() => (window as unknown as { __awState: () => number[] }).__awState());
  await pb.evaluate((u) => (window as unknown as { __applyAwareness: (u: number[]) => void }).__applyAwareness(u), awA);
  const awB = await pb.evaluate(() => (window as unknown as { __awState: () => number[] }).__awState());
  await pa.evaluate((u) => (window as unknown as { __applyAwareness: (u: number[]) => void }).__applyAwareness(u), awB);
  return { pa, pb, close: async () => { await ctxA.close(); await ctxB.close(); } };
}

test('two browser contexts edit together and see each other', async ({ browser }) => {
  const { pa, pb, close } = await peers(browser);
  await waitShown(pb, 'a', 'B14', '412.300 €');
  // Jonas edits a revenue cell; Anna's sum follows.
  await typeInto(pb, 'a', 1, 1, '30000');
  await waitShown(pa, 'a', 'B14', '413.900 €');
  // Jonas selects a range: Anna sees it.
  await clickCell(pb, 'a', 4, 2);
  await clickCell(pb, 'a', 6, 3, { modifiers: ['Shift'] });
  await expect.poll(() => pa.evaluate(() => window.__sheets.a!.remotePresence().map((p) => [p.user.name, p.ranges, p.active]))).toEqual([['Jonas Keller', [{ r0: 4, c0: 2, r1: 6, c1: 3 }], { row: 4, col: 2 }]]);
  await pa.waitForTimeout(150);
  await pa.screenshot({ path: SHOTS + 'e2e_collab_anna_sees_jonas.png' });
  // A pixel of Jonas' color is on Anna's canvas at the range border.
  const color = await pa.evaluate(() => {
    const ctl = window.__sheets.a!;
    const c = document.querySelector('[data-grid-canvas]') as HTMLCanvasElement;
    const { rows, cols } = ctl.layout();
    const dpr = window.devicePixelRatio;
    const x = Math.round((ctl.headerWidth() + cols.pos(2) + 30) * dpr), y = Math.round((24 + rows.pos(4)) * dpr - 1);
    return [...c.getContext('2d')!.getImageData(x, y, 1, 1).data].slice(0, 3);
  });
  expect(color).toEqual([0xc2, 0x41, 0x0c]);
  // Concurrent edits on both sides converge.
  await Promise.all([typeInto(pa, 'a', 20, 0, 'von Anna'), typeInto(pb, 'a', 21, 0, 'von Jonas')]);
  await waitShown(pa, 'a', 'A22', 'von Jonas');
  await waitShown(pb, 'a', 'A21', 'von Anna');
  // Row insert by Anna while Jonas edits below: formulas stay right.
  await clickCell(pa, 'a', 3, 0);
  await pa.evaluate(() => window.__sheets.a!.run('insertRowsAbove'));
  await waitShown(pb, 'a', 'B15', '413.900 €');
  await pb.screenshot({ path: SHOTS + 'e2e_collab_jonas.png' });
  await close();
});
