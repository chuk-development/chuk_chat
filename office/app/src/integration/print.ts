/*
 * Print (Strg+P) through the export path, so the paper looks like the export:
 *   Docs    PDF of the pages (Typst), printed from a hidden frame
 *   Slides  PDF, one slide per page
 *   Sheets  the package's print pages (exportFile('html'): print area, print
 *           titles, orientation, margins, gridlines and headings of the
 *           sheet's print setup); an older package without them: the used
 *           range as a table from the CSV export
 * A browser that cannot print a PDF from a frame (some WebViews) gets the
 * file as a download instead.
 */
import type { AppEditorApi, AppId } from './types'

export interface PrintJob {
  app: AppId
  format: 'pdf' | 'html'
  blob: Blob
  title: string
}

declare global {
  interface Window {
    /** dev and e2e builds: receives the print job instead of the print dialog. */
    __chukOfficePrint?: (job: PrintJob) => void
  }
}

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')

/** CSV (";" separated, "" quoting, BOM) -> rows. */
export function parseCsv(text: string, sep = ';'): string[][] {
  const s = text.replace(/^\uFEFF/, '')
  const rows: string[][] = []
  let row: string[] = []
  let cell = ''
  let q = false
  for (let i = 0; i < s.length; i++) {
    const ch = s[i]
    if (q) {
      if (ch === '"' && s[i + 1] === '"') {
        cell += '"'
        i++
      } else if (ch === '"') q = false
      else cell += ch
    } else if (ch === '"') q = true
    else if (ch === sep) {
      row.push(cell)
      cell = ''
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && s[i + 1] === '\n') i++
      row.push(cell)
      rows.push(row)
      row = []
      cell = ''
    } else cell += ch
  }
  if (cell || row.length) {
    row.push(cell)
    rows.push(row)
  }
  return rows
}

/** Trim empty trailing rows and columns (the print area). */
export function printArea(rows: string[][]): string[][] {
  let lastRow = rows.length - 1
  while (lastRow >= 0 && rows[lastRow].every((c) => c === '')) lastRow--
  const r = rows.slice(0, lastRow + 1)
  let lastCol = -1
  for (const row of r) for (let c = row.length - 1; c > lastCol; c--) if (row[c] !== '') lastCol = c
  return r.map((row) => row.slice(0, lastCol + 1).concat(Array(Math.max(0, lastCol + 1 - row.length)).fill('')))
}

const NUMERIC = /^[-+]?[\d.,\s]+(?:\s?[€%$])?$/

/** A printable HTML page of a table (A4 landscape, header row repeats). */
export function tableHtml(title: string, rows: string[][]): string {
  const [head, ...body] = rows.length ? rows : [[]]
  const cell = (v: string, tag: 'td' | 'th') => `<${tag}${NUMERIC.test(v.trim()) && v.trim() ? ' class="n"' : ''}>${esc(v)}</${tag}>`
  return `<!doctype html><html lang="de"><head><meta charset="utf-8"><title>${esc(title)}</title><style>
@page { size: A4 landscape; margin: 12mm; }
body { font: 10pt/1.35 "Geist Variable", system-ui, sans-serif; color: #09090b; margin: 0; }
h1 { font-size: 12pt; font-weight: 600; margin: 0 0 6mm; }
table { border-collapse: collapse; width: auto; }
th, td { border: 0.5pt solid #a1a1aa; padding: 1.2mm 2mm; text-align: left; vertical-align: top; white-space: nowrap; }
th { background: #f4f4f5; font-weight: 600; }
td.n, th.n { text-align: right; font-variant-numeric: tabular-nums; }
thead { display: table-header-group; }
tr { break-inside: avoid; }
</style></head><body><h1>${esc(title)}</h1><table><thead><tr>${head.map((v) => cell(v, 'th')).join('')}</tr></thead><tbody>${body.map((r) => `<tr>${r.map((v) => cell(v, 'td')).join('')}</tr>`).join('')}</tbody></table></body></html>`
}

/** Build the print job of the open document (no dialog yet). */
export async function buildPrintJob(api: AppEditorApi, app: AppId, title: string): Promise<PrintJob> {
  if (app !== 'sheets' || api.exportFormats.includes('pdf')) return { app, format: 'pdf', blob: await api.exportFile('pdf'), title }
  if (api.exportFormats.includes('html')) return { app, format: 'html', blob: await api.exportFile('html'), title }
  const csv = await (await api.exportFile('csv')).text()
  return { app, format: 'html', blob: new Blob([tableHtml(title, printArea(parseCsv(csv)))], { type: 'text/html' }), title }
}

function download(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = name
  document.body.appendChild(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 2000)
}

/** True when the e2e/dev hook takes print jobs instead of the dialog. */
export function printCaptured(): boolean {
  return (import.meta.env.DEV || import.meta.env.MODE === 'e2e') && !!window.__chukOfficePrint
}

/** Open the print dialog for a job (hidden frame). Returns "printed" or "downloaded". */
export function runPrintJob(job: PrintJob): Promise<'printed' | 'downloaded' | 'captured'> {
  if ((import.meta.env.DEV || import.meta.env.MODE === 'e2e') && window.__chukOfficePrint) {
    window.__chukOfficePrint(job)
    return Promise.resolve('captured')
  }
  return new Promise((resolve) => {
    const url = URL.createObjectURL(job.blob)
    const frame = document.createElement('iframe')
    frame.setAttribute('aria-hidden', 'true')
    frame.style.cssText = 'position:fixed;right:0;bottom:0;width:1px;height:1px;border:0;opacity:0'
    const cleanup = () =>
      setTimeout(() => {
        frame.remove()
        URL.revokeObjectURL(url)
      }, 60_000)
    frame.onload = () => {
      try {
        frame.contentWindow?.focus()
        frame.contentWindow?.print()
        resolve('printed')
      } catch {
        download(job.blob, `${job.title}.${job.format === 'pdf' ? 'pdf' : 'html'}`)
        resolve('downloaded')
      }
      cleanup()
    }
    frame.src = url
    document.body.appendChild(frame)
  })
}
