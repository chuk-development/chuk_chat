/* File formats (research section 6): import from the start page, export through Datei > Exportieren. */
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'

import type { Page } from '@playwright/test'

import { pm } from './docshelp'
import { baseUrl, broken, calm, clumsy, download, FIXTURES, missing, newDoc, readView, SCRATCH, test, waitEditor, works } from './lib'
import { put, val, waitGrid } from './sheetshelp'

async function importFile(page: Page, file: string, app: 'docs' | 'sheets' | 'slides') {
  await page.goto(baseUrl() + '/')
  await page.waitForTimeout(1500)
  await page.getByRole('button', { name: 'Importieren' }).first().waitFor({ timeout: 60_000 })
  const fc = page.waitForEvent('filechooser', { timeout: 60_000 })
  await page.getByRole('button', { name: 'Importieren' }).first().click()
  await (await fc).setFiles(file)
  await waitEditor(page, app)
  // the import lands after the editor mounted
  for (let i = 0; i < 40; i++) {
    const v = await readView(page).catch(() => '')
    if (v.length > 80 && !/: empty/.test(v)) break
    await page.waitForTimeout(1000)
  }
}

async function exportAs(page: Page, format: string) {
  await calm(page)
  await page.locator('[role=tablist][aria-label="Menüband-Registerkarten"]').getByRole('tab', { name: 'Datei', exact: true }).click()
  await page.getByRole('button', { name: 'Exportieren' }).first().click()
  const item = page.locator(`[data-export="${format}"]`).first()
  if (!(await item.count())) {
    await calm(page)
    return null
  }
  const d = await download(page, () => item.click(), 150_000)
  await calm(page)
  return d
}

const zipList = (f: string) => {
  try {
    return execFileSync('unzip', ['-l', f], { encoding: 'utf8' })
  } catch {
    return ''
  }
}
const zipCat = (f: string, member: string) => {
  try {
    return execFileSync('unzip', ['-p', f, member], { encoding: 'utf8', maxBuffer: 50e6 })
  } catch {
    return ''
  }
}

test('files: docs', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await rec.check('files.docxIn', s, async () => {
    await importFile(page, path.join(FIXTURES.docx, 'pydocx_full.docx'), 'docs')
    const h = await pm(page).innerHTML()
    const st = { headings: (h.match(/<h[1-6]/g) ?? []).length, tables: (h.match(/<table/g) ?? []).length, lists: (h.match(/<(ul|ol)/g) ?? []).length, images: (h.match(/<img/g) ?? []).length, bold: (h.match(/<strong/g) ?? []).length }
    return st.headings && (st.tables || st.lists) ? works(`Importieren on the start page: ${JSON.stringify(st)}`) : broken(`imported docx lost structure: ${JSON.stringify(st)}`)
  })
  await rec.check('files.docxOut', s, async () => {
    const d = await exportAs(page, 'docx')
    if (!d) return broken('no docx export')
    const xml = zipCat(d.path, 'word/document.xml')
    const styles = /w:pStyle w:val="Heading|w:pStyle w:val="berschrift/i.test(xml)
    return xml.length > 500 && styles ? works(`${d.name} (${(d.size / 1024).toFixed(0)} KB), headings mapped to Word styles`) : broken(`docx without document.xml / heading styles (${d.size} B)`)
  })
  await rec.check('files.pdf', s, async () => {
    const d = await exportAs(page, 'pdf')
    if (!d) return broken('no pdf export')
    const head = fs.readFileSync(d.path).subarray(0, 5).toString('latin1')
    return head.startsWith('%PDF') ? works(`Typst PDF ${(d.size / 1024).toFixed(0)} KB`) : broken('not a PDF')
  }, { timeout: 300_000 })
  await rec.check('files.mdOut', s, async () => {
    const got: string[] = []
    for (const f of ['md', 'txt', 'html']) {
      const d = await exportAs(page, f)
      if (d && d.size > 20) got.push(f)
    }
    return got.length === 3 ? works('.md .txt .html') : clumsy(`exports: ${got.join(', ')}`)
  })
})

