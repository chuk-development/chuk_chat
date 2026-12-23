/*
 * Adapter for @office/sheets: the real canvas grid with IronCalc (WASM,
 * loaded here on first open), its commands mapped to the shell's ids.
 * Comments: shell threads in the Y.Doc anchored to "Blatt!B3" (the package
 * has no comment model yet).
 */
import { initEngine, NUMBER_FORMATS, SheetsEditor as Real, type EditorApi as PkgApi } from '@office/sheets'
import * as SheetsPkg from '@office/sheets'
import { useCallback, useEffect, useRef, useState } from 'react'
import { toast } from 'sonner'
import { t, trLabel } from '@/lib/i18n'
import type * as Y from 'yjs'

import { askText } from '@/components/shell/Ask'

import { execClipboard, FOLGT, fontName, num, wrapApi, type Args, type HandlerCtx } from './adapter'
import { editorComments, mergedComments, shellComments, type CommentsApi, type PkgThread } from './comments'
import { followDom } from './follow'
import type { AppEditorApi, AppEditorProps } from './types'

const FORMAT_NAME: Record<string, string> = Object.fromEntries(Object.entries(NUMBER_FORMATS).map(([k, v]) => [v, k]))
const FORMAT_IN: Record<string, string> = { accounting: 'currency' }

/**
 * Comments: the package's own model when it has one (same shape and
 * commands as @office/docs: export listComments + state.comments), plus
 * the older shell threads (map "officeComments"); else shell threads only.
 */
function commentsFor(doc: Y.Doc, pkg: PkgApi, onFocus: (anchor: string) => void): CommentsApi {
  const legacy = shellComments(doc, onFocus)
  const list = (SheetsPkg as unknown as Record<string, unknown>).listComments as ((d: Y.Doc) => PkgThread[]) | undefined
  if (typeof list !== 'function' || !Array.isArray(pkg.getState().comments)) return legacy
  const own = editorComments({
    list: () => list(doc),
    subscribe: (cb) => pkg.subscribe(cb),
    run: (c, a) => pkg.run(c, a),
    activeId: () => (pkg.getState().activeComment as string | null | undefined) ?? null,
  })
  return mergedComments(own, legacy)
}

