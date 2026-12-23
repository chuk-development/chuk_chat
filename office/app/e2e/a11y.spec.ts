import { expect, test } from '@playwright/test'

import { openEditor, openHome } from './helpers'

// Design rule: lucide icons centered in their box; every button has a name.
for (const path of ['/', '/d/demo-angebot', '/d/demo-budget', '/d/demo-roadmap?pane=history', '/settings']) {
  test(`icons centered and buttons named on ${path}`, async ({ page }) => {
    if (path === '/') await openHome(page)
    else if (path.startsWith('/d/')) await openEditor(page, path)
    else await page.goto(path)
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
  await openEditor(page, '/d/demo-angebot')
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
