// Sheets: import with the real SheetsController (importFile/exportFile of the
// editor API, calculation in-thread) -> feature checks -> values against
// LibreOffice's own calculation -> export xlsx/ods/csv/html -> re-import ->
// round trips.
import { readFileSync } from 'node:fs'
import { basename } from 'node:path'
import * as Y from 'yjs'
import { Awareness } from 'y-protocols/awareness'
import { SheetsController } from '../../../../packages/sheets/src/ui/controller'
import { cellA1 as toA1 } from '../../../../packages/sheets/src/model/a1'
import { ab, type Manifest, normText, Recorder, writeOut } from './record'
import { parseCsvLo } from './sheets-csv'
// @ts-expect-error plain JS helper
import { CSV_ALL, csvSheetName, loConvert } from '../../scripts/lo.mjs'

export const IMPORT_FORMATS = ['xlsx', 'ods', 'csv']
export const EXPORT_FORMATS = ['xlsx', 'ods', 'csv', 'html']

const USER = { id: 'qa', name: 'QA', color: '#000000' }

export async function open(bytes: Uint8Array, format: string) {
  const doc = new Y.Doc()
  const ctl = new SheetsController(doc, new Awareness(doc), USER, false, { worker: false })
  await ctl.importFile(ab(bytes), format)
  await ctl.engine.idle?.()
  return ctl
}

export async function exportAs(ctl: SheetsController, format: string): Promise<Uint8Array> {
  const blob = await ctl.exportFile(format)
  return new Uint8Array(await blob.arrayBuffer())
}

type Raw = number | string | boolean | null
export interface WbSummary {
  sheets: string[]
  hidden: string[]
  cells: Record<string, { t: string; s: string; r: Raw }>
  formulas: string[]
  values: string[]
  computed: string[]
  shownNumbers: string[]
  styles: string[]
  merges: string[]
  frozen: string[]
  sizes: string[]
  hiddenRC: string[]
  cf: string[]
  dv: string[]
  filter: string[]
  charts: string[]
  images: string[]
  notes: string[]
  comments: string[]
  links: string[]
  names: string[]
  protection: string[]
  tabColors: string[]
  spills: string[]
  pivots: string[]
  textStyle: string[]
}

const rawStr = (r: Raw) => (typeof r === 'number' ? String(Math.round(r * 1e9) / 1e9) : JSON.stringify(r))
const id2a1 = (ctl: SheetsController, sid: string, r: { r0: number; c0: number; r1: number; c1: number } | null) => (r ? `${toA1(r.r0, r.c0)}:${toA1(r.r1, r.c1)}` : 'null')

