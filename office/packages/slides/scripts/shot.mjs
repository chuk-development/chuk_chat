// Screenshot helper (headless system Chrome): node scripts/shot.mjs <query> <out.png> [js to run before]
import { chromium } from '@playwright/test'

const [query = '', out = '../../../_scratch/office/slides/shot.png', js] = process.argv.slice(2)
const browser = await chromium.launch({ channel: 'chrome', headless: true })
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
const errors = []
page.on('pageerror', (e) => errors.push(String(e)))
page.on('console', (m) => m.type() === 'error' && errors.push(m.text()))
await page.goto(`http://127.0.0.1:5183/${query}`)
await page.waitForSelector('[data-testid=slides-editor]')
await page.waitForTimeout(500)
if (js) {
  await page.evaluate(js)
  await page.waitForTimeout(600)
}
await page.screenshot({ path: out })
if (errors.length) console.log('ERRORS:\n' + errors.join('\n'))
await browser.close()
