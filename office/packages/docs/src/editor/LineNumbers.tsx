import { useEffect, useState } from 'react'
import type { Editor } from '@tiptap/react'
import type { PageLayout, PageMap, LayoutInfo } from '../extensions'

interface Num {
  n: number
  top: number
}

const SKIP = new Set(['table', 'image', 'horizontalRule', 'pageBreak', 'tableOfContents', 'bibliography'])

/**
 * Line numbers in the left margin (Word: Layout > Zeilennummern, restart on
 * each page). Measured only for the pages in view, after scrolling stops.
 */
export function LineNumbers({ editor, layout, pages, zoom, scroller, map, tick }: { editor: Editor; layout: PageLayout; pages: number; zoom: number; scroller: HTMLElement | null; map: PageMap; tick: LayoutInfo }) {
  const [nums, setNums] = useState<Num[]>([])
  useEffect(() => {
    if (!scroller) return
    let frame = 0
    const stride = layout.pageH + layout.gap
    const compute = () => {
      frame = 0
      if (editor.isDestroyed) return
      const pm = editor.view.dom as HTMLElement
      const base = pm.getBoundingClientRect()
      const sc = scroller.getBoundingClientRect()
      const first = Math.max(0, Math.floor((sc.top - base.top) / zoom / stride) - 1)
      const last = Math.min(pages - 1, Math.ceil((sc.bottom - base.top) / zoom / stride) + 1)
      const out: Num[] = []
      const children = (editor.view as unknown as { docView: { children: { node?: { type: { name: string } }; dom: Node; widget?: unknown }[] } }).docView.children
      let bi = -1
      const range = document.createRange()
      const counter = new Map<number, number>()
      for (const d of children) {
        if (d.widget || !d.node) continue
        bi++
        const page = map.pages[bi] ?? 0
        if (page < first - 1 || page > last + 1) continue
        if (SKIP.has(d.node.type.name)) continue
        const el = d.dom as HTMLElement
        const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
        let lastBottom = -1e9
        for (let t = walker.nextNode(); t; t = walker.nextNode()) {
          if ((t.parentElement as HTMLElement | null)?.closest('.collaboration-carets__caret, .od-split-spacer, table, .od-smart, .od-eq')) continue
          range.selectNodeContents(t)
          for (const r of range.getClientRects()) {
            if (r.height <= 0) continue
            const y = (r.top - base.top) / zoom
            const mid = y + r.height / zoom / 2
            // A rect whose middle lies inside the previous line belongs to it.
            if (mid < lastBottom) continue
            lastBottom = y + r.height / zoom
            const p = Math.floor(y / stride)
            if (p < first || p > last) continue
            const n = (counter.get(p) ?? 0) + 1
            counter.set(p, n)
            out.push({ n, top: y + (r.height / zoom - 15) / 2 })
          }
        }
      }
      setNums(out)
    }
    const schedule = () => {
      if (!frame) frame = requestAnimationFrame(compute)
    }
    let t: ReturnType<typeof setTimeout> | undefined
    const onScroll = () => {
      clearTimeout(t)
      t = setTimeout(schedule, 80)
    }
    schedule()
    scroller.addEventListener('scroll', onScroll)
    editor.on('update', onScroll)
    return () => {
      scroller.removeEventListener('scroll', onScroll)
      editor.off('update', onScroll)
      clearTimeout(t)
      if (frame) cancelAnimationFrame(frame)
    }
  }, [editor, layout, pages, zoom, scroller, map, tick])
  return (
    <div className="od-line-numbers" aria-hidden="true" data-testid="line-numbers">
      {nums.map((x, i) => (
        <span key={i} style={{ top: x.top, left: Math.max(4, layout.margin.left - 36) }}>
          {x.n}
        </span>
      ))}
    </div>
  )
}
