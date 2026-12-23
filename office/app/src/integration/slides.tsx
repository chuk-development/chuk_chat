/*
 * Adapter for @office/slides: rail, stage, notes and present mode of the
 * package, its commands mapped to the shell's ids. Comments: shell threads
 * in the Y.Doc anchored to "Folie n" (the package has no comment model yet).
 */
import { LAYOUTS, SlidesEditor as Real, THEMES, type EditorApi as PkgApi } from '@office/slides'
import * as SlidesPkg from '@office/slides'
import { useCallback, useEffect, useRef } from 'react'
import { toast } from 'sonner'
import { t, trLabel } from '@/lib/i18n'
import type * as Y from 'yjs'

import { askChoice, askText } from '@/components/shell/Ask'

import { clipboardPaste, FOLGT, fontName, num, pickFile, wrapApi, type Args, type HandlerCtx } from './adapter'
import { editorComments, mergedComments, shellComments, type CommentsApi, type PkgThread } from './comments'
import { followDom } from './follow'
import type { AppEditorApi, AppEditorProps } from './types'

const LAYOUT_IN: Record<string, string> = { title: 'titel', titleContent: 'titel-inhalt', twoContent: 'zwei-spalten', section: 'abschnitt', blank: 'leer' }
const LAYOUT_OUT: Record<string, string> = Object.fromEntries(Object.entries(LAYOUT_IN).map(([k, v]) => [v, k]))

/**
 * Comments: the package's own model when it has one (same shape and
 * commands as @office/docs: export listComments + state.comments), plus
 * the older shell threads (map "officeComments"); else shell threads only.
 */
