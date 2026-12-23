// Hostile files and paste in a real (headless) Chrome: no script may run.
// window.__pwned is what every payload in test/fixtures/malicious/ tries to set.
import { expect, test, type Page } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const MAL = resolve(dirname(fileURLToPath(import.meta.url)), '../test/fixtures/malicious')
const b64 = (n: string) => readFileSync(resolve(MAL, n)).toString('base64')

async function open(page: Page) {
  await page.goto('/')
  await page.waitForFunction(() => document.body.dataset.seeded === 'true', null, { timeout: 30_000 })
}

async function importB64(page: Page, data: string, format: string) {
  return page.evaluate(
    async ([d, f]) => {
      const bin = atob(d)
      const u = new Uint8Array(bin.length)
      for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i)
      try {
        await (window as unknown as { __docs: { a: { importFile: (b: ArrayBuffer, f: string) => Promise<void> } } }).__docs.a.importFile(u.buffer, f)
        return 'ok'
      } catch (e) {
        return 'error: ' + (e as Error).message
      }
    },
    [data, format] as const,
  )
}

async function noScriptRan(page: Page) {
  await page.waitForTimeout(800)
  expect(await page.evaluate(() => (window as unknown as { __pwned?: unknown }).__pwned)).toBeUndefined()
  const bad = await page.evaluate(() =>
    [...document.querySelectorAll('[data-testid=pane-a] *')].flatMap((el) =>
      [...el.attributes].filter((a) => /^on/i.test(a.name) || /^\s*(javascript|vbscript|data:text)/i.test(a.value)).map((a) => `${el.localName} ${a.name}=${a.value.slice(0, 40)}`),
    ),
  )
  expect(bad).toEqual([])
}

test('hostile md, html and docx imports run no script', async ({ page }) => {
  test.setTimeout(300_000)
  const errors: string[] = []
  page.on('pageerror', (e) => errors.push(e.message))
  await open(page)
  for (const [f, fmt] of [['xss.md', 'md'], ['xss.html', 'html'], ['javascript-link.docx', 'docx'], ['svg-image.docx', 'docx'], ['huge-image.docx', 'docx']] as const) {
    expect(await importB64(page, b64(f), fmt), f).toBe('ok')
    await noScriptRan(page)
  }
  for (const [f, fmt] of [['billion-laughs.docx', 'docx'], ['deep-nesting.docx', 'docx'], ['malformed.docx', 'docx'], ['not-a-zip.docx', 'docx']] as const) {
    expect(await importB64(page, b64(f), fmt), f).toMatch(/^error: [A-ZÄÖÜ]/)
  }
  await noScriptRan(page)
  expect(errors).toEqual([])
})

test('pasted HTML and AI/link commands run no script', async ({ page }) => {
  test.setTimeout(180_000)
  await open(page)
  await page.locator('[data-testid=pane-a] .ProseMirror').first().click()
  const html = readFileSync(resolve(MAL, 'xss.html'), 'utf8')
  await page.evaluate((h) => {
    const dt = new DataTransfer()
    dt.setData('text/html', h)
    dt.setData('text/plain', 'x')
    document.querySelector('[data-testid=pane-a] .ProseMirror')!.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
  }, html)
  await noScriptRan(page)
  const r = await page.evaluate(() => {
    try {
      ;(window as unknown as { __docs: { a: { run: (c: string, a?: unknown) => void } } }).__docs.a.run('link', { href: 'javascript:window.__pwned=1', text: 'x' })
      return 'ok'
    } catch (e) {
      return (e as Error).message
    }
  })
  expect(r).toMatch(/nicht erlaubt/)
  await noScriptRan(page)
})
