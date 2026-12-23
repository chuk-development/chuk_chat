import { Check, Plus, X } from 'lucide-react'
import type { CSSProperties } from 'react'

import { IconButton } from '@/components/shell/common'
import { findTemplate } from '@/lib/templates'
import { cn } from '@/lib/utils'

import type { PlaceholderViewProps } from './types'

const COLS = 'ABCDEFGHIJKLM'.split('')
const ROW_COUNT = 30
const COL_W = 100
const ROW_H = 24
const HEAD_W = 44

const eur = new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR', maximumFractionDigits: 0 })
const pct = new Intl.NumberFormat('de-DE', { style: 'percent', minimumFractionDigits: 1, maximumFractionDigits: 1 })

const MONTHS = ['Jan', 'Feb', 'Mär', 'Apr', 'Mai', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dez']
// Revenue sums to 412.300 € (status bar: Mittelwert 34.358 €, Summe 412.300 €).
const REVENUE = [28400, 30200, 31800, 33500, 34500, 35100, 33900, 32600, 36200, 37800, 38900, 39400]
const COSTS = [24100, 25000, 26300, 27400, 28150, 28700, 27900, 26800, 29100, 30200, 31000, 31300]

type Cell = { v: string; num?: boolean; bold?: boolean }

function buildData(): Cell[][] {
  const rows: Cell[][] = [
    [
      { v: 'Monat', bold: true },
      { v: 'Umsatz', bold: true },
      { v: 'Kosten', bold: true },
      { v: 'Gewinn', bold: true },
      { v: 'Marge', bold: true },
    ],
  ]
  MONTHS.forEach((m, i) => {
    const g = REVENUE[i] - COSTS[i]
    rows.push([
      { v: m },
      { v: eur.format(REVENUE[i]), num: true },
      { v: eur.format(COSTS[i]), num: true },
      { v: eur.format(g), num: true },
      { v: pct.format(g / REVENUE[i]), num: true },
    ])
  })
  const r = REVENUE.reduce((a, b) => a + b, 0)
  const c = COSTS.reduce((a, b) => a + b, 0)
  rows.push([
    { v: 'Summe', bold: true },
    { v: eur.format(r), num: true, bold: true },
    { v: eur.format(c), num: true, bold: true },
    { v: eur.format(r - c), num: true, bold: true },
    { v: pct.format((r - c) / r), num: true, bold: true },
  ])
  return rows
}

const BUDGET = buildData()

function dataFor(template: string): Cell[][] {
  if (template === 'sheets-budget') return BUDGET
  const t = findTemplate(template)?.sheet
  if (!t) return []
  const rows: Cell[][] = []
  if (t.title) rows.push([{ v: t.title, bold: true }], [])
  rows.push(t.header.map((v) => ({ v, bold: true })))
  t.rows.forEach((r, i) => rows.push(r.map((v, ci) => ({ v, num: t.numCols?.includes(ci), bold: t.totalRow && i === t.rows.length - 1 }))))
  return rows
}

function FormulaBar({ cell, formula }: { cell: string; formula: string }) {
  return (
    <div className="flex h-9 shrink-0 items-center gap-1 border-b bg-background px-2">
      <div className="flex h-7 w-[88px] items-center rounded-sm border px-2 font-mono text-xs">{cell}</div>
      <div className="mx-1 h-5 w-px bg-border" />
      <IconButton icon={X} label="Abbrechen" size={28} />
      <IconButton icon={Check} label="Eingeben" size={28} />
      <span className="flex w-7 items-center justify-center font-mono text-[13px] text-muted-foreground italic">fx</span>
      <div className="flex h-7 min-w-0 flex-1 items-center rounded-sm border px-2 font-mono text-xs">{formula}</div>
    </div>
  )
}

function SheetTabs({ summary, names }: { summary: string; names: string[] }) {
  return (
    <div className="flex h-8 shrink-0 items-stretch border-t bg-background pr-3 pl-1">
      <div className="flex items-center">
        <IconButton icon={Plus} label="Neues Blatt" size={24} />
      </div>
      <div className="ml-1 flex items-stretch">
        {names.map((t, i) => (
          <button
            key={t}
            type="button"
            className={cn(
              'relative flex items-center px-3 text-xs',
              i === 0 ? '-mt-px border-x bg-background font-medium text-foreground' : 'text-muted-foreground hover:text-foreground',
            )}
          >
            {t}
            {i === 0 && <span className="absolute inset-x-0 bottom-0 h-0.5 bg-type" />}
          </button>
        ))}
      </div>
      <div className="ml-auto flex items-center text-xs text-muted-foreground tabular-nums">
        {summary}
      </div>
    </div>
  )
}

export function SheetsPlaceholder({ template, state, title }: PlaceholderViewProps & { title?: string }) {
  const budget = template === 'sheets-budget'
  const DATA = dataFor(template)
  const SEL = budget ? { col: 2, row: 7 } : { col: 0, row: 1 }
  const cell = budget ? 'C7' : 'A1'
  const formula = budget ? '=SUMME(C2:C6)' : (DATA[0]?.[0]?.v ?? '')
  const zoom = Number(state.zoom ?? 100) / 100
  const showFormula = state.formulaBar !== false
  const showHeads = state.headings !== false
  const grid = state.gridlines !== false
  const summary = budget ? 'Mittelwert: 34.358 € · Anzahl: 12 · Summe: 412.300 €' : ''
  const names = budget ? ['Budget 2027', 'Kosten', 'Diagramme'] : [title && title.length < 18 ? title : 'Tabelle1']
  return (
    <div className="flex min-w-0 flex-1 flex-col bg-canvas" data-editor-placeholder="sheets">
      {showFormula && <FormulaBar cell={cell} formula={formula} />}
      <div className="min-h-0 flex-1 overflow-hidden bg-page">
        <div className={cn('relative', !grid && '[&_[data-cell]]:border-transparent')} style={{ width: HEAD_W + COLS.length * COL_W, zoom } as CSSProperties}>
          {/* Column headers */}
          <div className={cn('flex', !showHeads && 'hidden')} style={{ height: ROW_H }}>
            <div className="border-r border-b bg-muted" style={{ width: HEAD_W }} />
            {COLS.map((c, i) => (
              <div
                key={c}
                className={cn(
                  'flex items-center justify-center border-r border-b bg-muted text-xs text-muted-foreground',
                  i === SEL.col && 'bg-type/12 font-medium text-type',
                )}
                style={{ width: COL_W }}
              >
                {c}
              </div>
            ))}
          </div>
          {Array.from({ length: ROW_COUNT }, (_, r) => {
            const rowNo = r + 1
            const row = DATA[r]
            return (
              <div key={rowNo} className="flex" style={{ height: ROW_H }}>
                <div
                  className={cn(
                    'flex items-center justify-center border-r border-b bg-muted text-xs text-muted-foreground tabular-nums',
                    !showHeads && 'hidden',
                    rowNo === SEL.row && 'bg-type/12 font-medium text-type',
                  )}
                  style={{ width: HEAD_W }}
                >
                  {rowNo}
                </div>
                {COLS.map((c, ci) => {
                  const cell = row?.[ci]
                  return (
                    <div
                      key={c}
                      data-cell=""
                      className={cn(
                        'flex items-center overflow-hidden border-r border-b border-page-border bg-page px-1.5 text-[13px] whitespace-nowrap text-page-foreground',
                        cell?.num && 'justify-end tabular-nums',
                        cell?.bold && 'font-semibold',
                      )}
                      style={{ width: COL_W }}
                    >
                      {cell?.v}
                    </div>
                  )
                })}
              </div>
            )
          })}
          {/* Selection C7: 2px accent border plus fill handle */}
          <div
            className="pointer-events-none absolute border-2 border-type"
            style={{ left: (showHeads ? HEAD_W : 0) + SEL.col * COL_W - 1, top: ROW_H * (showHeads ? SEL.row : SEL.row - 1) - 1, width: COL_W + 1, height: ROW_H + 1 }}
          >
            <span className="absolute -right-1 -bottom-1 size-1.5 border border-page bg-type" />
          </div>
        </div>
      </div>
      <SheetTabs summary={summary} names={names} />
    </div>
  )
}
