/*
 * Every export format of every editor, through Datei > Exportieren
 * (real files: zip containers start with "PK", PDF with "%PDF").
 */
import fs from 'node:fs'

import { expect } from '@playwright/test'

import { createDoc, SLOW, test } from './helpers'

const CASES = {
  docs: { template: 'docs-offer', formats: { docx: 'PK', odt: 'PK', pdf: '%PDF', md: '# ', html: '<', txt: 'Angebot' } },
  sheets: { template: 'sheets-budget', formats: { xlsx: 'PK', ods: 'PK', csv: '\uFEFFMonat' } },
  slides: { template: 'slides-roadmap', formats: { pptx: 'PK', pdf: '%PDF', png: '\x89PNG' } },
} as const

for (const [app, c] of Object.entries(CASES) as [keyof typeof CASES, (typeof CASES)[keyof typeof CASES]][]) {
  test(`${app}: Datei > Exportieren writes every format`, async ({ page }) => {
    test.setTimeout(240_000 * SLOW)
    await createDoc(page, app, c.template)
    await page.waitForTimeout(1500) // Sheets: formula results from the worker
    for (const [format, magic] of Object.entries(c.formats)) {
      await page.getByRole('tab', { name: 'Datei' }).click()
      await page.getByRole('button', { name: 'Exportieren' }).first().click()
      const [download] = await Promise.all([page.waitForEvent('download', { timeout: 120_000 * SLOW }), page.locator(`[data-export="${format}"]`).first().click()])
      const bytes = fs.readFileSync((await download.path())!)
      expect(download.suggestedFilename()).toMatch(new RegExp(`\\.${format}$`))
      expect(bytes.length, format).toBeGreaterThan(20)
      expect(bytes.subarray(0, Buffer.byteLength(magic, 'latin1')).toString('latin1').startsWith(magic.slice(0, 4)) || bytes.toString('utf8').startsWith(magic), `${format} starts with ${JSON.stringify(magic)}`).toBe(true)
      await page.keyboard.press('Escape')
    }
  })
}