export function summarize(ctl: SheetsController, maxCells = 400000): WbSummary {
  const { wb, engine, ops } = ctl
  const s: WbSummary = {
    sheets: [], hidden: [], cells: {}, formulas: [], values: [], computed: [], shownNumbers: [], styles: [], merges: [], frozen: [], sizes: [], hiddenRC: [], cf: [], dv: [], filter: [],
    charts: [], images: [], notes: [], comments: [], links: [], names: [], protection: [], tabColors: [], spills: [], pivots: [], textStyle: [],
  }
  let budget = maxCells
  for (const sid of wb.sheetIds()) {
    const name = wb.sheetName(sid)
    if (name === '__probe') continue
    s.sheets.push(name)
    const meta = wb.meta(sid)
    if (meta.get('hidden')) s.hidden.push(name)
    const used = ctl.dataExtent(sid)
    if (used) {
      for (let r = 0; r <= used.r1 && budget > 0; r++)
        for (let c = 0; c <= used.c1; c++) {
          const raw = engine.raw(sid, r, c) as Raw
          const t = ops.editText(sid, r, c)
          if ((raw === null || raw === '') && !t) continue
          budget--
          const a1 = `${name}!${toA1(r, c)}`
          const shown = engine.formatted(sid, r, c)
          s.cells[a1] = { t, s: shown, r: raw }
          if (t.startsWith('=')) {
            s.formulas.push(`${a1}${t}`)
            s.computed.push(`${a1}=${rawStr(raw)}`)
          } else s.values.push(`${a1}=${rawStr(raw)}`)
          if (typeof raw === 'number') s.shownNumbers.push(`${a1}=${shown}`)
          const st = wb.getStyle(sid, r, c) as Record<string, any>
          const bits: string[] = []
          if (st.font?.b) bits.push('b')
          if (st.font?.i) bits.push('i')
          if (st.font?.color) bits.push('c' + String(st.font.color).toLowerCase())
          if (st.font?.name) bits.push('f' + st.font.name)
          if (st.font?.sz) bits.push('sz' + st.font.sz)
          if (st.fill) bits.push('bg' + String(st.fill).toLowerCase())
          if (st.align?.h) bits.push('h' + st.align.h)
          if (st.align?.wrap) bits.push('wrap')
          if (st.align?.rot) bits.push('rot' + st.align.rot)
          if (st.border && Object.keys(st.border).length) bits.push('border')
          if (bits.length) s.styles.push(`${a1}:${bits.join(',')}`)
        }
    }
    for (const m of ops.mergedAreas(sid)) s.merges.push(`${name}!${id2a1(ctl, sid, m)}`)
    const fr = meta.get('frozenRows'), fc = meta.get('frozenCols')
    if (fr || fc) s.frozen.push(`${name}:${fr ?? 0}/${fc ?? 0}`)
    for (const [k, v] of wb.colWidths(sid)) void k, s.sizes.push(`${name}:w${Math.round(v as number)}`)
    for (const [, v] of wb.rowHeights(sid)) s.sizes.push(`${name}:h${Math.round(v as number)}`)
    s.sizes.sort()
    const hr = [...wb.hiddenRows(sid).values()].filter(Boolean).length
    const hc = [...wb.hiddenCols(sid).values()].filter(Boolean).length
    if (hr || hc) s.hiddenRC.push(`${name}:rows=${hr},cols=${hc}`)
    for (const rule of wb.cf(sid).values()) s.cf.push(`${name}!${id2a1(ctl, sid, wb.fromIdRange(sid, (rule as any).range))}:${(rule as any).kind}`)
    for (const v of wb.validation(sid).values()) s.dv.push(`${name}!${id2a1(ctl, sid, wb.fromIdRange(sid, (v as any).range))}:${(v as any).kind}${(v as any).items ? '=' + (v as any).items.join('|') : ''}`)
    const f = ops.filterRange(sid)
    if (f) s.filter.push(`${name}!${id2a1(ctl, sid, f)}`)
    for (const c of wb.charts(sid).values()) s.charts.push(`${name}:${(c as any).type}:${(c as any).title ?? ''}`)
    for (const im of wb.images(sid).values()) s.images.push(`${name}:${(im as any).mime}`)
    for (const [k, n] of wb.notes(sid)) void k, s.notes.push(`${name}:${normText((n as any).text).slice(0, 60)}`)
    for (const c of wb.comments(sid).values()) s.comments.push(`${name}:${normText((c as any).text).slice(0, 60)}`)
    for (const [, u] of wb.links(sid)) s.links.push(`${name}:${u}`)
    if (wb.protection(sid).size || meta.get('protected')) s.protection.push(`${name}:${wb.protection(sid).size}`)
    if (meta.get('color')) s.tabColors.push(`${name}:${String(meta.get('color')).toLowerCase()}`)
    for (const sp of engine.spillList?.(sid) ?? []) s.spills.push(`${name}!${toA1(sp.row, sp.col)}:${sp.h}x${sp.w}`)
    for (const p of wb.pivots(sid).values()) void p, s.pivots.push(`${name}:pivot`)
  }
  for (const [n, v] of wb.names) s.names.push(`${n}`)
  for (const k of ['notes', 'comments', 'links', 'charts', 'images', 'names', 'cf', 'dv'] as const) s[k].sort()
  return s
}

// ------------------------------------------------------------------ features

