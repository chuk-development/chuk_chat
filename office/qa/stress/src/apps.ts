/*
 * The three editor models with random operations, for the Node chaos runs.
 * Each client gets the real package model on its own Y.Doc:
 *   docs:   a TipTap editor (happy-dom) with the Docs extensions, Collaboration
 *           and the Docs command runner (typing, deleting, marks, styles,
 *           lists, tables, comments, suggestions accept/reject, undo/redo)
 *   sheets: Workbook + CalcEngine (IronCalc WASM) + SheetOps (cell input with
 *           formulas, styles, row/column insert/delete, comments, undo/redo)
 *   slides: SlidesModel (slides and elements create/move/delete, text,
 *           tables, comments, undo/redo)
 * `view()` is a canonical text of the visible content (for convergence);
 * every op returns its name (for the event log).
 */
import fs from 'node:fs'
import path from 'node:path'
import * as Y from 'yjs'
import type { Rng } from './rng'
import { OFFICE } from './server'

const PKG = path.join(OFFICE, 'packages')

export type AppName = 'docs' | 'sheets' | 'slides'

export interface ModelClient {
  /** Random edit; returns the op name (or null when nothing applied). */
  op(r: Rng): string | null
  /** Random comment op (allowed for commenters); returns a new comment id or null. */
  comment(r: Rng, marker: string): string | null
  /** Ids of comment threads that exist now (for the commenter ledger). */
  commentIds(): string[]
  view(): string
  destroy(): void
}

export interface AppAdapter {
  name: AppName
  /** One-time init by the creator (empty document). */
  init(doc: Y.Doc): Promise<void>
  attach(doc: Y.Doc, user: { id: string; name: string; color: string }, opts: { commenter: boolean }): Promise<ModelClient>
}

const WORDS = ['Angebot', 'Vertrag', 'Mietrecht', 'Kapitel', 'Zahl', 'Ergebnis', 'Hallo', 'Welt', 'äöü ß', '😀', 'x', '\t', '  ', 'Ω≈ç', 'لا', '中文']
const word = (r: Rng) => r.pick(WORDS) + (r.chance(0.3) ? ' ' : '')

// ---------------------------------------------------------------------------
// Sheets

let wasmReady = false
async function sheetsMods() {
  const wasm = await import(path.join(PKG, 'sheets/node_modules/@ironcalc/wasm/wasm.js'))
  if (!wasmReady) {
    wasm.initSync({ module: fs.readFileSync(path.join(PKG, 'sheets/node_modules/@ironcalc/wasm/wasm_bg.wasm')) })
    wasmReady = true
  }
  const { Workbook, splitKey } = await import('../../../packages/sheets/src/model/workbook')
  const { CalcEngine } = await import('../../../packages/sheets/src/engine/engine')
  const { SheetOps } = await import('../../../packages/sheets/src/model/ops')
  return { Workbook, splitKey, CalcEngine, SheetOps }
}

const FORMULAS = ['=SUM(A1:A6)', '=A1*2', '=B2+C3', '=IF(A2>3,"gross","klein")', '=CONCAT(A1,"-",B1)', '=AVERAGE(A1:C4)', '=MAX(A1:F10)', '=COUNTA(A:A)', '=A1/0', '=XLOOKUP(1,A1:A9,B1:B9)', '=SEQUENCE(3)', '=1/0+', '=SUM(', '=ROUND(PI(),3)', '=TODAY()-TODAY()']

