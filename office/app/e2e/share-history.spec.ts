import { expect, test } from '@playwright/test'

import { openEditor } from './helpers'

test('share dialog: invite, roles, remove, password link, expiry, copy, revoke', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'])
  await openEditor(page, '/d/demo-angebot')
  await page.locator('[data-share-button]').click()
  const dlg = page.locator('[data-dialog="share"]')
  await expect(dlg.getByRole('heading')).toHaveText('„Angebot Q1 2027“ teilen')

  // Invite: invalid, then valid.
  await dlg.getByRole('textbox', { name: 'E-Mail-Adresse' }).fill('lena@')
  await dlg.getByRole('button', { name: 'Einladen' }).click()
  await expect(dlg.getByRole('alert')).toContainText('Ungültige E-Mail-Adresse')
  await dlg.getByRole('textbox', { name: 'E-Mail-Adresse' }).fill('lena.vogt@beispiel.de')
  await dlg.getByRole('combobox', { name: 'Rolle für Einladung' }).click()
  await page.getByRole('option', { name: 'Kann kommentieren' }).click()
  await dlg.getByRole('button', { name: 'Einladen' }).click()
  const lena = dlg.locator('[data-member="lena.vogt@beispiel.de"]')
  await expect(lena).toContainText('Lena Vogt')
  await expect(lena.getByRole('combobox')).toContainText('Kann kommentieren')
  await dlg.getByRole('textbox', { name: 'E-Mail-Adresse' }).fill('lena.vogt@beispiel.de')
  await dlg.getByRole('button', { name: 'Einladen' }).click()
  await expect(dlg.getByRole('alert')).toContainText('schon Zugriff')
  await dlg.getByRole('textbox', { name: 'E-Mail-Adresse' }).fill('')

  // Change a role, remove a person.
  await dlg.getByRole('combobox', { name: 'Rolle von Anna Berg' }).click()
  await page.getByRole('option', { name: 'Kann lesen' }).click()
  await expect(dlg.getByRole('combobox', { name: 'Rolle von Anna Berg' })).toContainText('Kann lesen')
  await dlg.getByRole('combobox', { name: 'Rolle von Jonas Keller' }).click()
  await page.getByRole('option', { name: 'Zugriff entfernen' }).click()
  await expect(dlg.locator('[data-member="jonas.keller@muster.de"]')).toHaveCount(0)

  // Existing password link: copy.
  await expect(dlg.locator('[data-link]')).toHaveCount(1)
  await dlg.locator('[data-link]').getByRole('button', { name: 'Kopieren' }).click()
  expect(await page.evaluate(() => navigator.clipboard.readText())).toMatch(/\/d\/demo-angebot#pw$/)

  // New link with password (too short, then ok) and expiry.
  await dlg.getByRole('button', { name: 'Neuer Link' }).click()
  const form = dlg.locator('[data-link-form]')
  await form.getByRole('combobox', { name: 'Rolle für Link' }).click()
  await page.getByRole('option', { name: 'Kann bearbeiten' }).click()
  await form.getByRole('switch', { name: 'Passwort verlangen' }).click()
  await form.getByRole('textbox', { name: 'Passwort' }).fill('kurz')
  await form.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(dlg.getByRole('alert')).toContainText('mindestens 6 Zeichen')
  await form.getByRole('textbox', { name: 'Passwort' }).fill('geheim-2027')
  await form.getByRole('button', { name: 'Passwort anzeigen' }).click()
  await expect(form.getByRole('textbox', { name: 'Passwort' })).toHaveAttribute('type', 'text')
  await form.getByRole('switch', { name: 'Ablaufdatum' }).click()
  await expect(form.getByLabel('Ablaufdatum wählen')).toBeVisible()
  await form.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(dlg.locator('[data-link]')).toHaveCount(2)
  const newest = dlg.locator('[data-link]').nth(1)
  await expect(newest).toContainText('Kann bearbeiten')
  await expect(newest).toContainText('Passwort')
  await expect(newest).toContainText('bis')
  expect(await page.evaluate(() => navigator.clipboard.readText())).toMatch(/#pw$/)

  // Link without password carries the key in the fragment, shown masked.
  await dlg.getByRole('button', { name: 'Neuer Link' }).click()
  await dlg.locator('[data-link-form]').getByRole('button', { name: 'Link erstellen' }).click()
  await expect(dlg.locator('[data-link]')).toHaveCount(3)
  expect(await page.evaluate(() => navigator.clipboard.readText())).toMatch(/#k=[\w-]{20,}$/)
  await expect(dlg.locator('[data-link]').nth(2).getByRole('textbox')).toHaveValue(/#k=••••••$/)

  // Revoke.
  await dlg.locator('[data-link]').first().getByRole('button', { name: 'Widerrufen' }).click()
  await expect(dlg.locator('[data-link]')).toHaveCount(2)
  await dlg.getByRole('button', { name: 'Fertig' }).click()
  await expect(dlg).toHaveCount(0)

  // Persisted in the index: reopen.
  await page.reload()
  await page.locator('[data-share-button]').click()
  await expect(page.locator('[data-dialog="share"] [data-link]')).toHaveCount(2)
  await expect(page.locator('[data-dialog="share"] [data-member="lena.vogt@beispiel.de"]')).toBeVisible()
})

test('version history: list, preview read-only, name, save, restore', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot')
  await page.getByRole('button', { name: 'Versionsverlauf' }).click()
  const pane = page.locator('[data-pane="history"]')
  await expect(pane.locator('[data-version]')).toHaveCount(4)
  await expect(pane).toContainText('Heute')
  await expect(pane).toContainText('Gestern')
  await expect(pane.locator('[data-version="v4"]')).toContainText('Preisteil gekürzt (3 Änderungen)')
  await expect(pane.locator('[data-restore]')).toBeDisabled() // the newest is selected

  // Preview an older version: read-only banner, ribbon disabled.
  await pane.getByRole('button', { name: /Version 14:12 von Jonas Keller/ }).click()
  await pane.getByRole('button', { name: 'Vorschau' }).click()
  await expect(page.locator('[data-preview-banner]')).toContainText('nur lesen')
  await expect(page.locator('[data-ribbon="full"] [data-cmd="format.bold"]')).toBeDisabled()

  // Name it.
  await pane.locator('[data-version="v2"]').hover()
  await pane.locator('[data-version="v2"]').getByRole('button', { name: 'Aktionen für diese Version' }).click()
  await page.getByRole('menuitem', { name: 'Version benennen' }).click()
  await pane.getByRole('textbox', { name: 'Versionsname' }).fill('Mit Kommentaren')
  await pane.getByRole('textbox', { name: 'Versionsname' }).press('Enter')
  await expect(pane.locator('[data-version="v2"]')).toContainText('Mit Kommentaren')

  // Restore from the banner.
  await page.locator('[data-preview-banner]').getByRole('button', { name: 'Wiederherstellen' }).click()
  await expect(page.locator('[data-preview-banner]')).toHaveCount(0)
  await expect(pane.locator('[data-version]')).toHaveCount(5)
  await expect(pane.locator('[data-version]').first()).toContainText('Wiederhergestellt')
  await expect(page.locator('[data-ribbon="full"] [data-cmd="format.bold"]')).toBeEnabled()

  // Save the current state as a named version.
  await pane.getByRole('button', { name: 'Aktuelle Version speichern' }).click()
  await pane.getByRole('textbox', { name: 'Name der neuen Version' }).fill('An Kunden gesendet')
  await pane.getByRole('button', { name: 'Speichern', exact: true }).click()
  await expect(pane.locator('[data-version]')).toHaveCount(6)
  await expect(pane.locator('[data-version]').first()).toContainText('An Kunden gesendet')
})

test('read-only member: viewer gets the read-only frame', async ({ page }) => {
  await openEditor(page, '/d/demo-kunden')
  await expect(page.getByText('Nur lesen').first()).toBeVisible()
  await expect(page.locator('[data-ribbon="full"] [data-cmd="format.bold"]')).toBeDisabled()
  await expect(page.locator('[data-ribbon="full"] [data-cmd="clipboard.copy"]')).toBeEnabled()
})
