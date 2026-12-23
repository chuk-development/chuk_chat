/*
 * UI chaos: three people (three browser contexts) in the real app, one
 * document per editor, random UI actions (keyboard and ribbon clicks) for a
 * while, with short offline periods. Then everyone must show the same
 * document, and no context may have a page error or a console error.
 * STRESS_LONG=1: 180 s per editor, else 40 s. Seed: STRESS_SEED / SEED_UI.
 */
import fs from 'node:fs'
import path from 'node:path'
import { expect, test, type Browser, type BrowserContext, type Page } from '@playwright/test'
import { rng, seedFromEnv, type Rng } from '../src/rng'

type App = 'docs' | 'sheets' | 'slides'
const LONG = process.env.STRESS_LONG === '1'
const RUN_MS = Number(process.env.STRESS_UI_MS ?? (LONG ? 180_000 : 40_000))
const OUT = path.resolve(import.meta.dirname, '../../../../_scratch/office/qa/stress/ui')
fs.mkdirSync(OUT, { recursive: true })

interface Person { id: string; name: string; color: string }
const PEOPLE: Person[] = [
  { id: 'u-anna', name: 'Anna Berg', color: '#0f766e' },
  { id: 'u-jonas', name: 'Jonas Keller', color: '#9f1239' },
  { id: 'u-lena', name: 'Lena Vogt', color: '#1e40af' },
]

interface Who { p: Person; context: BrowserContext; page: Page; errors: string[]; warnings: string[]; actions: string[] }

async function newUser(browser: Browser, p: Person): Promise<Who> {
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'de-DE', timezoneId: 'Europe/Berlin', permissions: ['clipboard-read', 'clipboard-write'] })
  await context.addInitScript(
    ({ server, user }) => {
      ;(window as unknown as { __chukOfficeServer: string }).__chukOfficeServer = server
      if (!localStorage.getItem('chuk-office.settings.v1')) localStorage.setItem('chuk-office.settings.v1', JSON.stringify({ theme: 'light', user, ai: { provider: 'test', baseUrl: '', model: 'test', apiKey: '' } }))
    },
    { server: process.env.STRESS_UI_SERVER!, user: p },
  )
  const page = await context.newPage()
  const w: Who = { p, context, page, errors: [], warnings: [], actions: [] }
  page.on('pageerror', (e) => w.errors.push(`pageerror after "${w.actions.at(-1) ?? 'start'}": ${e.message}`))
  page.on('console', (m) => {
    if (m.type() === 'warning' && /sync|socket|office/i.test(m.text())) w.warnings.push(`console.warn: ${m.text().slice(0, 300)}`)
    if (m.type() === 'error') w.errors.push(`console.error after "${w.actions.at(-1) ?? 'start'}": ${m.text().slice(0, 300)}`)
  })
  page.on('dialog', (d) => void d.dismiss())
  return w
}

/** Raw package command (window.__chukOffice.api.raw.run). */
const raw = (page: Page, command: string, args?: unknown) =>
  page.evaluate(([c, a]) => (window as unknown as { __chukOffice: { api: { raw: { run(c: string, a?: unknown): void } } } }).__chukOffice.api.raw.run(c as string, a), [command, args] as const)

async function waitEditor(page: Page, app: App) {
  await expect(page.locator(`[data-editor="${app}"]`).first()).toBeAttached({ timeout: 60_000 })
  await page.waitForFunction(() => !!(window as unknown as { __chukOffice?: { api?: unknown } }).__chukOffice?.api, null, { timeout: 60_000 })
}
async function waitSynced(page: Page, timeout = 60_000) {
  await expect(page.locator('[data-save-state="synced"]').first()).toBeAttached({ timeout })
}
async function content(page: Page, app: App): Promise<string> {
  return page.evaluate((a) => {
    const o = (window as unknown as { __chukOffice: { api: { ai: { readView(x?: unknown): string } } } }).__chukOffice
    const v = a === 'sheets' ? o.api.ai.readView({ range: 'A1:L80' }) : o.api.ai.readView()
    return a === 'slides' ? v.replace(/\b[a-z0-9]{4,} (text|shape|table|image|chart|icon) /g, '$1 ') : a === 'docs' ? v.replace(/\[[a-z0-9]+\] /g, '') : v
  }, app)
}

