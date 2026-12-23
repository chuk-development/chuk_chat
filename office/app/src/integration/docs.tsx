/*
 * Adapter for @office/docs: the real TipTap editor, its commands mapped to
 * the shell's command ids, its comment threads for the comments pane.
 * Only files in src/integration/ import '@office/*'.
 */
import { DocsEditor as Real, INSERT_ICON_LABELS, INSERT_ICONS, SHAPE_LABELS, SPECIAL_CHARS, THEMES, listComments, type EditorApi as PkgApi } from '@office/docs'
import { useCallback, useEffect, useRef, type ComponentProps } from 'react'
import { toast } from 'sonner'
import type * as Y from 'yjs'

import { askChoice, askForm, askText } from '@/components/shell/Ask'
import { t, trLabel } from '@/lib/i18n'

import { clipboardPaste, execClipboard, fontName, num, pickFile, wrapApi, type Args, type HandlerCtx } from './adapter'
import { editorComments, type CommentsApi } from './comments'
import { followDom } from './follow'
import type { AppEditorApi, AppEditorProps } from './types'

type DocsBlobs = NonNullable<ComponentProps<typeof Real>['blobs']>

const STYLE_IN: Record<string, string> = { normal: 'standard', title: 'title', heading1: 'heading1', heading2: 'heading2', heading3: 'heading3', quote: 'quote' }

function docsComments(doc: Y.Doc, pkg: () => PkgApi | null): CommentsApi {
  const map = doc.getMap('comments')
  return editorComments({
    list: () => listComments(doc),
    subscribe: (cb) => {
      map.observeDeep(cb)
      return () => map.unobserveDeep(cb)
    },
    run: (c, a) => {
      const api = pkg()
      if (!api) throw new Error(t('comments.editorLoading'))
      api.run(c, a)
    },
    activeId: () => (pkg()?.getState().activeComment as string | null | undefined) ?? null,
  })
}

/** Fonts offered for the whole document (Entwurf > Schriftarten). */
const DOC_FONTS = ['Geist', 'Inter', 'Source Serif', 'Arial', 'Times New Roman', 'Georgia', 'Courier New']

/**
 * Shell command -> @office/docs command (README of the package). The package
 * takes the app ids directly (`pass`); the shell only asks for the value
 * first where the ribbon has no menu (dialogs below). Strings: not available.
 */
