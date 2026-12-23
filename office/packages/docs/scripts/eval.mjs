// Evaluate JS in the demo page. Usage: node scripts/eval.mjs <query> "<js expression (async ok)>"
import { chromium } from '@playwright/test'
const [, , query = '', expr = '1'] = process.argv
const browser = await chromium.launch({ channel: 'chrome', headless: true })
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
page.on('console', (m) => console.log('console.' + m.type() + ':', m.text().slice(0, 500)))
page.on('pageerror', (e) => console.log('pageerror:', e.message, e.stack?.slice(0, 800)))
page.on('requestfailed', (r) => console.log('requestfailed', r.url()))
page.on('response', (r) => r.status() >= 400 && console.log('http', r.status(), r.url()))
await page.goto('http://localhost:5181/' + query)
await page.waitForFunction(() => document.body.dataset.seeded === 'true', null, { timeout: 30000 }).catch(() => console.log('not seeded'))
const r = await page.evaluate(`(async () => { ${expr} })()`)
console.log(typeof r === 'string' ? r : JSON.stringify(r, null, 1))
await browser.close()
