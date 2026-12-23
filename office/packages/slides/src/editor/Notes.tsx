import { useLayoutEffect, useRef } from 'react'

import type { SlidesController } from './controller'

/** Apply a textarea change to a Y.Text as one minimal delete + insert. */
export function applyTextDiff(prev: string, next: string): { at: number; del: number; ins: string } | undefined {
  if (prev === next) return undefined
  let a = 0
  while (a < prev.length && a < next.length && prev[a] === next[a]) a++
  let b = 0
  while (b < prev.length - a && b < next.length - a && prev[prev.length - 1 - b] === next[next.length - 1 - b]) b++
  return { at: a, del: prev.length - a - b, ins: next.slice(a, next.length - b) }
}

export function Notes({ ctl }: { ctl: SlidesController }) {
  const ref = useRef<HTMLTextAreaElement>(null)
  const ytext = ctl.model.yNotes(ctl.slideId)
  const value = ytext?.toString() ?? ''
  const sel = useRef<{ s: number; e: number; v: string } | null>(null)

  // Keep the caret when a remote change arrives.
  useLayoutEffect(() => {
    const ta = ref.current
    const s = sel.current
    if (!ta || !s || document.activeElement !== ta || s.v === value) return
    const d = applyTextDiff(s.v, value)
    const shift = (p: number) => (d && p > d.at ? Math.max(d.at, p + d.ins.length - d.del) : p)
    ta.setSelectionRange(shift(s.s), shift(s.e))
    sel.current = { s: shift(s.s), e: shift(s.e), v: value }
  }, [value])

  return (
    <div className="os-notes-wrap">
      <textarea
        ref={ref}
        className="os-notes"
        data-testid="notes"
        placeholder="Klicken Sie, um Notizen hinzuzufügen"
        value={value}
        readOnly={ctl.readOnly}
        onSelect={(e) => {
          const t = e.currentTarget
          sel.current = { s: t.selectionStart, e: t.selectionEnd, v: t.value }
        }}
        onChange={(e) => {
          if (!ytext) return
          const d = applyTextDiff(value, e.target.value)
          if (!d) return
          ctl.model.transact(() => {
            if (d.del) ytext.delete(d.at, d.del)
            if (d.ins) ytext.insert(d.at, d.ins)
          })
          sel.current = { s: e.target.selectionStart, e: e.target.selectionEnd, v: e.target.value }
        }}
        onKeyDown={(e) => e.stopPropagation()}
      />
    </div>
  )
}
