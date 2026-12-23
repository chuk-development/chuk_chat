/*
 * Adapter for @office/slides: rail, stage, notes and present mode of the
 * package, its commands mapped to the shell's ids. Comments: shell threads
 * in the Y.Doc anchored to "Folie n" (the package has no comment model yet).
 */
import { LAYOUTS, SlidesEditor as Real, THEMES, type EditorApi as PkgApi } from '@office/slides'
import * as SlidesPkg from '@office/slides'
import { useCallback, useEffect, useRef } from 'react'
import { t, trLabel } from '@/lib/i18n'
import type * as Y from 'yjs'

import { askChoice, askText } from '@/components/shell/Ask'

import { clipboardPaste, fontName, num, wrapApi, type Args, type HandlerCtx } from './adapter'
import { editorComments, mergedComments, shellComments, type CommentsApi, type PkgThread } from './comments'
import { followDom } from './follow'
import type { AppEditorApi, AppEditorProps } from './types'

const LAYOUT_IN: Record<string, string> = { title: 'titel', titleContent: 'titel-inhalt', twoContent: 'zwei-spalten', section: 'abschnitt', blank: 'leer' }
const LAYOUT_OUT: Record<string, string> = Object.fromEntries(Object.entries(LAYOUT_IN).map(([k, v]) => [v, k]))

/**
 * Comments: the package's own model (`api.comments`, anchored to an element
 * or the slide) plus the older shell threads (map "officeComments") until
 * `comments.migrate` has moved them in; without a package model, shell threads only.
 */