export function commands(readMode: { on: boolean }) {
  const r = (name: string, map?: (a: Args, c: HandlerCtx) => Args) => (a: Args, c: HandlerCtx) => c.run(name, map ? map(a, c) : undefined)
  /** The app id goes to the package as it is (package "App command id -> package command"). */
  const pass = (id: string) => (a: Args, c: HandlerCtx) => c.run(id, a)
  /** A choice dialog unless the caller gave a value; then the package id with { value }. */
  const choose =
    (id: string, title: string, options: () => { value: string; label: string; sample?: string }[], current?: (c: HandlerCtx) => unknown) =>
    async (a: Args, c: HandlerCtx) => {
      const v = a.value !== undefined ? String(a.value) : await askChoice({ title: trLabel(title), options: options(), current: current ? String(current(c) ?? '') : undefined })
      if (v == null) return
      c.run(id, { ...a, value: v === '' ? null : /^\d+$/.test(v) && id === 'layout.columns' ? Number(v) : v })
    }
  const cycleComment = (dir: 1 | -1) => (_a: Args, c: HandlerCtx) => {
    const list = (c.pkgState().comments as { id: string; resolved: boolean }[]).filter((t) => !t.resolved)
    if (list.length === 0) return void toast(t('comments.noneOpen'))
    const cur = list.findIndex((t) => t.id === c.pkgState().activeComment)
    const next = list[(cur + dir + list.length) % list.length]
    c.run('setActiveComment', { id: next.id })
  }
  const fontStep = (d: number) => (_a: Args, c: HandlerCtx) => c.run('fontSize', { size: Math.max(1, (num(c.pkgState().fontSize, 11) ?? 11) + d) })
  const needImage = (c: HandlerCtx) => {
    if (!c.pkgState().image) throw new Error(t('adapter.noImage'))
  }
  const wrapOptions = () => [
    { value: 'inline', label: t('adapter.wrapInline') },
    { value: 'left', label: t('adapter.wrapLeft') },
    { value: 'right', label: t('adapter.wrapRight') },
    { value: 'center', label: t('adapter.wrapCenter') },
  ]
  return {
    'edit.undo': r('undo'),
    'edit.redo': r('redo'),
    'clipboard.cut': (_a: Args, c: HandlerCtx) => {
      c.run('focus')
      execClipboard('cut')
    },
    'clipboard.copy': (_a: Args, c: HandlerCtx) => {
      c.run('focus')
      execClipboard('copy')
    },
    'clipboard.paste': (_a: Args, c: HandlerCtx) => clipboardPaste((t) => c.run('insertText', { text: t })),
    'format.painter': pass('format.painter'),
    'edit.find': async (a: Args, c: HandlerCtx) => {
      const q = (a.query as string | undefined) ?? (await askText({ title: t('adapter.find'), label: t('adapter.findTerm'), initial: String(c.pkgState().selectedText ?? ''), submit: t('adapter.find') }))
      if (!q) return c.run('clearFind')
      c.run('find', { query: q })
      const f = c.pkgState().find as { count: number }
      toast(f.count ? t('adapter.hits', { n: f.count, q }) : t('adapter.noHits', { q }))
    },
    'edit.findNext': (a: Args, c: HandlerCtx) => {
      const f = c.pkgState().find as { query: string }
      if (a.query && a.query !== f.query) c.run('find', { query: a.query })
      else c.run('findNext')
    },
    'edit.replace': async (a: Args, c: HandlerCtx) => {
      const query = (a.query as string | undefined) ?? (await askText({ title: t('adapter.replace'), label: t('adapter.findWhat'), initial: String(c.pkgState().selectedText ?? ''), submit: t('adapter.next') }))
      if (!query) return
      const replacement = (a.replacement as string | undefined) ?? (await askText({ title: t('adapter.replaceWith', { q: query }), label: t('adapter.replaceBy'), submit: t('adapter.replaceAll') }))
      if (replacement == null) return
      c.run('find', { query })
      const n = (c.pkgState().find as { count: number }).count
      c.run('replaceAll', { replacement })
      toast(t(n === 1 ? 'adapter.replacedOne' : 'adapter.replaced', { n }))
    },
    'edit.select': r('selectAll'),
    'edit.selectAll': r('selectAll'),
    'format.bold': r('bold'),
    'format.italic': r('italic'),
    'format.underline': r('underline'),
    'format.strike': r('strike'),
    'format.fontFamily': r('fontFamily', (a) => ({ family: a.value })),
    'format.fontSize': r('fontSize', (a) => ({ size: a.value })),
    'format.fontGrow': fontStep(1),
    'format.fontShrink': fontStep(-1),
    'format.color': r('textColor', (a) => ({ color: a.value ?? null })),
    'format.clear': r('clearFormatting'),
    'insert.link': async (a: Args, c: HandlerCtx) => {
      const href = (a.url as string | undefined) ?? (await askText({ title: t('adapter.insertLink'), label: t('adapter.address'), initial: String(c.pkgState().link ?? 'https://'), placeholder: 'https://…' }))
      if (href == null) return
      c.run('link', { href, ...(a.text ? { text: a.text } : {}) })
    },
    'insert.comment': (_a: Args, c: HandlerCtx) => {
      if (c.pkgState().selectionEmpty) throw new Error(t('adapter.selectTextFirst'))
    },
    'insert.image': async (a: Args, c: HandlerCtx) => {
      if (a.src) return c.run('image', { src: a.src })
      const f = await pickFile('image/*')
      if (f) await c.run('imageFile', { file: f })
    },
    'insert.table': r('table', (a) => ({ rows: a.rows ?? 3, cols: a.cols ?? 3 })),
    'insert.shape': async (a: Args, c: HandlerCtx) => {
      const shape = (a.shape as string | undefined) ?? (await askChoice({ title: t('adapter.shape'), options: Object.entries(SHAPE_LABELS).map(([value, label]) => ({ value, label })) }))
      if (shape) await c.run('insert.shape', { shape })
    },
    'insert.symbol': async (_a: Args, c: HandlerCtx) => {
      const ch = await askChoice({ title: t('adapter.insertSymbol'), grid: true, options: SPECIAL_CHARS.map((s) => ({ value: s, label: s === '\u00a0' ? t('adapter.nbsp') : s, sample: s === '\u00a0' ? '⍽' : s })) })
      if (ch) c.run('specialChar', { char: ch })
    },
    'review.spelling': (_a: Args, c: HandlerCtx) => {
      c.run('review.spelling')
      toast(c.pkgState().spellcheck ? t('adapter.spellOn') : t('adapter.spellOff'))
    },
    'review.prevComment': cycleComment(-1),
    'review.nextComment': cycleComment(1),
    'view.zoom': r('zoom', (a) => ({ value: a.value })),
    'view.mode': (a: Args, c: HandlerCtx) => {
      const v = String(a.value)
      const ro = c.pkgState().mode === 'view' && !readMode.on
      if (v === 'web') c.run('setPageless', { value: true })
      else c.run('setPageless', { value: false })
      if (v === 'read') {
        if (!ro) {
          readMode.on = true
          c.run('setMode', { mode: 'view' })
        }
      } else if (readMode.on) {
        readMode.on = false
        c.run('setMode', { mode: 'edit' })
      }
    },
    'view.followUser': () => {},
    'format.subscript': r('subscript'),
    'format.superscript': r('superscript'),
    'format.highlight': r('highlight', (a) => ({ color: a.value ?? null })),
    'paragraph.bulletList': r('bulletList'),
    'paragraph.orderedList': r('orderedList'),
    'paragraph.multilevelList': pass('paragraph.multilevelList'),
    'paragraph.outdent': r('outdent'),
    'paragraph.indent': r('indent'),
    'paragraph.showMarks': pass('paragraph.showMarks'),
    'paragraph.align': r('align', (a) => ({ value: a.value })),
    'paragraph.lineSpacing': r('lineSpacing', (a) => ({ value: a.value })),
    // The ribbon button carries one colour: a second click takes the shading off again.
    'paragraph.shading': (a: Args, c: HandlerCtx) => c.run('paragraph.shading', { value: a.value != null && c.pkgState().shading === a.value ? null : (a.value ?? null) }),
    'style.apply': r('setStyle', (a) => ({ style: STYLE_IN[String(a.value)] ?? String(a.value) })),
    'style.more': async (_a: Args, c: HandlerCtx) => {
      const v = await askChoice({
        title: t('adapter.style'),
        current: String(c.pkgState().style ?? ''),
        options: [
          { value: 'standard', label: trLabel('Standard') },
          { value: 'title', label: trLabel('Titel') },
          { value: 'subtitle', label: 'Untertitel' },
          { value: 'heading1', label: trLabel('Überschrift 1') },
          { value: 'heading2', label: trLabel('Überschrift 2') },
          { value: 'heading3', label: t('adapter.heading3') },
          { value: 'quote', label: t('adapter.quote') },
          { value: 'caption', label: 'Beschriftung' },
          { value: 'code', label: 'Code' },
        ],
      })
      if (v) c.run('setStyle', { style: v })
    },
    'insert.coverPage': pass('insert.coverPage'),
    'insert.blankPage': pass('insert.blankPage'),
    'insert.pageBreak': r('pageBreak'),
    'insert.icon': async (a: Args, c: HandlerCtx) => {
      const name = (a.name as string | undefined) ?? (await askChoice({ title: t('adapter.icon'), options: Object.keys(INSERT_ICONS).map((value) => ({ value, label: INSERT_ICON_LABELS[value] ?? value })) }))
      if (name) await c.run('insert.icon', { name })
    },
    // The package's in-place editor (double click on a header does the same).
    'insert.header': pass('insert.header'),
    'insert.footer': pass('insert.footer'),
    'insert.pageNumber': async (a: Args, c: HandlerCtx) => {
      if (a.format) return c.run('insert.pageNumber', a)
      const v = await askChoice({
        title: trLabel('Seitenzahl'),
        options: [
          { value: 'footer:center:page-n-of-m', label: t('adapter.pnFooterFull'), sample: 'Seite 1 von 3' },
          { value: 'footer:right:n', label: t('adapter.pnFooterRight'), sample: '1' },
          { value: 'header:right:page-n', label: t('adapter.pnHeaderRight'), sample: 'Seite 1' },
        ],
      })
      if (!v) return
      const [position, align, format] = v.split(':')
      c.run('insert.pageNumber', { position, align, format })
    },
    'insert.textbox': pass('insert.textbox'),
    'insert.date': pass('insert.date'),
    'design.theme': choose('design.theme', 'Designs', () => THEMES.map((th) => ({ value: th.id, label: th.label })), (c) => c.pkgState().designTheme),
    'design.fonts': async (a: Args, c: HandlerCtx) => {
      const v = (a.value as string | undefined) ?? (await askChoice({ title: trLabel('Schriftarten'), current: fontName(c.pkgState().docFont ?? 'Geist'), options: DOC_FONTS.map((f) => ({ value: f, label: f })) }))
      if (v) c.run('design.fonts', { value: v === 'Geist' ? null : v, heading: a.heading ?? null })
    },
    'design.pageColor': choose(
      'design.pageColor',
      'Seitenfarbe',
      () => [
        { value: '', label: t('adapter.colorWhite') },
        { value: '#fdf8ee', label: t('adapter.colorCream'), sample: '#fdf8ee' },
        { value: '#f4f4f5', label: t('adapter.colorGray'), sample: '#f4f4f5' },
        { value: '#eff6ff', label: t('adapter.colorBlue'), sample: '#eff6ff' },
        { value: '#f0fdf4', label: t('adapter.colorGreen'), sample: '#f0fdf4' },
        { value: '#fff1f2', label: t('adapter.colorRose'), sample: '#fff1f2' },
      ],
      (c) => c.pkgState().pageColor ?? '',
    ),
    'design.watermark': async (a: Args, c: HandlerCtx) => {
      if (a.text !== undefined) return c.run('design.watermark', a)
      const v = await askChoice({
        title: trLabel('Wasserzeichen'),
        current: (c.pkgState().watermark as { text?: string } | null)?.text,
        options: [
          { value: t('adapter.wmDraft'), label: t('adapter.wmDraft') },
          { value: t('adapter.wmConfidential'), label: t('adapter.wmConfidential') },
          { value: t('adapter.wmSample'), label: t('adapter.wmSample') },
          { value: '\u0001custom', label: t('adapter.wmCustom') },
          { value: '\u0001remove', label: t('adapter.remove') },
        ],
      })
      if (v == null) return
      if (v === '\u0001remove') return c.run('design.watermark', { text: '' })
      const text = v === '\u0001custom' ? await askText({ title: trLabel('Wasserzeichen'), label: t('adapter.wmText') }) : v
      if (text) c.run('design.watermark', { text })
    },
    'design.pageBorders': choose(
      'design.pageBorders',
      'Seitenränder',
      () => [
        { value: 'single', label: t('adapter.borderSingle') },
        { value: 'double', label: t('adapter.borderDouble') },
        { value: 'dashed', label: t('adapter.borderDashed') },
        { value: 'dotted', label: t('adapter.borderDotted') },
        { value: 'none', label: t('adapter.none') },
      ],
      (c) => (c.pkgState().pageBorder as { style?: string } | null)?.style ?? 'none',
    ),
    'layout.margins': choose(
      'layout.margins',
      'Seitenränder',
      () => [
        { value: 'normal', label: t('adapter.marginsNormal'), sample: '2,54 cm' },
        { value: 'narrow', label: t('adapter.marginsNarrow'), sample: '1,27 cm' },
        { value: 'moderate', label: t('adapter.marginsModerate'), sample: '2,54 / 1,91 cm' },
        { value: 'wide', label: t('adapter.marginsWide'), sample: '2,54 / 5,08 cm' },
      ],
      (c) => c.pkgState().margins,
    ),
    // One button: portrait <-> landscape (pressed = landscape).
    'layout.orientation': (a: Args, c: HandlerCtx) => {
      const cur = String(c.pkgState().orientation ?? 'portrait')
      const want = a.value ? String(a.value) : cur === 'portrait' ? 'landscape' : 'portrait'
      c.run('layout.orientation', { value: want === cur ? (cur === 'portrait' ? 'landscape' : 'portrait') : want })
    },
    'layout.size': choose(
      'layout.size',
      'Format',
      () => [
        { value: 'A4', label: 'A4', sample: '21 × 29,7 cm' },
        { value: 'A5', label: 'A5', sample: '14,8 × 21 cm' },
        { value: 'Letter', label: 'Letter', sample: '21,59 × 27,94 cm' },
        { value: 'Legal', label: 'Legal', sample: '21,59 × 35,56 cm' },
      ],
      (c) => c.pkgState().pageSize,
    ),
    'layout.columns': choose(
      'layout.columns',
      'Spalten',
      () => [
        { value: '1', label: t('adapter.columns1') },
        { value: '2', label: t('adapter.columns2') },
        { value: '3', label: t('adapter.columns3') },
      ],
      (c) => c.pkgState().columns,
    ),
    'layout.breaks': async (a: Args, c: HandlerCtx) => {
      const v = (a.value as string | undefined) ?? (await askChoice({ title: trLabel('Umbrüche'), options: [{ value: 'page', label: t('adapter.pageBreak') }, { value: 'column', label: t('adapter.columnBreak') }] }))
      if (v) c.run('layout.breaks', { value: v })
    },
    'layout.lineNumbers': pass('layout.lineNumbers'),
    'layout.position': async (a: Args, c: HandlerCtx) => {
      needImage(c)
      const v = (a.value as string | undefined) ?? (await askChoice({ title: trLabel('Position'), options: wrapOptions(), current: (c.pkgState().image as { wrap?: string } | null)?.wrap }))
      if (v) c.run('layout.wrap', { value: v })
    },
    'layout.wrap': async (a: Args, c: HandlerCtx) => {
      needImage(c)
      const v = (a.value as string | undefined) ?? (await askChoice({ title: trLabel('Textumbruch'), options: wrapOptions(), current: (c.pkgState().image as { wrap?: string } | null)?.wrap }))
      if (v) c.run('layout.wrap', { value: v })
    },
    'layout.bringForward': t('adapter.noOverlap'),
    'layout.group': t('adapter.noOverlap'),
    'references.toc': r('tableOfContents'),
    'references.updateToc': pass('references.updateToc'),
    'references.footnote': async (a: Args, c: HandlerCtx) => {
      const v = (a.text as string | undefined) ?? (await askText({ title: trLabel('Fußnote einfügen'), label: t('adapter.footnoteText') }))
      if (v) c.run('footnote', { text: v })
    },
    'references.endnote': async (a: Args, c: HandlerCtx) => {
      const v = (a.text as string | undefined) ?? (await askText({ title: trLabel('Endnote einfügen'), label: t('adapter.endnoteText') }))
      if (v) c.run('references.endnote', { text: v })
    },
    'references.citation': async (a: Args, c: HandlerCtx) => {
      if (a.source || a.author) return c.run('references.citation', a)
      const sources = (c.pkgState().sources as { id: string; author: string; title: string; year?: string | number }[] | undefined) ?? []
      const id: string | null = sources.length ? await askChoice({ title: trLabel('Zitat einfügen'), options: [...sources.map((s) => ({ value: s.id, label: `${s.author}: ${s.title}`, sample: s.year ? String(s.year) : undefined })), { value: '\u0001new', label: t('adapter.newSource') }] }) : '\u0001new'
      if (id == null) return
      if (id === '\u0001new') {
        const f = await askForm({
          title: t('adapter.source'),
          submit: t('adapter.insert'),
          fields: [
            { name: 'author', label: t('adapter.sourceAuthor') },
            { name: 'title', label: t('adapter.sourceTitle') },
            { name: 'year', label: t('adapter.sourceYear'), placeholder: String(new Date().getFullYear()) },
            { name: 'publisher', label: t('adapter.sourcePublisher'), optional: true },
          ],
        })
        if (!f) return
        return c.run('references.citation', { author: f.author.trim(), title: f.title.trim(), year: f.year.trim(), ...(f.publisher.trim() ? { publisher: f.publisher.trim() } : {}) })
      }
      c.run('references.citation', { source: id })
    },
    'references.bibliography': pass('references.bibliography'),
    'references.caption': async (a: Args, c: HandlerCtx) => {
      if (a.kind) return c.run('references.caption', a)
      const kind = await askChoice({
        title: trLabel('Beschriftung einfügen'),
        current: c.pkgState().image ? 'figure' : c.pkgState().inTable ? 'table' : undefined,
        options: [
          { value: 'figure', label: t('adapter.captionFigure') },
          { value: 'table', label: t('adapter.captionTable') },
          { value: 'equation', label: t('adapter.captionEquation') },
        ],
      })
      if (!kind) return
      const text = await askText({ title: trLabel('Beschriftung einfügen'), label: t('adapter.captionText') })
      if (text != null) c.run('references.caption', { kind, text })
    },
    // Handled by the shell before they reach the adapter (dialog, AI pane).
    'review.wordCount': () => {},
    'review.translate': () => {},
    'review.deleteComment': (_a: Args, c: HandlerCtx) => {
      const id = c.pkgState().activeComment
      if (!id) return void toast(t('adapter.pickComment'))
      c.run('deleteComment', { id })
    },
    'review.trackChanges': pass('review.trackChanges'),
    // Word: this change, then the next one.
    'review.accept': pass('review.accept'),
    'review.reject': pass('review.reject'),
    'review.protect': async (a: Args, c: HandlerCtx) => {
      const v =
        (a.value as string | undefined) ??
        (await askChoice({
          title: trLabel('Bearbeitung einschränken'),
          description: t('adapter.restrictText'),
          current: String(c.pkgState().restrict ?? 'none'),
          options: [
            { value: 'none', label: t('adapter.restrictNone') },
            { value: 'comment', label: t('adapter.restrictComment') },
            { value: 'suggest', label: t('adapter.restrictSuggest') },
            { value: 'view', label: t('adapter.restrictView') },
          ],
        }))
      if (v) c.run('review.protect', { value: v })
    },
    'view.ruler': pass('view.ruler'),
    'view.gridlines': pass('view.gridlines'),
    'view.navigation': pass('view.navigation'),
    'view.focus': pass('view.focus'),
  }
}

