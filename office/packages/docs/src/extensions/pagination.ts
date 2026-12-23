import { Extension } from '@tiptap/core'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@tiptap/pm/view'

/**
 * Paginated view with page decorations.
 *
 * The document stays one ProseMirror DOM. After each change we measure the
 * top-level blocks and put a spacer widget before every block that does not
 * fit on the current page any more (or that follows a manual page break).
 * The spacer covers the rest of the page, the gap and the top margin of the
 * next page. White page sheets, headers and footers are drawn by React in a
 * layer behind the editor, at the same fixed page grid.
 *
 * Blocks move as a whole (like "keep lines together" in Word). A block that
 * is taller than a full page runs over the page gap; this is a known limit.
 */

export interface PageLayout {
  pageW: number
  pageH: number
  margin: { top: number; right: number; bottom: number; left: number }
  gap: number
}

export const A4: PageLayout = { pageW: 794, pageH: 1123, margin: { top: 96, right: 96, bottom: 96, left: 96 }, gap: 24 }

export interface FootnoteSpot {
  page: number
  number: number
  text: string
  top: number
}

export interface LayoutInfo {
  pages: number
  footnotes: FootnoteSpot[]
  contentHeight: number
}

interface PState {
  spacers: number[]
}

export const paginationKey = new PluginKey<PState>('pagination')

export interface PaginationOptions {
  layout: PageLayout
  getPageless: () => boolean
  onLayout: (info: LayoutInfo) => void
}

function spacerEl(h: number) {
  const el = document.createElement('div')
  el.className = 'od-page-spacer'
  el.style.height = `${h}px`
  el.contentEditable = 'false'
  return el
}

/** Footnote area: 11px text, 15px lines, plus the separator line. */
export const NOTE_LINE = 15
export const NOTE_SEP = 9
let measureCtx: CanvasRenderingContext2D | null | undefined
function noteHeight(text: string, width: number) {
  if (measureCtx === undefined) {
    try {
      measureCtx = document.createElement('canvas').getContext('2d')
      if (measureCtx) measureCtx.font = "11px 'Geist Variable', Geist, sans-serif"
    } catch {
      measureCtx = null
    }
  }
  const w = measureCtx ? measureCtx.measureText(text + ' 00').width : text.length * 5.6
  return Math.max(1, Math.ceil(w / width)) * NOTE_LINE
}

/** Compute the spacers for the current DOM. Pure measurement, no DOM writes. */
export function computeSpacers(view: EditorView, layout: PageLayout, current: number[]): { spacers: number[]; info: LayoutInfo } {
  const { pageH, gap, margin } = layout
  const stride = pageH + gap
  const contentW = layout.pageW - margin.left - margin.right
  const contentTop = (k: number) => k * stride + margin.top
  // Footnotes take space at the bottom of the text area of their page.
  const reserve: number[] = []
  const contentBottom = (k: number, extra = 0) => {
    const r = (reserve[k] ?? 0) + extra
    return k * stride + pageH - margin.bottom - (r > 0 ? r + NOTE_SEP : 0)
  }
  const contentH = pageH - margin.top - margin.bottom

  const spacers: number[] = []
  const footnotes: FootnoteSpot[] = []
  let shift = 0
  let lastBottom = margin.top
  let forceNext = false
  let index = 0
  let noteN = 0
  const doc = view.state.doc
  doc.forEach((node, offset) => {
    const i = index++
    const el = view.nodeDOM(offset) as HTMLElement | null
    const old = current[i] ?? 0
    if (!el || !(el instanceof HTMLElement)) {
      spacers[i] = 0
      shift -= old
      return
    }
    const notes: string[] = []
    node.descendants((n) => {
      if (n.type.name === 'footnote') notes.push(String(n.attrs.text ?? ''))
      return true
    })
    const notesH = notes.reduce((a, t) => a + noteHeight(t, contentW), 0)
    const top = el.offsetTop - old + shift // border-top without own spacer, in the new layout
    const h = el.offsetHeight
    const k = Math.max(0, Math.floor(top / stride))
    let sp = 0
    if (forceNext) {
      // Page break before this block: next page after the break.
      const kb = Math.max(0, Math.floor((top - 1) / stride))
      sp = Math.max(0, contentTop(kb + 1) - top)
      forceNext = false
    } else if (top >= contentBottom(k) - 1) {
      sp = contentTop(k + 1) - top
    } else if (top + h > contentBottom(k, notesH) + 0.5 && h <= contentH && top > contentTop(k) + 1) {
      sp = contentTop(k + 1) - top
    }
    sp = Math.max(0, Math.round(sp))
    spacers[i] = sp
    shift += sp - old
    lastBottom = top + sp + h
    const page = Math.floor((top + sp) / stride)
    if (notes.length) {
      reserve[page] = (reserve[page] ?? 0) + notesH
      for (const t of notes) footnotes.push({ page, number: ++noteN, text: t, top: top + sp })
    }
    if (node.type.name === 'pageBreak') forceNext = true
  })
  if (forceNext) lastBottom = contentTop(Math.floor(lastBottom / stride) + 1) + 1
  const pages = Math.max(1, Math.floor(Math.max(0, lastBottom - 1) / stride) + 1)
  return { spacers, info: { pages, footnotes, contentHeight: lastBottom } }
}