export const sheets: AppAdapter = {
  name: 'sheets',
  async init(doc) {
    const { Workbook } = await sheetsMods()
    new Workbook(doc).ensureInit('init')
  },
  async attach(doc, user, { commenter }) {
    const { Workbook, splitKey, CalcEngine, SheetOps } = await sheetsMods()
    const wb = new Workbook(doc)
    const engine = new CalcEngine(wb)
    const ops = new SheetOps(wb, engine)
    const origin = { kind: 'user', id: user.id }
    const scope: Y.AbstractType<unknown>[] = [wb.sheetList, wb.styles, wb.names] as Y.AbstractType<unknown>[]
    for (const sid of wb.sheetIds()) scope.push(...wb.sheetTypes(sid))
    const undo = new Y.UndoManager(scope, { trackedOrigins: new Set([origin]), captureTimeout: 0 })
    const sid = () => {
      const ids = wb.sheetIds()
      return ids[0]
    }
    const rng = (r: Rng, max: number) => {
      const a = r.int(max), b = Math.min(max - 1, a + r.int(3))
      return { a, b }
    }
    return {
      op(r) {
        const s = sid()
        if (!s) return null
        const rows = wb.rowCount(s), cols = wb.colCount(s)
        const k = r.int(100)
        if (k < 40) {
          const row = r.int(Math.min(rows, 30)), col = r.int(Math.min(cols, 8))
          const text = r.chance(0.35) ? r.pick(FORMULAS) : r.chance(0.5) ? String(r.int(1000) - 100) : word(r)
          ops.setCellInput(s, row, col, text, origin, 'en')
          return 'cell'
        }
        if (k < 50) {
          const rr = rng(r, Math.min(rows, 30)), cc = rng(r, Math.min(cols, 8))
          ops.toggleFont(s, { r0: rr.a, c0: cc.a, r1: rr.b, c1: cc.b }, r.pick(['b', 'i', 'u', 's'] as const), origin)
          return 'font'
        }
        if (k < 55) {
          const rr = rng(r, Math.min(rows, 30)), cc = rng(r, Math.min(cols, 8))
          ops.applyStyle(s, { r0: rr.a, c0: cc.a, r1: rr.b, c1: cc.b }, { fill: r.pick(['#ff0000', '#00aa00', '#ffee00']), numFmt: r.pick(['0.00', '#,##0 "€"', 'General']) } as never, origin)
          return 'style'
        }
        if (k < 62) {
          ops.insertRows(s, r.int(Math.min(rows, 30)), 1 + r.int(2), origin)
          return 'insertRows'
        }
        if (k < 67) {
          ops.insertCols(s, r.int(Math.min(cols, 8)), 1, origin)
          return 'insertCols'
        }
        if (k < 72 && rows > 40) {
          ops.deleteRows(s, r.int(Math.min(rows, 30)), 1, origin)
          return 'deleteRows'
        }
        if (k < 75 && cols > 12) {
          ops.deleteCols(s, r.int(Math.min(cols, 8)), 1, origin)
          return 'deleteCols'
        }
        if (k < 78) {
          const rr = rng(r, 12)
          ops.clear(s, { r0: rr.a, c0: 0, r1: rr.b, c1: 3 }, r.pick(['contents', 'formats', 'all'] as const), origin)
          return 'clear'
        }
        if (k < 84) {
          if (undo.undoStack.length) {
            undo.undo()
            return 'undo'
          }
          return null
        }
        if (k < 88) {
          if (undo.redoStack.length) {
            undo.redo()
            return 'redo'
          }
          return null
        }
        if (k < 92) {
          const list = ops.listComments()
          if (list.length) {
            const c = r.pick(list)
            if (r.chance(0.5)) ops.replyComment(c.id, user, 'Antwort ' + word(r), origin)
            else ops.setCommentResolved(c.id, !c.resolved, user.id, origin)
            return 'commentReply'
          }
          return null
        }
        if (k < 95) {
          ops.sort(s, { r0: 0, c0: 0, r1: 10, c1: 2 }, [{ col: 0, asc: r.chance(0.5) }], false, origin)
          return 'sort'
        }
        const row = r.int(20), col = r.int(6)
        ops.addComment(s, row, col, user, 'Kommentar ' + word(r), origin)
        return 'comment'
      },
      comment(r, marker) {
        const s = sid()
        if (!s) return null
        return ops.addComment(s, 80 + r.int(20), r.int(6), user, `Kommentar ${marker}`, { kind: 'comment', id: user.id })
      },
      commentIds() {
        return ops.listComments().map((c) => c.id)
      },
      view() {
        const out: string[] = []
        for (const s of wb.sheetIds()) {
          const o = wb.order(s)
          out.push(`# ${wb.sheetName(s)} ${o.rowIds.length}x${o.colIds.length}`)
          const cells: string[] = []
          for (const key of wb.cells(s).keys()) {
            const [rid, cid] = splitKey(key)
            const ri = o.rowIdx.get(rid), ci = o.colIdx.get(cid)
            if (ri === undefined || ci === undefined) continue
            cells.push(`${ri}:${ci}=${engine.formatted(s, ri, ci)}|${ops.editText(s, ri, ci)}`)
          }
          out.push(...cells.sort())
        }
        out.push(...ops.listComments().map((c) => `c ${c.id} ${c.text} ${c.resolved} ${c.replies?.length ?? 0}`).sort())
        void commenter
        return out.join('\n')
      },
      destroy() {
        undo.destroy()
        ;(engine as { destroy?: () => void }).destroy?.()
        ;(wb as { destroy?: () => void }).destroy?.()
      },
    }
  },
}

