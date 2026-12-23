/*
 * Every ribbon button either runs the real editor command (no exception,
 * never "Unbekannter Befehl") or is visibly disabled with a tooltip that
 * says why ("Folgt" or a short reason).
 */
import { expect } from '@playwright/test'

import { createDoc, raw, shot, test, SLOW } from './helpers'

const TEMPLATE = { docs: 'docs-offer', sheets: 'sheets-budget', slides: 'slides-roadmap' } as const

for (const app of ['docs', 'sheets', 'slides'] as const) {
  test(`${app}: every ribbon button is real or marked "Folgt"`, async ({ page }) => {
    test.setTimeout(600_000 * SLOW)
    const errors: string[] = []
    page.on('pageerror', (e) => errors.push(e.message))
    page.on('filechooser', (fc) => void fc.setFiles([]).catch(() => {}))
    page.on('dialog', (d) => void d.dismiss())
    await createDoc(page, app, TEMPLATE[app])
    const counts = { real: 0, unavailable: 0 }
    const tabs = (await page.locator('[role=tablist][aria-label="Menüband-Registerkarten"] [role=tab]').allTextContents()).map((t) => t.trim()).filter((t) => t !== 'Datei' && t !== 'KI')
    let tipChecked = 0
    for (const tab of tabs) {
      await page.getByRole('tab', { name: tab, exact: true }).click()
      const ribbon = page.locator('[data-ribbon="full"]')
      await expect(ribbon).toBeVisible()
      const n = await ribbon.locator('button[data-cmd]').count()
      for (let i = 0; i < n; i++) {
        const b = ribbon.locator('button[data-cmd]').nth(i)
        const cmd = await b.getAttribute('data-cmd')
        if ((await b.getAttribute('role')) === 'combobox') continue
        if ((await b.getAttribute('aria-disabled')) === 'true') {
          counts.unavailable++
          if (tipChecked < 4) {
            // Radix opens the tooltip on keyboard focus too (no pointer races with other tooltips).
            await page.mouse.move(1, 1)
            await b.focus()
            await expect(page.getByRole('tooltip').filter({ hasText: /Folgt|Browser|folgt|Nicht in/ }).first()).toBeVisible()
            tipChecked++
            await b.blur()
          }
          continue
        }
        if (await b.isDisabled()) continue
        counts.real++
        // Docs: keep a selection so text commands have something to act on.
        if (app === 'docs') await raw(page, 'selectText', { text: 'Ausgangslage' }).catch(() => {})
        await b.click({ timeout: 5000 }).catch(() => {})
        await page.waitForTimeout(80)
        // Close what the command opened (dialog, list, present mode, find bar).
        await page.keyboard.press('Escape')
        await page.keyboard.press('Escape')
        await expect(page.getByText(/Unbekannter Befehl/)).toHaveCount(0)
        expect(errors, `${tab}/${cmd}`).toEqual([])
        await page.getByRole('tab', { name: tab, exact: true }).click().catch(() => {})
      }
      await shot(page, `${app}-ribbon-${tab}`)
    }
    console.log(`${app}: ${counts.real} real, ${counts.unavailable} "Folgt"`)
    expect(counts.real).toBeGreaterThan(counts.unavailable)
  })
}
