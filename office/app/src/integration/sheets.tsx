/*
 * Adapter for @office/sheets: the real canvas grid with IronCalc (WASM,
 * loaded here on first open), its commands mapped to the shell's ids.
 * Comments: shell threads in the Y.Doc anchored to "Blatt!B3" (the package
 * has no comment model yet).
 */
import { initEngine, NUMBER_FORMATS, SheetsEditor as Real, type EditorApi as PkgApi } from '@office/sheets'
import * as SheetsPkg from '@office/sheets'
import { useCallback, useEffect, useRef, useState } from 'react'
import { t, trLabel } from '@/lib/i18n'
import type * as Y from 'yjs'

import { askText } from '@/components/shell/Ask'
import { Button } from '@/components/ui/button'

import { execClipboard, fontName, num, wrapApi, type Args, type HandlerCtx } from './adapter'
import { editorComments, mergedComments, shellComments, type CommentsApi, type PkgThread } from './comments'
import { followDom } from './follow'
import type { AppEditorApi, AppEditorProps } from './types'

const FORMAT_NAME: Record<string, string> = Object.fromEntries(Object.entries(NUMBER_FORMATS).map(([k, v]) => [v, k]))
const FORMAT_IN: Record<string, string> = { accounting: 'currency' }

/**
 * Comments: the package's own model (`api.comments`, anchored to stable row
 * and column ids) plus the older shell threads (map "officeComments") until
 * `comments.migrate` has moved them in; without a package model, shell threads only.
 */
function commentsFor(doc: Y.Doc, pkg: PkgApi, onFocus: (anchor: string) => void): CommentsApi {
  const legacy = shellComments(doc, onFocus)
  const own = (pkg as { comments?: CommentsApi }).comments
  if (own && typeof own.list === 'function') return mergedComments(own, legacy)
  const list = (SheetsPkg as unknown as Record<string, unknown>).listComments as ((d: Y.Doc) => PkgThread[]) | undefined
  if (typeof list !== 'function' || !Array.isArray(pkg.getState().comments)) return legacy
  return mergedComments(
    editorComments({
      list: () => list(doc),
      subscribe: (cb) => pkg.subscribe(cb),
      run: (c, a) => pkg.run(c, a),
      activeId: () => (pkg.getState().activeComment as string | null | undefined) ?? null,
    }),
    legacy,
  )
}

/**
 * Shell command -> @office/sheets command. Since round 2 the package takes
 * the app ids itself (same id, `pass`); without arguments its commands open
 * the package's own dialogs. Strings: not available (with the reason).
 */
export function commands() {
  const r = (name: string, map?: (a: Args, c: HandlerCtx) => Args) => (a: Args, c: HandlerCtx) => c.run(name, map ? map(a, c) : undefined)
  const pass = (id: string) => (a: Args, c: HandlerCtx) => c.run(id, Object.keys(a).length ? a : undefined)
  const fontStep = (d: number) => (_a: Args, c: HandlerCtx) => c.run('fontSize', { size: Math.max(1, (num(c.pkgState().fontSize, 11) ?? 11) + d) })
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
    'format.painter': pass('format.painter'),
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
    'insert.link': pass('insert.link'),
    // The comments pane writes the thread (api.comments.add on the active cell).
    'insert.comment': () => {},
    'insert.image': pass('insert.image'),
    'insert.table': pass('insert.table'),
    'insert.shape': pass('insert.shape'),
    'insert.symbol': pass('insert.symbol'),
    'review.spelling': t('adapter.noSpellSheets'),
    'review.prevComment': pass('review.prevComment'),
    'review.nextComment': pass('review.nextComment'),
    'view.zoom': (a: Args, c: HandlerCtx) => c.run('view.zoom', { value: Number(a.value ?? 100) }),
    'view.mode': (a: Args, c: HandlerCtx) => c.run('view.mode', { value: a.value === 'page' ? 'page' : 'normal' }),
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
    // Without a rule: the package's conditional formatting manager.
    'style.conditional': pass('style.conditional'),
    'style.asTable': pass('style.asTable'),
    'style.cell': pass('style.cell'),
    'cells.insert': what(true),
    'cells.delete': what(false),
    'cells.format': pass('cells.format'),
    'row.insert': r('insertRowsAbove'),
    'column.insert': r('insertColsLeft'),
    'row.delete': r('deleteRows'),
    'column.delete': r('deleteCols'),
    'edit.autoSum': r('autoSum'),
    'edit.sortFilter': r('toggleFilter'),
    'edit.clear': r('clear', () => ({ what: 'all' })),
    'insert.pivot': pass('insert.pivot'),
    'insert.chart': (a: Args, c: HandlerCtx) => c.run('insert.chart', { ...a, type: a.type ?? 'column' }),
    'insert.chartColumn': pass('insert.chartColumn'),
    'insert.chartLine': pass('insert.chartLine'),
    'insert.chartPie': pass('insert.chartPie'),
    'insert.sparkline': pass('insert.sparkline'),
    'insert.function': pass('insert.function'),
    'formula.financial': pass('formula.financial'),
    'formula.logical': pass('formula.logical'),
    'formula.text': pass('formula.text'),
    'formula.dateTime': pass('formula.dateTime'),
    'formula.lookup': pass('formula.lookup'),
    'formula.math': pass('formula.math'),
    'formula.nameManager': pass('formula.nameManager'),
    'formula.defineName': async (_a: Args, c: HandlerCtx) => {
      const name = await askText({ title: trLabel('Namen definieren'), label: t('home.colName'), description: t('adapter.forRange', { r: String(c.pkgState().selection ?? '') }) })
      if (name) c.run('defineName', { name })
    },
    'formula.tracePrecedents': pass('formula.tracePrecedents'),
    'formula.traceDependents': pass('formula.traceDependents'),
    'formula.showFormulas': pass('formula.showFormulas'),
    'formula.calculateNow': pass('formula.calculateNow'),
    'data.get': pass('data.get'),
    'data.refreshAll': pass('data.refreshAll'),
    'data.sortAsc': r('sortAsc'),
    'data.sortDesc': r('sortDesc'),
    'data.sort': pass('data.sort'),
    'data.filter': r('toggleFilter'),
    'data.textToColumns': pass('data.textToColumns'),
    'data.removeDuplicates': pass('data.removeDuplicates'),
    'data.validation': pass('data.validation'),
    'data.group': pass('data.group'),
    'page.margins': pass('page.margins'),
    // One button: portrait <-> landscape (pressed = landscape).
    'page.orientation': (a: Args, c: HandlerCtx) => {
      const cur = String(c.pkgState().orientation ?? 'portrait')
      const want = a.value ? String(a.value) : 'landscape'
      c.run('page.orientation', { value: want === cur ? (cur === 'portrait' ? 'landscape' : 'portrait') : want })
    },
    'page.size': pass('page.size'),
    'page.printArea': pass('page.printArea'),
    'page.printTitles': pass('page.printTitles'),
    'page.gridlines': pass('page.gridlines'),
    'page.headings': pass('page.headings'),
    'review.protectSheet': pass('review.protectSheet'),
    'review.protectWorkbook': pass('review.protectWorkbook'),
    'view.gridlines': pass('view.gridlines'),
    'view.formulaBar': pass('view.formulaBar'),
    'view.headings': pass('view.headings'),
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
    viewMode: s.viewMode === 'page' ? 'page' : 'normal',
    zoom: Number(s.zoom ?? 100),
    formatPainter: !!s.painter,
    showFormulas: !!s.showFormulas,
    gridlines: s.gridlines !== false,
    headings: s.headings !== false,
    formulaBar: s.formulaBar !== false,
    printGridlines: !!s.printGridlines,
    printHeadings: !!s.printHeadings,
    orientation: s.orientation ?? 'portrait',
    sheetProtected: !!s.sheetProtected,
    mode: s.mode,
  }
}