// ---------------------------------------------------------------------------
// Slides

async function slidesMods() {
  const { SlidesModel } = await import('../../../packages/slides/src/model/deck')
  const { LAYOUTS } = await import('../../../packages/slides/src/model/layouts')
  const comments = await import('../../../packages/slides/src/model/comments')
  return { SlidesModel, LAYOUTS, comments }
}

export const slides: AppAdapter = {
  name: 'slides',
  async init(doc) {
    const { SlidesModel } = await slidesMods()
    new SlidesModel(doc).init({})
  },
  async attach(doc, user, { commenter }) {
    const { SlidesModel, LAYOUTS, comments } = await slidesMods()
    const m = new SlidesModel(doc)
    const undo = new Y.UndoManager([m.deck, m.order, m.slides] as Y.AbstractType<unknown>[], { captureTimeout: 0 })
    return {
      op(r) {
        const ids = m.slideIds()
        const sid = ids.length ? r.pick(ids) : undefined
        const els = sid ? m.elements(sid) : []
        const k = r.int(100)
        if (k < 8) {
          m.addSlide(r.pick(LAYOUTS).id, r.int(ids.length + 1))
          return 'addSlide'
        }
        if (k < 11 && ids.length > 2 && sid) {
          m.deleteSlides([sid])
          return 'deleteSlide'
        }
        if (k < 16 && sid) {
          m.moveSlides([sid], r.int(ids.length))
          return 'moveSlide'
        }
        if (k < 28 && sid) {
          if (r.chance(0.5)) m.addElement(sid, { type: 'shape', shape: 'rect', x: r.int(900), y: r.int(500), w: 50 + r.int(200), h: 50, rot: 0 } as never)
          else m.addElement(sid, { type: 'text', x: r.int(800), y: r.int(450), w: 300, h: 60, rot: 0, paragraphs: [{ runs: [{ text: word(r) }] }] } as never)
          return 'addElement'
        }
        if (k < 40 && sid && els.length) {
          m.updateElement(sid, r.pick(els).id, { x: r.int(900), y: r.int(500), ...(r.chance(0.3) ? { fill: r.pick(['#ff0000', '#00ff00', '#123456']) } : {}) } as never)
          return 'moveElement'
        }
        if (k < 46 && sid && els.length) {
          m.deleteElements(sid, [r.pick(els).id])
          return 'deleteElement'
        }
        if (k < 50 && sid && els.length) {
          const e = r.pick(els).id
          ;[() => m.bringToFront(sid, [e]), () => m.sendToBack(sid, [e]), () => m.bringForward(sid, [e]), () => m.sendBackward(sid, [e])][r.int(4)]()
          return 'zorder'
        }
        if (k < 68 && sid) {
          const t = els.filter((e) => e.type === 'text')
          if (t.length) {
            const yt = m.yText(sid, r.pick(t).id)
            if (yt) {
              m.transact(() => {
                if (yt.length > 4 && r.chance(0.3)) yt.delete(r.int(yt.length - 1), 1 + r.int(3))
                else yt.insert(r.int(yt.length + 1), word(r))
              })
              return 'text'
            }
          }
          return null
        }
        if (k < 72 && sid) {
          m.addElement(sid, { type: 'table', x: 40, y: 40, w: 400, h: 160, rot: 0, rows: 2, cols: 2 } as never)
          return 'addTable'
        }
        if (k < 78 && sid) {
          const t = els.filter((e) => e.type === 'table')
          if (t.length) {
            const tb = r.pick(t)
            const kk = r.int(4)
            try {
              if (kk === 0) m.tableInsertRows(sid, tb.id, 0, 1)
              else if (kk === 1) m.tableInsertCols(sid, tb.id, 0, 1)
              else m.setTableCell(sid, tb.id, 0, 0, word(r))
              return 'table'
            } catch (e) {
              return `table-error:${(e as Error).message.slice(0, 40)}`
            }
          }
          return null
        }
        if (k < 82 && sid) {
          m.setNotes(sid, 'Notiz ' + word(r))
          return 'notes'
        }
        if (k < 88) {
          if (undo.undoStack.length) {
            undo.undo()
            return 'undo'
          }
          return null
        }
        if (k < 92) {
          if (undo.redoStack.length) {
            undo.redo()
            return 'redo'
          }
          return null
        }
        if (k < 96) {
          const list = comments.listComments(doc)
          if (list.length) {
            const c = r.pick(list)
            if (r.chance(0.5)) comments.replyToComment(doc, c.id, user, 'Antwort ' + word(r))
            else comments.setCommentResolved(doc, c.id, !c.resolved, user)
            return 'commentReply'
          }
          return null
        }
        if (sid) {
          comments.addCommentThread(doc, { slideId: sid, elementId: els.length ? r.pick(els).id : null, quote: '', user, text: 'Kommentar ' + word(r) } as never)
          return 'comment'
        }
        return null
      },
      comment(r, marker) {
        const ids = m.slideIds()
        if (!ids.length) return null
        return comments.addCommentThread(doc, { slideId: r.pick(ids), quote: '', user, text: `Kommentar ${marker}` } as never)
      },
      commentIds() {
        return comments.listComments(doc).map((c) => c.id)
      },
      view() {
        void commenter
        const snap = m.snapshot()
        return JSON.stringify(snap) + '\n' + JSON.stringify(comments.listComments(doc).map((c) => [c.id, c.text, c.resolved, c.replies.length]).sort())
      },
      destroy() {
        undo.destroy()
      },
    }
  },
}

