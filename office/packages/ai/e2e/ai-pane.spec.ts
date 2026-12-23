import { expect, test, type Page } from '@playwright/test'
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'

const SHOTS = join(import.meta.dirname, '../../../../_scratch/office/ai')
mkdirSync(SHOTS, { recursive: true })

const pane = (page: Page) => page.getByTestId('ai-pane')
const shot = (page: Page, name: string) => pane(page).screenshot({ path: join(SHOTS, name) })

async function send(page: Page, text: string) {
  const box = page.getByLabel('Nachricht an die KI')
  await box.fill(text)
  await box.press('Enter')
}

test('empty state shows three German suggestions', async ({ page }) => {
  await page.goto('/')
  await expect(page.getByTestId('ai-empty')).toBeVisible()
  await expect(page.getByTestId('ai-empty').getByRole('button')).toHaveCount(3)
  await expect(page.getByText('Prüfe Rechtschreibung und Zeichensetzung.')).toBeVisible()
  await shot(page, '1_leer.png')
  await page.screenshot({ path: join(SHOTS, '0_demo_ganz.png') })
})

test('send: streaming, tool rows, change card, accept all', async ({ page }) => {
  await page.goto('/?delay=40')
  await send(page, 'Kürze den Preisteil und füge eine Zahlungsbedingung hinzu.')
  await expect(page.getByTestId('ai-user-message')).toHaveText('Kürze den Preisteil und füge eine Zahlungsbedingung hinzu.')

  // A running tool row appears while the run works.
  await expect(page.locator('[data-testid="ai-tool-row"][data-status="running"]').first()).toBeVisible()
  await expect(page.getByTestId('ai-change-header')).toHaveText('Arbeitet …')
  await shot(page, '2_laeuft.png')

  // Streaming: the text grows before the run ends.
  const answer = page.getByTestId('ai-answer')
  await expect(answer.getByTestId('ai-markdown')).toBeVisible()
  const partial = (await answer.getByTestId('ai-markdown').innerText()).length
  await expect(answer).toHaveAttribute('data-status', 'done')
  const full = (await answer.getByTestId('ai-markdown').innerText()).length
  expect(partial).toBeLessThan(full)

  await expect(page.getByTestId('ai-change-header')).toHaveText('3 Änderungen vorgeschlagen')
  await expect(page.getByTestId('ai-tool-row')).toHaveCount(3)
  await expect(page.locator('[data-testid="ai-tool-row"][data-status="done"]')).toHaveCount(3)
  await shot(page, '3_vorgeschlagen.png')
  await page.screenshot({ path: join(SHOTS, '3_demo_ganz.png') })

  await page.getByRole('button', { name: 'Alle übernehmen' }).click()
  await expect(page.getByTestId('ai-change-header')).toHaveText('3 Änderungen übernommen')
  await expect(page.getByRole('button', { name: 'Alle übernehmen' })).toHaveCount(0)
  const blocks = await page.evaluate(() => (window as any).__demo.blocks())
  expect(blocks.find((b: any) => b.id === 'b12').text).toContain('50 % bei Auftrag')
  await shot(page, '4_uebernommen.png')
})

test('reject all undoes the run', async ({ page }) => {
  await page.goto('/?delay=5')
  const before = await page.evaluate(() => (window as any).__demo.readView())
  await send(page, 'Kürze den Preisteil.')
  await expect(page.getByTestId('ai-change-header')).toHaveText('3 Änderungen vorgeschlagen')
  expect(await page.evaluate(() => (window as any).__demo.readView())).not.toBe(before)
  await page.getByRole('button', { name: 'Ablehnen', exact: true }).click()
  await expect(page.getByTestId('ai-change-header')).toHaveText('Änderungen abgelehnt')
  expect(await page.evaluate(() => (window as any).__demo.readView())).toBe(before)
  await shot(page, '5_abgelehnt.png')
})