let engineReady: Promise<void> | null = null

/** IronCalc WASM, loaded once. A failed load is not kept: the next open (or "Erneut versuchen") loads again. */
export function loadEngine(init: () => Promise<void> = initEngine): Promise<void> {
  if (!engineReady) {
    const p = init()
    engineReady = p
    p.catch(() => {
      if (engineReady === p) engineReady = null
    })
  }
  return engineReady
}

export function SheetsEditor(props: AppEditorProps) {
  const { onReady, doc, awareness } = props
  const [ready, setReady] = useState(false)
  const [failed, setFailed] = useState<string | null>(null)
  const [attempt, setAttempt] = useState(0)
  const pkgRef = useRef<PkgApi | null>(null)
  const followRef = useRef<() => void>(() => {})
  useEffect(() => () => followRef.current(), [])
  useEffect(() => {
    let alive = true
    setFailed(null)
    loadEngine().then(
      () => alive && setReady(true),
      (e: unknown) => alive && setFailed(e instanceof Error ? e.message : String(e)),
    )
    return () => {
      alive = false
    }
  }, [attempt])
  const canMigrate = !props.readOnly && (props.mode === undefined || props.mode === 'edit')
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
        // html = the print pages of the package (print setup, print area)
        exportFormats: ['xlsx', 'ods', 'csv', 'html'],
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
      // Old shell threads (map "officeComments") move into the package model once.
      if (canMigrate && doc.getMap('officeComments').size) {
        try {
          pkg.run('comments.migrate')
        } catch {
          /* an older package: the threads stay readable as shell threads */
        }
      }
      onReady?.(api)
    },
    [onReady, doc, awareness, canMigrate],
  )
  if (failed)
    return (
      <div className="flex flex-1 flex-col items-center justify-center gap-3 bg-canvas p-6 text-center text-[13px]" data-engine-failed="">
        <p className="text-destructive">{t('sheets.engineFailed', { error: failed })}</p>
        <Button variant="outline" className="h-8 px-3 text-[13px]" onClick={() => setAttempt((n) => n + 1)}>
          {t('sheets.retry')}
        </Button>
      </div>
    )
  if (!ready) return <div className="flex-1 bg-canvas" aria-busy="true" data-loading="sheets" />
  // Sheets has no suggestion mode: its "suggest" is comment-only (= the commenter role).
  const mode = props.mode === 'comment' ? 'suggest' : props.mode === 'suggest' ? 'edit' : props.mode
  return (
    <div className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden" data-editor="sheets">
      <Real doc={props.doc} awareness={props.awareness} user={props.user} readOnly={props.readOnly} mode={mode} onReady={onPkg} blobs={props.blobs} />
    </div>
  )
}
