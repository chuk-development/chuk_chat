/*
 * Home (round 3): folder tree with subfolders, drag and drop into folders,
 * bulk actions, sort, recent, templates gallery with categories, offline
 * mark per document, storage, owner after the host sets the person.
 */
import { expect, test } from '@playwright/test'

import { ANNA, createDoc, openHome, waitEditor, SLOW } from './helpers'
import { person, shot3 } from './r3'

test('folders tree, drag and drop, bulk actions, sort, recent', async ({ browser }) => {
  test.setTimeout(240_000 * SLOW)
  const A = await person(browser, ANNA)
  const page = A.page
  await createDoc(page, 'docs', 'docs-letter')
  await createDoc(page, 'sheets', 'sheets-invoice')
  await createDoc(page, 'slides', 'slides-roadmap')
  await openHome(page)
  await expect(page.locator('[data-doc-row]')).toHaveCount(3)

  // Offline mark: all three are on this device (synced, or with changes still waiting for the server).
  await expect(page.locator('[data-doc-row] [data-offline="offline"], [data-doc-row] [data-offline="pending"]')).toHaveCount(3, { timeout: 30_000 })
  await expect(page.locator('[data-doc-row] [data-offline="none"]')).toHaveCount(0)
  // Storage of this device.
  await expect(page.locator('[data-storage="device"]')).toBeVisible()

  // Folder "Kunden" with a subfolder "2027".
  await page.getByRole('button', { name: 'Neuer Ordner' }).click()
  const input = page.getByRole('textbox', { name: 'Ordnername' })
  await input.fill('Kunden')
  await input.press('Enter')
  await expect(page.getByRole('heading', { name: 'Kunden' })).toBeVisible()
  await page.locator('[data-subfolders]').getByRole('button', { name: 'Neuer Unterordner' }).click()
  const sub = page.getByRole('textbox', { name: 'Ordnername' })
  await sub.fill('2027')
  await sub.press('Enter')
  await expect(page.locator('[data-breadcrumb]')).toContainText('Kunden')
  await expect(page.locator('[data-folder-node] [data-folder-node]')).toContainText('2027')

  // Drag the letter onto "Kunden" in the tree.
  await page.getByRole('link', { name: 'Start' }).click()
  const letter = page.locator('[data-doc-row]', { hasText: 'Geschäftsbrief' })
  const kunden = page.locator('[data-folder-node]').filter({ hasText: 'Kunden' }).first().locator('a').first()
  await letter.dragTo(kunden)
  await expect(page.getByText(/1 verschoben nach Kunden/)).toBeVisible()
  await kunden.click()
  await expect(page.locator('[data-doc-row]')).toHaveCount(1)
  // ... and from there onto the subfolder chip.
  await page.locator('[data-doc-row]').first().dragTo(page.locator('[data-subfolder]').first())
  await expect(page.locator('[data-doc-row]')).toHaveCount(0)
  await page.locator('[data-subfolder]').first().click()
  await expect(page.locator('[data-doc-row]')).toHaveCount(1)
  await shot3(page, 'home-01-unterordner')

  // Bulk: select two on Home, star, move, trash, restore.
  await page.getByRole('link', { name: 'Start' }).click()
  await page.locator('[data-doc-row]', { hasText: 'Rechnung' }).hover()
  await page.locator('[data-doc-row]', { hasText: 'Rechnung' }).getByRole('checkbox').click()
  await page.locator('[data-doc-row]', { hasText: 'Roadmap' }).click({ modifiers: ['Control'] })
  await expect(page.locator('[data-bulk-bar] [data-selected-count="2"]')).toBeVisible()
  await shot3(page, 'home-02-auswahl')
  await page.locator('[data-bulk="star"]').click()
  await expect(page.locator('[data-bulk-bar]')).toHaveCount(0)
  await page.getByRole('link', { name: 'Mit Stern' }).click()
  await expect(page.locator('[data-doc-row]')).toHaveCount(2)
  await page.locator('[data-select-all]').click()
  await page.locator('[data-bulk="trash"]').click()
  await expect(page.locator('[data-doc-row]')).toHaveCount(0)
  await page.getByRole('link', { name: /Papierkorb/ }).click()
  await page.locator('[data-select-all]').click()
  await page.getByRole('button', { name: 'Wiederherstellen' }).click()
  await expect(page.locator('[data-doc-row]')).toHaveCount(0)

  // Sort by name (column header), both directions.
  await page.getByRole('link', { name: 'Start' }).click()
  await expect(page.locator('[data-doc-row]')).toHaveCount(3)
  await page.locator('[data-sort="name"]').click()
  const titles = async () => (await page.locator('[data-doc-row] [data-doc-title]').allTextContents()).map((s) => s.trim())
  expect(await titles()).toEqual(['Geschäftsbrief', 'Rechnung', 'Roadmap'])
  await page.locator('[data-sort="name"]').click()
  expect(await titles()).toEqual(['Roadmap', 'Rechnung', 'Geschäftsbrief'])
  await page.locator('[data-sort-menu]').click()
  await page.getByRole('menuitemradio', { name: 'Standard (zuletzt geändert)' }).click()

  // Recent: opened ones, last opened first.
  await page.locator('[data-doc-row]', { hasText: 'Rechnung' }).click()
  await waitEditor(page, 'sheets')
  await page.waitForTimeout(500)
  await page.goto('/recent')
  await expect(page.locator('[data-doc-row]').first()).toContainText('Rechnung')
  await A.context.close()
})

