import { expect } from '@playwright/test'

import { createDoc, openHome, test } from './helpers'

// Design rule: lucide icons centered in their box; every button has a name.
const PAGES: [string, (page: import('@playwright/test').Page) => Promise<unknown>][] = [
  ['/', (page) => openHome(page)],
  ['docs', (page) => createDoc(page, 'docs', 'docs-offer')],
  ['sheets', (page) => createDoc(page, 'sheets', 'sheets-budget')],
  ['slides + history', async (page) => {
    await createDoc(page, 'slides', 'slides-roadmap')
    await page.locator('[data-pane-toggle="history"]').click()
  }],
  ['/settings', (page) => page.goto('/settings')],
]
for (const [path, open] of PAGES) {
  test(`icons centered and buttons named on ${path}`, async ({ page }) => {
    await open(page)
    const res = await page.evaluate(() => {
      const off: string[] = []
      let count = 0
      for (const b of document.querySelectorAll('[data-icon-button]')) {
        const svg = b.querySelector('svg')
        const br = b.getBoundingClientRect()
        if (!svg || br.width === 0) continue
        const ir = svg.getBoundingClientRect()
        count++
        const dx = ir.x + ir.width / 2 - (br.x + br.width / 2)
        const dy = ir.y + ir.height / 2 - (br.y + br.height / 2)
        if (Math.max(Math.abs(dx), Math.abs(dy)) > 0.5) off.push(`${b.getAttribute('aria-label')} dx=${dx.toFixed(2)} dy=${dy.toFixed(2)}`)
      }
      const unnamed = [...document.querySelectorAll('button')]
        .filter((b) => b.getBoundingClientRect().width > 0)
        .filter((b) => !(b.getAttribute('aria-label') || b.textContent?.trim() || b.getAttribute('aria-labelledby') || b.labels.length > 0))
        .map((b) => b.outerHTML.slice(0, 80))
      return { off, count, unnamed }
    })
    expect(res.count).toBeGreaterThan(path === '/settings' ? 0 : 3)
    expect(res.off).toEqual([])
    expect(res.unnamed).toEqual([])
  })
}

test('ribbon is a labelled toolbar with one tab stop, tabs are a tablist', async ({ page }) => {
  await createDoc(page, 'docs', 'docs-offer')
  await expect(page.getByRole('toolbar', { name: 'Menüband Start' })).toBeVisible()
  await expect(page.getByRole('tablist', { name: 'Menüband-Registerkarten' })).toBeVisible()
  const stops = await page.locator('[data-ribbon="full"] [data-ribbon-item][tabindex="0"]').count()
  expect(stops).toBe(1)
  await expect(page.getByRole('tab', { name: 'Start' })).toHaveAttribute('aria-selected', 'true')
  // Dialog semantics for share and backstage.
  await page.locator('[data-share-button]').click()
  await expect(page.getByRole('dialog', { name: /teilen/ })).toBeVisible()
  await page.keyboard.press('Escape')
  await page.getByRole('tab', { name: 'Datei' }).click()
  await expect(page.getByRole('dialog', { name: 'Datei' })).toBeVisible()
})
