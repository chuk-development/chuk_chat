import 'quill/dist/quill.core.css'
import { prepareImageBytes } from '../security/image'
import '../styles.css'

import { LayoutTemplate, X } from 'lucide-react'
import { useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react'

import { createSlidesToolset } from '../ai/toolset'
import { buildPdf, dataUrlToBytes } from '../io/pdf'
import { exportVectorPdf } from '../io/pdfVector'
import { type ImportedDeck, applyImport } from '../io/pptxImport'
import { runPptxImport } from '../io/importRunner'
import { exportPptx } from '../io/pptxExport'
import { BlobContext, isBlobRef, resolveDeckRefs } from '../render/blobs'
import { measureTextDom, renderSlidePng } from '../render/rasterize'
import type { BlobStore, EditorApi, EditorProps } from '../types'
import { type SlidesCommentsApi, commentsApi } from './commentsApi'
import { CLIP_MARK, SlidesController } from './controller'
import { Dialogs } from './Dialogs'
import { FindBar } from './FindBar'
import { Notes } from './Notes'
import { SidePanel } from './Panels'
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

export function imageSize(src: string): Promise<{ w: number; h: number }> {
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

/** Move the data-URL pictures of an imported deck into the blob store (refs in the Y.Doc). */
async function importToBlobs(deck: ImportedDeck, blobs: BlobStore): Promise<ImportedDeck> {
  const seen = new Map<string, Promise<string>>()
  const put = (src: string) => {
    if (!src.startsWith('data:')) return Promise.resolve(src)
    let p = seen.get(src)
    if (!p) {
      const mime = /^data:([^;,]+)/.exec(src)?.[1] ?? 'application/octet-stream'
      p = blobs.put(dataUrlToBytes(src), mime)
      seen.set(src, p)
    }
    return p
  }
  const els = async (list: ImportedDeck['slides'][number]['elements']) => Promise.all(list.map(async (e) => (e.src ? { ...e, src: await put(e.src) } : e)))
  return {
    ...deck,
    slides: await Promise.all(deck.slides.map(async (s) => ({ ...s, elements: await els(s.elements), ...(s.background?.image ? { background: { ...s.background, image: await put(s.background.image) } } : {}) }))),
    ...(deck.layouts ? { layouts: await Promise.all(deck.layouts.map(async (l) => ({ ...l, elements: await els(l.elements) }))) } : {}),
  }
}

/** Raster PDF (one JPEG page per slide): the fallback when the vector PDF fails. */
async function rasterPdf(deck: ReturnType<SlidesController['deck']>): Promise<Blob> {
  const pages = []
  for (const s of deck.slides.filter((x) => !x.hidden)) {
    const url = await renderSlidePng(deck, s.id, { scale: 2, type: 'image/jpeg', quality: 0.92 })
    pages.push({ jpeg: dataUrlToBytes(url), px: { w: Math.round(deck.size.w * 2), h: Math.round(deck.size.h * 2) }, pt: { w: deck.size.w, h: deck.size.h } })
  }
  return new Blob([buildPdf(pages) as BlobPart], { type: 'application/pdf' })
}

export function createApi(ctl: SlidesController): EditorApi & { comments: SlidesCommentsApi } {
  const ai = createSlidesToolset(ctl.model, {
    render: async (id) => renderSlidePng(await resolveDeckRefs(ctl.deck(), ctl.blobs), id, { scale: 1 }),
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
    comments: commentsApi(ctl),
    async importFile(data, format) {
      const f = format.toLowerCase().replace(/^\./, '')
      if (f !== 'pptx') throw new Error(`Format ${format} wird nicht unterstützt (nur pptx)`)
      // Limits, time budget and a worker: io/importRunner.ts (German ImportLimitError on hostile files).
      let deck = await runPptxImport(data)
      if (ctl.blobs) deck = await importToBlobs(deck, ctl.blobs)
      ctl.stopEditing(false)
      if (ctl.view === 'master') ctl.leaveMaster()
      applyImport(ctl.model, deck, ctl.model.localOrigin)
      ctl.selection = []
      ctl.goToSlide(ctl.model.slideIds()[0])
    },
    async exportFile(format) {
      const deck = await resolveDeckRefs(ctl.deck(), ctl.blobs)
      const f = format.toLowerCase().replace(/^\./, '')
      if (f === 'pptx') return exportPptx(deck, { rasterizeSvg })
      if (f === 'pdf:raster') return rasterPdf(deck)
      if (f === 'pdf' || f === 'pdf:vector') {
        try {
          return await exportVectorPdf(deck)
        } catch (e) {
          if (f === 'pdf:vector') throw e
          return rasterPdf(deck)
        }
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

export function SlidesEditor({ doc, awareness, user, readOnly, mode, onReady, blobs }: EditorProps) {
  const ro = Boolean(readOnly) || mode === 'view' || mode === 'comment'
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
  ctl.commentOnly = !readOnly && mode === 'comment'
  ctl.blobs = blobs
  useSyncExternalStore(ctl.subscribe, ctl.getVersion)
  const api = useMemo(() => createApi(ctl), [ctl])
  const rootRef = useRef<HTMLDivElement>(null)
  const fileRef = useRef<HTMLInputElement>(null)
  const videoRef = useRef<HTMLInputElement>(null)
  const replaceRef = useRef<HTMLInputElement>(null)
  const area = useRef<'stage' | 'rail'>('stage')
  const [, force] = useState(0)
  const [toast, setToast] = useState('')

  useEffect(() => {
    let t: ReturnType<typeof setTimeout> | undefined
    const on = (e: Event) => {
      setToast(String((e as CustomEvent).detail ?? ''))
      clearTimeout(t)
      t = setTimeout(() => setToast(''), 3000)
    }
    window.addEventListener('os-error', on)
    return () => window.removeEventListener('os-error', on)
  }, [])

  useEffect(() => {
    onReady?.(api)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [api])
  useEffect(() => () => ctl.destroy(), [ctl])

  ctl.pickImage = () => fileRef.current?.click()
  ctl.pickVideo = () => videoRef.current?.click()
  ctl.pickReplace = () => replaceRef.current?.click()

  /** Picture as a blob store ref (encrypted) when the app gives a store, else as a data URL. */
  const storeFile = async (input: File): Promise<{ src: string; w: number; h: number }> => {
    let file: Blob = input
    if (input.type.startsWith('image/') || /\.svg$/i.test(input.name)) {
      // Header size checked before the browser decodes it (decode bombs), SVG sanitised (scripts, external refs).
      const img = prepareImageBytes(new Uint8Array(await input.arrayBuffer()), input.type || 'image/png')
      file = new Blob([img.bytes as BlobPart], { type: img.mime })
    }
    const local = URL.createObjectURL(file)
    try {
      const { w, h } = file.type.startsWith('image/') ? await imageSize(local) : { w: 640, h: 360 }
      const src = blobs ? await blobs.put(file, file.type || 'application/octet-stream') : await readFileAsDataUrl(file)
      return { src, w, h }
    } finally {
      URL.revokeObjectURL(local)
    }
  }

  const insertImageFile = async (file: File) => {
    const { src, w, h } = await storeFile(file)
    ctl.run('insert.image', { src, width: w, height: h })
  }

  const fail = (e: unknown) => window.dispatchEvent(new CustomEvent('os-error', { detail: (e as Error).message }))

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
    if ((e.target as HTMLElement).closest('input, textarea, select, [contenteditable="true"]')) return
    const run = (cmd: string, args?: unknown) => {
      e.preventDefault()
      try {
        ctl.run(cmd, args)
      } catch (err) {
        fail(err)
      }
    }
    if (k === 'Escape' && (ctl.painter || ctl.cropId || ctl.preview || ctl.tableSel)) {
      e.preventDefault()
      if (ctl.painter) ctl.run('format.painter')
      else if (ctl.cropId) ctl.run('image.crop', { on: false })
      else if (ctl.preview) ctl.run('preview.stop')
      else {
        ctl.tableSel = undefined
        ctl.changed()
      }
      return
    }
    const sel = ctl.selection.length > 0
    if (mod) {
      if (e.altKey && lower === 'm') return run('insert.comment')
      if (e.shiftKey && lower === 'c') return run('format.painter')
      if (e.shiftKey && lower === 'v') return ctl.painter ? run('format.painter', { apply: ctl.selection }) : undefined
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
    if ((k === 'Enter' || k === 'F2') && ctl.selection.length === 1) {
      const el = ctl.selectedElements()[0]
      if (el?.type === 'table') return run('table.editCell', { id: el.id, r: ctl.tableSel?.r0 ?? 0, c: ctl.tableSel?.c0 ?? 0 })
      return run('edit.text')
    }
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
      void insertImageFile(file).catch(fail)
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
    void insertImageFile(file).catch(fail)
  }

  return (
    <BlobContext.Provider value={blobs}>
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
        {ctl.view !== 'sorter' ? (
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
              {ctl.view === 'master' && <MasterBar ctl={ctl} />}
              <Stage ctl={ctl} />
              {ctl.notesOpen && ctl.view !== 'master' && <Notes ctl={ctl} />}
            </div>
            <SidePanel ctl={ctl} />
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
      <Dialogs ctl={ctl} />
      {toast && (
        <div className="os-toast" role="status" data-testid="toast">
          {toast}
        </div>
      )}
      <input
        ref={fileRef}
        type="file"
        accept="image/*"
        hidden
        data-testid="image-input"
        onChange={(e) => {
          const f = e.target.files?.[0]
          if (f) void insertImageFile(f).catch(fail)
          e.target.value = ''
          force((n) => n + 1)
        }}
      />
      <input
        ref={videoRef}
        type="file"
        accept="video/*"
        hidden
        data-testid="video-input"
        onChange={(e) => {
          const f = e.target.files?.[0]
          e.target.value = ''
          if (!f) return
          void (async () => {
            const src = blobs ? await blobs.put(f, f.type || 'video/mp4') : await readFileAsDataUrl(f)
            ctl.run('insert.video', { src })
          })().catch(fail)
        }}
      />
      <input
        ref={replaceRef}
        type="file"
        accept="image/*"
        hidden
        data-testid="replace-input"
        onChange={(e) => {
          const f = e.target.files?.[0]
          e.target.value = ''
          if (!f) return
          void storeFile(f)
            .then(({ src, w, h }) => ctl.run('image.replace', { src, width: w, height: h }))
            .catch(fail)
        }}
      />
    </div>
    </BlobContext.Provider>
  )
}

const ADD_PLACEHOLDERS: [string, string][] = [
  ['title', 'Titel'],
  ['subtitle', 'Untertitel'],
  ['body', 'Text'],
  ['image', 'Bild'],
  ['date', 'Datum'],
  ['footer', 'Fußzeile'],
  ['number', 'Foliennummer'],
]

function MasterBar({ ctl }: { ctl: SlidesController }) {
  const cur = ctl.currentSlide()
  return (
    <div className="os-master-bar" data-testid="master-bar">
      <LayoutTemplate size={16} />
      <b>Folienmaster</b>
      <span className="os-muted">{cur?.masterKind === 'master' ? 'Elemente hier erscheinen auf allen Folien.' : `Layout „${cur?.name ?? ''}“: Platzhalter und Grafik für neue Folien.`}</span>
      <span className="os-spacer" />
      <button type="button" className="os-btn" disabled={ctl.readOnly} onClick={() => ctl.run('master.addLayout')}>
        Layout einfügen
      </button>
      <select className="os-select" aria-label="Platzhalter einfügen" value="" disabled={ctl.readOnly} onChange={(e) => e.target.value && ctl.run('master.addPlaceholder', { role: e.target.value })}>
        <option value="">Platzhalter einfügen</option>
        {ADD_PLACEHOLDERS.map(([k, v]) => (
          <option key={k} value={k}>
            {v}
          </option>
        ))}
      </select>
      {cur?.masterKind === 'layout' && (
        <button type="button" className="os-btn" disabled={ctl.readOnly} onClick={() => ctl.run('master.renameLayout', { id: cur.layout })}>
          Umbenennen
        </button>
      )}
      <button type="button" className="os-btn is-primary" data-testid="master-close" onClick={() => ctl.run('master.close')}>
        <X size={14} /> Masteransicht schließen
      </button>
    </div>
  )
}

export { isBlobRef }
export type { SlidesCommentsApi }
