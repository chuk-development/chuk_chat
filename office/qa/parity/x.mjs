// Exploration runner: node x.mjs <script.mjs> [args]. The script exports default async ({ page, browser, newPage, info, args }).
import fs from 'node:fs'
import path from 'node:path'
import { chromium } from '@playwright/test'
const info = JSON.parse(fs.readFileSync(path.resolve(import.meta.dirname, '../../../_scratch/office/qa/parity/services.json'), 'utf8'))
const browser = await chromium.launch({ channel: 'chrome', headless: true })
const users = { anna: { id: 'u-anna', name: 'Anna Berg', color: '#0f766e' }, jonas: { id: 'u-jonas', name: 'Jonas Keller', color: '#9f1239' } }
async function newPage(user = 'anna', viewport = { width: 1440, height: 900 }, extra = {}) {
  const context = await browser.newContext({ viewport, locale: 'de-DE', timezoneId: 'Europe/Berlin', permissions: ['clipboard-read', 'clipboard-write'], ...extra })
  await context.addInitScript(({ server, user }) => {
    window.__chukOfficeServer = server
    if (!localStorage.getItem('chuk-office.settings.v1')) localStorage.setItem('chuk-office.settings.v1', JSON.stringify({ theme: 'light', user, ai: { provider: 'test', baseUrl: '', model: 'test', apiKey: '' } }))
  }, { server: info.server, user: users[user] })
  const page = await context.newPage()
  page.on('pageerror', (e) => console.log(`[pageerror] ${e.message}`))
  return page
}
const mod = await import(path.resolve(process.argv[2]))
const page = await newPage()
try { await mod.default({ page, browser, newPage, info, args: process.argv.slice(3), base: info.base }) } catch (e) { console.log('ERR', e.message) }
await browser.close()
