/*
 * Adapter for @office/docs: the real TipTap editor, its commands mapped to
 * the shell's command ids, its comment threads for the comments pane.
 * Only files in src/integration/ import '@office/*'.
 */
import { DocsEditor as Real, SPECIAL_CHARS, listComments, type EditorApi as PkgApi } from '@office/docs'
import { useCallback, useEffect, useRef } from 'react'
import { toast } from 'sonner'
import type * as Y from 'yjs'

import { askChoice, askText } from '@/components/shell/Ask'

import { clipboardPaste, execClipboard, FOLGT, fontName, num, pickFile, wrapApi, type Args, type HandlerCtx } from './adapter'
import type { CommentsApi, CommentThread } from './comments'
import { followDom } from './follow'
import type { AppEditorApi, AppEditorProps } from './types'

const STYLE_IN: Record<string, string> = { normal: 'standard', title: 'title', heading1: 'heading1', heading2: 'heading2', heading3: 'heading3', quote: 'quote' }

function docsComments(doc: Y.Doc, pkg: () => PkgApi | null): CommentsApi {
  const map = doc.getMap('comments')
  const read = (): CommentThread[] =>
    listComments(doc)
      .map((c) => ({
        id: c.id,
        anchor: c.quote,
        author: { id: c.authorId, name: c.author, color: c.color, ai: c.authorId === 'ai' },
        text: c.text,
        createdAt: c.createdAt,
        resolved: c.resolved,
        replies: c.replies.map((r) => ({ id: r.id, author: { id: r.authorId, name: r.author, color: r.color, ai: r.authorId === 'ai' }, text: r.text, createdAt: r.createdAt })),
      }))
      .sort((a, b) => a.createdAt - b.createdAt)
  let cache = read()
  const listeners = new Set<() => void>()
  map.observeDeep(() => {
    cache = read()
    listeners.forEach((l) => l())
  })
  const run = (c: string, a: Args) => {
    const api = pkg()
    if (!api) throw new Error('Der Editor lädt noch.')
    api.run(c, a)
  }
  return {
    list: () => cache,
    subscribe(cb) {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    add(_anchor, text) {
      run('addComment', { text })
      return String(pkg()?.getState().activeComment ?? '')
    },
    reply: (id, text) => run('replyComment', { id, text }),
    setResolved: (id, resolved) => run(resolved ? 'resolveComment' : 'reopenComment', { id }),
    remove: (id) => run('deleteComment', { id }),
    focus: (id) => run('setActiveComment', { id }),
  }
}

/** Shell command -> @office/docs command (README of the package). Strings: not available yet. */
export function commands(readMode: { on: boolean }) {
  const r = (name: string, map?: (a: Args, c: HandlerCtx) => Args) => (a: Args, c: HandlerCtx) => c.run(name, map ? map(a, c) : undefined)
  const cycleComment = (dir: 1 | -1) => (_a: Args, c: HandlerCtx) => {
    const list = (c.pkgState().comments as { id: string; resolved: boolean }[]).filter((t) => !t.resolved)
    if (list.length === 0) return void toast('Keine offenen Kommentare')
    const cur = list.findIndex((t) => t.id === c.pkgState().activeComment)
    const next = list[(cur + dir + list.length) % list.length]
    c.run('setActiveComment', { id: next.id })
  }
  const fontStep = (d: number) => (_a: Args, c: HandlerCtx) => c.run('fontSize', { size: Math.max(1, (num(c.pkgState().fontSize, 11) ?? 11) + d) })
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
    'format.painter': FOLGT,
    'edit.find': async (a: Args, c: HandlerCtx) => {
      const q = (a.query as string | undefined) ?? (await askText({ title: 'Suchen', label: 'Suchbegriff', initial: String(c.pkgState().selectedText ?? ''), submit: 'Suchen' }))
      if (!q) return c.run('clearFind')
      c.run('find', { query: q })
      const f = c.pkgState().find as { count: number }
      toast(f.count ? `${f.count} Treffer für „${q}“` : `Keine Treffer für „${q}“`)
    },
    'edit.findNext': (a: Args, c: HandlerCtx) => {
      const f = c.pkgState().find as { query: string }
      if (a.query && a.query !== f.query) c.run('find', { query: a.query })
      else c.run('findNext')
    },
    'edit.replace': async (a: Args, c: HandlerCtx) => {
      const query = (a.query as string | undefined) ?? (await askText({ title: 'Ersetzen', label: 'Suchen nach', initial: String(c.pkgState().selectedText ?? ''), submit: 'Weiter' }))
      if (!query) return
      const replacement = (a.replacement as string | undefined) ?? (await askText({ title: `„${query}“ ersetzen durch`, label: 'Ersetzen durch', submit: 'Alle ersetzen' }))
      if (replacement == null) return
      c.run('find', { query })
      const n = (c.pkgState().find as { count: number }).count
      c.run('replaceAll', { replacement })
      toast(`${n} ${n === 1 ? 'Stelle' : 'Stellen'} ersetzt`)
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
      const href = (a.url as string | undefined) ?? (await askText({ title: 'Link einfügen', label: 'Adresse', initial: String(c.pkgState().link ?? 'https://'), placeholder: 'https://…' }))
      if (href == null) return
      c.run('link', { href, ...(a.text ? { text: a.text } : {}) })
    },
    'insert.comment': (_a: Args, c: HandlerCtx) => {
      if (c.pkgState().selectionEmpty) throw new Error('Für einen Kommentar zuerst Text markieren.')
    },
    'insert.image': async (a: Args, c: HandlerCtx) => {
      if (a.src) return c.run('image', { src: a.src })
      const f = await pickFile('image/*')
      if (f) c.run('imageFile', { file: f })
    },
    'insert.table': r('table', (a) => ({ rows: a.rows ?? 3, cols: a.cols ?? 3 })),
    'insert.shape': FOLGT,
    'insert.symbol': async (_a: Args, c: HandlerCtx) => {
      const ch = await askChoice({ title: 'Symbol einfügen', grid: true, options: SPECIAL_CHARS.map((s) => ({ value: s, label: s === '\u00a0' ? 'Geschütztes Leerzeichen' : s, sample: s === '\u00a0' ? '⍽' : s })) })
      if (ch) c.run('specialChar', { char: ch })
    },
    'review.spelling': 'Die Rechtschreibprüfung des Browsers ist aktiv (rote Wellenlinie). Eigene Prüfung folgt.',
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
    'paragraph.multilevelList': FOLGT,
    'paragraph.outdent': r('outdent'),
    'paragraph.indent': r('indent'),
    'paragraph.showMarks': FOLGT,
    'paragraph.align': r('align', (a) => ({ value: a.value })),
    'paragraph.lineSpacing': r('lineSpacing', (a) => ({ value: a.value })),
    'paragraph.shading': FOLGT,
    'style.apply': r('setStyle', (a) => ({ style: STYLE_IN[String(a.value)] ?? String(a.value) })),
    'style.more': async (_a: Args, c: HandlerCtx) => {
      const v = await askChoice({
        title: 'Formatvorlage',
        options: [
          { value: 'standard', label: 'Standard' },
          { value: 'title', label: 'Titel' },
          { value: 'heading1', label: 'Überschrift 1' },
          { value: 'heading2', label: 'Überschrift 2' },
          { value: 'heading3', label: 'Überschrift 3' },
          { value: 'quote', label: 'Zitat' },
          { value: 'code', label: 'Code' },
        ],
      })
      if (v) c.run('setStyle', { style: v })
    },
    'insert.coverPage': FOLGT,
    'insert.blankPage': (_a: Args, c: HandlerCtx) => {
      c.run('pageBreak')
      c.run('pageBreak')
    },
    'insert.pageBreak': r('pageBreak'),
    'insert.icon': FOLGT,
    'insert.header': async (_a: Args, c: HandlerCtx) => {
      const t = await askText({ title: 'Kopfzeile', label: 'Text der Kopfzeile', initial: String(c.pkgState().header ?? ''), description: '{page} = Seitenzahl, {pages} = Seitenanzahl' })
      if (t != null) c.run('setHeader', { text: t })
    },
    'insert.footer': async (_a: Args, c: HandlerCtx) => {
      const t = await askText({ title: 'Fußzeile', label: 'Text der Fußzeile', initial: String(c.pkgState().footer ?? ''), description: '{page} = Seitenzahl, {pages} = Seitenanzahl' })
      if (t != null) c.run('setFooter', { text: t })
    },
    'insert.pageNumber': (_a: Args, c: HandlerCtx) => c.run('setFooter', { text: 'Seite {page} von {pages}' }),
    'insert.textbox': FOLGT,
    'insert.date': (_a: Args, c: HandlerCtx) => c.run('insertText', { text: new Date().toLocaleDateString('de-DE', { day: 'numeric', month: 'long', year: 'numeric' }) }),
    'design.theme': FOLGT,
    'design.fonts': FOLGT,
    'design.pageColor': FOLGT,
    'design.watermark': FOLGT,
    'design.pageBorders': FOLGT,
    'layout.margins': FOLGT,
    'layout.orientation': FOLGT,
    'layout.size': FOLGT,
    'layout.columns': FOLGT,
    'layout.breaks': r('pageBreak'),
    'layout.lineNumbers': FOLGT,
    'layout.position': FOLGT,
    'layout.wrap': FOLGT,
    'layout.bringForward': FOLGT,
    'layout.group': FOLGT,
    'references.toc': r('tableOfContents'),
    'references.updateToc': () => void toast('Inhaltsverzeichnis ist aktuell', { description: 'Es folgt den Überschriften von selbst.' }),
    'references.footnote': async (_a: Args, c: HandlerCtx) => {
      const t = await askText({ title: 'Fußnote einfügen', label: 'Text der Fußnote' })
      if (t) c.run('footnote', { text: t })
    },
    'references.endnote': FOLGT,
    'references.citation': FOLGT,
    'references.bibliography': FOLGT,
    'references.caption': FOLGT,
    // Handled by the shell before they reach the adapter (dialog, AI pane).
    'review.wordCount': () => {},
    'review.translate': () => {},
    'review.deleteComment': (_a: Args, c: HandlerCtx) => {
      const id = c.pkgState().activeComment
      if (!id) return void toast('Zuerst einen Kommentar wählen')
      c.run('deleteComment', { id })
    },
    'review.trackChanges': (_a: Args, c: HandlerCtx) => c.run('setMode', { mode: c.pkgState().mode === 'suggest' ? 'edit' : 'suggest' }),
    'review.accept': r('acceptAll'),
    'review.reject': r('rejectAll'),
    'review.protect': FOLGT,
    'view.ruler': FOLGT,
    'view.gridlines': FOLGT,
    'view.navigation': FOLGT,
    'view.focus': FOLGT,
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
      <Real doc={props.doc} awareness={props.awareness} user={props.user} readOnly={props.readOnly} mode={props.mode} onReady={ready} />
    </div>
  )
}