test('files: sheets', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await rec.check('files.xlsxIn', s, async () => {
    await importFile(page, path.join(FIXTURES.xlsx, 'budget_openpyxl.xlsx'), 'sheets')
    await waitGrid(page)
    const view = await readView(page)
    const csvFile = path.join(SCRATCH, 'probe.csv')
    fs.writeFileSync(csvFile, 'Name;Betrag\nMiete;1.200,50\nStrom;80\n')
    await importFile(page, csvFile, 'sheets')
    await waitGrid(page)
    const b2 = await val(page, 'B2')
    const ok = view.length > 40 && /1\.?200,5/.test(b2)
    return ok ? works(`xlsx (${view.split('\n')[0].slice(0, 80)}) and German CSV (B2 "${b2}")`) : clumsy(`xlsx view: ${view.slice(0, 80)}; German CSV "1.200,50" became "${b2}"`, { where: 'office/packages/sheets/src/io/csv-ods.ts' })
  })
  await rec.check('files.xlsxOut', s, async () => {
    await put(page, 'D1', '=SUMME(B2:B3)')
    const x = await exportAs(page, 'xlsx')
    const c = await exportAs(page, 'csv')
    if (!x || !c) return broken(`xlsx ${!!x}, csv ${!!c}`)
    const sheet = zipCat(x.path, 'xl/worksheets/sheet1.xml')
    const formula = /<f>SUM\(B2:B3\)<\/f>/.test(sheet)
    const csv = fs.readFileSync(c.path, 'utf8')
    return formula && /Miete/.test(csv) ? works(`xlsx keeps formulas (SUM), csv ${csv.includes(';') ? 'with ; (German Excel)' : 'with ,'}`) : broken(`formula in xlsx ${formula}, csv "${csv.slice(0, 40)}"`)
  })
  await rec.check('files.chartXlsx', s, async () => {
    await newDoc(page, 'sheets', 'sheets-budget')
    await waitGrid(page)
    await page.getByRole('tab', { name: 'Einfügen', exact: true }).click()
    await put(page, 'H1', 'x')
    const nb = page.locator('[data-name-box]')
    await nb.fill('A1:B5')
    await nb.press('Enter')
    await page.locator('[data-ribbon] [data-cmd="insert.chartColumn"]').click()
    await page.waitForTimeout(1500)
    const x = await exportAs(page, 'xlsx')
    if (!x) return broken('no xlsx')
    const list = zipList(x.path)
    return /xl\/charts\/chart\d\.xml/.test(list) ? works('chart written as a native Excel chart (xl/charts)') : missing('chart is lost in the xlsx export', { where: 'office/packages/sheets/src/io/charts-xml.ts' })
  })
  await rec.check('files.sheetPdf', s, async () => {
    const d = await exportAs(page, 'pdf')
    return d ? works('sheet as PDF') : missing('Sheets has no PDF export in Datei > Exportieren (xlsx, ods, csv only); only Drucken', { where: 'office/packages/sheets (exportFile pdf)' })
  })
})

test('files: slides', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await rec.check('files.pptxIn', s, async () => {
    await importFile(page, path.join(FIXTURES.pptx, 'images_tables.pptx'), 'slides')
    let n = 0
    for (let i = 0; i < 40 && n < 3; i++) {
      n = await page.locator('[data-slide-item]').count()
      await page.waitForTimeout(1000)
    }
    const view = await readView(page)
    return n >= 2 ? works(`pptx import: ${n} slides (${view.split('\n')[0].slice(0, 60)})`) : broken(`${n} slides after import`)
  })
  await rec.check('files.pptxOut', s, async () => {
    const p = await exportAs(page, 'pptx')
    const f = await exportAs(page, 'pdf')
    if (!p || !f) return broken(`pptx ${!!p}, pdf ${!!f}`)
    const slides = (zipList(p.path).match(/ppt\/slides\/slide\d+\.xml/g) ?? []).length
    return slides >= 2 ? works(`pptx with ${slides} slides, vector PDF ${(f.size / 1024).toFixed(0)} KB`) : broken(`pptx has ${slides} slides`)
  }, { timeout: 300_000 })
  await rec.check('files.slidePng', s, async () => {
    const d = await exportAs(page, 'png')
    const svg = await exportAs(page, 'svg')
    return d ? (svg ? works('PNG and SVG') : clumsy('PNG of the current slide; no SVG/JPG (Google: PNG, JPEG, SVG)')) : missing('no image export')
  })
  await rec.check('files.gpicker', s, async () => missing('no Google Drive / OneDrive import (Picker with drive.file scope); only local files', { where: 'office/app/src/pages/HomePage.tsx' }))
})
