/*
 * Review screenshots of the integrated app (real documents, real server)
 * to _scratch/office/integration/shots/. Look at them after each run.
 */
import { expect } from '@playwright/test'

import { createDoc, openHome, shareLink, shot, test, waitEditor, SLOW } from './helpers'

test('home with real documents, templates, backstage, share, settings', async ({ page }) => {
  test.setTimeout(240_000 * SLOW)
  await openHome(page)
  await shot(page, 'ui-01-start-leer')
  await createDoc(page, 'docs', 'docs-letter')
  await createDoc(page, 'sheets', 'sheets-invoice')
  await createDoc(page, 'slides', 'slides-pitch')
  await openHome(page)
  await expect(page.locator('[data-doc-row]')).toHaveCount(3)
  await shot(page, 'ui-02-start-dokumente')
  await page.getByRole('radio', { name: 'Kacheln' }).click()
  await shot(page, 'ui-03-start-kacheln')

  await page.locator('[data-doc-row], [data-doc-card]').filter({ hasText: 'Geschäftsbrief' }).first().click()
  await waitEditor(page, 'docs')
  await shot(page, 'ui-04-brief')
  await page.getByRole('tab', { name: 'Datei' }).click()
  await page.getByRole('button', { name: 'Exportieren' }).first().click()
  await shot(page, 'ui-05-datei-exportieren')
  await page.keyboard.press('Escape')
  await page.locator('[data-share-button]').click()
  await shot(page, 'ui-06-teilen-dialog')
  await page.keyboard.press('Escape')
  await shareLink(page, { role: 'editor', password: 'Geheim-12345' })
  await page.locator('[data-share-button]').click()
  await shot(page, 'ui-07-teilen-mit-links')
  await page.keyboard.press('Escape')
  await page.locator('[data-pane-toggle="ai"]').click()
  await shot(page, 'ui-08-ki-leer')
  await page.locator('[data-pane-toggle="history"]').click()
  await shot(page, 'ui-09-verlauf')
  await page.getByRole('tab', { name: 'Layout' }).click()
  await page.locator('[data-cmd="layout.margins"]').hover()
  await shot(page, 'ui-10-folgt-tooltip')

  await page.goto('/settings')
  await shot(page, 'ui-11-einstellungen')
})

test('tablet and phone with a real sheet and deck', async ({ page }) => {
  test.setTimeout(180_000 * SLOW)
  await page.setViewportSize({ width: 1024, height: 768 })
  await createDoc(page, 'sheets', 'sheets-household')
  await shot(page, 'ui-12-tablet-tabelle')
  await page.setViewportSize({ width: 390, height: 844 })
  await createDoc(page, 'docs', 'docs-minutes')
  await shot(page, 'ui-13-telefon-dokument')
  await createDoc(page, 'slides', 'slides-workshop')
  await shot(page, 'ui-14-telefon-folien')
})
