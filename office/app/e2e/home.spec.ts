import { expect, test } from '@playwright/test'

import { openHome } from './helpers'

test.describe('home', () => {
  test('create, open, rename, star, search, delete, restore', async ({ page }) => {
    await openHome(page)
    // Create a document from the "Neu" menu.
    await page.locator('[data-new-button]').click()
    await page.locator('[data-new="docs"]').click()
    await expect(page).toHaveURL(/\/d\/[\w-]+$/)
    await expect(page.locator('[data-page="editor"][data-app="docs"]')).toBeVisible()
    await expect(page.locator('button[data-doc-title]')).toContainText('Unbenanntes Dokument')

    // Rename inline in the title bar.
    await page.locator('button[data-doc-title]').click()
    await page.locator('[data-title-input]').fill('Testbericht Q4')
    await page.keyboard.press('Enter')
    await expect(page.locator('button[data-doc-title]')).toContainText('Testbericht Q4')

    // Back home: the new file is first.
    await page.goto('/')
    const row = page.locator('[data-doc-row]').filter({ hasText: 'Testbericht Q4' })
    await expect(page.locator('[data-doc-row]').first()).toContainText('Testbericht Q4')

    // Rename through the menu dialog.
    await row.locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'Umbenennen' }).click()
    await page.locator('[data-dialog="rename"] input').fill('Bericht Zwölf')
    await page.getByRole('button', { name: 'Speichern' }).click()
    const row2 = page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' })
    await expect(row2).toBeVisible()

    // Star, then find it under "Mit Stern".
    await row2.hover()
    await row2.getByRole('button', { name: 'Mit Stern markieren' }).click()
    await page.getByRole('link', { name: 'Mit Stern' }).click()
    await expect(page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' })).toBeVisible()
    await page.getByRole('link', { name: 'Start' }).click()

    // Search.
    await page.getByRole('searchbox', { name: 'Dateien durchsuchen' }).fill('zwölf')
    await expect(page.locator('[data-doc-row]')).toHaveCount(1)
    await page.getByRole('searchbox', { name: 'Dateien durchsuchen' }).fill('gibtsnicht')
    await expect(page.locator('[data-empty]')).toContainText('Keine Treffer')
    await page.getByRole('searchbox', { name: 'Dateien durchsuchen' }).fill('')

    // Delete to trash, restore, delete forever.
    await page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' }).locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'In den Papierkorb' }).click()
    await expect(page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' })).toHaveCount(0)
    await page.getByRole('link', { name: /Papierkorb/ }).click()
    const trashed = page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' })
    await expect(trashed).toBeVisible()
    await trashed.locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'Wiederherstellen' }).click()
    await expect(trashed).toHaveCount(0)
    await page.getByRole('link', { name: 'Start' }).click()
    await page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' }).locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'In den Papierkorb' }).click()
    await page.getByRole('link', { name: /Papierkorb/ }).click()
    await page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' }).locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'Endgültig löschen' }).click()
    await page.locator('[data-dialog="confirm"]').getByRole('button', { name: 'Endgültig löschen' }).click()
    await expect(page.locator('[data-doc-row]').filter({ hasText: 'Bericht Zwölf' })).toHaveCount(0)
  })

  test('opens files, creates from templates, filters by type and owner, grid view', async ({ page }) => {
    await openHome(page)
    await page.locator('[data-doc-row]').filter({ hasText: 'Budget 2027' }).click()
    await expect(page.locator('[data-page="editor"][data-app="sheets"]')).toBeVisible()
    await page.goBack()

    await page.getByRole('tab', { name: 'Präsentation' }).click()
    await page.locator('[data-template="slides-pitch"]').click()
    await expect(page.locator('[data-page="editor"][data-app="slides"]')).toBeVisible()
    await page.goto('/')

    await page.getByRole('combobox', { name: 'Typ' }).click()
    await page.getByRole('option', { name: 'Tabellen' }).click()
    const rows = page.locator('[data-doc-row]')
    await expect(rows).toHaveCount(3)
    await page.getByRole('combobox', { name: 'Besitzer' }).click()
    await page.getByRole('option', { name: 'Andere' }).click()
    await expect(rows).toHaveCount(1)
    await expect(rows.first()).toContainText('Kundenliste Nord')

    await page.getByRole('radio', { name: 'Kacheln' }).click()
    await expect(page.locator('[data-doc-card]')).toHaveCount(1)
    await page.getByRole('link', { name: 'Für mich freigegeben' }).click()
    await expect(page.locator('[data-doc-card]')).toHaveCount(1)
  })

  test('folders: create, rename, move a file, open', async ({ page }) => {
    await openHome(page)
    await page.getByRole('button', { name: 'Neuer Ordner' }).click()
    const input = page.getByRole('textbox', { name: 'Ordnername' })
    await input.fill('Kunden')
    await input.press('Enter')
    await expect(page).toHaveURL(/\/folder\//)
    await expect(page.getByRole('heading', { name: 'Kunden' })).toBeVisible()
    await page.getByRole('link', { name: 'Start' }).click()
    await page.locator('[data-doc-row]').filter({ hasText: 'Roadmap 2027' }).locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'Verschieben nach' }).click()
    await page.getByRole('menuitem', { name: 'Kunden' }).click()
    await page.getByRole('link', { name: /Kunden/ }).click()
    await expect(page.locator('[data-doc-row]')).toHaveCount(1)
    await expect(page.locator('[data-doc-row]')).toContainText('Roadmap 2027')
  })

  test('import routes each format to its editor', async ({ page }) => {
    await openHome(page)
    const cases = [
      ['Zahlen.csv', 'sheets'],
      ['Notizen.md', 'docs'],
      ['Vortrag.pptx', 'slides'],
      ['Bericht.odt', 'docs'],
    ] as const
    for (const [name, app] of cases) {
      await page.goto('/')
      await page.locator('[data-import-input]').setInputFiles({ name, mimeType: 'application/octet-stream', buffer: Buffer.from('a;b\n1;2\n') })
      await expect(page.locator(`[data-page="editor"][data-app="${app}"]`)).toBeVisible()
      await expect(page.locator('button[data-doc-title]')).toContainText(name.split('.')[0])
      await expect(page.getByText(`${name} importiert`)).toBeVisible()
    }
    await page.goto('/')
    await page.locator('[data-import-input]').setInputFiles({ name: 'bild.png', mimeType: 'image/png', buffer: Buffer.from('x') })
    await expect(page.getByText('bild.png: Format nicht unterstützt')).toBeVisible()
  })
})