function commentsFor(doc: Y.Doc, pkg: PkgApi, onFocus: (anchor: string) => void): CommentsApi {
  const legacy = shellComments(doc, onFocus)
  const list = (SlidesPkg as unknown as Record<string, unknown>).listComments as ((d: Y.Doc) => PkgThread[]) | undefined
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
  const shape = (s: string) => (_a: Args, c: HandlerCtx) => c.run('insert.shape', { shape: s })
  return {
    'edit.undo': r('edit.undo'),
    'edit.redo': r('edit.redo'),
    'clipboard.cut': r('edit.cut'),
    'clipboard.copy': r('edit.copy'),
    'clipboard.paste': (_a: Args, c: HandlerCtx) => {
      if (c.pkgState().editingText) return clipboardPaste((t) => document.execCommand('insertText', false, t))
      c.run('edit.paste')
    },
    'format.painter': FOLGT,
    'edit.find': (a: Args, c: HandlerCtx) => {
      c.run('find.open')
      if (a.query) c.run('find.set', { query: a.query })
    },
    'edit.findNext': (a: Args, c: HandlerCtx) => {
      if (a.query) c.run('find.set', { query: a.query })
      c.run('find.next')
    },
    'edit.replace': r('find.open', () => ({ replace: true })),
    'edit.select': r('edit.selectAll'),
    'edit.selectAll': r('edit.selectAll'),
    'format.bold': r('text.bold'),
    'format.italic': r('text.italic'),
    'format.underline': r('text.underline'),
    'format.strike': r('text.strike'),
    'format.fontFamily': r('text.font', (a) => ({ font: a.value })),
    'format.fontSize': r('text.size', (a) => ({ size: a.value })),
    'format.fontGrow': r('text.grow'),
    'format.fontShrink': r('text.shrink'),
    'format.color': r('text.color', (a) => ({ color: a.value ?? '$text' })),
    'format.clear': FOLGT,
    'insert.link': async (a: Args, c: HandlerCtx) => {
      if (!(c.pkgState().selection as string[]).length) throw new Error(t('adapter.selectElementFirst'))
      const url = (a.url as string | undefined) ?? (await askText({ title: trLabel('Link'), label: t('adapter.address'), initial: 'https://' }))
      if (url != null) c.run('element.link', { url })
    },
    'insert.comment': () => {},
    'insert.image': async (a: Args, c: HandlerCtx) => {
      if (a.src) return c.run('insert.image', { src: a.src })
      const f = await pickFile('image/*')
      if (!f) return
      const src = await new Promise<string>((res, rej) => {
        const fr = new FileReader()
        fr.onload = () => res(String(fr.result))
        fr.onerror = () => rej(fr.error)
        fr.readAsDataURL(f)
      })
      const img = new Image()
      img.src = src
      await img.decode().catch(() => {})
      c.run('insert.image', { src, width: img.naturalWidth || 400, height: img.naturalHeight || 300 })
    },
    'insert.table': r('insert.table', (a) => ({ rows: a.rows ?? 3, cols: a.cols ?? 3 })),
    'insert.shape': r('insert.shape', (a) => ({ shape: a.shape ?? 'rect' })),
    'insert.symbol': FOLGT,
    'review.spelling': FOLGT,
    'review.prevComment': () => {},
    'review.nextComment': () => {},
    'view.zoom': r('view.zoom', (a) => ({ value: Number(a.value ?? 100) / 100 })),
    'view.mode': (a: Args, c: HandlerCtx) => {
      const v = String(a.value)
      if (v === 'sorter') c.run('view.sorter')
      else if (v === 'show') c.run('present.start', { from: 'current' })
      else c.run('view.normal')
    },
    'view.followUser': () => {},
    'slide.new': r('slide.add', (a) => ({ layout: LAYOUT_IN[String(a.layout ?? 'titleContent')] ?? 'titel-inhalt' })),
    'slide.layout': async (a: Args, c: HandlerCtx) => {
      const v = await askChoice({ title: trLabel('Layout'), options: LAYOUTS.map((l) => ({ value: l.id, label: l.name })) })
      void a
      if (v) c.run('slide.layout', { layout: v })
    },
    'slide.reset': (_a: Args, c: HandlerCtx) => {
      const l = c.pkgState().layout
      if (l) c.run('slide.layout', { layout: l })
    },
    'slide.section': FOLGT,
    'slide.duplicate': r('slide.duplicate'),
    'slide.delete': r('slide.delete'),
    'slide.select': r('slide.goto', (a) => ({ index: Number(a.value ?? 1) - 1 })),
    'paragraph.bulletList': r('text.list', () => ({ list: 'bullet' })),
    'paragraph.orderedList': r('text.list', () => ({ list: 'ordered' })),
    'paragraph.align': r('text.align', (a) => ({ align: a.value })),
    'draw.rect': shape('rect'),
    'draw.ellipse': shape('ellipse'),
    'draw.triangle': shape('triangle'),
    'draw.arrow': shape('arrow'),
    'draw.line': shape('line'),
    'insert.textbox': r('insert.text', () => ({ text: 'Text' })),
    'arrange.order': async (a: Args, c: HandlerCtx) => {
      const v =
        (a.value as string | undefined) ??
        (await askChoice({
          title: trLabel('Anordnen'),
          options: [
            { value: 'front', label: t('adapter.toFront') },
            { value: 'forward', label: t('adapter.forward') },
            { value: 'backward', label: t('adapter.backward') },
            { value: 'back', label: t('adapter.toBack') },
          ],
        }))
      if (v) c.run(`arrange.${v}`)
    },
    'arrange.quickStyle': FOLGT,
    'arrange.group': r('arrange.group'),
    'insert.footer': FOLGT,
    'insert.slideNumber': FOLGT,
    'insert.video': FOLGT,
    'insert.icon': FOLGT,
    'design.theme': async (_a: Args, c: HandlerCtx) => {
      const v = await askChoice({ title: trLabel('Entwurf'), options: THEMES.map((th) => ({ value: th.id, label: th.name })) })
      if (v) c.run('theme.apply', { id: v })
    },
    'design.variant': FOLGT,
    'design.slideSize': async (_a: Args, c: HandlerCtx) => {
      const v = await askChoice({
        title: trLabel('Foliengröße'),
        options: [
          { value: '16:9', label: t('adapter.wide'), sample: '16:9' },
          { value: '4:3', label: trLabel('Standard'), sample: '4:3' },
        ],
      })
      if (v) c.run('deck.ratio', { ratio: v })
    },
    'design.background': async (_a: Args, c: HandlerCtx) => {
      const v = await askText({ title: trLabel('Hintergrund'), label: t('adapter.color'), initial: '#ffffff', description: t('adapter.colorText') })
      if (v == null) return
      c.run('slide.background', v.trim() ? { color: v.trim() } : { reset: true })
    },
    'transition.set': (a: Args, c: HandlerCtx) => {
      const v = String(a.value)
      if (v !== 'none' && v !== 'fade' && v !== 'push') return void toast(t('adapter.transitionSoon', { v }), { description: t('adapter.transitionText') })
      c.run('slide.transition', { type: v })
    },
    'transition.preview': FOLGT,
    'transition.duration': async (_a: Args, c: HandlerCtx) => {
      const v = await askText({ title: t('adapter.transitionDuration'), label: t('adapter.seconds'), initial: '0,5' })
      const s = v ? Number(v.replace(',', '.')) : NaN
      if (!Number.isFinite(s)) return
      const type = String(c.pkgState().transition ?? 'fade')
      c.run('slide.transition', { type: type === 'none' ? 'fade' : type, duration: Math.round(s * 1000) })
    },
    'transition.onClick': FOLGT,
    'transition.applyAll': (_a: Args, c: HandlerCtx) => c.run('slide.transition', { type: String(c.pkgState().transition ?? 'none'), all: true }),
    'animation.set': (a: Args, c: HandlerCtx) => {
      const v = String(a.value)
      if (v !== 'none' && v !== 'appear' && v !== 'fade') return void toast(t('adapter.animationSoon', { v }), { description: t('adapter.animationText') })
      if (!(c.pkgState().selection as string[]).length) throw new Error(t('adapter.selectElementFirst'))
      c.run('element.animation', { type: v })
    },
    'animation.preview': FOLGT,
    'animation.pane': FOLGT,
    'animation.start': FOLGT,
    'animation.duration': FOLGT,
    'animation.delay': FOLGT,
    'show.fromStart': r('present.start', () => ({ from: 0 })),
    'show.fromCurrent': r('present.start', () => ({ from: 'current' })),
    'show.setup': FOLGT,
    'show.rehearse': FOLGT,
    'show.presenterView': r('present.start', () => ({ from: 'current', presenter: true })),
    'view.notes': r('view.notes'),
    'view.ruler': FOLGT,
    'view.gridlines': FOLGT,
  }
}

