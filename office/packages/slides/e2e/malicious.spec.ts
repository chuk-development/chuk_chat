// Hostile pptx and pictures in a real (headless) Chrome: no script may run.
import { expect, test, type Page } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { open } from './helpers'

const MAL = resolve(dirname(fileURLToPath(import.meta.url)), '../test/fixtures/malicious')
const b64 = (n: string) => readFileSync(resolve(MAL, n)).toString('base64')

async function importB64(page: Page, data: string) {
  return page.evaluate(async (d) => {
    const bin = atob(d)
    const u = new Uint8Array(bin.length)
    for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i)
    try {
      await (window as unknown as { __slides: { a: { importFile: (b: ArrayBuffer, f: string) => Promise<void> } } }).__slides.a.importFile(u.buffer, 'pptx')
      return 'ok'
    } catch (e) {
      return 'error: ' + (e as Error).message
    }
  }, data)
}

async function noScriptRan(page: Page) {
  await page.waitForTimeout(800)
  expect(await page.evaluate(() => (window as unknown as { __pwned?: unknown }).__pwned)).toBeUndefined()
  const bad = await page.evaluate(() =>
    [...document.querySelectorAll('[data-testid=slides-editor] *')].flatMap((el) =>
      [...el.attributes].filter((a) => /^on/i.test(a.name) || /^\s*(javascript|vbscript|data:text)/i.test(a.value)).map((a) => `${el.localName} ${a.name}`),
    ),
  )
  expect(bad).toEqual([])
}

test('hostile pptx imports run no script; bombs fail with a German message', async ({ page }) => {
  test.setTimeout(300_000)
  await open(page, '?single=1')
  expect(await importB64(page, b64('javascript-link.pptx'))).toBe('ok')
  await noScriptRan(page)
  for (const f of ['billion-laughs.pptx', 'deep-nesting.pptx', 'malformed.pptx', 'not-a-zip.pptx']) expect(await importB64(page, b64(f)), f).toMatch(/^error: [A-ZÄÖÜ]/)
  // An SVG with script inserted as picture.
  const svg = b64('svg-script.svg')
  await page.evaluate((s) => (window as unknown as { __slides: { a: { run: (c: string, a?: unknown) => void } } }).__slides.a.run('insert.image', { src: 'data:image/svg+xml;base64,' + s, width: 200, height: 200 }), svg)
  await noScriptRan(page)
})