export function commands() {
  const r = (name: string, map?: (a: Args, c: HandlerCtx) => Args) => (a: Args, c: HandlerCtx) => c.run(name, map ? map(a, c) : undefined)
  const fontStep = (d: number) => (_a: Args, c: HandlerCtx) => c.run('fontSize', { size: Math.max(1, (num(c.pkgState().fontSize, 11) ?? 11) + d) })
  const chart = (type: string) => (_a: Args, c: HandlerCtx) => c.run('insertChart', { type })
  const what = (ins: boolean) => (a: Args, c: HandlerCtx) => {
    const w = String(a.what ?? 'row')
    if (w === 'sheet') return c.run(ins ? 'addSheet' : 'deleteSheet')
    if (w === 'column') return c.run(ins ? 'insertColsLeft' : 'deleteCols')
    if (w === 'cells' && !ins) return c.run('clear', { what: 'all' })
    c.run(ins ? 'insertRowsAbove' : 'deleteRows')
  }
  return {
    'edit.undo': r('undo'),
    'edit.redo': r('redo'),
    'clipboard.cut': (_a: Args, c: HandlerCtx) => {
      c.run('cut')
      execClipboard('cut')
    },
    'clipboard.copy': (_a: Args, c: HandlerCtx) => {
      c.run('copy')
      execClipboard('copy')
    },
    'clipboard.paste': r('paste'),
    'format.painter': FOLGT,
    'edit.find': r('find'),
    'edit.findNext': r('find'),
    'edit.replace': r('replace'),
    'edit.select': r('selectAll'),
    'edit.selectAll': r('selectAll'),
    'format.bold': r('bold'),
    'format.italic': r('italic'),
    'format.underline': r('underline'),
    'format.strike': r('strike'),
    'format.fontFamily': r('fontFamily', (a) => ({ name: a.value })),
    'format.fontSize': r('fontSize', (a) => ({ size: a.value })),
    'format.fontGrow': fontStep(1),
    'format.fontShrink': fontStep(-1),
    'format.color': r('fontColor', (a) => ({ color: a.value ?? null })),
    'format.clear': r('clearFormats'),
    'insert.link': FOLGT,
    'insert.comment': () => {},
    'insert.image': FOLGT,
    'insert.table': FOLGT,
    'insert.shape': FOLGT,
    'insert.symbol': FOLGT,
    'review.spelling': FOLGT,
    'review.prevComment': () => {},
    'review.nextComment': () => {},
    'view.zoom': FOLGT,
    'view.mode': (a: Args) => {
      if (a.value !== 'normal') toast(t('adapter.pageLayoutSoon'))
    },
    'view.followUser': () => {},
    'cell.borders': r('borders', (a) => ({ kind: a.value ?? 'all' })),
    'cell.fill': r('fillColor', (a) => ({ color: a.value ?? null })),
    'cell.align': r('align', (a) => ({ h: a.value })),
    'cell.valign': r('valign', (a) => ({ v: a.value })),
    'cell.wrap': r('wrap'),
    'cell.merge': r('toggleMerge'),
    'number.format': r('numberFormat', (a) => ({ format: FORMAT_IN[String(a.value)] ?? a.value })),
    'number.currency': r('formatCurrency'),
    'number.percent': r('formatPercent'),
    'number.decimalsDecrease': r('decreaseDecimals'),
    'number.decimalsIncrease': r('increaseDecimals'),
    'style.conditional': r('conditionalFormat', (a) => (a.rule ? { rule: a.rule } : {})),
    'style.asTable': FOLGT,
    'style.cell': FOLGT,
    'cells.insert': what(true),
    'cells.delete': what(false),
    'cells.format': FOLGT,
    'row.insert': r('insertRowsAbove'),
    'column.insert': r('insertColsLeft'),
    'row.delete': r('deleteRows'),
    'column.delete': r('deleteCols'),
    'edit.autoSum': r('autoSum'),
    'edit.sortFilter': r('toggleFilter'),
    'edit.clear': r('clear', () => ({ what: 'all' })),
    'insert.pivot': FOLGT,
    'insert.chart': r('insertChart', (a) => ({ type: a.type === 'area' ? 'line' : (a.type ?? 'column') })),
    'insert.chartColumn': chart('column'),
    'insert.chartLine': chart('line'),
    'insert.chartPie': chart('pie'),
    'insert.sparkline': FOLGT,
    'insert.function': FOLGT,
    'formula.financial': FOLGT,
    'formula.logical': FOLGT,
    'formula.text': FOLGT,
    'formula.dateTime': FOLGT,
    'formula.lookup': FOLGT,
    'formula.math': FOLGT,
    'formula.nameManager': FOLGT,
    'formula.defineName': async (_a: Args, c: HandlerCtx) => {
      const name = await askText({ title: trLabel('Namen definieren'), label: t('home.colName'), description: t('adapter.forRange', { r: String(c.pkgState().selection ?? '') }) })
      if (name) c.run('defineName', { name })
    },
    'formula.tracePrecedents': FOLGT,
    'formula.traceDependents': FOLGT,
    'formula.showFormulas': FOLGT,
    'formula.calculateNow': () => void toast(t('adapter.calculated'), { description: t('adapter.calculatedText') }),
    'data.get': FOLGT,
    'data.refreshAll': FOLGT,
    'data.sortAsc': r('sortAsc'),
    'data.sortDesc': r('sortDesc'),
    'data.sort': r('sortAsc'),
    'data.filter': r('toggleFilter'),
    'data.textToColumns': FOLGT,
    'data.removeDuplicates': FOLGT,
    'data.validation': async (_a: Args, c: HandlerCtx) => {
      const items = await askText({ title: trLabel('Datenüberprüfung'), label: t('adapter.allowed'), placeholder: t('adapter.allowedPlaceholder'), description: t('adapter.allowedText') })
      if (items) c.run('dataValidation', { kind: 'list', items: items.split(';').map((s) => s.trim()).filter(Boolean) })
    },
    'data.group': FOLGT,
    'page.margins': FOLGT,
    'page.orientation': FOLGT,
    'page.size': FOLGT,
    'page.printArea': FOLGT,
    'page.printTitles': FOLGT,
    'page.gridlines': FOLGT,
    'page.headings': FOLGT,
    'review.protectSheet': FOLGT,
    'review.protectWorkbook': FOLGT,
    'view.gridlines': FOLGT,
    'view.formulaBar': FOLGT,
    'view.headings': FOLGT,
    'view.freeze': (a: Args, c: HandlerCtx) => {
      const v = String(a.value ?? 'panes')
      const s = c.pkgState()
      const frozen = Number(s.frozenRows ?? 0) > 0 || Number(s.frozenCols ?? 0) > 0
      if (v === 'none' || (v === 'panes' && frozen)) return c.run('unfreeze')
      if (v === 'topRow') return c.run('freezeFirstRow')
      if (v === 'firstColumn') return c.run('freeze', { rows: 0, cols: 1 })
      c.run('freezeAtSelection')
    },
    'sheet.add': r('addSheet'),
    'sheet.select': (a: Args, c: HandlerCtx) => {
      const sheets = c.pkgState().sheets as { id: string }[]
      const s = sheets[Number(a.value ?? 0)]
      if (s) c.run('setActiveSheet', { sid: s.id })
    },
  }
}