interface Feature { id: string; label: string; value: (s: WbSummary) => unknown; impact: number }
export const FEATURES: Feature[] = [
  { id: 'sheets', label: 'Sheets (names, order)', value: (s) => s.sheets, impact: 4 },
  { id: 'hidden_sheets', label: 'Hidden sheets', value: (s) => s.hidden, impact: 2 },
  { id: 'values', label: 'Cell values (numbers, text, booleans)', value: (s) => s.values, impact: 5 },
  { id: 'formulas', label: 'Formulas (text)', value: (s) => s.formulas, impact: 5 },
  { id: 'computed', label: 'Formula results', value: (s) => s.computed, impact: 5 },
  { id: 'number_formats', label: 'Number formats (shown text: €, %, dates)', value: (s) => s.shownNumbers, impact: 4 },
  { id: 'styles', label: 'Fonts, fill, alignment, borders', value: (s) => s.styles, impact: 3 },
  { id: 'merges', label: 'Merged cells', value: (s) => s.merges, impact: 3 },
  { id: 'frozen', label: 'Frozen panes', value: (s) => s.frozen, impact: 2 },
  { id: 'sizes', label: 'Column widths, row heights', value: (s) => s.sizes, impact: 2 },
  { id: 'hidden_rc', label: 'Hidden rows/columns', value: (s) => s.hiddenRC, impact: 2 },
  { id: 'cf', label: 'Conditional formatting', value: (s) => s.cf, impact: 3 },
  { id: 'dv', label: 'Data validation', value: (s) => s.dv, impact: 3 },
  { id: 'filter', label: 'Autofilter', value: (s) => s.filter, impact: 2 },
  { id: 'charts', label: 'Charts', value: (s) => s.charts, impact: 3 },
  { id: 'images', label: 'Images', value: (s) => s.images, impact: 3 },
  { id: 'notes', label: 'Notes / comments', value: (s) => [...s.notes, ...s.comments], impact: 3 },
  { id: 'links', label: 'Hyperlinks', value: (s) => s.links, impact: 2 },
  { id: 'names', label: 'Named ranges', value: (s) => s.names, impact: 3 },
  { id: 'protection', label: 'Sheet protection', value: (s) => s.protection, impact: 2 },
  { id: 'tab_color', label: 'Tab colour', value: (s) => s.tabColors, impact: 1 },
  { id: 'spill', label: 'Array / spill formulas', value: (s) => s.spills, impact: 3 },
  { id: 'pivot', label: 'Pivot tables', value: (s) => s.pivots, impact: 3 },
]

const NOT_IN: Record<string, string[]> = {
  csv: ['sheets', 'hidden_sheets', 'formulas', 'styles', 'merges', 'frozen', 'sizes', 'hidden_rc', 'cf', 'dv', 'filter', 'charts', 'images', 'notes', 'links', 'names', 'protection', 'tab_color', 'spill', 'pivot'],
  // README: ods keeps values, formulas, merges and names, not styles.
  ods: ['styles', 'frozen', 'cf', 'dv', 'filter', 'charts', 'images', 'notes', 'links', 'protection', 'tab_color', 'hidden_sheets'],
}
export const notIn = (fmt: string, f: string) => (NOT_IN[fmt] ?? []).includes(f)

// Known expectations of the generated sources.
type Exp = (s: WbSummary) => [boolean | 'partial', unknown, unknown]
const cell = (s: WbSummary, a: string) => s.cells[a]
const num = (s: WbSummary, a: string, want: number, tol = 1e-6): ReturnType<Exp> => {
  const c = cell(s, a)
  return [typeof c?.r === 'number' && Math.abs(c.r - want) <= tol * Math.max(1, Math.abs(want)), `${a}=${want}`, c ? `${c.r} (${c.s})` : 'empty']
}
const all = (...rs: ReturnType<Exp>[]): ReturnType<Exp> => {
  const ok = rs.filter((r) => r[0] === true).length
  return [ok === rs.length ? true : ok ? 'partial' : false, rs.map((r) => r[1]), rs.filter((r) => r[0] !== true).map((r) => `${r[1]} got ${r[2]}`).join('; ') || 'all ok']
}
const shown = (s: WbSummary, a: string, want: string | RegExp): ReturnType<Exp> => {
  const c = cell(s, a)
  const ok = !!c && (typeof want === 'string' ? normText(c.s) === normText(want) : want.test(c.s))
  return [ok, `${a} shows ${want}`, c ? c.s : 'empty']
}
const list = (xs: string[], want: string[]): ReturnType<Exp> => {
  const f = want.filter((w) => xs.some((x) => x.includes(w)))
  return [f.length === want.length ? true : f.length ? 'partial' : false, want, xs]
}

