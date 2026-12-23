// Second opinion by LibreOffice 24.2 headless on everything we export:
// does it open our files, does it see the same text and numbers, how many
// pages, and do the pages look like LibreOffice's rendering of the original?
// Plus PDF checks (pages, extractable text, embedded fonts).
import { afterAll, describe, it } from 'vitest'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { missingWords, normText, OUT, Recorder } from './lib/record'
import { grade, pageDiff, sideBySide } from './lib/visual'
import { parseCsvLo } from './lib/sheets-csv'
// @ts-expect-error plain JS helper
import { CSV_ALL, csvSheetName, loConvert, pdfFonts, pdfPages, pdfText, pdfToPngs } from '../scripts/lo.mjs'

const only = process.env.QA_ONLY ? new RegExp(process.env.QA_ONLY) : null
const readJson = (f: string) => (existsSync(join(OUT, f)) ? JSON.parse(readFileSync(join(OUT, f), 'utf8')) : [])
const arts = (prefix: string) => readdirSync(OUT).filter((f) => f.startsWith(prefix) && f.endsWith('.json')).flatMap(readJson).filter((a: { name: string }) => !only || only.test(a.name))
const RENDER = join(OUT, 'render')

function pngsOf(pdf: string, key: string, max = 8) {
  try {
    return pdfToPngs(pdf, join(RENDER, key, 'p'), { dpi: 30, first: 1, last: max }) as string[]
  } catch {
    return []
  }
}

/** Visual and page-count comparison of two PDFs. */
function comparePdfs(chk: ReturnType<Recorder['for']>, ref: string, ours: string, key: string, impact = 3) {
  const pr = pdfPages(ref), po = pdfPages(ours)
  const pc = pr === po ? true : Math.abs(pr - po) <= Math.max(1, Math.round(pr * 0.2)) ? 'partial' : false
  chk.ok('page_count', pc, `${pr} pages (LibreOffice, original)`, `${po} pages`, { impact })
  const a = pngsOf(ref, key + '/ref'), b = pngsOf(ours, key + '/ours')
  const n = Math.min(a.length, b.length)
  if (!n) return chk.fail('visual', 'no pages to compare', { impact })
  const diffs: number[] = []
  for (let i = 0; i < n; i++) diffs.push(pageDiff(a[i], b[i], join(RENDER, key, 'cmp')))
  const mean = diffs.reduce((x, y) => x + y, 0) / n
  sideBySide(a, b, join(OUT, 'review', `${key.replace(/[/]/g, '__')}.png`))
  const g = grade(mean)
  chk.ok('visual', g === 'pass' ? true : g, `pages look like LibreOffice's rendering of the original (diff < 6 %)`, `mean diff ${(mean * 100).toFixed(1)} % over ${n} pages (${diffs.map((d) => (d * 100).toFixed(0)).join('/')}); review: out/review/${key.replace(/[/]/g, '__')}.png`, { impact })
}