async function shareLink(page: Page): Promise<string> {
  await page.locator('[data-share-button]').click()
  const dlg = page.locator('[data-dialog="share"]')
  await expect(dlg).toBeVisible()
  if (!(await dlg.locator('[data-link-form]').isVisible())) await dlg.getByRole('button', { name: 'Neuer Link' }).click()
  await dlg.getByRole('combobox', { name: 'Rolle für Link' }).click()
  await page.getByRole('option', { name: 'Kann bearbeiten' }).click()
  await dlg.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(page.getByText('Link erstellt und kopiert')).toBeVisible({ timeout: 30_000 })
  const url = await page.evaluate(() => navigator.clipboard.readText())
  await dlg.getByRole('button', { name: 'Fertig' }).click()
  await expect(dlg).toBeHidden()
  return url
}

// Ribbon commands that leave the editor, open file pickers, print, present, or start AI runs.
const SKIP_CMD = /file|export|import|print|share|download|open|new|close|history|version|present|slideshow|ai|ki|help|account|settings|theme|zoom|fullscreen|insert\.(image|video|picture)|imageFile|picture|delete(Doc|Document)|signature/i

const WORDS = ['Hallo', 'Welt', 'Vertrag', 'ÄÖÜß', '12', '=SUM(A1:A5)', '=A1*2', 'x', 'Zeile', '3,5']