function mapState(s: Record<string, unknown>): Record<string, unknown> {
  const sheets = (s.sheets as { id: string }[] | undefined) ?? []
  const fr = Number(s.frozenRows ?? 0)
  const fc = Number(s.frozenCols ?? 0)
  return {
    bold: !!s.bold,
    italic: !!s.italic,
    underline: !!s.underline,
    strike: !!s.strike,
    fontFamily: fontName(s.fontFamily),
    fontSize: num(s.fontSize, 11),
    color: s.fontColor ?? null,
    fill: s.fillColor ?? null,
    align: s.align ?? null,
    valign: s.valign ?? null,
    wrap: !!s.wrap,
    merged: !!s.merged,
    numberFormat: FORMAT_NAME[String(s.numberFormat ?? 'general')] ?? 'general',
    filter: !!s.filterOn,
    freeze: fr === 0 && fc === 0 ? 'none' : fr === 1 && fc === 0 ? 'topRow' : 'panes',
    sheet: Math.max(0, sheets.findIndex((x) => x.id === s.sheet)),
    sheetName: s.sheetName,
    selection: `${s.sheetName ? `${s.sheetName}!` : ''}${s.activeCell ?? 'A1'}`,
    canUndo: !!s.canUndo,
    canRedo: !!s.canRedo,
    viewMode: 'normal',
    zoom: 100,
  }
}

let engineReady: Promise<void> | null = null

export function SheetsEditor(props: AppEditorProps) {
  const { onReady, doc, awareness } = props
  const [ready, setReady] = useState(false)
  const [failed, setFailed] = useState<string | null>(null)
  const pkgRef = useRef<PkgApi | null>(null)
  const followRef = useRef<() => void>(() => {})
  useEffect(() => {
    let alive = true
    engineReady ??= initEngine()
    engineReady.then(
      () => alive && setReady(true),
      (e: unknown) => alive && setFailed(e instanceof Error ? e.message : String(e)),
    )
    return () => {
      alive = false
      followRef.current()
    }
  }, [])
  const onPkg = useCallback(
    (pkg: PkgApi) => {
      pkgRef.current = pkg
      let following: number | null = null
      const api: AppEditorApi = wrapApi(pkg, {
        app: 'sheets',
        commands: commands(),
        mapState,
        mapStatus: (s) => ({ ...s, language: 'Deutsch (Deutschland)' }),
        importFormats: ['xlsx', 'ods', 'csv'],
        exportFormats: ['xlsx', 'ods', 'csv'],
        comments: commentsFor(doc, pkg, (anchor) => {
          try {
            pkg.run('select', { range: anchor })
          } catch {
            /* the cell may be gone */
          }
        }),
        local: () => ({ following }),
        follow(id) {
          following = id
          followRef.current()
          followRef.current =
            id == null
              ? () => {}
              : followDom(
                  awareness,
                  id,
                  () => null,
                  (st) => {
                    const sid = (st.sheets as { sid?: string } | undefined)?.sid
                    if (sid && pkg.getState().sheet !== sid) pkg.run('setActiveSheet', { sid })
                  },
                )
        },
      })
      onReady?.(api)
    },
    [onReady, doc, awareness],
  )
  if (failed) return <div className="flex flex-1 items-center justify-center bg-canvas p-6 text-[13px] text-destructive">Die Rechen-Engine konnte nicht geladen werden: {failed}</div>
  if (!ready) return <div className="flex-1 bg-canvas" aria-busy="true" data-loading="sheets" />
  return (
    <div className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden" data-editor="sheets">
      <Real doc={props.doc} awareness={props.awareness} user={props.user} readOnly={props.readOnly} mode={props.mode} onReady={onPkg} />
    </div>
  )
}
