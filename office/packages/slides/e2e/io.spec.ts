import { execFileSync } from 'node:child_process'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'

import { expect, test } from '@playwright/test'

import { SHOTS, open, view } from './helpers'

const FIX = path.resolve(import.meta.dirname, '../fixtures')
const OUT = path.resolve(import.meta.dirname, '../../../../_scratch/office/slides/e2e-io')
mkdirSync(OUT, { recursive: true })

function soffice(args: string[]) {
  const env = { ...process.env }
  delete env.DISPLAY
  delete env.WAYLAND_DISPLAY
  const profile = path.resolve(OUT, '../lo-profile')
  execFileSync('soffice', [`-env:UserInstallation=file://${profile}`, '--headless', ...args], { env, stdio: 'ignore', timeout: 120000 })
}

for (const [file, words, count] of [
  ['basic.pptx', ['Quartalsbericht 2027', 'Fett und rot', 'Freies Textfeld 24 pt'], 3],
  ['images_tables.pptx', ['Bild und Tabelle', 'Februar', 'Text auf Bild'], 3],
  ['libreoffice.pptx', ['Aus LibreOffice', 'äöü ß', 'Zweite Folie'], 2],
] as const) {
  test(`pptx import shows the content of ${file}`, async ({ page }) => {
    const { A, B } = await open(page)
    await page.getByTestId('import-input').setInputFiles(path.join(FIX, file))
    await expect(A.getByRole('button', { name: /^Folie \d+$/ })).toHaveCount(count)
    await expect(B.getByRole('button', { name: /^Folie \d+$/ })).toHaveCount(count)
    await expect(A.getByTestId('stage-slide')).toContainText(words[0])
    const v = await view(page, 'b')
    for (const w of words) expect(v).toContain(w)
    await page.screenshot({ path: `${SHOTS}/e2e_import_${file.replace('.pptx', '')}.png` })
    if (file === 'basic.pptx') {
      await A.getByRole('button', { name: 'Folie 2', exact: true }).click()
      await page.screenshot({ path: `${SHOTS}/e2e_import_basic_2.png` })
      await A.getByRole('button', { name: 'Folie 3', exact: true }).click()
      await page.screenshot({ path: `${SHOTS}/e2e_import_basic_3.png` })
    }
    if (file === 'images_tables.pptx') {
      await A.getByRole('button', { name: 'Folie 2', exact: true }).click()
      await page.screenshot({ path: `${SHOTS}/e2e_import_images_tables_2.png` })
    }
  })
}

test('pptx export opens in LibreOffice', async ({ page }) => {
  await open(page)
  const dl = page.waitForEvent('download')
  await page.getByTestId('export-pptx').click()
  const d = await dl
  const file = path.join(OUT, 'export.pptx')
  await d.saveAs(file)
  soffice(['--convert-to', 'pdf', '--outdir', OUT, file])
  const info = execFileSync('pdfinfo', [path.join(OUT, 'export.pdf')]).toString()
  expect(/Pages:\s+(\d+)/.exec(info)![1]).toBe('6')
  execFileSync('pdftoppm', ['-png', '-r', '60', path.join(OUT, 'export.pdf'), path.join(OUT, 'lo')])
})

test('PDF and PNG export render the slides', async ({ page }) => {
  await open(page)
  let dl = page.waitForEvent('download')
  await page.getByTestId('export-pdf').click()
  const pdf = path.join(OUT, 'ours.pdf')
  await (await dl).saveAs(pdf)
  expect(readFileSync(pdf).subarray(0, 5).toString()).toBe('%PDF-')
  const info = execFileSync('pdfinfo', [pdf]).toString()
  expect(/Pages:\s+(\d+)/.exec(info)![1]).toBe('6')
  expect(info).toMatch(/Page size:\s+960 x 540 pts/)
  // Vector PDF: the text is real text (selectable, searchable) in the embedded Geist font.
  const text = execFileSync('pdftotext', ['-layout', pdf, '-']).toString()
  for (const w of ['Roadmap 2027', 'Neue Website live', 'Partnerprogramm']) expect(text).toContain(w)
  expect(execFileSync('pdffonts', [pdf]).toString()).toMatch(/Geist/)
  execFileSync('pdftoppm', ['-png', '-r', '60', pdf, path.join(OUT, 'ours')])
  // The raster PDF stays as fallback.
  const raster = await page.evaluate(async () => {
    const b = await window.__slides.a!.exportFile('pdf:raster')
    return Array.from(new Uint8Array(await b.arrayBuffer()).subarray(0, 8))
  })
  expect(String.fromCharCode(...raster)).toBe('%PDF-1.4')
  dl = page.waitForEvent('download')
  await page.getByTestId('export-png').click()
  const png = path.join(OUT, 'slide.png')
  await (await dl).saveAs(png)
  const b = readFileSync(png)
  expect(b.subarray(1, 4).toString()).toBe('PNG')
  expect(b.readUInt32BE(16)).toBe(1920)
})

test('AI toolset in the browser: render and DOM-measured check', async ({ page }) => {
  await open(page)
  const r = await page.evaluate(() => window.__slides.a!.ai.execute('slide_render', { slide: 2 }))
  expect(r.ok).toBe(true)
  expect(r.image!.startsWith('data:image/png;base64,')).toBe(true)
  writeFileSync(path.join(OUT, 'ai_render_2.png'), Buffer.from(r.image!.split(',')[1], 'base64'))
  const add = await page.evaluate(() =>
    window.__slides.a!.ai.execute('slide_add_element', { slide: 2, type: 'text', x: 600, y: 440, w: 160, h: 30, text: 'Dieser Text ist viel zu lang für das kleine Feld hier unten', props: { autofit: 'none' } }),
  )
  expect(add.ok).toBe(true)
  const c = await page.evaluate(() => window.__slides.a!.ai.execute('slide_check', { slide: 2 }))
  expect(c.result).toContain('[overflow]')
  // The change came through Jonas' editor as well, and Anna can undo the AI step.
  expect(await view(page, 'b', 2)).toContain('Dieser Text ist viel zu lang')
  await page.evaluate(() => window.__slides.a!.run('edit.undo'))
  expect(await view(page, 'b', 2)).not.toContain('Dieser Text ist viel zu lang')
})