async function randomAction(w: Who, app: App, r: Rng): Promise<string> {
  const page = w.page
  const k = r.int(100)
  if (k < 45) {
    if (app === 'sheets') {
      for (let i = 0; i < r.int(4); i++) await page.keyboard.press(r.pick(['ArrowDown', 'ArrowRight', 'ArrowUp', 'ArrowLeft']))
      await page.keyboard.type(r.pick(WORDS), { delay: 3 })
      await page.keyboard.press(r.pick(['Enter', 'Tab']))
      return 'sheets:type'
    }
    if (app === 'slides' && r.chance(0.3)) {
      await raw(page, 'insert.text', { text: r.pick(WORDS), x: 40 + r.int(700), y: 20 + r.int(400) })
      return 'slides:insert.text'
    }
    await page.keyboard.type(r.pick(WORDS) + (r.chance(0.3) ? ' ' : ''), { delay: 3 })
    return 'type'
  }
  if (k < 60) {
    const key = r.pick(['Enter', 'Backspace', 'Delete', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home', 'End', 'Shift+ArrowLeft', 'Shift+ArrowRight', 'Shift+End', 'Tab'])
    for (let i = 0; i < 1 + r.int(3); i++) await page.keyboard.press(key)
    return `key:${key}`
  }
  if (k < 70) {
    const key = r.pick(['Control+z', 'Control+y', 'Control+Shift+z', 'Control+b', 'Control+i', 'Control+u', 'Control+a'])
    await page.keyboard.press(key)
    if (key === 'Control+a' && r.chance(0.5)) await page.keyboard.press('Delete')
    return `key:${key}`
  }
  if (k < 90) {
    const items = page.locator('[data-ribbon-item]:not([disabled])')
    const n = await items.count()
    if (!n) return 'ribbon:none'
    const it = items.nth(r.int(n))
    const cmd = (await it.getAttribute('data-cmd')) ?? ''
    if (SKIP_CMD.test(cmd)) return `ribbon:skip:${cmd}`
    await it.click({ timeout: 3000 }).catch(() => {})
    await page.waitForTimeout(80)
    // a menu or dialog: take a random option sometimes, else close it
    const opt = page.locator('[role="menuitem"]:visible, [role="option"]:visible')
    if ((await opt.count()) && r.chance(0.5)) await opt.nth(r.int(await opt.count())).click({ timeout: 2000 }).catch(() => {})
    await page.keyboard.press('Escape')
    await page.keyboard.press('Escape')
    return `ribbon:${cmd}`
  }
  if (k < 95) {
    const tabs = page.locator('[role="tab"]:visible')
    const n = await tabs.count()
    if (n) await tabs.nth(r.int(n)).click({ timeout: 2000 }).catch(() => {})
    return 'tab'
  }
  // click into the editor area to move the cursor/selection
  const box = await page.locator(`[data-editor="${app}"]`).boundingBox()
  if (box) await page.mouse.click(box.x + 40 + r.int(Math.max(1, box.width - 80)), box.y + 40 + r.int(Math.max(1, Math.min(500, box.height - 80))))
  return 'click'
}

for (const app of ['docs', 'sheets', 'slides'] as App[]) {
  test(`ui chaos ${app}`, async ({ browser }) => {
    const seed = seedFromEnv('SEED_UI', 5005) + app.length
    const r = rng(seed)
    const people = await Promise.all(PEOPLE.map((p) => newUser(browser, p)))
    const [A, B, C] = people
    await A.page.goto(`/new/${app}`)
    await expect(A.page).toHaveURL(/\/d\/[\w-]+/, { timeout: 60_000 })
    await waitEditor(A.page, app)
    await waitSynced(A.page)
    const url = await shareLink(A.page)
    fs.writeFileSync(path.join(OUT, `${app}-link.txt`), url.replace(/#.*/, '#<keys>'))
    for (const w of [B, C]) {
      await w.page.goto(url)
      try {
        await waitEditor(w.page, app)
      } catch (e) {
        const st = await w.page.locator('[role="status"]').allInnerTexts().catch(() => [])
        fs.writeFileSync(path.join(OUT, `${app}-join-failed.json`), JSON.stringify({ who: w.p.name, url: w.page.url(), status: st, errors: w.errors, aErrors: A.errors }, null, 2))
        await w.page.screenshot({ path: path.join(OUT, `${app}-join-failed.png`) }).catch(() => {})
        throw e
      }
    }
    for (const w of people) {
      await w.page.locator(`[data-editor="${app}"]`).click({ position: { x: 60, y: 60 } }).catch(() => {})
      if (app === 'sheets') await raw(w.page, 'select', { range: `A${1 + people.indexOf(w) * 10}` })
    }
    const t0 = Date.now()
    const offline = new Set<Who>()
    let n = 0
    const loops = people.map(async (w, i) => {
      const cr = rng((seed ^ (i * 0x9e3779b1)) >>> 0)
      while (Date.now() - t0 < RUN_MS) {
        try {
          if (cr.chance(0.02) && !offline.has(w)) {
            offline.add(w)
            await w.context.setOffline(true)
            w.actions.push('offline')
            setTimeout(() => void w.context.setOffline(false).then(() => (offline.delete(w), w.actions.push('online'))), 2000 + cr.int(5000))
            continue
          }
          w.actions.push(await randomAction(w, app, cr))
          n++
        } catch (e) {
          w.actions.push(`action-threw:${(e as Error).message.split('\n')[0].slice(0, 80)}`)
        }
        await w.page.waitForTimeout(20 + cr.int(120))
      }
    })
    await Promise.all(loops)
    void r
    await new Promise((res) => setTimeout(res, 8000))
    for (const w of people) await w.context.setOffline(false)
    // commit a pending cell edit
    for (const w of people) await w.page.keyboard.press('Escape').catch(() => {})
    let views: string[] = []
    const converged = await expect
      .poll(async () => {
        views = await Promise.all(people.map((w) => content(w.page, app).catch((e) => `ERR ${e}`)))
        return views.every((v) => v === views[0])
      }, { timeout: 60_000, intervals: [1000] })
      .toBe(true)
      .then(() => true)
      .catch(() => false)
    for (const [i, w] of people.entries()) {
      fs.writeFileSync(path.join(OUT, `${app}-${i}-view.txt`), views[i] ?? '')
      fs.writeFileSync(path.join(OUT, `${app}-${i}-actions.txt`), w.actions.join('\n'))
      await w.page.screenshot({ path: path.join(OUT, `${app}-${i}.png`) }).catch(() => {})
    }
    // Chrome itself logs failed requests and sockets while a context is offline on purpose: not app errors
    const NET = /net::ERR_(INTERNET_DISCONNECTED|NETWORK_CHANGED|NETWORK_IO_SUSPENDED)|WebSocket connection to .* failed/
    const all = people.flatMap((w) => w.errors.map((e) => `${w.p.name}: ${e}`))
    const offlineNoise = all.filter((e) => NET.test(e))
    const errors = all.filter((e) => !NET.test(e))
    const summary = { app, seed, actions: n, converged, viewLengths: views.map((v) => v.length), errors: errors.length, offlineNetworkErrors: offlineNoise.length, distinctErrors: [...new Set(errors.map((e) => e.replace(/after "[^"]*"/, '').slice(0, 200)))] }
    fs.writeFileSync(path.join(OUT, `${app}-summary.json`), JSON.stringify({ ...summary, allErrors: errors, warnings: people.flatMap((w) => w.warnings) }, null, 2))
    console.log('UI_RESULT ' + JSON.stringify(summary))
    for (const w of people) await w.context.close()
    expect(converged, `${app}: contexts differ, views in ${OUT}`).toBe(true)
    expect(errors, `${app}: page/console errors`).toEqual([])
  })
}
