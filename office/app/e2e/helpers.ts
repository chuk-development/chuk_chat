import fs from 'node:fs'
import path from 'node:path'

import { expect, type Browser, type BrowserContext, type Page } from '@playwright/test'

export const SHOTS = path.resolve(import.meta.dirname, '../../../_scratch/office/integration/shots')
fs.mkdirSync(SHOTS, { recursive: true })

export const FIXTURES = {
  docx: path.resolve(import.meta.dirname, '../../packages/docs/test/fixtures'),
  xlsx: path.resolve(import.meta.dirname, '../../packages/sheets/test/fixtures'),
  pptx: path.resolve(import.meta.dirname, '../../packages/slides/fixtures'),
}

export type App = 'docs' | 'sheets' | 'slides'

export interface Person {
  id: string
  name: string
  color: string
}

export const ANNA: Person = { id: 'u-anna', name: 'Anna Berg', color: '#0f766e' }
export const JONAS: Person = { id: 'u-jonas', name: 'Jonas Keller', color: '#9f1239' }
export const LENA: Person = { id: 'u-lena', name: 'Lena Vogt', color: '#1e40af' }

/** OFFICE_E2E_SLOW (playwright.config.ts): factor for the fixed waits of the helpers on a loaded machine. */
export const SLOW = Math.max(1, Number(process.env.OFFICE_E2E_SLOW ?? 1) || 1)

export function serverUrl(): string {
  const s = process.env.OFFICE_E2E_SERVER
  if (!s) throw new Error('OFFICE_E2E_SERVER missing (global setup)')
  return s
}

/** Point the app at the test server and give the browser a person (only on first load of the origin). */
export async function setupContext(context: BrowserContext, user: Person = ANNA, extra: { theme?: string } = {}) {
  await context.addInitScript(
    ({ server, user, theme }) => {
      ;(window as unknown as { __chukOfficeServer: string }).__chukOfficeServer = server
      if (!localStorage.getItem('chuk-office.settings.v1'))
        localStorage.setItem('chuk-office.settings.v1', JSON.stringify({ theme, user, ai: { provider: 'test', baseUrl: '', model: 'test', apiKey: '' } }))
    },
    { server: serverUrl(), user, theme: extra.theme ?? 'light' },
  )
}

export async function newUser(browser: Browser, user: Person, opts: { viewport?: { width: number; height: number } } = {}) {
  const context = await browser.newContext({ viewport: opts.viewport ?? { width: 1440, height: 900 }, locale: 'de-DE', timezoneId: 'Europe/Berlin', permissions: ['clipboard-read', 'clipboard-write'] })
  await setupContext(context, user)
  const page = await context.newPage()
  page.on('pageerror', (e) => console.log(`[${user.name}] pageerror: ${e.message}`))
  return { context, page }
}

export async function waitEditor(page: Page, app: App) {
  await expect(page.locator(`[data-page="editor"][data-app="${app}"]`)).toBeVisible()
  await expect(page.locator(`[data-editor="${app}"]`)).toBeVisible({ timeout: 30_000 * SLOW })
  await page.waitForFunction(() => !!(window as unknown as { __chukOffice?: { api?: unknown } }).__chukOffice?.api)
}

export async function waitSynced(page: Page, timeout = 20_000 * SLOW) {
  await expect(page.locator('[data-save-state="synced"]').first()).toBeAttached({ timeout })
}

/** New document (optionally from a template) through the "new" route. Returns the doc id. */
export async function createDoc(page: Page, app: App, template?: string): Promise<string> {
  await page.goto(`/new/${app}${template ? `?template=${template}` : ''}`)
  await expect(page).toHaveURL(/\/d\/[\w-]+/)
  await waitEditor(page, app)
  await waitSynced(page)
  return new URL(page.url()).pathname.split('/').pop()!
}

