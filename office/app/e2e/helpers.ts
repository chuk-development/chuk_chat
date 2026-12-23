import path from 'node:path'

import { expect, type Page } from '@playwright/test'

export const SHOTS = path.resolve(import.meta.dirname, '../../../_scratch/office/app')

export interface Call {
  app: string
  command: string
  args?: unknown
}

export async function commandLog(page: Page): Promise<Call[]> {
  return page.evaluate(() => ((window as unknown as { __chukOffice?: { commandLog: Call[] } }).__chukOffice?.commandLog ?? []).map((c) => ({ app: c.app, command: c.command, args: c.args })))
}

export async function lastCall(page: Page) {
  const log = await commandLog(page)
  return log.at(-1)
}

export async function shellCommands(page: Page): Promise<string[]> {
  return page.evaluate(() => (window as unknown as { __chukOffice: { shellCommands: string[] } }).__chukOffice.shellCommands)
}

/** Open the home page with the demo data loaded. */
export async function openHome(page: Page, path = '/') {
  await page.goto(path)
  await expect(page.locator('[data-doc-row], [data-doc-card], [data-empty]').first()).toBeVisible()
}

/** Open an editor and wait until the placeholder editor is ready. */
export async function openEditor(page: Page, path: string) {
  await page.goto(path)
  await expect(page.locator('[data-editor-placeholder]')).toBeVisible()
  await expect(page.locator('[data-save-state="synced"]')).toBeAttached()
}

export async function settle(page: Page) {
  await page.evaluate(() => document.fonts.ready)
  await page.mouse.move(1, 1)
  await page.waitForTimeout(400)
}

export async function shot(page: Page, name: string) {
  await settle(page)
  await page.screenshot({ path: path.join(SHOTS, `${name}.png`) })
}
