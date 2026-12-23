// Headless screenshot of the demo (system Chrome). Usage: node scripts/shot.mjs <query> <out.png> [waitMs]
import { chromium } from '@playwright/test'
const [, , query = '', out = '../../../_scratch/office/docs/shot.png', wait = '2500'] = process.argv
const browser = await chromium.launch({ channel: 'chrome', headless: true })
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
page.on('console', (m) => (m.type() === 'error' || m.type() === 'warning') && console.log('console.' + m.type() + ':', m.text().slice(0, 300)))
page.on('pageerror', (e) => console.log('pageerror:', e.message))
await page.goto('http://localhost:5181/' + query)
await page.waitForFunction(() => document.body.dataset.seeded === 'true', null, { timeout: 30000 }).catch(() => console.log('not seeded'))
await page.waitForTimeout(Number(wait))
await page.screenshot({ path: out })
console.log('saved', out)
await browser.close()
