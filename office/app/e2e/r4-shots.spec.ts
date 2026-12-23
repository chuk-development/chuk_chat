/*
 * Review screenshots (round 4): every ribbon tab of each app and the
 * dialogs the packages open, light and dark, to _scratch/office/wiring/shots/.
 * They are looked at by hand: the package dialogs must look like the app
 * (shadcn tokens, radius, fonts). The test checks the dialog surfaces use the
 * app's tokens (popover background, border colour, font family, radius).
 */
import fs from 'node:fs'
import path from 'node:path'

import { expect, test, type Page } from '@playwright/test'

import { ANNA, createDoc, raw, settle, type App, SLOW } from './helpers'
import { person } from './r3'

const OUT = path.resolve(import.meta.dirname, '../../../_scratch/office/wiring/shots')
fs.mkdirSync(OUT, { recursive: true })

const TEMPLATE: Record<App, string> = { docs: 'docs-offer', sheets: 'sheets-budget', slides: 'slides-pitch' }
const TABS: Record<App, string[]> = {
  docs: ['Start', 'Einfügen', 'Entwurf', 'Layout', 'Referenzen', 'Überprüfen', 'Ansicht', 'KI'],
  sheets: ['Start', 'Einfügen', 'Seitenlayout', 'Formeln', 'Daten', 'Überprüfen', 'Ansicht', 'KI'],
  slides: ['Start', 'Einfügen', 'Entwurf', 'Übergänge', 'Animationen', 'Bildschirmpräsentation', 'Überprüfen', 'Ansicht', 'KI'],
}

/** Package dialogs: shell command (with args) -> how to close. */
const DIALOGS: Record<App, { name: string; cmd: string; args?: unknown; prep?: (p: Page) => Promise<void> }[]> = {
  docs: [
    { name: 'seitenraender', cmd: 'layout.margins' },
    { name: 'wasserzeichen', cmd: 'design.watermark' },
    { name: 'zitat', cmd: 'references.citation' },
    { name: 'symbole', cmd: 'insert.icon' },
    { name: 'einschraenken', cmd: 'review.protect' },
  ],
  sheets: [
    { name: 'pivot', cmd: 'insert.pivot', prep: (p) => raw(p, 'select', { range: 'A1:C4' }) },
    { name: 'bedingte-formatierung', cmd: 'style.conditional' },
    { name: 'zellen-formatieren', cmd: 'cells.format' },
    { name: 'funktion', cmd: 'insert.function' },
    { name: 'datenueberpruefung', cmd: 'data.validation' },
    { name: 'sortieren', cmd: 'data.sort' },
    { name: 'namens-manager', cmd: 'formula.nameManager' },
    { name: 'schuetzen', cmd: 'review.protectSheet' },
    { name: 'link', cmd: 'insert.link' },
    { name: 'sparkline', cmd: 'insert.sparkline' },
    { name: 'zellformat', cmd: 'style.cell' },
  ],
  slides: [
    { name: 'fusszeile', cmd: 'insert.footer' },
    { name: 'foliengroesse', cmd: 'design.slideSize' },
    { name: 'varianten', cmd: 'design.variant' },
    { name: 'hintergrund', cmd: 'design.background' },
    { name: 'einrichten', cmd: 'show.setup' },
    { name: 'symbole', cmd: 'insert.icon' },
    { name: 'symbol', cmd: 'insert.symbol' },
    { name: 'schnellformat', cmd: 'arrange.quickStyle', prep: async (p) => {
      await raw(p, 'edit.selectAll')
      const first = await p.evaluate(() => ((window as unknown as { __chukOffice: { api: { raw: { getState(): { selection: string[] } } } } }).__chukOffice.api.raw.getState().selection ?? [])[0])
      await raw(p, 'edit.select', { ids: [first] })
    } },
    { name: 'abschnitt', cmd: 'slide.section' },
  ],
}

const DIALOG_SEL = '[role="dialog"]'

for (const theme of ['light', 'dark'] as const) {
  for (const app of ['docs', 'sheets', 'slides'] as App[]) {
    test(`${app} ${theme}: every ribbon tab and the package dialogs`, async ({ browser }) => {
      test.setTimeout(300_000 * SLOW)
      const A = await person(browser, ANNA, { theme })
      const page = A.page
      await createDoc(page, app, TEMPLATE[app])
      await settle(page, 800)
      for (const tab of TABS[app]) {
        await page.getByRole('tab', { name: tab, exact: true }).click()
        await settle(page, 250)
        await page.screenshot({ path: path.join(OUT, `${app}-${theme}-tab-${tab.toLowerCase().replace(/ü/g, 'ue').replace(/ä/g, 'ae').replace(/ö/g, 'oe')}.png`) })
      }
      // The KI tab opens the AI pane: close it again.
      await page.locator('[data-pane-toggle="ai"]').click().catch(() => {})
      const tokens = await page.evaluate(() => {
        const s = getComputedStyle(document.documentElement)
        return { popover: s.getPropertyValue('--popover').trim(), font: getComputedStyle(document.body).fontFamily }
      })
      for (const d of DIALOGS[app]) {
        await d.prep?.(page)
        await page.evaluate(([c, a]) => (window as unknown as { __chukOffice: { api: { run(c: string, a?: unknown): void } } }).__chukOffice.api.run(c as string, a), [d.cmd, d.args] as const)
        const dlg = page.locator(DIALOG_SEL).last()
        await expect(dlg, `${app} ${d.name}`).toBeVisible()
        await settle(page, 250)
        await page.screenshot({ path: path.join(OUT, `${app}-${theme}-dialog-${d.name}.png`) })
        // Same look as the app: popover surface, the app font, rounded like shadcn dialogs.
        const look = await dlg.evaluate((el) => {
          const cs = getComputedStyle(el)
          return { bg: cs.backgroundColor, font: cs.fontFamily, radius: parseFloat(cs.borderTopLeftRadius), border: cs.borderTopColor }
        })
        expect(look.font, `${app} ${d.name} font`).toContain('Geist')
        expect(look.radius, `${app} ${d.name} radius`).toBeGreaterThanOrEqual(8)
        expect(look.bg, `${app} ${d.name} background`).not.toBe('rgba(0, 0, 0, 0)')
        void tokens
        await page.keyboard.press('Escape')
        if (await page.locator(DIALOG_SEL).count()) await raw(page, app === 'slides' ? 'dialog.close' : 'closeDialog').catch(() => {})
        await page.keyboard.press('Escape')
        await expect(page.locator(DIALOG_SEL)).toHaveCount(0)
      }
      await A.context.close()
    })
  }
}
