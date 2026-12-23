/*
 * Phone, tablet and 1280 px layouts (round 4): the Docs page fits the phone
 * (mobile viewport like the Android WebView: isMobile honours the viewport
 * meta), the A4 page fits the tablet, the title stays readable at 1280 px,
 * template descriptions get two lines on the phone start page.
 */
import fs from 'node:fs'
import path from 'node:path'

import { expect, test } from '@playwright/test'

import { ANNA, setupContext, waitEditor, waitSynced } from './helpers'

const OUT = path.resolve(import.meta.dirname, '../../../_scratch/office/wiring/layout')
fs.mkdirSync(OUT, { recursive: true })

async function open(browser: import('@playwright/test').Browser, v: { width: number; height: number; mobile: boolean }) {
  const context = await browser.newContext({ viewport: { width: v.width, height: v.height }, isMobile: v.mobile, hasTouch: v.mobile, deviceScaleFactor: v.mobile ? 2 : 1, locale: 'de-DE' })
  await setupContext(context, ANNA)
  return { context, page: await context.newPage() }
}

test('phone (mobile viewport): the Docs text reflows to the screen, nothing cut at the right', async ({ browser }) => {
  const { context, page } = await open(browser, { width: 390, height: 844, mobile: true })
  await page.goto('/new/docs?template=docs-offer')
  await waitEditor(page, 'docs')
  await waitSynced(page)
  await page.waitForTimeout(800)
  const m = await page.evaluate(() => {
    const pm = document.querySelector('.ProseMirror')!.getBoundingClientRect()
    return { right: pm.right, inner: window.innerWidth, scroll: document.documentElement.scrollWidth, layout: document.querySelector('[data-page="editor"]')!.getAttribute('data-layout') }
  })
  expect(m.layout).toBe('phone')
  expect(m.inner).toBe(390)
  expect(m.scroll).toBeLessThanOrEqual(390)
  expect(m.right).toBeLessThanOrEqual(391)
  await page.screenshot({ path: path.join(OUT, 'phone-docs.png') })
  await context.close()
})

test('phone start page: template descriptions get two lines', async ({ browser }) => {
  const { context, page } = await open(browser, { width: 390, height: 844, mobile: true })
  await page.goto('/')
  const sub = page.locator('[data-template] span.line-clamp-2').nth(1)
  await expect(sub).toBeVisible()
  const lines = await sub.evaluate((el) => Math.round(el.getBoundingClientRect().height / parseFloat(getComputedStyle(el).lineHeight)))
  expect(lines).toBe(2)
  await page.screenshot({ path: path.join(OUT, 'phone-home.png') })
  await context.close()
})

test('tablet: the A4 page is zoomed to fit the width', async ({ browser }) => {
  const { context, page } = await open(browser, { width: 820, height: 1180, mobile: true })
  await page.goto('/new/docs?template=docs-offer')
  await waitEditor(page, 'docs')
  await waitSynced(page)
  await page.waitForTimeout(800)
  const r = await page.evaluate(() => document.querySelector('.ProseMirror')!.getBoundingClientRect().right)
  expect(r).toBeLessThan(820 - 8)
  await page.screenshot({ path: path.join(OUT, 'tablet-docs.png') })
  await context.close()
})

test('1280 px: a long title is not cut', async ({ browser }) => {
  const { context, page } = await open(browser, { width: 1280, height: 800, mobile: false })
  await page.goto('/new/docs')
  await waitEditor(page, 'docs')
  await page.locator('button[data-doc-title]').click()
  await page.locator('[data-title-input]').fill('Angebot Website-Relaunch 2027')
  await page.keyboard.press('Enter')
  const title = page.locator('button[data-doc-title] span').first()
  await expect(title).toHaveText('Angebot Website-Relaunch 2027')
  const cut = await title.evaluate((el) => el.scrollWidth > el.clientWidth + 1)
  expect(cut).toBe(false)
  await page.screenshot({ path: path.join(OUT, 'w1280-title.png') })
  await context.close()
})