function mapState(s: Record<string, unknown>): Record<string, unknown> {
  const zoom = num(s.zoom, 1) ?? 1
  return {
    bold: !!s.bold,
    italic: !!s.italic,
    underline: !!s.underline,
    strike: !!s.strike,
    fontFamily: fontName(s.fontFamily),
    fontSize: s.fontSize !== undefined ? Math.round(Number(s.fontSize)) : undefined,
    color: s.color ?? null,
    align: s.align ?? 'left',
    bulletList: s.list === 'bullet',
    orderedList: s.list === 'ordered',
    layout: LAYOUT_OUT[String(s.layout)] ?? s.layout,
    slide: Number(s.slideIndex ?? 0) + 1,
    transition: s.transition ?? 'none',
    animation: s.animation ?? 'none',
    notes: !!s.notesOpen,
    designTheme: s.theme,
    slideSize: s.ratio,
    viewMode: s.presenting ? 'show' : s.view === 'sorter' ? 'sorter' : 'normal',
    presenterView: false,
    zoom: Math.round(zoom * 100),
    canUndo: !!s.canUndo,
    canRedo: !!s.canRedo,
  }
}

export function SlidesEditor(props: AppEditorProps) {
  const { onReady, doc, awareness } = props
  const followRef = useRef<() => void>(() => {})
  useEffect(() => () => followRef.current(), [])
  const onPkg = useCallback(
    (pkg: PkgApi) => {
      let following: number | null = null
      const api: AppEditorApi = wrapApi(pkg, {
        app: 'slides',
        commands: commands(),
        mapState,
        mapStatus: (s) => ({ ...s, language: 'Deutsch (Deutschland)' }),
        importFormats: ['pptx'],
        exportFormats: ['pptx', 'pdf', 'png'],
        comments: commentsFor(doc, pkg, (anchor) => {
          const n = Number(/(\d+)/.exec(anchor)?.[1] ?? 0)
          if (n > 0) pkg.run('slide.goto', { index: n - 1 })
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
                    const slide = (st.slides as { slide?: string } | undefined)?.slide
                    if (slide && pkg.getState().slideId !== slide) pkg.run('slide.goto', { id: slide })
                  },
                )
        },
      })
      onReady?.(api)
    },
    [onReady, doc, awareness],
  )
  return (
    <div className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden" data-editor="slides">
      <Real doc={props.doc} awareness={props.awareness} user={props.user} readOnly={props.readOnly} mode={props.mode} onReady={onPkg} />
    </div>
  )
}