// ---------------------------------------------------------------------------
// Docs (needs a DOM: run the docs chaos file in the happy-dom environment)

async function docsMods() {
  const core = await import(path.join(PKG, 'docs/node_modules/@tiptap/core/dist/index.js'))
  const collab = await import(path.join(PKG, 'docs/node_modules/@tiptap/extension-collaboration/dist/index.js'))
  const ext = await import('../../../packages/docs/src/extensions')
  const cm = await import('../../../packages/docs/src/collab/comments')
  const ydoc = await import('../../../packages/docs/src/collab/ydoc')
  const cmds = await import('../../../packages/docs/src/editor/commands')
  const types = await import('../../../packages/docs/src/types')
  const sugg = await import('../../../packages/docs/src/extensions/suggestions')
  return { Editor: core.Editor, Collaboration: collab.default ?? collab.Collaboration, ext, cm, ydoc, cmds, types, sugg }
}

export const docs: AppAdapter = {
  name: 'docs',
  async init(doc) {
    // An empty fragment is a valid empty document; the first editor makes the first paragraph.
    void doc
  },
  async attach(doc, user, { commenter }) {
    const { Editor, Collaboration, ext, cm, ydoc: yd, cmds, types, sugg } = await docsMods()
    const state = { mode: (commenter ? 'comment' : 'edit') as string, active: null as string | null, zoom: 100, pageless: false, view: { ...cmds.DEFAULT_VIEW }, painter: null as unknown }
    const el = document.createElement('div')
    document.body.appendChild(el)
    const editor = new Editor({
      element: el,
      editable: !commenter,
      extensions: [
        ...ext.createDocsExtensions({
          getMode: () => (state.mode === 'suggest' ? 'suggest' : 'edit'),
          getAuthor: () => ({ id: user.id, name: user.name, color: user.color, kind: 'user' }),
        }),
        Collaboration.configure({ document: doc, field: yd.FRAGMENT, yUndoOptions: { trackedOrigins: [types.AiOrigin] } } as never),
        cm.CommentsHighlight.configure({ doc, fragment: doc.getXmlFragment(yd.FRAGMENT) }),
      ],
    })
    await new Promise((r) => setTimeout(r, 10))
    const env = Object.assign(state, {
      editor,
      ydoc: doc,
      user,
      getMode: () => state.mode,
      setMode: (m: string) => void (state.mode = m),
      getZoom: () => state.zoom,
      setZoom: (z: number) => void (state.zoom = z),
      getPageless: () => state.pageless,
      setPageless: (v: boolean) => void (state.pageless = v),
      setActiveComment: (id: string | null) => void (state.active = id),
      getActiveComment: () => state.active,
      openDraft: () => {},
      knownNames: () => [],
      setError: () => {},
      getView: () => state.view,
      setView: (p: object) => void (state.view = { ...state.view, ...p }),
      getPainter: () => state.painter,
      setPainter: (f: unknown) => void (state.painter = f),
      blobs: null,
    })
    const runner = cmds.createCommandRunner(env as never)
    const run = (name: string, args?: unknown) => runner.run(name, args)
    const size = () => editor.state.doc.content.size
    const select = (r: Rng, len: number) => {
      const n = size()
      const from = 1 + r.int(Math.max(1, n - 1))
      const to = Math.min(n - 1, from + len)
      editor.commands.setTextSelection({ from, to: Math.max(from, to) })
    }
    return {
      op(r) {
        const k = r.int(100)
        try {
          if (k < 6) {
            run('setMode', { mode: state.mode === 'suggest' ? 'edit' : 'suggest' })
            return `mode:${state.mode}`
          }
          if (k < 40) {
            select(r, 0)
            if (r.chance(0.15)) editor.commands.splitBlock()
            else run('insertText', { text: word(r) })
            return 'type'
          }
          if (k < 50) {
            select(r, 1 + r.int(6))
            editor.commands.deleteSelection()
            return 'delete'
          }
          if (k < 60) {
            select(r, 1 + r.int(10))
            run(r.pick(['bold', 'italic', 'underline', 'strike']))
            return 'mark'
          }
          if (k < 64) {
            select(r, 0)
            run('setStyle', { style: r.pick(['standard', 'heading1', 'heading2', 'quote', 'title']) })
            return 'style'
          }
          if (k < 67) {
            select(r, 0)
            run(r.pick(['bulletList', 'orderedList']))
            return 'list'
          }
          if (k < 69) {
            select(r, 0)
            run('align', { value: r.pick(['left', 'center', 'right', 'justify']) })
            return 'align'
          }
          if (k < 71) {
            select(r, 0)
            run('table', { rows: 2, cols: 2 })
            return 'table'
          }
          if (k < 74 && editor.isActive('table')) {
            run(r.pick(['addRowAfter', 'addColumnAfter', 'deleteRow']))
            return 'tableEdit'
          }
          if (k < 81) {
            run('undo')
            return 'undo'
          }
          if (k < 85) {
            run('redo')
            return 'redo'
          }
          if (k < 92) {
            const list = sugg.collectSuggestions(editor.state.doc)
            if (!list.length) return null
            const s = r.pick(list)
            run(r.chance(0.5) ? 'acceptSuggestion' : 'rejectSuggestion', { id: s.id })
            return 'decide'
          }
          if (k < 96) {
            const list = cm.listComments(doc)
            if (!list.length) return null
            const c = r.pick(list)
            if (r.chance(0.6)) run('replyComment', { id: c.id, text: 'Antwort ' + word(r) })
            else run(c.resolved ? 'reopenComment' : 'resolveComment', { id: c.id })
            return 'commentReply'
          }
          select(r, 2 + r.int(8))
          if (editor.state.selection.empty) return null
          run('addComment', { text: 'Kommentar ' + word(r) })
          return 'comment'
        } catch (e) {
          return `error:${(e as Error).message.slice(0, 60)}`
        }
      },
      comment(r, marker) {
        select(r, 2 + r.int(8))
        if (editor.state.selection.empty) return null
        try {
          return (run('addComment', { text: `Kommentar ${marker}` }) as string) ?? null
        } catch {
          return null
        }
      },
      commentIds() {
        return cm.listComments(doc).map((c) => c.id)
      },
      view() {
        return JSON.stringify(yd.readDoc(doc, ext.getDocsSchema()).toJSON()) + '\n' + JSON.stringify(cm.listComments(doc).map((c) => [c.id, c.text, c.resolved, c.replies.length]).sort())
      },
      destroy() {
        editor.destroy()
        el.remove()
      },
    }
  },
}

export const APPS: Record<AppName, AppAdapter> = { docs, sheets, slides }
