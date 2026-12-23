import 'quill/dist/quill.core.css'
import '../styles.css'

import { useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react'

import { createSlidesToolset } from '../ai/toolset'
import { buildPdf, dataUrlToBytes } from '../io/pdf'
import { applyImport, importPptx } from '../io/pptxImport'
import { exportPptx } from '../io/pptxExport'
import { measureTextDom, renderSlidePng } from '../render/rasterize'
import type { EditorApi, EditorProps } from '../types'
import { CLIP_MARK, SlidesController } from './controller'
import { FindBar } from './FindBar'
import { Notes } from './Notes'
import { Present } from './Present'
import { SlideList } from './Rail'
import { Stage } from './Stage'

/*
 * <SlidesEditor> (contract in office/ARCHITECTURE.md): rail, stage, notes,
 * sorter, find/replace and present mode. The ribbon is the app shell's;
 * it calls api.run(command, args). Command names: README.md.
 */

export function readFileAsDataUrl(file: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const r = new FileReader()
    r.onload = () => resolve(String(r.result))
    r.onerror = () => reject(r.error)
    r.readAsDataURL(file)
  })
}

function imageSize(src: string): Promise<{ w: number; h: number }> {
  return new Promise((resolve) => {
    const img = new Image()
    img.onload = () => resolve({ w: img.naturalWidth || 400, h: img.naturalHeight || 300 })
    img.onerror = () => resolve({ w: 400, h: 300 })
    img.src = src
  })
}