function pdfChecks(chk: ReturnType<Recorder['for']>, pdf: string, text: string, impact = 4) {
  const pages = pdfPages(pdf)
  chk.ok('pdf_valid', pages > 0, 'valid PDF with pages', `${pages} pages`, { impact: 5 })
  if (!pages) return
  const got = pdfText(pdf)
  const words = [...new Set(normText(text).toLowerCase().split(/[\s.,;:!?()[\]{}"'|/\\*_#=<>+-]+/).filter((w) => w.length > 2))].join(' ')
  const { missing, total } = missingWords(words, got.toLowerCase())
  chk.share('pdf_text', total - missing.length, total, { impact, min: 0.9, missing: missing.slice(0, 12), note: 'distinct words of the document found by pdftotext' })
  const fonts = pdfFonts(pdf) as { name: string; emb: boolean }[]
  const notEmb = fonts.filter((f) => !f.emb)
  chk.ok('pdf_fonts', fonts.length > 0 && !notEmb.length, 'all fonts embedded', notEmb.length ? `not embedded: ${notEmb.map((f) => f.name).join(', ')}` : `${fonts.length} fonts, all embedded`, { impact: 3 })
}

describe('compare with LibreOffice', () => {
  const docs = arts('docs-artifacts-')
  const sheets = arts('sheets-artifacts-')
  const slides = arts('slides-artifacts')

  // Batch the LibreOffice conversions (cached by content).
  const loPdf = new Map<string, string>()
  const loCsv = new Map<string, string[]>()
  const loTxt = new Map<string, string>()

  it('LibreOffice conversions', async () => {
    const pdfIn: string[] = []
    const csvIn: string[] = []
    for (const a of docs) {
      if (['docx', 'odt', 'html', 'txt'].includes(a.format)) pdfIn.push(a.source)
      for (const f of ['docx', 'odt']) if (a.exports[f]) pdfIn.push(a.exports[f])
    }
    for (const a of sheets) {
      if (/big/.test(a.name)) continue
      if (a.format !== 'csv') pdfIn.push(a.source)
      for (const f of ['xlsx', 'ods']) if (a.exports[f]) (pdfIn.push(a.exports[f]), csvIn.push(a.exports[f]))
    }
    for (const a of slides) {
      pdfIn.push(a.source)
      if (a.exports.pptx) pdfIn.push(a.exports.pptx)
    }
    for (const [k, v] of (await loConvert(pdfIn, 'pdf')) as Map<string, string[]>) if (v[0]) loPdf.set(k, v[0])
    for (const [k, v] of (await loConvert(csvIn, CSV_ALL)) as Map<string, string[]>) loCsv.set(k, v)
    const txtIn = docs.flatMap((a: any) => ['docx', 'odt'].filter((f) => a.exports[f]).map((f) => a.exports[f]))
    for (const [k, v] of (await loConvert(txtIn, 'txt:Text (encoded):UTF8')) as Map<string, string[]>) if (v[0]) loTxt.set(k, readFileSync(v[0], 'utf8'))
  })

  it('docs', () => {
    const rec = new Recorder('docs', 'compare')
    for (const a of docs) {
      const imp = JSON.parse(readFileSync(join(OUT, 'docs', a.name, 'import.json'), 'utf8')).summary
      const text: string = imp.text
      const ref = loPdf.get(a.source)
      for (const fmt of ['docx', 'odt']) {
        const f = a.exports[fmt]
        if (!f) continue
        const chk = rec.for(a.name, fmt, 'export', `import ${a.name} -> export ${fmt} -> open in LibreOffice 24.2 (pdf, txt)`)
        const pdf = loPdf.get(f)
        if (!chk.ok('opens_in_libreoffice', !!pdf && pdfPages(pdf) > 0, 'LibreOffice opens our file', pdf ? `${pdfPages(pdf)} pages` : 'conversion failed', { impact: 5 })) continue
        const lt = loTxt.get(f) ?? pdfText(pdf!)
        const { missing, total } = missingWords([...new Set(normText(text).toLowerCase().split(/\s+/))].join(' '), lt.toLowerCase())
        chk.share('text_in_libreoffice', total - missing.length, total, { impact: 5, min: 0.9, missing: missing.slice(0, 12), note: 'distinct words of our document that LibreOffice shows' })
        if (ref) comparePdfs(chk, ref, pdf!, `docs/${a.name}/${fmt}`)
      }
      if (a.exports.pdf) {
        const chk = rec.for(a.name, 'pdf', 'export', `import ${a.name} -> export pdf (Typst)`)
        pdfChecks(chk, a.exports.pdf, text)
        if (ref) comparePdfs(chk, ref, a.exports.pdf, `docs/${a.name}/pdf`)
      }
    }
    rec.save()
  })

  it('sheets', () => {
    const rec = new Recorder('sheets', 'compare')
    for (const a of sheets) {
      const impPath = join(OUT, 'sheets', a.name, 'import.json')
      if (!existsSync(impPath)) continue
      const imp = JSON.parse(readFileSync(impPath, 'utf8'))
      const cells: Record<string, { s: string; r: unknown }> | string = imp.cells
      for (const fmt of ['xlsx', 'ods']) {
        const f = a.exports[fmt]
        if (!f || typeof cells === 'string') continue
        const chk = rec.for(a.name, fmt, 'export', `import ${a.name} -> export ${fmt} -> open in LibreOffice 24.2 (csv of every sheet)`)
        const csvs = loCsv.get(f) ?? []
        if (!chk.ok('opens_in_libreoffice', csvs.length > 0 || !!loPdf.get(f), 'LibreOffice opens our file', csvs.length ? `${csvs.length} sheets` : 'conversion failed', { impact: 5 })) continue
        let total = 0, same = 0
        const diffs: string[] = []
        for (const c of csvs) {
          const sheet = csvSheetName(c) ?? imp.sheets[0]
          const grid = parseCsvLo(readFileSync(c, 'utf8'))
          for (const [k, v] of Object.entries(cells)) {
            if (!k.startsWith(sheet + '!') || v.r === null || v.r === '') continue
            const m = /!([A-Z]+)(\d+)$/.exec(k)!
            const col = m[1].split('').reduce((x, ch) => x * 26 + ch.charCodeAt(0) - 64, 0) - 1
            const lo = grid[Number(m[2]) - 1]?.[col] ?? ''
            total++
            const want = v.r
            const ok = typeof want === 'number' ? closeNum(lo, want) : typeof want === 'boolean' ? lo === (want ? 'TRUE' : 'FALSE') : normText(String(want)) === normText(lo) || (String(want).startsWith('#') && lo.startsWith('#') || /^Err:/.test(lo))
            if (ok) same++
            else if (diffs.length < 10) diffs.push(`${k}: ours ${JSON.stringify(want)} LibreOffice ${JSON.stringify(lo)}`)
          }
        }
        chk.share('values_in_libreoffice', same, total, { impact: 5, min: 0.97, missing: diffs, note: 'our cell values equal to what LibreOffice reads/recalculates from our file' })
        const ref = loPdf.get(a.source), pdf = loPdf.get(f)
        if (ref && pdf) comparePdfs(chk, ref, pdf, `sheets/${a.name}/${fmt}`, 2)
      }
      if (a.exports.csv && typeof cells !== 'string') {
        const chk = rec.for(a.name, 'csv', 'export', `import ${a.name} -> export csv (active sheet)`)
        const text = new TextDecoder().decode(readFileSync(a.exports.csv))
        chk.ok('utf8_bom', text.startsWith('\uFEFF'), 'UTF-8 with BOM (Excel opens umlauts)', text.startsWith('\uFEFF') ? 'BOM' : 'no BOM', { impact: 2 })
        const first = imp.sheets[0]
        const shown = Object.entries(cells).filter(([k]) => k.startsWith(first + '!')).map(([, v]) => normText(v.s)).filter(Boolean)
        const csvText = normText(text)
        const found = shown.filter((s) => csvText.includes(s.replace(/"/g, '""')) || csvText.includes(s)).length
        chk.share('shown_values', found, shown.length, { impact: 4, min: 0.95, note: 'shown cell texts of the first sheet present in the csv' })
      }
      const printPdf = join(OUT, 'sheets', a.name, 'export.pdf')
      if (existsSync(printPdf) && typeof cells !== 'string') {
        const chk = rec.for(a.name, 'pdf', 'export', `import ${a.name} -> export html (print pages) -> Chrome print to PDF`)
        const first = imp.sheets[0]
        const txt = Object.entries(cells).filter(([k]) => k.startsWith(first + '!')).map(([, v]) => v.s).join(' ')
        pdfChecks(chk, printPdf, txt, 3)
      }
    }
    rec.save()
  })

  it('slides', () => {
    const rec = new Recorder('slides', 'compare')
    for (const a of slides) {
      const imp = JSON.parse(readFileSync(join(OUT, 'slides', a.name, 'import.json'), 'utf8'))
      const ref = loPdf.get(a.source)
      if (a.exports.pptx) {
        const chk = rec.for(a.name, 'pptx', 'export', `import ${a.name} -> export pptx -> open in LibreOffice 24.2 (pdf)`)
        const pdf = loPdf.get(a.exports.pptx)
        if (chk.ok('opens_in_libreoffice', !!pdf && pdfPages(pdf) > 0, 'LibreOffice opens our pptx', pdf ? `${pdfPages(pdf)} pages` : 'conversion failed', { impact: 5 })) {
          const { missing, total } = missingWords([...new Set(normText(imp.text).toLowerCase().split(/\s+/))].join(' '), pdfText(pdf!).toLowerCase())
          chk.share('text_in_libreoffice', total - missing.length, total, { impact: 4, min: 0.9, missing: missing.slice(0, 12) })
          if (ref) comparePdfs(chk, ref, pdf!, `slides/${a.name}/pptx`)
        }
      }
      const ours = join(OUT, 'slides', a.name, 'export.pdf')
      if (existsSync(ours)) {
        const chk = rec.for(a.name, 'pdf', 'export', `import ${a.name} -> export pdf (vector, browser)`)
        pdfChecks(chk, ours, imp.text.replace(/\n[^\n]*$/, ''))
        if (ref) comparePdfs(chk, ref, ours, `slides/${a.name}/pdf`)
      }
      const pngs = existsSync(join(OUT, 'slides', a.name)) ? readdirSync(join(OUT, 'slides', a.name)).filter((f) => f.startsWith('export-png-')).sort() : []
      if (pngs.length && ref) {
        const chk = rec.for(a.name, 'png', 'export', `import ${a.name} -> export png per slide`)
        const visible = imp.slides - imp.hidden.length
        chk.ok('page_count', pngs.length === imp.slides ? true : false, `${imp.slides} images (one per slide)`, `${pngs.length}`, { impact: 2 })
        const refPngs = pngsOf(ref, `slides/${a.name}/ref`, 30)
        // LibreOffice skips hidden slides; map our slide numbers to visible ones.
        const visibleIdx = Array.from({ length: imp.slides }, (_, i) => i + 1).filter((n) => !imp.hidden.includes(n))
        const diffs: number[] = []
        visibleIdx.slice(0, Math.min(refPngs.length, 12)).forEach((n, i) => {
          const p = join(OUT, 'slides', a.name, pngs[n - 1] ?? '')
          if (existsSync(p) && refPngs[i]) diffs.push(pageDiff(refPngs[i], p, join(RENDER, 'slides', a.name, 'pngcmp')))
        })
        void visible
        if (diffs.length) {
          const mean = diffs.reduce((x, y) => x + y, 0) / diffs.length
          const g = grade(mean)
          chk.ok('visual', g === 'pass' ? true : g, "slide images look like LibreOffice's rendering of the original", `mean diff ${(mean * 100).toFixed(1)} % (${diffs.map((d) => (d * 100).toFixed(0)).join('/')})`, { impact: 3 })
        }
      }
    }
    rec.save()
  })
})

function closeNum(lo: string, want: number) {
  let v: number | null = null
  if (/^-?\d+(\.\d+)?(E[+-]?\d+)?$/i.test(lo)) v = Number(lo)
  else if (/^-?\d+(\.\d+)?%$/.test(lo)) v = Number(lo.slice(0, -1)) / 100
  else {
    const d = /^(\d\d)\/(\d\d)\/(\d{4})$/.exec(lo)
    if (d) v = Math.round((Date.UTC(+d[3], +d[1] - 1, +d[2]) - Date.UTC(1899, 11, 30)) / 86400000)
    const iso = /^(\d{4})-(\d\d)-(\d\d)$/.exec(lo)
    if (iso) v = Math.round((Date.UTC(+iso[1], +iso[2] - 1, +iso[3]) - Date.UTC(1899, 11, 30)) / 86400000)
  }
  return v !== null && Math.abs(v - want) <= 1e-6 * Math.max(1, Math.abs(want))
}

afterAll(() => {})
