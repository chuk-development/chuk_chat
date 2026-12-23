import { expect, test } from '@playwright/test'

import { openEditor, openHome, shot } from './helpers'

// Screenshots to _scratch/office/app/ (1440x900 unless named otherwise).

test('home', async ({ page }) => {
  await openHome(page)
  await shot(page, 'home')
  await page.getByRole('radio', { name: 'Kacheln' }).click()
  await shot(page, 'home_grid')
})

for (const [name, path] of [
  ['editor_docs', '/d/demo-angebot'],
  ['editor_sheets', '/d/demo-budget'],
  ['editor_slides', '/d/demo-roadmap'],
  ['editor_docs_blank', '/new/docs'],
] as const) {
  test(name, async ({ page }) => {
    await openEditor(page, path)
    await shot(page, name)
  })
}

for (const theme of ['light', 'dark', 'graphit', 'nachtblau', 'sepia', 'kontrast'] as const) {
  test(`theme ${theme}`, async ({ page }) => {
    await openEditor(page, `/d/demo-angebot?theme=${theme}`)
    await expect(page.locator('html')).toHaveAttribute('data-theme', theme)
    await shot(page, `theme_${theme}`)
    await openHome(page, `/?theme=${theme}`)
    await shot(page, `theme_${theme}_home`)
  })
}

test('dark paper', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot?theme=graphit&paper=dark')
  await shot(page, 'theme_graphit_darkpaper')
})

test('backstage', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot')
  await page.locator('[role=tab][data-tab="Datei"]').click()
  await shot(page, 'backstage_info')
  await page.locator('[data-backstage-nav="new"]').click()
  await shot(page, 'backstage_new')
  await page.locator('[data-backstage-nav="export"]').click()
  await shot(page, 'backstage_export')
})

test('share', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot')
  await page.locator('[data-share-button]').click()
  await expect(page.locator('[data-dialog="share"]')).toBeVisible()
  await shot(page, 'share')
  await page.getByRole('button', { name: 'Neuer Link' }).click()
  await page.getByRole('switch', { name: 'Passwort verlangen' }).click()
  await shot(page, 'share_new_link')
})

test('history and comments', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot?pane=history')
  await shot(page, 'history')
  await page.getByRole('button', { name: /Version 14:12 von Jonas Keller/ }).click()
  await page.locator('[data-pane="history"]').getByRole('button', { name: 'Vorschau' }).click()
  await shot(page, 'history_preview')
  await openEditor(page, '/d/demo-angebot?pane=comments')
  await shot(page, 'comments')
})

test('ribbon tabs', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot?tab=Einf%C3%BCgen')
  await shot(page, 'ribbon_docs_einfuegen')
  await openEditor(page, '/d/demo-budget?tab=Formeln')
  await shot(page, 'ribbon_sheets_formeln')
  await openEditor(page, '/d/demo-roadmap?tab=Animationen')
  await shot(page, 'ribbon_slides_animationen')
})

test('settings', async ({ page }) => {
  await page.goto('/settings')
  await shot(page, 'settings')
  await page.locator('#ai').scrollIntoViewIfNeeded()
  await shot(page, 'settings_ai')
})

test('tablet 1024x768', async ({ page }) => {
  await page.setViewportSize({ width: 1024, height: 768 })
  await openEditor(page, '/d/demo-angebot')
  await shot(page, 'tablet_docs')
  await openEditor(page, '/d/demo-budget')
  await shot(page, 'tablet_sheets')
  await page.getByRole('button', { name: 'Kommentare' }).click()
  await shot(page, 'tablet_comments_sheet')
  await openHome(page)
  await shot(page, 'tablet_home')
})

test('phone 390x844', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 })
  await openEditor(page, '/d/demo-angebot')
  await shot(page, 'phone_docs')
  await openEditor(page, '/d/demo-roadmap')
  await shot(page, 'phone_slides')
  await page.getByRole('button', { name: 'Alle Werkzeuge' }).click()
  await shot(page, 'phone_tools')
  await openHome(page)
  await shot(page, 'phone_home')
})
