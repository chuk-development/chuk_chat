import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import type * as Y from 'yjs'

import { resolveCell } from '../model/design'
import type { SlideElement, Theme } from '../model/schema'
import { resolveFont } from '../render/shapes'
import { caretOf } from './carets'
import type { SlidesController } from './controller'
import { applyTextDiff } from './Notes'

/*
 * In-place editor of one table cell: a textarea over the cell, bound to the
 * cell's Y.Text (a plain string cell turns into a Y.Text on the first
 * edit), so two people typing in one cell merge character by character.
 * Tab / Umschalt+Tab go to the next / previous cell (Tab in the last cell
 * adds a row), Esc ends.
 */

export function CellEditor({ ctl, el, theme, slideId, r, c }: { ctl: SlidesController; el: SlideElement; theme: Theme; slideId: string; r: number; c: number }) {
  const ta = useRef<HTMLTextAreaElement>(null)
  const [box, setBox] = useState<{ x: number; y: number; w: number; h: number } | null>(null)
  const ytext = useRef<Y.Text | undefined>(undefined)
  const [value, setValue] = useState('')
  const sel = useRef<{ s: number; e: number; v: string } | null>(null)

  useEffect(() => {
    const t = ctl.model.yCellText(slideId, el.id, r, c)
    ytext.current = t
    if (!t) return
    setValue(t.toString())
    const obs = () => setValue(t.toString())
    t.observe(obs)
    requestAnimationFrame(() => {
      ta.current?.focus({ preventScroll: true })
      const n = ta.current?.value.length ?? 0
      ta.current?.setSelectionRange(n, n)
      publish()
    })
    return () => {
      t.unobserve(obs)
      ctl.publish(null)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [el.id, r, c, slideId])

  // Place the editor exactly over the cell (offsets inside the unscaled slide).
  useLayoutEffect(() => {
    const host = ta.current?.closest('.os-slide-inner')
    const td = host?.querySelector<HTMLElement>(`[data-el-id="${el.id}"] [data-cell="${r}:${c}"]`)
    if (!td) return
    let x = td.offsetLeft
    let y = td.offsetTop
    let p = td.offsetParent as HTMLElement | null
    while (p && p !== host) {
      x += p.offsetLeft
      y += p.offsetTop
      p = p.offsetParent as HTMLElement | null
    }
    const next = { x, y, w: td.offsetWidth, h: td.offsetHeight }
    if (!box || box.x !== next.x || box.y !== next.y || box.w !== next.w || box.h !== next.h) setBox(next)
  })

  // Keep the caret when a remote change arrives.
  useLayoutEffect(() => {
    const t = ta.current
    const s = sel.current
    if (!t || !s || document.activeElement !== t || s.v === value) return
    const d = applyTextDiff(s.v, value)
    const shift = (p: number) => (d && p > d.at ? Math.max(d.at, p + d.ins.length - d.del) : p)
    t.setSelectionRange(shift(s.s), shift(s.e))
    sel.current = { s: shift(s.s), e: shift(s.e), v: value }
  }, [value])

  // Vertical centring like the cell.
  const st = resolveCell(el, theme, r, c)
  const fs = el.fontSize ?? 14
  useLayoutEffect(() => {
    const t = ta.current
    if (!t || !box) return
    const base = fs * 0.3
    t.style.paddingTop = `${base}px`
    t.style.paddingBottom = `${base}px`
    const content = t.scrollHeight - base * 2
    const va = st.valign ?? 'middle'
    const free = Math.max(0, box.h - content - base * 2)
    t.style.paddingTop = `${base + (va === 'middle' ? free / 2 : va === 'bottom' ? free : 0)}px`
  })

  const publish = () => {
    const t = ta.current
    const y = ytext.current
    if (!t || !y) return
    ctl.publish(caretOf(y, el.id, t.selectionStart, t.selectionEnd - t.selectionStart, [r, c]))
  }

  const go = (dr: number, dc: number) => {
    const rows = el.rows ?? 1
    const cols = el.cols ?? 1
    let rr = r
    let cc = c + dc
    if (cc >= cols) {
      cc = 0
      rr++
    }
    if (cc < 0) {
      cc = cols - 1
      rr--
    }
    rr += dr
    if (rr >= rows) {
      ctl.run('table.insertRow', { id: el.id, at: rows })
      rr = rows
    }
    if (rr < 0) return
    ctl.run('table.editCell', { id: el.id, r: rr, c: cc })
  }

  return (
    <textarea
      ref={ta}
      className="os-cell-editor"
      data-cell-editor={`${r}:${c}`}
      spellCheck={ctl.spellcheck}
      lang="de"
      value={value}
      style={{
        position: 'absolute',
        left: el.x + (box?.x ?? 0),
        top: el.y + (box?.y ?? 0),
        width: box?.w ?? 40,
        height: box?.h ?? 20,
        fontSize: fs,
        fontFamily: resolveFont(el.fontFamily, theme),
        fontWeight: st.bold ? 600 : 400,
        fontStyle: st.italic ? 'italic' : undefined,
        color: st.color ?? theme.text,
        textAlign: st.align ?? 'left',
        lineHeight: 'normal',
        paddingLeft: fs * 0.5,
        paddingRight: fs * 0.5,
        zIndex: 3,
        visibility: box ? undefined : 'hidden',
      }}
      onPointerDown={(e) => e.stopPropagation()}
      onDoubleClick={(e) => e.stopPropagation()}
      onSelect={(e) => {
        const t = e.currentTarget
        sel.current = { s: t.selectionStart, e: t.selectionEnd, v: t.value }
        publish()
      }}
      onChange={(e) => {
        const y = ytext.current
        if (!y) return
        const d = applyTextDiff(value, e.target.value)
        if (!d) return
        ctl.model.transact(() => {
          if (d.del) y.delete(d.at, d.del)
          if (d.ins) y.insert(d.at, d.ins)
        })
        sel.current = { s: e.target.selectionStart, e: e.target.selectionEnd, v: e.target.value }
        publish()
      }}
      onKeyDown={(e) => {
        e.stopPropagation()
        if (e.key === 'Escape') {
          e.preventDefault()
          ctl.run('table.stopEdit')
          ta.current?.closest<HTMLElement>('.os-root')?.focus()
        } else if (e.key === 'Tab') {
          e.preventDefault()
          go(0, e.shiftKey ? -1 : 1)
        } else if ((e.ctrlKey || e.metaKey) && (e.key === 'z' || e.key === 'y')) {
          e.preventDefault()
          ctl.run(e.key === 'y' || e.shiftKey ? 'edit.redo' : 'edit.undo')
        }
      }}
    />
  )
}