function mapState(s: Record<string, unknown>, readMode: { on: boolean }): Record<string, unknown> {
  const style = String(s.style ?? 'standard')
  return {
    bold: !!s.bold,
    italic: !!s.italic,
    underline: !!s.underline,
    strike: !!s.strike,
    subscript: !!s.subscript,
    superscript: !!s.superscript,
    highlight: s.highlight ?? null,
    color: s.color ?? null,
    fontFamily: fontName(s.fontFamily),
    fontSize: num(s.fontSize, 11),
    align: s.align ?? 'left',
    blockStyle: style === 'standard' ? 'normal' : style,
    bulletList: s.list === 'bullet',
    orderedList: s.list === 'ordered',
    lineSpacing: s.lineHeight ?? null,
    trackChanges: s.mode === 'suggest',
    formatPainter: !!s.formatPainter,
    multilevelList: !!s.multilevelList,
    showMarks: !!s.showMarks,
    shading: s.shading ?? null,
    designTheme: s.designTheme ?? 'standard',
    pageColor: s.pageColor ?? null,
    margins: s.margins ?? 'normal',
    orientation: s.orientation ?? 'portrait',
    pageSize: s.pageSize ?? 'A4',
    columns: s.columns ?? 1,
    lineNumbers: !!s.lineNumbers,
    ruler: s.ruler !== false,
    gridlines: !!s.gridlines,
    navigation: !!s.navigation,
    focus: !!s.focus,
    watermark: (s.watermark as { text?: string } | null)?.text ?? null,
    restrict: s.restrict ?? 'none',
    zoom: s.zoom ?? 100,
    viewMode: s.pageless ? 'web' : readMode.on ? 'read' : 'print',
    canUndo: !!s.canUndo,
    canRedo: !!s.canRedo,
    selectionText: s.selectedText ?? '',
    selectionEmpty: !!s.selectionEmpty,
    mode: s.mode,
    aiSuggestions: s.aiSuggestions !== false,
    suggestionCount: Array.isArray(s.suggestions) ? s.suggestions.length : 0,
  }
}

