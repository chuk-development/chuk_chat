import { expect, type Page } from '@playwright/test';

export const SHOTS = new URL('../../../../_scratch/office/sheets/', import.meta.url).pathname;

export type Who = 'a' | 'b';
const PANE: Record<Who, string> = { a: 'anna', b: 'jonas' };

export async function openDemo(page: Page, query = '') {
  await page.goto('/' + query);
  await page.waitForFunction(() => !!window.__sheets?.a && (location.search.includes('single') || location.search.includes('perf') || !!window.__sheets?.b));
  await page.waitForTimeout(300);
}

/** Screen point of a cell center in a pane. */
export async function cellXY(page: Page, who: Who, row: number, col: number) {
  return page.evaluate(([who, pane, row, col]) => {
    const ctl = (window.__sheets as Record<string, any>)[who as string];
    const grid = (document.querySelector(`[data-pane="${pane}"] [data-grid]`) ?? document.querySelector('[data-grid]'))!.getBoundingClientRect();
    const { rows, cols } = ctl.layout();
    const s = ctl.scroll.get(ctl.sid) ?? { x: 0, y: 0 };
    const fz = ctl.frozen();
    const x = grid.left + ctl.headerWidth() + cols.pos(col) - (col < fz.cols ? 0 : s.x) + cols.size(col) / 2;
    const y = grid.top + 24 + rows.pos(row) - (row < fz.rows ? 0 : s.y) + rows.size(row) / 2;
    return { x, y, w: cols.size(col), h: rows.size(row) };
  }, [who, PANE[who], row, col] as const);
}

export async function clickCell(page: Page, who: Who, row: number, col: number, opts: { modifiers?: ('Shift' | 'Control')[] } = {}) {
  const p = await cellXY(page, who, row, col);
  for (const m of opts.modifiers ?? []) await page.keyboard.down(m);
  await page.mouse.click(p.x, p.y);
  for (const m of opts.modifiers ?? []) await page.keyboard.up(m);
}

export async function shown(page: Page, who: Who, a1: string): Promise<string> {
  return page.evaluate(([who, a1]) => {
    const ctl = (window.__sheets as Record<string, any>)[who as string];
    const m = /^([A-Z]+)(\d+)$/.exec(a1 as string)!;
    let c = 0; for (const ch of m[1]) c = c * 26 + ch.charCodeAt(0) - 64;
    return ctl.engine.formatted(ctl.sid, +m[2] - 1, c - 1);
  }, [who, a1] as const);
}

export async function typeInto(page: Page, who: Who, row: number, col: number, text: string, end = 'Enter') {
  await clickCell(page, who, row, col);
  await page.keyboard.type(text);
  await page.keyboard.press(end);
}

export async function waitShown(page: Page, who: Who, a1: string, value: string) {
  await expect.poll(() => shown(page, who, a1), { timeout: 5000 }).toBe(value);
}
