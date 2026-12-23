import Quill from 'quill'
import { useEffect, useRef } from 'react'
import { QuillBinding } from 'y-quill'
import type * as Y from 'yjs'

import type { SlideElement, Theme } from '../model/schema'
import { textBoxStyle } from '../render/SlideView'
import { caretOf } from './carets'
import type { SlidesController } from './controller'

/*
 * In-place rich text editor: Quill 2 bound to the element's Y.Text with
 * y-quill. It sits exactly where the static text body was, with the same
 * box style and CSS, so the text does not jump when editing starts.
 */

let registered = false
function registerFormats() {
  if (registered) return
  registered = true
  const Parchment = Quill.import('parchment') as typeof import('parchment')
  const size = new Parchment.StyleAttributor('size', 'font-size', { scope: Parchment.Scope.INLINE })
  const font = new Parchment.StyleAttributor('font', 'font-family', { scope: Parchment.Scope.INLINE })
  Quill.register({ 'formats/size': size, 'formats/font': font }, true)
}

export function TextEditor({ ctl, el, theme, slideId }: { ctl: SlidesController; el: SlideElement; theme: Theme; slideId: string }) {
  const host = useRef<HTMLDivElement>(null)
  const outer = useRef<HTMLDivElement>(null)
  const fit = useRef<HTMLDivElement>(null)
  const elRef = useRef(el)
  elRef.current = el

  useEffect(() => {
    registerFormats()
    const ytext = ctl.model.yText(slideId, el.id) as Y.Text | undefined
    if (!host.current || !ytext) return
    const quill = new Quill(host.current, {
      modules: { toolbar: false, history: { maxStack: 1, userOnly: true } },
      formats: ['bold', 'italic', 'underline', 'strike', 'color', 'size', 'font', 'link', 'align', 'list', 'indent'],
      placeholder: el.placeholder ? el.hint : '',
    })
    quill.root.classList.add('os-text')
    quill.root.setAttribute('spellcheck', ctl.spellcheck ? 'true' : 'false')
    quill.root.setAttribute('lang', 'de')
    const binding = new QuillBinding(ytext, quill)
    ctl.undo.addTrackedOrigin(binding)
    ctl.quill = quill
    // Caret at the end, everything selected for placeholders with text.
    quill.focus({ preventScroll: true })
    quill.setSelection(Math.max(0, quill.getLength() - 1), 0, 'silent')

    const refit = () => {
      const o = outer.current
      const f = fit.current
      const cur = elRef.current
      if (!o || !f) return
      if (cur.autofit === 'shrink') {
        f.style.width = '100%'
        f.style.transform = ''
        const H = o.clientHeight
        const W = o.clientWidth
        if (f.scrollHeight > H + 0.5) {
          let lo = 0.25
          let hi = 1
          for (let i = 0; i < 8; i++) {
            const s = (lo + hi) / 2
            f.style.width = `${W / s}px`
            if (f.scrollHeight * s <= H) lo = s
            else hi = s
          }
          f.style.width = `${W / lo}px`
          f.style.transform = `scale(${lo})`
          f.style.transformOrigin = '0 0'
        }
      } else if (cur.autofit === 'resize') {
        const pad = cur.padding ?? 6
        const need = Math.ceil(f.scrollHeight + pad * 2)
        if (need > cur.h + 0.5 || need < cur.h - 0.5) ctl.model.updateElement(slideId, cur.id, { h: need })
      }
    }
    // Publish the caret (Y relative positions) so others see it in this box.
    const publishCaret = () => {
      const r = quill.getSelection(false)
      if (r) ctl.publish(caretOf(ytext, el.id, r.index, r.length))
    }
    const onChange = (_d: unknown, _o: unknown, source: string) => {
      if (source === 'user') requestAnimationFrame(refit)
      publishCaret()
      ctl.changed()
    }
    const onSel = () => {
      publishCaret()
      ctl.changed()
    }
    requestAnimationFrame(publishCaret)
    quill.on('text-change', onChange)
    quill.on('selection-change', onSel)
    requestAnimationFrame(refit)
    return () => {
      quill.off('text-change', onChange)
      quill.off('selection-change', onSel)
      ctl.undo.removeTrackedOrigin(binding)
      binding.destroy()
      if (ctl.quill === quill) ctl.quill = undefined
    }
    // One editor per element id; the element's other props update the box style below.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ctl, el.id, slideId])

  const style = textBoxStyle(el, theme, el.type === 'shape' ? 'middle' : 'top')
  const defaultCenter = el.type === 'shape'
  return (
    <div
      className="os-el os-editing"
      data-editing="true"
      data-edit-id={el.id}
      style={{ position: 'absolute', left: el.x, top: el.y, width: el.w, height: el.h, transform: el.rot ? `rotate(${el.rot}deg)` : undefined, zIndex: 2 }}
      onPointerDown={(e) => e.stopPropagation()}
      onDoubleClick={(e) => e.stopPropagation()}
    >
      <div ref={outer} className="os-textbox" style={{ ...style, overflow: 'visible' }}>
        <div ref={fit} className="os-fit" style={defaultCenter ? { textAlign: 'center' } : undefined}>
          <div ref={host} />
        </div>
      </div>
    </div>
  )
}