/** Create a share link through the share dialog; returns the full URL (from the clipboard). */
export async function shareLink(page: Page, opts: { role: 'viewer' | 'editor'; password?: string }): Promise<string> {
  await page.locator('[data-share-button]').click()
  const dlg = page.locator('[data-dialog="share"]')
  await expect(dlg).toBeVisible()
  if (!(await dlg.locator('[data-link-form]').isVisible())) await dlg.getByRole('button', { name: 'Neuer Link' }).click()
  await dlg.getByRole('combobox', { name: 'Rolle für Link' }).click()
  await page.getByRole('option', { name: opts.role === 'editor' ? 'Kann bearbeiten' : 'Kann lesen' }).click()
  if (opts.password) {
    await dlg.getByRole('switch', { name: 'Passwort verlangen' }).click()
    await dlg.getByLabel('Passwort', { exact: true }).fill(opts.password)
  }
  await dlg.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(page.getByText('Link erstellt und kopiert')).toBeVisible({ timeout: 30_000 * SLOW })
  const url = await page.evaluate(() => navigator.clipboard.readText())
  await dlg.getByRole('button', { name: 'Fertig' }).click()
  await expect(dlg).toBeHidden()
  return url
}

export async function settle(page: Page, ms = 400) {
  await page.evaluate(() => document.fonts.ready)
  await page.waitForTimeout(ms)
}

export async function shot(page: Page, name: string) {
  await settle(page)
  await page.screenshot({ path: path.join(SHOTS, `${name}.png`) })
}

/** Run a command on the shell adapter (window.__chukOffice.api). */
export async function run(page: Page, command: string, args?: unknown) {
  await page.evaluate(([c, a]) => (window as unknown as { __chukOffice: { api: { run(c: string, a?: unknown): void } } }).__chukOffice.api.run(c as string, a), [command, args] as const)
}

/** Raw package command (window.__chukOffice.api.raw). */
export async function raw(page: Page, command: string, args?: unknown) {
  await page.evaluate(([c, a]) => (window as unknown as { __chukOffice: { api: { raw: { run(c: string, a?: unknown): void } } } }).__chukOffice.api.raw.run(c as string, a), [command, args] as const)
}

export async function pkgState<T = Record<string, unknown>>(page: Page): Promise<T> {
  return page.evaluate(() => (window as unknown as { __chukOffice: { api: { raw: { getState(): unknown } } } }).__chukOffice.api.raw.getState()) as Promise<T>
}

export async function readView(page: Page): Promise<string> {
  return page.evaluate(() => (window as unknown as { __chukOffice: { api: { ai: { readView(): string } } } }).__chukOffice.api.ai.readView())
}

/** All bytes the server wrote to disk (SQLite file, WAL). */
export function serverBytes(): Buffer {
  const dir = process.env.OFFICE_E2E_DATA!
  const parts: Buffer[] = []
  const walk = (d: string) => {
    for (const f of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, f.name)
      if (f.isDirectory()) walk(p)
      else if (!f.name.endsWith('.log')) parts.push(fs.readFileSync(p))
    }
  }
  walk(dir)
  return Buffer.concat(parts)
}

/** Assert that none of the markers is anywhere in the server's files (UTF-8 or UTF-16). */
export function expectNoPlaintext(markers: string[]) {
  const bytes = serverBytes()
  expect(bytes.length).toBeGreaterThan(0)
  for (const m of markers) {
    expect(bytes.includes(Buffer.from(m, 'utf8')), `marker "${m}" in server data (utf8)`).toBe(false)
    expect(bytes.includes(Buffer.from(m, 'utf16le')), `marker "${m}" in server data (utf16)`).toBe(false)
  }
}

/** Scripted AI model turns for the next request (provider "test"). */
export async function setTestModel(page: Page, turns: unknown[]) {
  await page.evaluate((t) => {
    ;(window as unknown as { __chukOfficeTestModel: unknown }).__chukOfficeTestModel = t
  }, turns)
}

/** Ask the AI pane (opens it) and wait for the run to end. */
export async function askAi(page: Page, text: string) {
  if (!(await page.locator('[data-testid="ai-pane"]').isVisible())) await page.locator('[data-pane-toggle="ai"], button[aria-label="KI-Assistent"]').first().click()
  const pane = page.locator('[data-testid="ai-pane"]')
  await expect(pane).toBeVisible()
  const box = pane.locator('textarea')
  await box.fill(text)
  await box.press('Enter')
}

/** Playwright `test` whose default context talks to the test server as Anna. */
import { test as base } from '@playwright/test'
export const test = base.extend({
  context: async ({ context }, use) => {
    await setupContext(context, ANNA)
    await use(context)
  },
})

export async function openHome(page: Page, path = '/') {
  await page.goto(path)
  await expect(page.locator('[data-doc-row], [data-doc-card], [data-empty], [data-template]').first()).toBeVisible()
}
