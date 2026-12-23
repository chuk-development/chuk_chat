/*
 * Command search (title bar and Alt+Q palette), print through the export
 * path (Strg+P), and the English UI.
 */
import { expect, test } from '@playwright/test'

import { ANNA, createDoc, pkgState, raw, waitEditor, SLOW } from './helpers'
import { palette, person, shot3 } from './r3'

test('title search and palette run ribbon commands; "Folgt" commands are listed but off', async ({ browser }) => {
  test.setTimeout(180_000 * SLOW)
  const A = await person(browser, ANNA)
  const page = A.page
  await createDoc(page, 'docs', 'docs-offer')
  await raw(page, 'selectText', { text: 'Ausgangslage' })
  // Title search: commands under the document search.
  await page.locator('[data-doc-search]').fill('fett')
  await expect(page.locator('[data-title-results] [data-palette-find]')).toContainText('fett')
  await expect(page.locator('[data-title-results] [data-palette-cmd="format.bold"]')).toBeVisible()
  await page.keyboard.press('ArrowDown')
  await page.keyboard.press('Enter')
  await expect.poll(async () => (await pkgState<{ bold: boolean }>(page)).bold).toBe(true)
  // English words find German commands too.
  await page.locator('[data-doc-search]').fill('italic')
  await page.locator('[data-title-results] [data-palette-cmd="format.italic"]').click()
  await expect.poll(async () => (await pkgState<{ italic: boolean }>(page)).italic).toBe(true)

  // Alt+Q palette: a command the package does not have is disabled (with its reason), a real one runs.
  await palette(page, 'Ebene nach vorne')
  const off = page.locator('[data-dialog="palette"] [data-palette-cmd="layout.bringForward"]')
  await expect(off).toHaveAttribute('aria-disabled', 'true')
  await shot3(page, 'palette-01-folgt')
  // Former "Folgt": Seitenränder runs now (choice dialog of the shell).
  await page.locator('[data-palette-input]').fill('>Seitenränder')
  await expect(page.locator('[data-dialog="palette"] [data-palette-cmd="layout.margins"]')).not.toHaveAttribute('aria-disabled', 'true')
  await page.locator('[data-dialog="palette"] [data-palette-cmd="layout.margins"]').click()
  await page.locator('[data-dialog="ask"] [data-choice="narrow"]').click()
  await expect.poll(async () => (await pkgState<{ margins: string }>(page)).margins).toBe('narrow')
  // Fußzeile: the package's in-place editor on the page.
  await palette(page, '>Fußzeile')
  await page.keyboard.press('Enter')
  await expect(page.locator('[data-testid="footer-input"]').first()).toBeVisible()
  await page.keyboard.press('Escape')
  await A.context.close()
})

test('slides: palette adds a slide', async ({ browser }) => {
  const A = await person(browser, ANNA)
  const page = A.page
  await createDoc(page, 'slides')
  const count = () => page.evaluate(() => (window as unknown as { __chukOffice: { api: { getStatus(): { slides: number } } } }).__chukOffice.api.getStatus().slides)
  const n = await count()
  await palette(page, 'neue folie')
  await expect(page.locator('[data-dialog="palette"] [data-palette-cmd="slide.new"]').first()).toBeVisible()
  await page.keyboard.press('Enter')
  await expect.poll(count).toBe(n + 1)
  await A.context.close()
})

test('print (Strg+P) goes through the export: PDF pages, PDF slides, sheet print area', async ({ browser }) => {
  test.setTimeout(240_000 * SLOW)
  const A = await person(browser, ANNA)
  const page = A.page
  const capture = () =>
    page.evaluate(() => {
      const w = window as unknown as { __chukOfficePrint: (j: { format: string; blob: Blob; app: string }) => void; __printed: Promise<{ format: string; head: string; size: number; app: string }> }
      w.__printed = new Promise((resolve) => {
        w.__chukOfficePrint = (j) => void j.blob.text().then((t) => resolve({ format: j.format, head: t.slice(0, 60000), size: j.blob.size, app: j.app }))
      })
    })
  const printed = () => page.evaluate(() => (window as unknown as { __printed: Promise<{ format: string; head: string; size: number; app: string }> }).__printed)

  await createDoc(page, 'sheets', 'sheets-budget')
  await page.waitForTimeout(1500)
  await capture()
  await page.keyboard.press('Control+p')
  const s = await printed()
  expect(s.format).toBe('html')
  // The package's print pages (print setup of the sheet).
  expect(s.head).toMatch(/@page \{ size: A4 (portrait|landscape)/)
  expect(s.head).toContain('Monat')
  expect(s.head).toContain('Summe')

  await createDoc(page, 'slides', 'slides-pitch')
  await capture()
  await page.keyboard.press('Control+p')
  const sl = await printed()
  expect(sl.format).toBe('pdf')
  expect(sl.head.startsWith('%PDF')).toBe(true)

  await createDoc(page, 'docs', 'docs-letter')
  await capture()
  // From the backstage "Drucken" too.
  await page.getByRole('tab', { name: 'Datei' }).click()
  await page.locator('[data-backstage-nav="print"]').click()
  await shot3(page, 'print-01-backstage')
  await page.locator('[data-print]').click()
  const d = await printed()
  expect(d.format).toBe('pdf')
  expect(d.head.startsWith('%PDF')).toBe(true)
  expect(d.size).toBeGreaterThan(1000)
  await A.context.close()
})

test('English UI: home, editor, panes, dialogs', async ({ browser }) => {
  test.setTimeout(180_000 * SLOW)
  const A = await person(browser, ANNA, { language: 'en' })
  const page = A.page
  await page.goto('/')
  await expect(page.getByRole('heading', { name: 'Create new' })).toBeVisible()
  await expect(page.getByRole('link', { name: 'Shared with me' })).toBeVisible()
  await expect(page.getByRole('searchbox', { name: 'Search files' })).toBeVisible()
  await shot3(page, 'en-01-home')
  await createDoc(page, 'docs', 'docs-offer')
  await waitEditor(page, 'docs')
  await expect(page.getByRole('tab', { name: 'Home' })).toBeVisible()
  await expect(page.getByRole('tab', { name: 'Review' })).toBeVisible()
  await expect(page.locator('[data-ribbon="full"]').getByRole('button', { name: 'Bold' }).first()).toBeVisible()
  await page.locator('[data-pane-toggle="history"]').click()
  await expect(page.locator('[data-pane="history"]')).toContainText('Current version')
  await page.locator('[data-pane-toggle="comments"]').click()
  await expect(page.locator('[data-pane="comments"]')).toContainText('No open comments')
  await page.locator('[data-share-button]').click()
  await expect(page.locator('[data-dialog="share"]')).toContainText('People with access')
  await shot3(page, 'en-02-share')
  await page.keyboard.press('Escape')
  await palette(page, 'new comment')
  await expect(page.locator('[data-dialog="palette"] [data-palette-cmd="insert.comment"]').first()).toContainText('Comment')
  await page.keyboard.press('Escape')
  // No German UI words in the title bar, ribbon tabs or status bar.
  const text = await page.locator('[data-titlebar], [role="tablist"], [data-statusbar]').allInnerTexts()
  for (const w of ['Teilen', 'Gespeichert', 'Überprüfen', 'Einfügen', 'Seite ', 'Wörter', 'verschlüsselt']) expect(text.join(' '), w).not.toContain(w)
  await A.context.close()
})