export function rasterizeSvg(svg: string, w: number, h: number): Promise<string> {
  return new Promise((resolve, reject) => {
    const img = new Image()
    img.onload = () => {
      const c = document.createElement('canvas')
      c.width = w
      c.height = h
      c.getContext('2d')!.drawImage(img, 0, 0, w, h)
      resolve(c.toDataURL('image/png'))
    }
    img.onerror = () => reject(new Error('SVG konnte nicht gerendert werden'))
    img.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`
  })
}

export function createApi(ctl: SlidesController): EditorApi {
  const ai = createSlidesToolset(ctl.model, {
    render: (id) => renderSlidePng(ctl.deck(), id, { scale: 1 }),
    measure: measureTextDom,
    onBeforeChange: () => ctl.undo.stopCapturing(),
    onChange: () => ctl.undo.stopCapturing(),
  })
  return {
    run: (command, args) => ctl.run(command, args),
    getState: () => ctl.getState(),
    subscribe: (l) => ctl.subscribe(l),
    getStatus: () => ctl.getStatus(),
    ai,
    async importFile(data, format) {
      const f = format.toLowerCase().replace(/^\./, '')
      if (f !== 'pptx') throw new Error(`Format ${format} wird nicht unterstützt (nur pptx)`)
      const deck = await importPptx(data)
      ctl.stopEditing(false)
      applyImport(ctl.model, deck, ctl.model.localOrigin)
      ctl.selection = []
      ctl.goToSlide(ctl.model.slideIds()[0])
    },
    async exportFile(format) {
      const deck = ctl.deck()
      const f = format.toLowerCase().replace(/^\./, '')
      if (f === 'pptx') return exportPptx(deck, { rasterizeSvg })
      if (f === 'pdf') {
        const pages = []
        for (const s of deck.slides.filter((x) => !x.hidden)) {
          const url = await renderSlidePng(deck, s.id, { scale: 2, type: 'image/jpeg', quality: 0.92 })
          pages.push({ jpeg: dataUrlToBytes(url), px: { w: deck.size.w * 2, h: deck.size.h * 2 }, pt: { w: deck.size.w, h: deck.size.h } })
        }
        return new Blob([buildPdf(pages) as BlobPart], { type: 'application/pdf' })
      }
      if (f === 'png' || f.startsWith('png:')) {
        const n = f.startsWith('png:') ? Number(f.slice(4)) - 1 : deck.slides.findIndex((s) => s.id === ctl.slideId)
        const s = deck.slides[n]
        if (!s) throw new Error(`Folie ${n + 1} gibt es nicht`)
        const url = await renderSlidePng(deck, s.id, { scale: 2 })
        return new Blob([dataUrlToBytes(url) as BlobPart], { type: 'image/png' })
      }
      if (f === 'json') return new Blob([JSON.stringify(deck)], { type: 'application/json' })
      throw new Error(`Format ${format} wird nicht unterstützt`)
    },
  }
}

export function SlidesEditor({ doc, awareness, user, readOnly, mode, onReady }: EditorProps) {
  const ro = Boolean(readOnly) || mode === 'view'
  const ctl = useMemo(() => {
    const c = new SlidesController(doc, awareness, user, ro)
    if (c.model.isEmpty && !ro) {
      c.model.init()
      c.goToSlide(c.model.slideIds()[0])
    }
    return c
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [doc, awareness, user.id])
  ctl.readOnly = ro
  useSyncExternalStore(ctl.subscribe, ctl.getVersion)
  const api = useMemo(() => createApi(ctl), [ctl])
  const rootRef = useRef<HTMLDivElement>(null)
  const fileRef = useRef<HTMLInputElement>(null)
  const area = useRef<'stage' | 'rail'>('stage')
  const [, force] = useState(0)

  useEffect(() => {
    onReady?.(api)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [api])
  useEffect(() => () => ctl.destroy(), [ctl])

  ctl.pickImage = () => fileRef.current?.click()

  const insertImageFile = async (file: File) => {
    const src = await readFileAsDataUrl(file)
    const { w, h } = await imageSize(src)
    ctl.run('insert.image', { src, width: w, height: h })
  }

  const onKeyDown = (e: React.KeyboardEvent) => {
    const k = e.key
    const mod = e.ctrlKey || e.metaKey
    const lower = k.toLowerCase()
    if (ctl.editingId) {
      if (k === 'Escape') {
        e.preventDefault()
        ctl.stopEditing()
        rootRef.current?.focus()
      } else if (mod && (lower === 'z' || lower === 'y')) {
        e.preventDefault()
        e.stopPropagation()
        ctl.run(lower === 'y' || e.shiftKey ? 'edit.redo' : 'edit.undo')
      }
      return
    }
    if ((e.target as HTMLElement).closest('input, textarea, [contenteditable="true"]')) return
    const run = (cmd: string, args?: unknown) => {
      e.preventDefault()
      ctl.run(cmd, args)
    }
    const sel = ctl.selection.length > 0
    if (mod) {
      if (lower === 'z') return run(e.shiftKey ? 'edit.redo' : 'edit.undo')
      if (lower === 'y') return run('edit.redo')
      if (lower === 'a') return run('edit.selectAll')
      if (lower === 'd') return run(area.current === 'rail' || !sel ? 'slide.duplicate' : 'edit.duplicate')
      if (lower === 'g') return run(e.shiftKey ? 'arrange.ungroup' : 'arrange.group')
      if (lower === 'm') return run('slide.add')
      if (lower === 'f') return run('find.open')
      if (lower === 'h') return run('find.open', { replace: true })
      if (lower === 'b') return run('text.bold')
      if (lower === 'i') return run('text.italic')
      if (lower === 'u') return run('text.underline')
      if (k === ']' || k === '}') return run(e.shiftKey ? 'arrange.front' : 'arrange.forward')
      if (k === '[' || k === '{') return run(e.shiftKey ? 'arrange.back' : 'arrange.backward')
      if (k === '+' || k === '=') return run('view.zoomIn')
      if (k === '-') return run('view.zoomOut')
      if (k === '0') return run('view.zoom', { value: 'fit' })
      return
    }
    if (k === 'F5') return run('present.start', { from: e.shiftKey ? 'current' : 0 })
    if (k === 'Escape') return run('edit.deselect')
    if (k === 'Delete' || k === 'Backspace') {
      if (sel && area.current === 'stage') return run('edit.delete')
      if (area.current === 'rail' || ctl.view === 'sorter') return run('slide.delete')
      return
    }
    if (k.startsWith('Arrow') && sel && area.current === 'stage') {
      const step = e.shiftKey ? 10 : 1
      const dx = k === 'ArrowLeft' ? -step : k === 'ArrowRight' ? step : 0
      const dy = k === 'ArrowUp' ? -step : k === 'ArrowDown' ? step : 0
      return run('edit.nudge', { dx, dy })
    }
    if (k === 'ArrowDown' || k === 'ArrowRight' || k === 'PageDown') return run('slide.next')
    if (k === 'ArrowUp' || k === 'ArrowLeft' || k === 'PageUp') return run('slide.prev')
    if ((k === 'Enter' || k === 'F2') && ctl.selection.length === 1) return run('edit.text')
    if (k === 'Tab') {
      const els = ctl.currentSlide()?.elements ?? []
      if (!els.length) return
      const i = els.findIndex((x) => x.id === ctl.selection[0])
      const next = els[(i + (e.shiftKey ? -1 : 1) + els.length) % els.length]
      e.preventDefault()
      ctl.select([next.id])
    }
  }

  const onCopy = (e: React.ClipboardEvent) => {
    if (ctl.editingId || (e.target as HTMLElement).closest('input, textarea')) return
    e.preventDefault()
    e.clipboardData.setData('text/plain', ctl.clipboardText())
  }
  const onCut = (e: React.ClipboardEvent) => {
    if (ctl.editingId || ctl.readOnly || (e.target as HTMLElement).closest('input, textarea')) return
    onCopy(e)
    if (ctl.selection.length) ctl.deleteSelection()
    else ctl.run('slide.delete')
  }
  const onPaste = (e: React.ClipboardEvent) => {
    if (ctl.editingId || ctl.readOnly || (e.target as HTMLElement).closest('input, textarea')) return
    e.preventDefault()
    const file = [...e.clipboardData.files].find((f) => f.type.startsWith('image/'))
    if (file) {
      void insertImageFile(file)
      return
    }
    const text = e.clipboardData.getData('text/plain')
    if (text.startsWith(CLIP_MARK)) {
      try {
        ctl.paste(JSON.parse(text.slice(CLIP_MARK.length)))
      } catch {
        ctl.paste()
      }
    } else if (text.trim()) ctl.run('insert.text', { text, noEdit: true })
    else ctl.paste()
  }

  const onDrop = (e: React.DragEvent) => {
    const file = [...e.dataTransfer.files].find((f) => f.type.startsWith('image/'))
    if (!file || ctl.readOnly) return
    e.preventDefault()
    void insertImageFile(file)
  }

  return (
    <div
      ref={rootRef}
      className="os-root"
      tabIndex={0}
      data-testid="slides-editor"
      data-user={user.name}
      onKeyDown={onKeyDown}
      onCopy={onCopy}
      onCut={onCut}
      onPaste={onPaste}
      onDragOver={(e) => e.dataTransfer.types.includes('Files') && e.preventDefault()}
      onDrop={onDrop}
    >
      <div className="os-body">
        {ctl.view === 'normal' ? (
          <>
            <div
              className="os-rail"
              onPointerDownCapture={() => {
                area.current = 'rail'
              }}
            >
              <SlideList ctl={ctl} layout="rail" />
            </div>
            <div
              className="os-main"
              onPointerDownCapture={() => {
                area.current = 'stage'
              }}
            >
              <Stage ctl={ctl} />
              {ctl.notesOpen && <Notes ctl={ctl} />}
            </div>
          </>
        ) : (
          <div
            className="os-sorter"
            onPointerDownCapture={() => {
              area.current = 'rail'
            }}
          >
            <SlideList ctl={ctl} layout="grid" />
          </div>
        )}
      </div>
      {ctl.find && <FindBar ctl={ctl} />}
      {ctl.present && <Present ctl={ctl} />}
      <input
        ref={fileRef}
        type="file"
        accept="image/*"
        hidden
        data-testid="image-input"
        onChange={(e) => {
          const f = e.target.files?.[0]
          if (f) void insertImageFile(f)
          e.target.value = ''
          force((n) => n + 1)
        }}
      />
    </div>
  )
}