const EXPECT: Record<string, Record<string, Exp>> = {
  'xlsx_rich.xlsx': {
    sheets: (s) => [JSON.stringify(s.sheets) === JSON.stringify(['Umsatz', 'Kosten', 'Bilder', 'Versteckt', 'Geschützt']), ['Umsatz', 'Kosten', 'Bilder', 'Versteckt', 'Geschützt'], s.sheets],
    hidden_sheets: (s) => [s.hidden.includes('Versteckt'), ['Versteckt'], s.hidden],
    computed: (s) => all(num(s, 'Umsatz!B14', 412300), num(s, 'Umsatz!D14', 412300 - 282200), num(s, 'Umsatz!B15', 412300 / 12), num(s, 'Kosten!B8', 19150.49), num(s, 'Kosten!B9', 19150.49 / 412300), num(s, 'Kosten!B10', 412300), num(s, 'Kosten!B11', 3500), num(s, 'Kosten!B18', 450.5), num(s, 'Kosten!B19', 536.1), num(s, 'Kosten!B20', 5), num(s, 'Kosten!B16', 46380)),
    text_formulas: (s) => all([cell(s, 'Kosten!B12')?.r === 'teuer', 'Kosten!B12=teuer', cell(s, 'Kosten!B12')?.r], [cell(s, 'Kosten!B14')?.r === 'Miete & Strom', 'Kosten!B14=Miete & Strom', cell(s, 'Kosten!B14')?.r], [cell(s, 'Umsatz!B16')?.r === 'März', 'INDEX/MATCH = März', cell(s, 'Umsatz!B16')?.r], [cell(s, 'Kosten!B17')?.r === true, 'Kosten!B17=TRUE', cell(s, 'Kosten!B17')?.r]),
    errors: (s) => [String(cell(s, 'Kosten!B13')?.r).includes('DIV'), 'Kosten!B13 = #DIV/0!', cell(s, 'Kosten!B13')?.s],
    number_formats: (s) => all(shown(s, 'Umsatz!B2', /^34\.500,00\s?€$/), shown(s, 'Umsatz!E2', /^39,1\s?%$/), shown(s, 'Umsatz!H2', '15.01.2027'), shown(s, 'Kosten!B9', /^4,64\s?%$/), shown(s, 'Kosten!B21', /^12,5\s?%$/), shown(s, 'Kosten!B16', '24.12.2026')),
    styles: (s) => list(s.styles, ['Umsatz!A1:b', 'bg#1f3864', 'Kosten!A1:b', 'c#c00000', 'fArial', 'sz14', 'hcenter', 'wrap', 'rot45', 'border', 'bg#fff2cc']),
    merges: (s) => [s.merges.includes('Kosten!A1:C1'), ['Kosten!A1:C1'], s.merges],
    frozen: (s) => [s.frozen.includes('Umsatz:1/1'), 'Umsatz frozen 1/1', s.frozen],
    hidden_rc: (s) => [s.hiddenRC.includes('Umsatz:rows=1,cols=1'), 'Umsatz: 1 hidden row, 1 hidden column', s.hiddenRC],
    cf: (s) => list(s.cf, ['E2:E13:scale', 'B2:B13:cellIs', 'C2:C13:dataBar', 'D2:D13', 'A2:A13']),
    dv: (s) => list(s.dv, ['F2:F13:list=Hoch|Mittel|Niedrig', 'G2:G13:whole', 'H2:H13:date', 'A20:A25:text', 'B20:B25:custom']),
    filter: (s) => [s.filter.includes('Umsatz!A1:E13'), 'Umsatz!A1:E13', s.filter],
    images: (s) => [s.images.some((i) => i.startsWith('Bilder:')), 'one picture on Bilder', s.images],
    notes: (s) => list([...s.notes, ...s.comments], ['Januar ist geschätzt.', 'Summe aller Monate.']),
    links: (s) => list(s.links, ['https://example.org/umsatz', 'mailto:info@example.org', 'Kosten!A1']),
    names: (s) => list(s.names, ['UmsatzWerte', 'Steuersatz']),
    protection: (s) => [s.protection.some((p) => p.startsWith('Geschützt')), 'Geschützt protected, A2 unlocked', s.protection],
    tab_color: (s) => [s.tabColors.includes('Umsatz:#16a34a'), 'Umsatz:#16a34a', s.tabColors],
  },
  'xlsx_charts.xlsx': {
    charts: (s) => {
      const want = ['column:Säulen', 'bar:Balken', 'Gestapelt', 'line:Linie', 'Fläche', 'pie:Kreis', 'Ring', 'scatter:Punkte', 'Netz', 'Blasen']
      return list(s.charts, want)
    },
  },
  'xlsx_arrays.xlsx': {
    spill: (s) => all(num(s, 'Arrays!E2', 627), [cell(s, 'Arrays!G2')?.r === 'Ben' && cell(s, 'Arrays!G4')?.r === 'Dora', 'FILTER -> Ben, Cem, Dora', [cell(s, 'Arrays!G2')?.r, cell(s, 'Arrays!G3')?.r, cell(s, 'Arrays!G4')?.r]], num(s, 'Arrays!H2', 3), num(s, 'Arrays!H6', 20), [cell(s, 'Arrays!I4')?.r === 'C', 'UNIQUE -> A,B,C', [cell(s, 'Arrays!I2')?.r, cell(s, 'Arrays!I3')?.r, cell(s, 'Arrays!I4')?.r]], num(s, 'Arrays!J5', 4), num(s, 'Arrays!K2', 12)),
  },
  'xlsx_big.xlsx': {
    computed: (s) => all(num(s, 'Breit!A51', 1274049), num(s, 'Lang!C20002', 1427142.8, 1e-9), num(s, 'Lang!E20002', 2854285.6, 1e-9)),
    size: (s) => [Object.keys(s.cells).filter((k) => k.startsWith('Lang!')).length >= 100000 && Object.keys(s.cells).filter((k) => k.startsWith('Breit!')).length >= 15000, '100 005 cells on Lang, 15 300 on Breit', `${Object.keys(s.cells).filter((k) => k.startsWith('Lang!')).length} / ${Object.keys(s.cells).filter((k) => k.startsWith('Breit!')).length}`],
  },
  'lo_calc.xlsx': {
    computed: (s) => all(num(s, 'Daten!C12', 7000), num(s, 'Daten!E12', 7000), num(s, 'Daten!B13', 84), num(s, 'Daten!C13', 2400), num(s, 'Daten!D13', 875), num(s, 'Daten!E3', 1200 / 7000)),
    merges: (s) => [s.merges.includes('Daten!A1:E1'), 'Daten!A1:E1', s.merges],
    names: (s) => list(s.names, ['Werte']),
    hidden_sheets: (s) => [s.hidden.includes('Verborgen'), 'Verborgen hidden', s.hidden],
    notes: (s) => list([...s.notes, ...s.comments], ['Summe aus LibreOffice.']),
    number_formats: (s) => all(shown(s, 'Daten!C3', /^1\.200,00\s?€$/), shown(s, 'Daten!D3', '15.01.2027'), shown(s, 'Daten!E3', /^17,1\s?%$/)),
  },
}
EXPECT['lo_calc.ods'] = EXPECT['lo_calc.xlsx']
EXPECT['xlsx_rich_nonotes.xlsx'] = Object.fromEntries(Object.entries(EXPECT['xlsx_rich.xlsx']).filter(([k]) => k !== 'notes'))
EXPECT['lo_resaved_rich.xlsx'] = EXPECT['xlsx_rich.xlsx']
EXPECT['lo_from_xlsx_rich.ods'] = EXPECT['xlsx_rich.xlsx']
EXPECT['public_xlookup.xlsx'] = {}

