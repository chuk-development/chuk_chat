// Quick headless screenshots against a running dev server (system Chrome).
//   node scripts/look.mjs <outDir> <name>=<path>[@WxH] ...
// Prints page errors. Fresh context per shot (demo data seeds itself).
import { mkdirSync } from 'node:fs'
import path from 'node:path'

import { chromium } from '@playwright/test'

const [outDir, ...shots] = process.argv.slice(2)
mkdirSync(outDir, { recursive: true })
const base = process.env.BASE ?? 'http://127.0.0.1:5180'
const browser = await chromium.launch({ channel: 'chrome', headless: true })
try {
  for (const spec of shots) {
    const i = spec.indexOf('=')
    const name = spec.slice(0, i)
    const rest = spec.slice(i + 1)
    const [p, size = '1440x900'] = rest.split('@')
    const [w, h] = size.split('x').map(Number)
    const ctx = await browser.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: 1, locale: 'de-DE' })
    const page = await ctx.newPage()
    const errors = []
    page.on('pageerror', (e) => errors.push(String(e)))
    page.on('console', (m) => m.type() === 'error' && errors.push(m.text()))
    await page.goto(base + '/', { waitUntil: 'networkidle' })
    if (p !== '/') await page.goto(base + p, { waitUntil: 'networkidle' })
    await page.evaluate(() => document.fonts.ready)
    await page.mouse.move(w - 1, h - 1)
    await page.waitForTimeout(900)
    const file = path.join(outDir, `${name}.png`)
    await page.screenshot({ path: file })
    console.log('shot', file, errors.length ? '\n  ERRORS: ' + errors.join('\n  ') : '')
    await ctx.close()
  }
} finally {
  await browser.close()
}
