/* Helpers of the round 3 specs: screenshots to _scratch/office/app/round3/, users with contacts. */
import fs from 'node:fs'
import path from 'node:path'

import type { Browser, Page } from '@playwright/test'

import { serverUrl, settle, type Person } from './helpers'

export const R3 = path.resolve(import.meta.dirname, '../../../_scratch/office/app/round3')
fs.mkdirSync(R3, { recursive: true })

export async function shot3(page: Page, name: string, sub = 'flows') {
  await settle(page)
  const dir = path.join(R3, sub)
  fs.mkdirSync(dir, { recursive: true })
  await page.screenshot({ path: path.join(dir, `${name}.png`) })
}

export interface UserOpts {
  viewport?: { width: number; height: number }
  theme?: string
  language?: 'de' | 'en'
  contacts?: { id: string; name: string; email?: string }[]
}

/** A browser context for one person: test server, test AI model, optional contacts, theme, language. */
export async function person(browser: Browser, user: Person, o: UserOpts = {}) {
  const context = await browser.newContext({ viewport: o.viewport ?? { width: 1440, height: 900 }, locale: 'de-DE', timezoneId: 'Europe/Berlin', permissions: ['clipboard-read', 'clipboard-write'], deviceScaleFactor: 1 })
  await context.addInitScript(
    ({ server, user, theme, language, contacts }) => {
      ;(window as unknown as { __chukOfficeServer: string }).__chukOfficeServer = server
      if (!localStorage.getItem('chuk-office.settings.v1'))
        localStorage.setItem('chuk-office.settings.v1', JSON.stringify({ theme, language, user, contacts, ai: { provider: 'test', baseUrl: '', model: 'test', apiKey: '' } }))
    },
    { server: serverUrl(), user, theme: o.theme ?? 'light', language: o.language ?? 'de', contacts: o.contacts ?? [] },
  )
  const page = await context.newPage()
  page.on('pageerror', (e) => console.log(`[${user.name}] pageerror: ${e.message}`))
  return { context, page }
}

/** Run a shell command id (title bar exec path) through the palette-free test hook: Alt+Q palette. */
export async function palette(page: Page, query: string) {
  await page.keyboard.press('Alt+q')
  const input = page.locator('[data-palette-input]')
  await input.fill(query)
  return input
}

export async function indexDoc(page: Page, id: string): Promise<{ id: string; links: { url: string; role: string; passwordProtected: boolean }[]; keys: { docKey: string } }> {
  return page.evaluate((i) => (window as unknown as { __chukOffice: { index: { get(): { docs: { id: string }[] } } } }).__chukOffice.index.get().docs.find((d) => d.id === i), id) as never
}

export interface ContrastIssue {
  text: string
  ratio: number
  need: number
  fg: string
  bg: string
  where: string
}

/**
 * WCAG contrast of every visible text in the shell (document content of the
 * editors, thumbnails and disabled controls left out, as WCAG allows).
 * Returns the texts below 4.5:1 (3:1 for large text), and the lowest ratio.
 */
export async function contrastIssues(page: Page, min = 4.5): Promise<{ issues: ContrastIssue[]; lowest: number; checked: number }> {
  return page.evaluate((minNormal) => {
    const parse = (c: string): [number, number, number, number] | null => {
      const m = c.match(/rgba?\(([^)]+)\)/)
      if (m) {
        const p = m[1].split(/[\s,/]+/).filter(Boolean).map(Number)
        return [p[0], p[1], p[2], p[3] ?? 1]
      }
      const o = c.match(/oklch\(([^)]+)\)/)
      if (o) return null
      return null
    }
    // Resolve any CSS colour (oklch, color-mix …) through a canvas.
    const cv = document.createElement('canvas')
    cv.width = cv.height = 1
    const cx = cv.getContext('2d', { willReadFrequently: true })!
    const rgba = (c: string): [number, number, number, number] => {
      const p = parse(c)
      if (p) return p
      cx.clearRect(0, 0, 1, 1)
      cx.fillStyle = '#000'
      cx.fillStyle = c
      cx.fillRect(0, 0, 1, 1)
      const d = cx.getImageData(0, 0, 1, 1).data
      return [d[0], d[1], d[2], d[3] / 255]
    }
    const lum = ([r, g, b]: number[]) => {
      const f = (v: number) => {
        const s = v / 255
        return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
      }
      return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }
    const over = (top: number[], under: number[]) => {
      const a = top[3]
      return [top[0] * a + under[0] * (1 - a), top[1] * a + under[1] * (1 - a), top[2] * a + under[2] * (1 - a), 1]
    }
    const bgOf = (el: Element): number[] => {
      const stack: number[][] = []
      for (let e: Element | null = el; e; e = e.parentElement) {
        const c = rgba(getComputedStyle(e).backgroundColor)
        if (c[3] > 0) stack.push(c)
        if (c[3] >= 1) break
      }
      let out = [255, 255, 255, 1]
      const base = getComputedStyle(document.body).backgroundColor
      out = rgba(base)
      for (let i = stack.length - 1; i >= 0; i--) out = over(stack[i], out)
      return out
    }
    const skip = (el: Element) =>
      !!el.closest('[data-editor], .od-page, [data-template] > span:first-child, [data-doc-card] .aspect-\\[4\\/3\\], [aria-hidden="true"], [disabled], [aria-disabled="true"], [data-unavailable], [data-sonner-toast], [data-compare] article, [data-compare] table, [data-compare] figure, svg, [role="progressbar"]')
    const visible = (el: Element) => {
      const r = el.getBoundingClientRect()
      if (r.width === 0 || r.height === 0 || r.bottom < 0 || r.right < 0 || r.top > innerHeight || r.left > innerWidth) return false
      for (let e: Element | null = el; e; e = e.parentElement) {
        const s = getComputedStyle(e)
        if (s.visibility === 'hidden' || s.display === 'none' || Number(s.opacity) < 0.99) return false
      }
      return true
    }
    const issues: { text: string; ratio: number; need: number; fg: string; bg: string; where: string }[] = []
    let lowest = 99
    let checked = 0
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
    const seen = new Set<Element>()
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const t = n.textContent?.trim()
      const el = n.parentElement
      if (!t || !el || seen.has(el)) continue
      seen.add(el)
      if (skip(el) || !visible(el)) continue
      const s = getComputedStyle(el)
      const fgc = rgba(s.color)
      const bg = bgOf(el)
      const fg = fgc[3] < 1 ? over(fgc, bg) : fgc
      const l1 = lum(fg)
      const l2 = lum(bg)
      const ratio = (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05)
      const size = parseFloat(s.fontSize)
      const bold = Number(s.fontWeight) >= 700
      const need = size >= 24 || (bold && size >= 18.66) ? 3 : minNormal
      checked++
      lowest = Math.min(lowest, ratio)
      if (ratio + 0.01 < need) {
        const path: string[] = []
        for (let e: Element | null = el; e && path.length < 4; e = e.parentElement) path.push(e.tagName.toLowerCase() + (e.getAttribute('data-slot') ? `[${e.getAttribute('data-slot')}]` : '') + ([...e.attributes].find((a) => a.name.startsWith('data-') && a.name !== 'data-slot')?.name ?? ''))
        issues.push({ text: t.slice(0, 40), ratio: Math.round(ratio * 100) / 100, need, fg: s.color, bg: `rgb(${bg.slice(0, 3).map(Math.round).join(',')})`, where: path.join(' < ') })
      }
    }
    return { issues, lowest: Math.round(lowest * 100) / 100, checked }
  }, min)
}
