/*
 * Version history (round 3): "Aktuell" is the live state, author per
 * version, named versions and the filter, compare two versions (Docs word
 * diff, Sheets changed cells, Slides changed elements), restore from the
 * comparison, a copy from an old version.
 */
import { expect, test, type Page } from '@playwright/test'

import { ANNA, createDoc, raw, waitSynced, type App, SLOW } from './helpers'
import { person, shot3 } from './r3'

async function saveVersion(page: Page, name: string) {
  const hist = page.locator('[data-pane="history"]')
  await hist.getByRole('button', { name: 'Aktuelle Version speichern' }).click()
  await hist.getByRole('textbox', { name: 'Name der neuen Version' }).fill(name)
  await hist.getByRole('button', { name: 'Speichern', exact: true }).click()
  await expect(hist.locator('[data-version]', { hasText: name })).toBeVisible({ timeout: 30_000 })
}

const EDIT: Record<App, (p: Page) => Promise<void>> = {
  async docs(p) {
    await raw(p, 'selectText', { text: 'Ausgangslage' })
    await raw(p, 'insertText', { text: 'Lage heute' })
  },
  async sheets(p) {
    await raw(p, 'select', { range: 'B2' })
    await raw(p, 'focus')
    await p.keyboard.type('99999')
    await p.keyboard.press('Enter')
  },
  async slides(p) {
    await raw(p, 'insert.shape', { shape: 'rect' })
  },
}
const TEMPLATE: Record<App, string> = { docs: 'docs-offer', sheets: 'sheets-budget', slides: 'slides-pitch' }

for (const app of ['docs', 'sheets', 'slides'] as App[]) {
  test(`${app}: live state, named versions, compare, restore, copy`, async ({ browser }) => {
    test.setTimeout(240_000 * SLOW)
    const A = await person(browser, ANNA)
    await createDoc(A.page, app, TEMPLATE[app])
    await A.page.locator('[data-pane-toggle="history"]').click()
    const hist = A.page.locator('[data-pane="history"]')
    // "Aktuell" marks the live state, not the newest saved version.
    await expect(hist.locator(`[data-version="live"] [data-current]`)).toBeVisible()
    await expect(hist.locator('[data-current]')).toHaveCount(1)
    await saveVersion(A.page, 'Entwurf 1')
    await expect(hist.locator('[data-version]', { hasText: 'Entwurf 1' }).locator('[data-version-author]')).toHaveText('Du')

    await EDIT[app](A.page)
    await waitSynced(A.page, 30_000)

    // Named-only filter.
    await hist.locator('[data-named-only]').click()
    await expect(hist.locator('[data-version][data-named]')).toHaveCount(1)
    await expect(hist.locator('[data-version]:not([data-named]):not([data-version="live"])')).toHaveCount(0)
    await hist.locator('[data-named-only]').click()

    // Compare "Entwurf 1" with the live state, picking both in compare mode.
    await hist.locator('[data-compare-mode]').click()
    await hist.locator('[data-version]', { hasText: 'Entwurf 1' }).getByRole('checkbox').click()
    await hist.locator('[data-version="live"]').getByRole('checkbox').click()
    await hist.locator('[data-compare-start]').click()
    await expect(A.page.locator('[data-compare]')).toBeVisible({ timeout: 30_000 })
    await expect(A.page.locator('[data-compare-banner]')).toContainText('Entwurf 1')
    if (app === 'docs') {
      await expect(A.page.locator('[data-diff="ins"]', { hasText: 'Lage heute' })).toBeVisible()
      await expect(A.page.locator('[data-diff="del"]', { hasText: 'Ausgangslage' })).toBeVisible()
    } else if (app === 'sheets') {
      await expect(A.page.locator('[data-cell-change="changed"][data-ref="B2"]')).toBeVisible()
      await expect(A.page.locator('[data-compare-stats]')).toContainText('1 Zelle geändert')
    } else {
      await expect(A.page.locator('[data-slide-change="changed"] [data-element-change="added"]').first()).toBeVisible()
    }
    await shot3(A.page, `history-${app}-01-vergleich`)

    // Restore the older one from the comparison: the live state equals "Entwurf 1" again.
    await A.page.locator('[data-compare-banner]').getByRole('button', { name: 'Ältere wiederherstellen' }).click()
    await expect(A.page.getByText('Version wiederhergestellt').first()).toBeVisible({ timeout: 30_000 })
    await expect(A.page.locator('[data-compare]')).toHaveCount(0)
    await hist.locator('[data-version]', { hasText: 'Entwurf 1' }).getByRole('button', { name: /Aktionen/ }).click()
    await A.page.getByRole('menuitem', { name: 'Mit aktueller Version vergleichen' }).click()
    await expect(A.page.locator('[data-compare]')).toBeVisible()
    if (app === 'docs') await expect(A.page.locator('[data-diff]')).toHaveCount(0, { timeout: 15_000 })
    if (app === 'sheets') await expect(A.page.locator('[data-compare-stats]')).toContainText('0 Zellen geändert')
    if (app === 'slides') await expect(A.page.locator('[data-compare-slides]')).toContainText('Keine Unterschiede')
    await A.page.locator('[data-compare-banner]').getByRole('button', { name: 'Vergleich schließen' }).click()

    // A copy from an old version is a new document with that content.
    await hist.locator('[data-version]', { hasText: 'Entwurf 1' }).getByRole('button', { name: /Aktionen/ }).click()
    await A.page.getByRole('menuitem', { name: 'Kopie daraus erstellen' }).click()
    await expect(A.page.getByText(/\(Version vom .*\)“ erstellt/)).toBeVisible({ timeout: 30_000 })
    await A.page.goto('/')
    await expect(A.page.locator('[data-doc-row]', { hasText: '(Version vom' })).toBeVisible()
    await A.context.close()
  })
}