const CSV_EXPECT: Exp = (s) => {
  const first = s.sheets[0]
  return all(
    [cell(s, `${first}!A2`)?.r === 'Äpfel', `${first}!A2=Äpfel (encoding)`, cell(s, `${first}!A2`)?.r],
    num(s, `${first}!B2`, 1234.56),
    num(s, `${first}!B4`, -0.75),
    [cell(s, `${first}!E2`)?.r === 'süß; "rot"', 'E2 = süß; "rot" (quotes, separator inside)', cell(s, `${first}!E2`)?.r],
    [String(cell(s, `${first}!E3`)?.r).replace(/\r/g, '') === 'Zeile1\nZeile2', 'E3 = two lines', cell(s, `${first}!E3`)?.r],
    [typeof cell(s, `${first}!D2`)?.r === 'number' && /24\.12\.2026/.test(cell(s, `${first}!D2`)?.s ?? ''), 'D2 = date 24.12.2026', cell(s, `${first}!D2`)?.s],
  )
}

export function expectations(name: string, format: string): Record<string, Exp> {
  if (format === 'csv' && name !== 'big_semicolon.csv') return { values: CSV_EXPECT }
  if (name === 'big_semicolon.csv') return { size: (s) => [Object.keys(s.cells).length === 3001 * 60, 3001 * 60, Object.keys(s.cells).length] }
  return EXPECT[name] ?? {}
}

