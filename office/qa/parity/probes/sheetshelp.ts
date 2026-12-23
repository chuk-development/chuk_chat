/* Helpers for the Sheets editor (canvas grid). Cell geometry assumes default sizes on a fresh sheet. */
import type { Page } from '@playwright/test'

import { aiRead, pkgState } from './lib'

export const HEADER_W = 44
export const HEADER_H = 24
export const COL_W = 100
export const ROW_H = 24

export function parseRef(ref: string): { c: number; r: number } {
  const m = /^([A-Z]+)(\d+)$/.exec(ref)!
  let c = 0
  for (const ch of m[1]) c = c * 26 + (ch.charCodeAt(0) - 64)
  return { c: c - 1, r: Number(m[2]) - 1 }
}

/** Page coordinates of a cell centre (fresh sheet, no scroll, default sizes). */
export async function cellXY(page: Page, ref: string): Promise<{ x: number; y: number }> {
  const g = (await page.locator('[data-grid-canvas]').boundingBox())!
  const { c, r } = parseRef(ref)
  return { x: g.x + HEADER_W + c * COL_W + COL_W / 2, y: g.y + HEADER_H + r * ROW_H + ROW_H / 2 }
}

/** Go to a cell through the name box (Excel: Namenfeld). */
export async function go(page: Page, ref: string) {
  const nb = page.locator('[data-name-box]')
  await nb.click()
  await nb.fill(ref)
  await nb.press('Enter')
  // the grid takes the focus back after Enter in the name box
  for (let i = 0; i < 20; i++) {
    if (await page.evaluate(() => !document.activeElement?.hasAttribute('data-name-box'))) break
    await page.waitForTimeout(100)
  }
  await page.waitForTimeout(150)
}

/** Type into a cell and confirm with Enter. */
export async function put(page: Page, ref: string, text: string) {
  await go(page, ref)
  await page.keyboard.type(text)
  await page.keyboard.press('Enter')
}

/** Fill a column downwards from a start cell (Enter moves down). */
export async function putColumn(page: Page, ref: string, values: string[]) {
  await go(page, ref)
  for (const v of values) {
    await page.keyboard.type(v)
    await page.keyboard.press('Enter')
  }
}

/** Fill rows (Tab between cells, Enter at the end goes back to the first column, like Excel). */
export async function putRows(page: Page, ref: string, rows: string[][]) {
  const { c, r } = parseRef(ref)
  const col = (n: number) => String.fromCharCode(65 + n)
  for (let j = 0; j < rows.length; j++) {
    await go(page, `${col(c)}${r + 1 + j}`)
    const row = rows[j]
    for (let i = 0; i < row.length; i++) {
      await page.keyboard.type(row[i])
      await page.keyboard.press(i === row.length - 1 ? 'Enter' : 'Tab')
    }
  }
}

/** Shown values of a range (read-only AI view of what the grid draws). */
export async function values(page: Page, range: string): Promise<Record<string, string>> {
  const txt = await aiRead(page, 'sheet_read_range', { range })
  const out: Record<string, string> = {}
  const lines = txt.split('\n').filter((l) => l.startsWith('|'))
  const head = lines[0].split('|').map((s) => s.trim()).slice(2, -1)
  for (const l of lines.slice(1)) {
    const cells = l.split('|').map((s) => s.trim())
    const row = cells[1]
    if (!/^\d+$/.test(row)) continue
    cells.slice(2, -1).forEach((v, i) => {
      out[`${head[i]}${row}`] = v.replace(/\s*\{.*\}$/, '')
    })
  }
  return out
}
export async function val(page: Page, ref: string): Promise<string> {
  return (await values(page, `${ref}:${ref}`))[ref] ?? ''
}
export async function formulaOf(page: Page, ref: string): Promise<string> {
  const txt = await aiRead(page, 'sheet_read_range', { range: `${ref}:${ref}` })
  return /\{(=.*?)\}/.exec(txt)?.[1] ?? ''
}

export async function sstate<T = Record<string, unknown>>(page: Page) {
  return pkgState<T>(page)
}

/** Click on a cell (mouse). */
export async function clickCell(page: Page, ref: string, mods: ('Shift' | 'Control')[] = [], button: 'left' | 'right' = 'left') {
  const p = await cellXY(page, ref)
  for (const m of mods) await page.keyboard.down(m)
  await page.mouse.click(p.x, p.y, { button })
  for (const m of mods) await page.keyboard.up(m)
  await page.waitForTimeout(150)
}

/** Select a range by mouse drag. */
export async function dragSelect(page: Page, from: string, to: string) {
  const a = await cellXY(page, from)
  const b = await cellXY(page, to)
  await page.mouse.move(a.x, a.y)
  await page.mouse.down()
  await page.mouse.move(b.x, b.y, { steps: 6 })
  await page.mouse.up()
  await page.waitForTimeout(200)
}

/** Fresh sheet: wait for the grid. */
export async function waitGrid(page: Page) {
  await page.locator('[data-grid-canvas]').waitFor({ state: 'visible', timeout: 60_000 })
  await page.waitForTimeout(800)
}