test('templates gallery with categories; new templates write real content', async ({ browser }) => {
  test.setTimeout(120_000 * SLOW)
  const A = await person(browser, ANNA)
  const page = A.page
  await openHome(page)
  await page.locator('[data-all-templates]').click()
  await expect(page.locator('[data-templates-page]')).toBeVisible()
  await shot3(page, 'templates-01-galerie')
  await page.locator('[data-category="finance"]').click()
  await expect(page.locator('[data-template="docs-invoice"]')).toBeVisible()
  await expect(page.locator('[data-template="docs-cv"]')).toHaveCount(0)
  await page.getByRole('tab', { name: 'Tabelle' }).click()
  await expect(page.locator('[data-template="sheets-travel"]')).toBeVisible()
  await page.locator('[data-template="sheets-travel"]').click()
  await expect(page.locator('[data-page="editor"][data-app="sheets"]')).toBeVisible()
  await expect.poll(() => page.evaluate(() => (window as unknown as { __chukOffice?: { api?: { ai: { readView(o: unknown): string } } } }).__chukOffice?.api?.ai.readView({ range: 'A1:D6' }) ?? ''), { timeout: 30_000 }).toContain('Hotel')
  await A.context.close()
})

test('phone: template captions stay inside their cards', async ({ browser }) => {
  const A = await person(browser, ANNA, { viewport: { width: 390, height: 844 } })
  const page = A.page
  await page.goto('/templates')
  await expect(page.locator('[data-template]').first()).toBeVisible()
  const boxes = await page.locator('[data-template]').evaluateAll((els) => els.map((el) => {
    const r = el.getBoundingClientRect()
    const spans = [...el.querySelectorAll('span.truncate')].map((s) => s.getBoundingClientRect())
    return { left: r.left, right: r.right, spans: spans.map((s) => ({ left: s.left, right: s.right })) }
  }))
  expect(boxes.length).toBeGreaterThan(6)
  for (const b of boxes) for (const s of b.spans) {
    expect(s.left).toBeGreaterThanOrEqual(b.left - 0.5)
    expect(s.right).toBeLessThanOrEqual(b.right + 0.5)
  }
  // Cards of one row do not overlap.
  const sorted = [...boxes].sort((a, b) => a.left - b.left)
  for (let i = 1; i < sorted.length; i++) if (Math.abs(sorted[i].left - sorted[i - 1].left) > 1) expect(sorted[i].left).toBeGreaterThanOrEqual(sorted[i - 1].right - 0.5)
  await shot3(page, 'templates-02-telefon')
  await page.goto('/')
  await shot3(page, 'home-03-telefon')
  await A.context.close()
})

test('owner column follows the person the host app sets', async ({ browser }) => {
  const A = await person(browser, { id: 'u-0a1b2c3d4e5f', name: 'Gast 0A1B', color: '#57534e' })
  const page = A.page
  await createDoc(page, 'docs')
  await openHome(page)
  await expect(page.locator('[data-doc-row] [data-owner="me"]')).toContainText('Ich')
  await page.evaluate(() => (window as unknown as { chukOffice: { receive(m: unknown): Promise<unknown> } }).chukOffice.receive({ v: 1, type: 'command', name: 'setUser', data: { id: 'acc-anna', name: 'Anna Berg', color: '#0f766e' } }))
  const owner = page.locator('[data-doc-row] [data-owner="me"]')
  await expect(owner).toContainText('Ich')
  await expect(owner.locator('span[aria-hidden]').first()).toHaveText('AB')
  await A.context.close()
})