// ------------------------------------------------------------------ LibreOffice reference values

/** Parse one LibreOffice csv cell (raw, en-US) into a comparable value. */
function loValue(v: string): Raw | undefined {
  if (v === '') return null
  if (/^(Err:\d+|#NAME\?|#N\/A)$/.test(v)) return undefined // LibreOffice 24.2 cannot (newer functions)
  if (v === 'TRUE') return true
  if (v === 'FALSE') return false
  if (/^-?\d+(\.\d+)?(E[+-]?\d+)?$/i.test(v)) return Number(v)
  const pct = /^(-?\d+(\.\d+)?)%$/.exec(v)
  if (pct) return Number(pct[1]) / 100
  const d = /^(\d\d)\/(\d\d)\/(\d{4})$/.exec(v)
  if (d) return Math.round((Date.UTC(+d[3], +d[1] - 1, +d[2]) - Date.UTC(1899, 11, 30)) / 86400000)
  const iso = /^(\d{4})-(\d\d)-(\d\d)$/.exec(v)
  if (iso) return Math.round((Date.UTC(+iso[1], +iso[2] - 1, +iso[3]) - Date.UTC(1899, 11, 30)) / 86400000)
  return v
}

/** Compare our values with LibreOffice's calculation of the same file. */
export function compareWithLo(s: WbSummary, csvFiles: string[], sheetsFilter?: string[]) {
  let total = 0, same = 0, skipped = 0
  const diffs: string[] = []
  for (const f of csvFiles) {
    const sheet = csvSheetName(f) ?? s.sheets[0]
    if (sheetsFilter && !sheetsFilter.includes(sheet)) continue
    const grid = parseCsvLo(readFileSync(f, 'utf8'))
    grid.forEach((line, r) =>
      line.forEach((v, c) => {
        const want = loValue(v)
        if (want === undefined) return void skipped++
        const ours = s.cells[`${sheet}!${toA1(r, c)}`]?.r ?? null
        if (want === null && (ours === null || ours === '')) return
        total++
        // Number-like text (TEXT(), concatenations) differs only by locale: LibreOffice runs en-US here, we German.
        const swap = (x: string) => x.replace(/[.,]/g, (ch) => (ch === '.' ? ',' : '.'))
        const ok =
          typeof want === 'number' && typeof ours === 'number' ? Math.abs(want - ours) <= 1e-6 * Math.max(1, Math.abs(want)) || Math.abs(want - ours) < 1e-9 : normText(String(want)) === normText(String(ours ?? '')) || (/^[\d.,\s-]+$/.test(String(want)) && swap(String(want)) === String(ours ?? ''))
        if (ok) same++
        else if (diffs.length < 12) diffs.push(`${sheet}!${toA1(r, c)}: LO ${JSON.stringify(v)} ours ${JSON.stringify(ours)}`)
      }),
    )
  }
  return { total, same, skipped, diffs }
}

// ------------------------------------------------------------------ comparison

export function sameValue(a: unknown, b: unknown) {
  if (JSON.stringify(a) === JSON.stringify(b)) return { status: 'pass' as const }
  if (Array.isArray(a) && Array.isArray(b)) {
    const bag = new Map<string, number>()
    for (const x of b) bag.set(String(x), (bag.get(String(x)) ?? 0) + 1)
    const lost: string[] = []
    for (const x of a) {
      const n = bag.get(String(x)) ?? 0
      if (n) bag.set(String(x), n - 1)
      else lost.push(String(x))
    }
    const added = [...bag.entries()].filter(([, n]) => n > 0).map(([k]) => k)
    if (!lost.length && !added.length) return { status: 'pass' as const }
    const kept = a.length - lost.length
    return { status: kept === 0 && a.length ? ('fail' as const) : ('partial' as const), lost: lost.slice(0, 10), lostCount: lost.length, added: added.slice(0, 10), addedCount: added.length, of: a.length }
  }
  return { status: 'fail' as const, lost: a, added: b }
}

export function isEmpty(v: unknown) {
  return Array.isArray(v) ? v.length === 0 : !v
}

// ------------------------------------------------------------------ runner

export interface SheetsArtifact { name: string; format: string; source: string; exports: Record<string, string> }

export async function runSheetsFile(m: Manifest, rec: Recorder, artifacts: SheetsArtifact[], loCsv: Map<string, string[]>) {
  const name = m.name
  const bytes = new Uint8Array(readFileSync(m.file))
  const imp = rec.for(name, m.format, 'import', `import ${name} (${m.format})`)
  let ctl: SheetsController
  const t0 = Date.now()
  try {
    ctl = await open(bytes, m.format)
  } catch (e) {
    imp.fail('open', String((e as Error).message ?? e), { impact: 5, expected: 'file opens' })
    return
  }
  imp.ok('open', true, 'opens', `${Date.now() - t0} ms`)
  const s0 = summarize(ctl)
  writeOut(`sheets/${name}/import.json`, JSON.stringify({ ...s0, cells: Object.keys(s0.cells).length > 3000 ? `${Object.keys(s0.cells).length} cells` : s0.cells }, null, 1))

  // Values and formula results against LibreOffice's calculation of the original.
  const lo = loCsv.get(m.file)
  if (lo?.length && m.format !== 'csv') {
    // lo_calc: LibreOffice writes the DataPilot without cached cells (it fills them on load); the file itself has none.
    const c = compareWithLo(s0, lo, name.startsWith('lo_calc') ? s0.sheets.filter((x) => x !== 'Pivot') : undefined)
    imp.share('values_vs_libreoffice', c.same, c.total, { impact: 5, min: 0.97, missing: c.diffs, note: `cell values and formula results equal to LibreOffice 24.2 (${c.skipped} cells LibreOffice cannot calculate skipped)` })
  }
  for (const [fid, ex] of Object.entries(expectations(name, m.format))) {
    try {
      const [ok, expd, act] = ex(s0)
      imp.ok(fid, ok, expd, act, { impact: FEATURES.find((f) => f.id === fid)?.impact ?? 4 })
    } catch (e) {
      imp.fail(fid, 'check crashed: ' + String(e))
    }
  }

  const art: SheetsArtifact = { name, format: m.format, source: m.file, exports: {} }
  const reimported: Record<string, WbSummary> = {}
  for (const fmt of EXPORT_FORMATS) {
    const exp = rec.for(name, fmt, 'export', `import ${name} -> export ${fmt}` + (IMPORT_FORMATS.includes(fmt) ? ' -> import' : ''))
    let out: Uint8Array
    try {
      out = await exportAs(ctl, fmt)
    } catch (e) {
      exp.fail('write', String((e as Error).message ?? e), { impact: 5, expected: `${fmt} written` })
      continue
    }
    art.exports[fmt] = writeOut(`sheets/${name}/export.${fmt}`, out)
    exp.ok('write', out.length > 0, 'non-empty', `${out.length} bytes`)
    if (!IMPORT_FORMATS.includes(fmt)) continue
    let c1: SheetsController
    try {
      c1 = await open(out, fmt)
    } catch (e) {
      exp.fail('open', `our own ${fmt} does not open: ${String((e as Error).message ?? e)}`, { impact: 5 })
      continue
    }
    const s1 = summarize(c1)
    writeOut(`sheets/${name}/export.${fmt}.import.json`, JSON.stringify({ ...s1, cells: Object.keys(s1.cells).length > 3000 ? `${Object.keys(s1.cells).length} cells` : s1.cells }, null, 1))
    reimported[fmt] = s1
    const firstSheet = s0.sheets[0]
    for (const f of FEATURES) {
      if (notIn(fmt, f.id)) continue
      let v0 = f.value(s0) as unknown
      let v1 = f.value(s1) as unknown
      if (fmt === 'csv') {
        // csv holds the shown values of the active (first visible) sheet only.
        const only = (xs: unknown) => (xs as string[]).filter((x) => x.startsWith(firstSheet + '!')).map((x) => x.replace(/^[^!]+!/, ''))
        // csv holds shown (rounded) values; a non-csv source loses precision by design (shown_values in compare.test.ts checks the text).
        if (f.id === 'values' && m.format !== 'csv') continue
        if (f.id === 'computed' || f.id === 'values') {
          const merged = (s: WbSummary) => only([...s.values, ...s.computed]).sort()
          if (f.id === 'computed') continue
          v0 = merged(s0)
          v1 = (s1.values as string[]).map((x) => x.replace(/^[^!]+!/, '')).concat((s1.computed as string[]).map((x) => x.replace(/^[^!]+!/, ''))).sort()
        } else if (f.id === 'number_formats') {
          v0 = only(v0)
          v1 = (v1 as string[]).map((x) => x.replace(/^[^!]+!/, ''))
        }
      }
      if (isEmpty(v0)) continue
      const r = sameValue(v0, v1)
      exp.ok(f.id, r.status === 'pass' ? true : r.status, Array.isArray(v0) ? `${(v0 as unknown[]).length} items` : v0, r.status === 'pass' ? 'same' : r, { impact: f.impact })
    }
  }

  // Round trip in the source format, twice.
  if (['xlsx', 'ods', 'csv'].includes(m.format) && !/big/.test(name)) {
    const fmt = m.format
    const rt = rec.for(name, fmt, 'roundtrip', `import ${name} -> export ${fmt} -> import -> export ${fmt} -> import`)
    try {
      const c1 = await open(await exportAs(ctl, fmt), fmt)
      const s1 = summarize(c1)
      const out2 = await exportAs(c1, fmt)
      writeOut(`sheets/${name}/roundtrip2.${fmt}`, out2)
      const s2 = summarize(await open(out2, fmt))
      for (const f of FEATURES) {
        if (notIn(fmt, f.id)) continue
        const v0 = f.value(s0)
        if (isEmpty(v0)) continue
        const stable = sameValue(f.value(s1), f.value(s2)).status === 'pass'
        const kept = sameValue(v0, f.value(s2))
        rt.ok(f.id, stable && kept.status === 'pass' ? true : stable ? 'partial' : false, Array.isArray(v0) ? `${(v0 as unknown[]).length} items, unchanged` : v0, stable ? (kept.status === 'pass' ? 'same' : { stableButLost: kept }) : { round1vs2: sameValue(f.value(s1), f.value(s2)) }, {
          impact: f.impact,
          note: stable ? (kept.status === 'pass' ? undefined : 'stable after round 1, but lossy') : 'changes again in round 2',
        })
      }
    } catch (e) {
      rt.fail('roundtrip', String((e as Error).message ?? e), { impact: 4 })
    }
  }
  artifacts.push(art)
}

export async function loReference(files: string[]): Promise<Map<string, string[]>> {
  return loConvert(files, CSV_ALL)
}

export { basename }

/**
 * The import has a wall-time budget (security/limits.ts). On a loaded build
 * machine the first import also pays for compiling ExcelJS/SheetJS, which
 * alone can exceed it; load the modules once before the timed imports.
 */
export async function warmUp() {
  const { manifest } = await import('./record')
  for (const fmt of ['xlsx', 'ods', 'csv']) {
    const m = manifest('sheets').find((x) => x.format === fmt && x.bytes < 30000)
    if (!m) continue
    for (let i = 0; i < 2; i++) {
      try {
        await open(new Uint8Array(readFileSync(m.file)), fmt)
        break
      } catch {
        /* first try may hit the budget while modules compile */
      }
    }
  }
}