export function DocsEditor(props: AppEditorProps) {
  const { onReady, doc, awareness } = props
  const pkgRef = useRef<PkgApi | null>(null)
  const followRef = useRef<() => void>(() => {})
  useEffect(() => () => followRef.current(), [])
  const ready = useCallback(
    (pkg: PkgApi) => {
      pkgRef.current = pkg
      const readMode = { on: false }
      let following: number | null = null
      const api: AppEditorApi = wrapApi(pkg, {
        app: 'docs',
        commands: commands(readMode),
        mapState: (s) => mapState(s, readMode),
        mapStatus: (s) => ({ ...s, language: s.language ?? 'Deutsch (Deutschland)' }),
        importFormats: ['docx', 'odt', 'md', 'html', 'txt'],
        exportFormats: ['docx', 'pdf', 'odt', 'md', 'html', 'txt'],
        comments: docsComments(doc, () => pkgRef.current),
        local: () => ({ following }),
        follow(id) {
          following = id
          followRef.current()
          followRef.current = id == null ? () => {} : followDom(awareness, id, (name) => [...document.querySelectorAll<HTMLElement>('.collaboration-carets__label')].find((el) => el.textContent === name)?.parentElement ?? null)
        },
        suggestions: {
          accept: (ids) => pkg.run('acceptSuggestion', { ids }),
          reject: (ids) => pkg.run('rejectSuggestion', { ids }),
        },
      })
      onReady?.(api)
    },
    [onReady, doc, awareness],
  )
  return (
    <div className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden" data-editor="docs">
      <Real
        doc={props.doc}
        awareness={props.awareness}
        user={props.user}
        readOnly={props.readOnly}
        mode={props.mode}
        onReady={ready}
        blobs={props.blobs as DocsBlobs | undefined}
        searchDocuments={props.searchDocuments}
        onOpenLink={props.onOpenLink}
        people={props.people}
      />
    </div>
  )
}