function sameSpacers(a: number[], b: number[]) {
  if (a.length !== b.length) return false
  for (let i = 0; i < a.length; i++) if (Math.abs((a[i] ?? 0) - (b[i] ?? 0)) > 0.5) return false
  return true
}

export const Pagination = Extension.create<PaginationOptions>({
  name: 'pagination',
  addOptions() {
    return { layout: A4, getPageless: () => false, onLayout: () => {} }
  },
  addProseMirrorPlugins() {
    const opts = this.options
    return [
      new Plugin<PState>({
        key: paginationKey,
        state: {
          init: () => ({ spacers: [] }),
          apply(tr, value) {
            const meta = tr.getMeta(paginationKey) as PState | undefined
            if (meta) return meta
            return value
          },
        },
        props: {
          decorations(state) {
            const ps = paginationKey.getState(state)
            if (!ps || !ps.spacers.length) return null
            const decos: Decoration[] = []
            let i = 0
            state.doc.forEach((_node, offset) => {
              const h = ps.spacers[i++]
              if (h > 0) decos.push(Decoration.widget(offset, () => spacerEl(h), { side: -1, key: `sp-${i}-${h}`, ignoreSelection: true }))
            })
            return DecorationSet.create(state.doc, decos)
          },
        },
        view(view) {
          let frame = 0
          let lastInfo = ''
          let rounds = 0
          const run = () => {
            frame = 0
            if (view.isDestroyed) return
            const ps = paginationKey.getState(view.state)!
            const layout = opts.layout
            if (opts.getPageless()) {
              if (ps.spacers.some((s) => s > 0)) {
                view.dispatch(view.state.tr.setMeta(paginationKey, { spacers: [] }).setMeta('addToHistory', false))
              }
              view.dom.style.minHeight = `${layout.pageH}px`
              const info: LayoutInfo = { pages: 1, footnotes: [], contentHeight: view.dom.offsetHeight }
              const key = JSON.stringify(info)
              if (key !== lastInfo) {
                lastInfo = key
                opts.onLayout(info)
              }
              return
            }
            const { spacers, info } = computeSpacers(view, layout, ps.spacers)
            const minH = info.pages * (layout.pageH + layout.gap) - layout.gap
            view.dom.style.minHeight = `${minH}px`
            if (!sameSpacers(spacers, ps.spacers)) {
              rounds++
              view.dispatch(view.state.tr.setMeta(paginationKey, { spacers }).setMeta('addToHistory', false))
              // Re-check once more after the DOM changed (fonts, images); stop if it does not settle.
              if (rounds < 4) schedule()
            } else rounds = 0
            const key = JSON.stringify(info)
            if (key !== lastInfo) {
              lastInfo = key
              opts.onLayout(info)
            }
          }
          const schedule = () => {
            if (!frame) frame = requestAnimationFrame(run)
          }
          // Images and fonts change heights after load.
          const onLoad = () => schedule()
          view.dom.addEventListener('load', onLoad, true)
          document.fonts?.addEventListener?.('loadingdone', onLoad)
          const ro = typeof ResizeObserver !== 'undefined' ? new ResizeObserver(() => schedule()) : null
          ro?.observe(view.dom)
          schedule()
          return {
            update(v, prev) {
              if (v.state.doc !== prev.doc || paginationKey.getState(v.state) !== paginationKey.getState(prev)) {
                if (v.state.doc !== prev.doc) rounds = 0
                schedule()
              }
            },
            destroy() {
              if (frame) cancelAnimationFrame(frame)
              view.dom.removeEventListener('load', onLoad, true)
              document.fonts?.removeEventListener?.('loadingdone', onLoad)
              ro?.disconnect()
            },
          }
        },
      }),
    ]
  },
})

/** Ask the pagination to measure again (zoom, pageless switch, font load). */
export function relayout(view: EditorView) {
  view.dispatch(view.state.tr.setMeta(paginationKey, { spacers: [...(paginationKey.getState(view.state)?.spacers ?? [])] }).setMeta('addToHistory', false))
}
