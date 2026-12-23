import type { Page } from '@playwright/test'

import { expect } from './lib'

/** Create a share link through the share dialog; returns the URL from the clipboard. */
export async function shareLink(page: Page, opts: { role: 'viewer' | 'editor' | 'commenter'; password?: string; expiry?: boolean }): Promise<string> {
  await page.locator('[data-share-button]').click()
  const dlg = page.locator('[data-dialog="share"]')
  await expect(dlg).toBeVisible({ timeout: 20_000 })
  if (!(await dlg.locator('[data-link-form]').isVisible())) await dlg.getByRole('button', { name: 'Neuer Link' }).click()
  await dlg.getByRole('combobox', { name: 'Rolle für Link' }).click()
  await page.getByRole('option', { name: opts.role === 'editor' ? 'Kann bearbeiten' : opts.role === 'commenter' ? 'Kann kommentieren' : 'Kann lesen' }).click()
  if (opts.password) {
    await dlg.getByRole('switch', { name: 'Passwort verlangen' }).click()
    await dlg.getByLabel('Passwort', { exact: true }).fill(opts.password)
  }
  if (opts.expiry) {
    await dlg.getByRole('switch', { name: 'Ablaufdatum' }).click()
    await dlg.getByRole('button', { name: 'In 30 Tagen' }).click()
  }
  await dlg.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(page.getByText('Link erstellt und kopiert')).toBeVisible({ timeout: 60_000 })
  const url = await page.evaluate(() => navigator.clipboard.readText())
  await dlg.getByRole('button', { name: 'Fertig' }).click()
  await expect(dlg).toBeHidden()
  return url
}
