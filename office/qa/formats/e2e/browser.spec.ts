// Browser exports: Slides vector PDF and PNG per slide (needs layout), Sheets
// print HTML to PDF (Chrome's print, like file.print). Results are files in
// _scratch/office/qa/formats/out; tests/compare.test.ts checks them.
import { expect, test, type Page } from '@playwright/test'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const SCRATCH = resolve(import.meta.dirname, '../../../../_scratch/office/qa/formats')
const OUT = join(SCRATCH, 'out')
const manifest = JSON.parse(readFileSync(join(SCRATCH, 'corpus/manifest.json'), 'utf8')) as { file: string; name: string; format: string; family: string }[]
const only = process.env.QA_ONLY ? new RegExp(process.env.QA_ONLY) : null
const log: { name: string; kind: string; ok: boolean; error?: string; pages?: number }[] = []

test.describe.configure({ mode: 'serial' })

// One page for all tests: loading the harness (Vite transforms the Slides source) is the slow part.
let page: Page
test.beforeAll(async ({ browser }) => {
  page = await browser.newPage()
  await page.goto('/index.html')
  await expect(page.locator('#status')).toHaveText('bereit', { timeout: 600000 })
})

for (const m of manifest.filter((x) => x.family === 'slides' && x.format === 'pptx' && (!only || only.test(x.name)))) {
  test(`slides pdf+png ${m.name}`, async () => {
    const dir = join(OUT, 'slides', m.name)
    mkdirSync(dir, { recursive: true })
    const b64 = readFileSync(m.file).toString('base64')
    try {
      const pdf = await page.evaluate((x) => (window as any).qa.slidesPdf(x), b64)
      writeFileSync(join(dir, 'export.pdf'), Buffer.from(pdf, 'base64'))
      log.push({ name: m.name, kind: 'pdf', ok: true })
    } catch (e) {
      log.push({ name: m.name, kind: 'pdf', ok: false, error: String(e).slice(0, 400) })
    }
    try {
      const pngs: string[] = await page.evaluate((x) => (window as any).qa.slidesPngs(x), b64)
      pngs.forEach((u, i) => writeFileSync(join(dir, `export-png-${String(i + 1).padStart(2, '0')}.png`), Buffer.from(u.split(',')[1], 'base64')))
      log.push({ name: m.name, kind: 'png', ok: pngs.length > 0, pages: pngs.length })
    } catch (e) {
      log.push({ name: m.name, kind: 'png', ok: false, error: String(e).slice(0, 400) })
    }
  })
}

for (const m of manifest.filter((x) => x.family === 'sheets' && (!only || only.test(x.name)))) {
  test(`sheets print pdf ${m.name}`, async () => {
    const html = join(OUT, 'sheets', m.name, 'export.html')
    test.skip(!existsSync(html), 'no html export')
    await page.setContent(readFileSync(html, 'utf8'), { waitUntil: 'load' })
    const pdf = await page.pdf({ format: 'A4', printBackground: true, preferCSSPageSize: true })
    writeFileSync(join(OUT, 'sheets', m.name, 'export.pdf'), pdf)
    log.push({ name: m.name, kind: 'print-pdf', ok: pdf.length > 0 })
  })
}

test.afterAll(() => {
  writeFileSync(join(OUT, `browser-log.json`), JSON.stringify(log, null, 1))
})