test('suggest mode: accept and reject one change each', async ({ page }) => {
  await page.goto('/?delay=5&mode=suggest')
  await send(page, 'Kürze den Preisteil.')
  await expect(page.getByTestId('ai-change-header')).toHaveText('3 Änderungen vorgeschlagen')
  const rows = page.getByTestId('ai-tool-row')
  await page.waitForTimeout(150)
  await shot(page, '6_vorschlaege.png')
  await page.screenshot({ path: join(SHOTS, '6_demo_vorschlaege.png') })
  await rows.nth(0).getByRole('button', { name: 'Übernehmen' }).click()
  await rows.nth(1).getByRole('button', { name: 'Ablehnen' }).click()
  await expect(rows.nth(0)).toContainText('übernommen')
  await expect(rows.nth(1)).toContainText('abgelehnt')
  const blocks = await page.evaluate(() => (window as any).__demo.blocks())
  expect(blocks.find((b: any) => b.id === 'b12').text).toContain('pauschal')
  expect(blocks.some((b: any) => b.text.startsWith('Zahlungsziel'))).toBe(false)
  await page.getByRole('button', { name: 'Alle übernehmen' }).click()
  await expect(page.getByTestId('ai-change-header')).toHaveText('Änderungen entschieden')
  await shot(page, '7_einzeln_entschieden.png')
})

test('Esc stops a running request', async ({ page }) => {
  await page.goto('/?delay=80')
  await send(page, 'Kürze den Preisteil.')
  await expect(page.getByRole('button', { name: 'Stoppen' })).toBeVisible()
  await page.getByLabel('Nachricht an die KI').press('Escape')
  await expect(page.getByTestId('ai-answer')).toHaveAttribute('data-status', 'cancelled')
  await expect(page.getByText('Abgebrochen.')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Senden' })).toBeVisible()
  await shot(page, '8_abgebrochen.png')
})

test('Shift+Enter adds a new line instead of sending', async ({ page }) => {
  await page.goto('/')
  const box = page.getByLabel('Nachricht an die KI')
  await box.fill('Zeile 1')
  await box.press('Shift+Enter')
  await box.pressSequentially('Zeile 2')
  await expect(box).toHaveValue('Zeile 1\nZeile 2')
  await expect(page.getByTestId('ai-empty')).toBeVisible()
})

test('provider error shows an error box and retry', async ({ page }) => {
  await page.goto('/?scenario=error&delay=5')
  await send(page, 'Kürze den Preisteil.')
  await expect(page.getByTestId('ai-error')).toContainText('nicht erreichbar')
  await shot(page, '9_fehler.png')
  await page.getByRole('button', { name: 'Erneut versuchen' }).click()
  await expect(page.getByTestId('ai-answer')).toHaveCount(2)
})

test('tool error row, then recovery', async ({ page }) => {
  await page.goto('/?scenario=toolerror&delay=5')
  await send(page, 'Kürze den Preisteil.')
  await expect(page.getByTestId('ai-answer')).toHaveAttribute('data-status', 'done')
  await expect(page.locator('[data-testid="ai-tool-row"][data-status="error"]')).toContainText('gibt es nicht')
  await expect(page.getByTestId('ai-change-header')).toHaveText('1 Änderung vorgeschlagen')
  await shot(page, '10_werkzeugfehler.png')
})

test('render tool shows a thumbnail', async ({ page }) => {
  await page.goto('/?scenario=render&delay=5')
  await send(page, 'Prüfe das Layout der ersten Seite.')
  await expect(page.getByTestId('ai-render-thumb')).toBeVisible()
  await expect(page.getByTestId('ai-answer')).toHaveAttribute('data-status', 'done')
  const w = await page.getByTestId('ai-render-thumb').evaluate((img: HTMLImageElement) => img.naturalWidth)
  expect(w).toBeGreaterThan(100)
  await shot(page, '11_render.png')
})

test('suggestion chip sends; dark mode looks right', async ({ page }) => {
  await page.goto('/?delay=5')
  await page.evaluate(() => document.documentElement.classList.add('dark'))
  await page.getByRole('button', { name: 'Mach den Ton förmlicher.' }).click()
  await expect(page.getByTestId('ai-user-message')).toHaveText('Mach den Ton förmlicher.')
  await expect(page.getByTestId('ai-change-header')).toHaveText('3 Änderungen vorgeschlagen')
  await shot(page, '12_dunkel.png')
})
