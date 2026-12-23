/*
 * Performance numbers (production build in e2e mode, headless Chrome, local
 * server): start page, opening each editor (first and second time), pane
 * toggles. Written to _scratch/office/app/round3/perf.json; the README
 * table comes from there. Loose limits only: the numbers are the result.
 */
import fs from 'node:fs'
import path from 'node:path'

import { expect, test, type Page } from '@playwright/test'

import { ANNA, createDoc, openHome, waitEditor, type App, SLOW } from './helpers'
import { person, R3 } from './r3'

const TITLE: Record<App, string> = { docs: 'Angebot', sheets: 'Jahresbudget', slides: 'Pitch-Deck' }

const observe = () => {
  const w = window as unknown as { __long: { start: number; dur: number }[]; __lcp: number }
  w.__long = []
  w.__lcp = 0
  try {
    new PerformanceObserver((l) => l.getEntries().forEach((e) => w.__long.push({ start: e.startTime, dur: e.duration }))).observe({ type: 'longtask', buffered: true })
    new PerformanceObserver((l) => l.getEntries().forEach((e) => (w.__lcp = e.startTime))).observe({ type: 'largest-contentful-paint', buffered: true })
  } catch {
    /* not supported */
  }
}

async function frames(page: Page, run: () => Promise<void>) {
  await page.evaluate(() => {
    const w = window as unknown as { __frames: number[]; __stop: boolean }
    w.__frames = []
    w.__stop = false
    let last = performance.now()
    const tick = (t: number) => {
      w.__frames.push(t - last)
      last = t
      if (!w.__stop) requestAnimationFrame(tick)
    }
    requestAnimationFrame(tick)
  })
  await run()
  return page.evaluate(() => {
    const w = window as unknown as { __frames: number[]; __stop: boolean }
    w.__stop = true
    const f = w.__frames.slice(1)
    const sorted = [...f].sort((a, b) => a - b)
    return { frames: f.length, max: Math.round(Math.max(...f)), p95: Math.round(sorted[Math.floor(sorted.length * 0.95)] ?? 0), over50: f.filter((x) => x > 50).length }
  })
}

test('performance: start page, editors, pane toggles', async ({ browser }) => {
  test.setTimeout(300_000 * SLOW)
  const out: Record<string, unknown> = {}

  // Data: one document per type.
  const A = await person(browser, ANNA)
  for (const [app, tpl] of [['docs', 'docs-offer'], ['sheets', 'sheets-budget'], ['slides', 'slides-pitch']] as const) await createDoc(A.page, app, tpl)
  const state = await A.context.storageState({ indexedDB: true })
  await A.context.close()

  // Start page, cold browser context (no cache), the stored documents only in IndexedDB of the first context:
  // a fresh context with the same origin storage.
  const ctx = await browser.newContext({ storageState: state, viewport: { width: 1440, height: 900 } })
  await ctx.addInitScript(({ server }) => ((window as unknown as { __chukOfficeServer: string }).__chukOfficeServer = server), { server: process.env.OFFICE_E2E_SERVER! })
  await ctx.addInitScript(observe)
  const page = await ctx.newPage()
  const t0 = Date.now()
  await page.goto('/')
  await expect(page.locator('[data-template]').first()).toBeVisible()
  const visibleMs = Date.now() - t0
  await page.waitForTimeout(1500)
  const start = await page.evaluate(() => {
    const nav = performance.getEntriesByType('navigation')[0] as PerformanceNavigationTiming
    const fcp = performance.getEntriesByName('first-contentful-paint')[0]?.startTime ?? 0
    const w = window as unknown as { __long: { start: number; dur: number }[]; __lcp: number }
    const lastLong = w.__long.reduce((m, l) => Math.max(m, l.start + l.dur), 0)
    const js = performance.getEntriesByType('resource').filter((r) => r.name.endsWith('.js')).reduce((n, r) => n + ((r as PerformanceResourceTiming).transferSize || (r as PerformanceResourceTiming).encodedBodySize), 0)
    return { domContentLoaded: Math.round(nav.domContentLoadedEventEnd), firstContentfulPaint: Math.round(fcp), largestContentfulPaint: Math.round(w.__lcp), tti: Math.round(Math.max(fcp, lastLong, nav.domContentLoadedEventEnd)), longTasks: w.__long.length, jsBytes: js }
  })
  out.start = { ...start, templatesVisibleMs: visibleMs }

  // Open each editor from the list: first time (chunk + WASM) and second time.
  const open: Record<string, { first: number; second: number }> = {}
  for (const app of ['docs', 'sheets', 'slides'] as App[]) {
    const times: number[] = []
    for (let i = 0; i < 2; i++) {
      await openHome(page)
      const row = page.locator('[data-doc-row]', { hasText: TITLE[app] })
      await page.evaluate(() => ((window as unknown as { __chukOffice: { api?: unknown } }).__chukOffice.api = undefined))
      const t = Date.now()
      await row.click()
      await waitEditor(page, app)
      times.push(Date.now() - t)
    }
    open[app] = { first: times[0], second: times[1] }
  }
  out.openEditor = open

  // Pane toggles in Docs: frames and long tasks while the side pane opens, switches and closes,
  // against the same time doing nothing (headless Chrome paints without a GPU, so idle frames are not 16 ms).
  await openHome(page)
  await page.locator('[data-doc-row]', { hasText: TITLE.docs }).click()
  await waitEditor(page, 'docs')
  await page.waitForTimeout(1500)
  const idle = await frames(page, () => page.waitForTimeout(2100))
  const longBefore = await page.evaluate(() => (window as unknown as { __long: unknown[] }).__long.length)
  const toggles = await frames(page, async () => {
    for (const p of ['comments', 'history', 'comments', 'history', 'ai', 'ai', 'comments']) {
      await page.locator(`[data-pane-toggle="${p}"]`).click()
      await page.waitForTimeout(300)
    }
  })
  const long = await page.evaluate((n) => (window as unknown as { __long: { dur: number }[] }).__long.slice(n), longBefore)
  out.paneToggle = { idle, toggles, longTasks: long.length, longestTaskMs: Math.round(Math.max(0, ...long.map((l) => l.dur))) }
  // The document column: does it keep its place when a pane opens (no jump, only narrower)?
  await page.locator('[data-pane-toggle="comments"]').click()
  await page.waitForTimeout(400)
  const boxClosed = await page.locator('.ProseMirror').first().boundingBox()
  await page.locator('[data-pane-toggle="comments"]').click()
  await page.waitForTimeout(400)
  const boxOpen = await page.locator('.ProseMirror').first().boundingBox()
  out.paneLayout = { pageLeftClosed: Math.round(boxClosed!.x), pageLeftOpen: Math.round(boxOpen!.x), pageWidth: Math.round(boxOpen!.width), sameWidth: Math.round(boxClosed!.width) === Math.round(boxOpen!.width) }

  fs.writeFileSync(path.join(R3, 'perf.json'), JSON.stringify(out, null, 1))
  console.log(JSON.stringify(out, null, 1))
  expect(start.tti).toBeLessThan(5000 * SLOW)
  for (const app of Object.keys(open)) expect(open[app].second).toBeLessThan(8000 * SLOW)
  expect((out.paneLayout as { sameWidth: boolean }).sameWidth).toBe(true)
  await ctx.close()
})