function commentsFor(doc: Y.Doc, pkg: PkgApi, onFocus: (anchor: string) => void): CommentsApi {
  const legacy = shellComments(doc, onFocus)
  const own = (pkg as { comments?: CommentsApi }).comments
  if (own && typeof own.list === 'function') return mergedComments(own, legacy)
  const list = (SlidesPkg as unknown as Record<string, unknown>).listComments as ((d: Y.Doc) => PkgThread[]) | undefined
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

/** Seconds from "0,5", "1.5 s", 2 … */
function seconds(v: string | null): number | null {
  if (v == null) return null
  const n = Number(v.replace(',', '.').replace(/\s*s$/, '').trim())
  return Number.isFinite(n) && n >= 0 ? n : null
}

/**
 * Shell command -> @office/slides command. Since round 2 every former "Folgt"
 * id is a package command with the same id (`pass`); without arguments it
 * opens the package's own dialog. The shell asks only where the package
 * needs a value and has no dialog (theme, durations, animation start).
 */
export function commands() {
  const r = (name: string, map?: (a: Args, c: HandlerCtx) => Args) => (a: Args, c: HandlerCtx) => c.run(name, map ? map(a, c) : undefined)
  const pass = (id: string) => (a: Args, c: HandlerCtx) => c.run(id, Object.keys(a).length ? a : undefined)
  const shape = (s: string) => (_a: Args, c: HandlerCtx) => c.run('insert.shape', { shape: s })
  const needSelection = (c: HandlerCtx) => {
    if (!(c.pkgState().selection as string[]).length) throw new Error(t('adapter.selectElementFirst'))
  }
  const askSeconds = (id: string, title: string, current: (c: HandlerCtx) => unknown, needsElement = false) => async (a: Args, c: HandlerCtx) => {
    if (needsElement) needSelection(c)
    const v = a.value !== undefined ? Number(a.value) : seconds(await askText({ title, label: t('adapter.seconds'), initial: String(current(c) ?? '0,5').replace('.', ',') }))
    if (v == null || !Number.isFinite(v)) return
    c.run(id, { value: v })
  }
  return {
    'edit.undo': r('edit.undo'),
    'edit.redo': r('edit.redo'),
    'clipboard.cut': r('edit.cut'),
    'clipboard.copy': r('edit.copy'),
    'clipboard.paste': (_a: Args, c: HandlerCtx) => {
      if (c.pkgState().editingText) return clipboardPaste((t) => document.execCommand('insertText', false, t))
      c.run('edit.paste')
    },
    'format.painter': pass('format.painter'),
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
    'format.clear': pass('format.clear'),
    'insert.link': async (a: Args, c: HandlerCtx) => {
      needSelection(c)
      const url = (a.url as string | undefined) ?? (await askText({ title: trLabel('Link'), label: t('adapter.address'), initial: 'https://' }))
      if (url != null) c.run('element.link', { url })
    },
    // The comments pane writes the thread (api.comments.add on the selected element or the slide).
    'insert.comment': () => {},
    // Without src the package opens the file picker; the picture goes to the blob store.
    'insert.image': (a: Args, c: HandlerCtx) => c.run('insert.image', a.src ? { src: a.src } : undefined),
    'insert.table': r('insert.table', (a) => ({ rows: a.rows ?? 3, cols: a.cols ?? 3 })),
    'insert.shape': r('insert.shape', (a) => ({ shape: a.shape ?? 'rect' })),
    'insert.symbol': pass('insert.symbol'),
    'review.spelling': pass('review.spelling'),
    'review.prevComment': pass('review.prevComment'),
    'review.nextComment': pass('review.nextComment'),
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
      const v = await askChoice({ title: trLabel('Layout'), current: String(c.pkgState().layout ?? ''), options: LAYOUTS.map((l) => ({ value: l.id, label: l.name })) })
      void a
      if (v) c.run('slide.layout', { layout: v })
    },
    'slide.reset': (_a: Args, c: HandlerCtx) => {
      const l = c.pkgState().layout
      if (l) c.run('slide.layout', { layout: l })
    },
    'slide.section': pass('slide.section'),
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
    'arrange.quickStyle': pass('arrange.quickStyle'),
    'arrange.group': r('arrange.group'),
    'insert.footer': pass('insert.footer'),
    'insert.slideNumber': pass('insert.slideNumber'),
    'insert.video': pass('insert.video'),
    'insert.icon': pass('insert.icon'),
    'design.theme': async (a: Args, c: HandlerCtx) => {
      const v = (a.value as string | undefined) ?? (await askChoice({ title: trLabel('Designs'), current: String(c.pkgState().theme ?? ''), options: THEMES.map((th) => ({ value: th.id, label: th.name })) }))
      if (v) c.run('design.theme', { value: v })
    },
    'design.variant': pass('design.variant'),
    'design.slideSize': pass('design.slideSize'),
    'design.background': pass('design.background'),
    'transition.set': (a: Args, c: HandlerCtx) => c.run('transition.set', { value: a.value ?? 'fade' }),
    'transition.preview': pass('transition.preview'),
    'transition.duration': askSeconds('transition.duration', t('adapter.transitionDuration'), (c) => c.pkgState().transitionDuration),
    'transition.onClick': pass('transition.onClick'),
    'transition.applyAll': pass('transition.applyAll'),
    'animation.set': (a: Args, c: HandlerCtx) => {
      needSelection(c)
      c.run('animation.set', { value: a.value ?? 'fade' })
    },
    'animation.preview': pass('animation.preview'),
    'animation.pane': pass('animation.pane'),
    'animation.start': async (a: Args, c: HandlerCtx) => {
      needSelection(c)
      const v =
        (a.value as string | undefined) ??
        (await askChoice({
          title: trLabel('Start'),
          current: String(c.pkgState().animationStart ?? ''),
          options: [
            { value: 'onClick', label: t('adapter.animOnClick') },
            { value: 'withPrevious', label: t('adapter.animWithPrevious') },
            { value: 'afterPrevious', label: t('adapter.animAfterPrevious') },
          ],
        }))
      if (v) c.run('animation.start', { value: v })
    },
    'animation.duration': askSeconds('animation.duration', t('adapter.animDuration'), (c) => c.pkgState().animationDuration, true),
    'animation.delay': askSeconds('animation.delay', t('adapter.animDelay'), (c) => c.pkgState().animationDelay ?? 0, true),
    'show.fromStart': r('present.start', () => ({ from: 0 })),
    'show.fromCurrent': r('present.start', () => ({ from: 'current' })),
    'show.setup': pass('show.setup'),
    'show.rehearse': pass('show.rehearse'),
    'show.presenterView': r('present.start', () => ({ from: 'current', presenter: true })),
    'view.notes': r('view.notes'),
    'view.ruler': pass('view.ruler'),
    'view.gridlines': pass('view.gridlines'),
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
    transitionDuration: s.transitionDuration ?? null,
    advanceOnClick: s.advanceOnClick !== false,
    animation: s.animation ?? 'none',
    animationStart: s.animationStart ?? null,
    animationPane: !!s.animationPane,
    formatPainter: !!s.painter,
    ruler: !!s.ruler,
    gridlines: !!s.gridlines,
    notes: !!s.notesOpen,
    designTheme: s.theme,
    slideSize: s.ratio,
    viewMode: s.presenting ? 'show' : s.view === 'sorter' ? 'sorter' : 'normal',
    presenterView: !!s.presenterView,
    zoom: Math.round(zoom * 100),
    canUndo: !!s.canUndo,
    canRedo: !!s.canRedo,
  }
}

export function SlidesEditor(props: AppEditorProps) {
  const { onReady, doc, awareness } = props
  const followRef = useRef<() => void>(() => {})
  useEffect(() => () => followRef.current(), [])
  const canMigrate = !props.readOnly && (props.mode === undefined || props.mode === 'edit')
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
  return (
    <div className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden" data-editor="slides">
      <Real doc={props.doc} awareness={props.awareness} user={props.user} readOnly={props.readOnly} mode={props.mode === 'suggest' ? 'edit' : props.mode} onReady={onPkg} blobs={props.blobs} />
    </div>
  )
}
