import type { Editor } from '@tiptap/core'
import { TextSelection } from '@tiptap/pm/state'
import * as Y from 'yjs'
import { ySyncPluginKey, yUndoPluginKey } from '@tiptap/y-tiptap'
import type { OfficeUser } from '../types'
import {
  addCommentThread,
  commentRanges,
  commentsKey,
  deleteCommentThread,
  listComments,
  replyToComment,
  setCommentResolved,
  toRelative,
} from '../collab/comments'
import { getFragment, setSetting } from '../collab/ydoc'
import { MAX_INDENT, MAX_IMAGE_BYTES } from '../extensions'
import { collectSuggestions, decideSuggestions, type SuggestionMode } from '../extensions/suggestions'
import { findKey, getFindState, selectMatch } from '../extensions/findReplace'
import { bytesToBase64 } from '../convert/image'

/** Everything the commands need from the component. */
export interface CommandEnv {
  editor: Editor
  ydoc: Y.Doc
  user: OfficeUser
  getMode(): SuggestionMode
  setMode(m: SuggestionMode): void
  getZoom(): number
  setZoom(z: number): void
  getPageless(): boolean
  setPageless(v: boolean): void
  setActiveComment(id: string | null): void
  getActiveComment(): string | null
  /** Open the draft card for a new comment on the current selection. */
  openDraft(): void
  knownNames(): string[]
  setError(msg: string | null): void
}

export const STYLES: Record<string, string> = {
  standard: 'standard',
  Standard: 'standard',
  paragraph: 'standard',
  heading1: 'heading1',
  h1: 'heading1',
  'Überschrift 1': 'heading1',
  heading2: 'heading2',
  h2: 'heading2',
  'Überschrift 2': 'heading2',
  heading3: 'heading3',
  h3: 'heading3',
  'Überschrift 3': 'heading3',
  title: 'title',
  Titel: 'title',
  quote: 'quote',
  Zitat: 'quote',
  code: 'code',
  Code: 'code',
}

/** Characters for the "Sonderzeichen" picker. */
export const SPECIAL_CHARS = ['„', '“', '‚', '‘', '«', '»', '–', '—', '…', '€', '£', '$', '§', '¶', '©', '®', '™', '°', '±', '×', '÷', '≈', '≠', '≤', '≥', '½', '¼', '¾', '²', '³', 'µ', '→', '←', '↑', '↓', '•', '·', '†', '‰', 'ß', 'ẞ', 'Ä', 'Ö', 'Ü', 'ä', 'ö', 'ü', '\u00a0']

/** Words like Word counts them: letters or digits, with inner apostrophes, dots and hyphens. */
export function countWords(text: string) {
  return (text.match(/[\p{L}\p{N}][\p{L}\p{N}'’.-]*/gu) ?? []).length
}

export const ZOOM_MIN = 50
export const ZOOM_MAX = 200

type Args = Record<string, unknown>

function a(args: unknown): Args {
  return (args && typeof args === 'object' ? args : {}) as Args
}

function sizeArg(v: unknown): string | null {
  if (v == null || v === '') return null
  if (typeof v === 'number') return `${v}pt`
  const s = String(v).trim()
  return /^\d+(\.\d+)?$/.test(s) ? `${s}pt` : s
}

/** Set attributes on all text blocks in the selection. */
function setBlockAttrs(editor: Editor, fn: (attrs: Record<string, unknown>) => Record<string, unknown>) {
  const { state, view } = editor
  const tr = state.tr
  const { from, to } = state.selection
  state.doc.nodesBetween(from, to, (node, pos) => {
    if (node.isTextblock && (node.type.name === 'paragraph' || node.type.name === 'heading')) {
      tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...fn(node.attrs) })
      return false
    }
    return true
  })
  if (tr.docChanged) view.dispatch(tr)
}

function listType(editor: Editor): string | null {
  if (editor.isActive('taskList')) return 'taskItem'
  if (editor.isActive('bulletList') || editor.isActive('orderedList')) return 'listItem'
  return null
}

export function readFileAsDataUrl(file: Blob): Promise<string> {
  return file.arrayBuffer().then((buf) => `data:${file.type || 'image/png'};base64,${bytesToBase64(new Uint8Array(buf))}`)
}

export function createCommandRunner(env: CommandEnv) {
  const { editor, ydoc, user } = env
  const chain = () => editor.chain().focus()

  const commands: Record<string, (args: Args) => void> = {
    // Character formatting
    bold: () => chain().toggleBold().run(),
    italic: () => chain().toggleItalic().run(),
    underline: () => chain().toggleUnderline().run(),
    strike: () => chain().toggleStrike().run(),
    code: () => chain().toggleCode().run(),
    subscript: () => chain().toggleSubscript().run(),
    superscript: () => chain().toggleSuperscript().run(),
    highlight: (x) => (x.color ? chain().setHighlight({ color: String(x.color) }).run() : chain().unsetHighlight().run()),
    textColor: (x) => (x.color ? chain().setColor(String(x.color)).run() : chain().unsetColor().run()),
    fontFamily: (x) => (x.family ? chain().setFontFamily(String(x.family)).run() : chain().unsetFontFamily().run()),
    fontSize: (x) => {
      const s = sizeArg(x.size)
      return s ? chain().setFontSize(s).run() : chain().unsetFontSize().run()
    },
    clearFormatting: () => {
      let c = chain()
      for (const m of ['bold', 'italic', 'underline', 'strike', 'code', 'subscript', 'superscript', 'highlight', 'textStyle', 'link']) c = c.unsetMark(m, { extendEmptyMarkRange: true })
      c.run()
      setBlockAttrs(editor, () => ({ textAlign: null, indent: 0, lineHeight: null, spaceBefore: null, spaceAfter: null }))
      if (editor.isActive('heading')) chain().setParagraph().run()
    },

    // Paragraph styles
    setStyle: (x) => {
      const style = STYLES[String(x.style ?? '')]
      if (!style) throw new Error(`Unbekannter Stil: ${x.style}`)
      if (style !== 'quote' && editor.isActive('blockquote')) chain().lift('blockquote').run()
      if (style !== 'code' && editor.isActive('codeBlock')) chain().setParagraph().run()
      switch (style) {
        case 'standard':
          chain().setParagraph().run()
          break
        case 'heading1':
        case 'heading2':
        case 'heading3':
          chain()
            .setHeading({ level: Number(style.slice(-1)) as 1 | 2 | 3 })
            .updateAttributes('heading', { isTitle: false })
            .run()
          break
        case 'title':
          chain().setHeading({ level: 1 }).updateAttributes('heading', { isTitle: true }).run()
          break
        case 'quote':
          if (!editor.isActive('blockquote')) chain().setParagraph().setBlockquote().run()
          break
        case 'code':
          if (!editor.isActive('codeBlock')) chain().setCodeBlock().run()
          break
      }
    },
    bulletList: () => chain().toggleBulletList().run(),
    orderedList: () => chain().toggleOrderedList().run(),
    taskList: () => chain().toggleTaskList().run(),
    indent: () => {
      const t = listType(editor)
      if (t) chain().sinkListItem(t).run()
      else setBlockAttrs(editor, (at) => ({ indent: Math.min(MAX_INDENT, Number(at.indent ?? 0) + 1) }))
    },
    outdent: () => {
      const t = listType(editor)
      if (t) chain().liftListItem(t).run()
      else setBlockAttrs(editor, (at) => ({ indent: Math.max(0, Number(at.indent ?? 0) - 1) }))
    },
    align: (x) => {
      const v = String(x.value ?? 'left')
      if (!['left', 'center', 'right', 'justify'].includes(v)) throw new Error(`Unbekannte Ausrichtung: ${v}`)
      chain().setTextAlign(v).run()
    },
    lineSpacing: (x) => setBlockAttrs(editor, () => ({ lineHeight: x.value == null ? null : Number(x.value) })),
    paragraphSpacing: (x) =>
      setBlockAttrs(editor, (at) => ({
        spaceBefore: 'before' in x ? (x.before == null ? null : Number(x.before)) : at.spaceBefore,
        spaceAfter: 'after' in x ? (x.after == null ? null : Number(x.after)) : at.spaceAfter,
      })),

    // Insert
    link: (x) => {
      const href = String(x.href ?? '')
      if (!href) return void chain().extendMarkRange('link').unsetLink().run()
      if (editor.state.selection.empty && x.text) {
        chain().insertContent({ type: 'text', text: String(x.text), marks: [{ type: 'link', attrs: { href } }] }).run()
      } else chain().extendMarkRange('link').setLink({ href }).run()
    },
    unlink: () => chain().extendMarkRange('link').unsetLink().run(),
    image: (x) => {
      const src = String(x.src ?? '')
      if (!src) throw new Error('image: src fehlt')
      if (src.startsWith('data:') && (src.length * 3) / 4 > MAX_IMAGE_BYTES) throw new Error('Bild ist größer als 5 MB.')
      chain()
        .insertContent({ type: 'image', attrs: { src, alt: x.alt ?? null, width: x.width ?? null } })
        .run()
    },
    imageFile: (x) => {
      const file = x.file as Blob | undefined
      if (!file) throw new Error('imageFile: file fehlt')
      if (file.size > MAX_IMAGE_BYTES) {
        env.setError('Bild ist größer als 5 MB.')
        return
      }
      void readFileAsDataUrl(file).then((src) => commands.image({ src, alt: x.alt ?? (file as File).name ?? null }))
    },
    table: (x) => chain().insertTable({ rows: Number(x.rows ?? 3), cols: Number(x.cols ?? 3), withHeaderRow: x.header !== false }).run(),
    addRowBefore: () => chain().addRowBefore().run(),
    addRowAfter: () => chain().addRowAfter().run(),
    deleteRow: () => chain().deleteRow().run(),
    addColumnBefore: () => chain().addColumnBefore().run(),
    addColumnAfter: () => chain().addColumnAfter().run(),
    deleteColumn: () => chain().deleteColumn().run(),
    mergeCells: () => chain().mergeCells().run(),
    splitCell: () => chain().splitCell().run(),
    toggleHeaderRow: () => chain().toggleHeaderRow().run(),
    toggleHeaderColumn: () => chain().toggleHeaderColumn().run(),
    deleteTable: () => chain().deleteTable().run(),
    horizontalRule: () => chain().setHorizontalRule().run(),
    pageBreak: () => chain().insertContent({ type: 'pageBreak' }).run(),
    footnote: (x) => chain().insertContent({ type: 'footnote', attrs: { text: String(x.text ?? '') } }).run(),
    tableOfContents: () => chain().insertContent({ type: 'tableOfContents' }).run(),
    specialChar: (x) => chain().insertContent(String(x.char ?? '')).run(),
    insertText: (x) => chain().insertContent(String(x.text ?? '')).run(),

    // Find and replace
    find: (x) => {
      const { view, state } = editor
      view.dispatch(state.tr.setMeta(findKey, { query: String(x.query ?? ''), caseSensitive: !!x.caseSensitive, index: 0 }))
      const fs = getFindState(editor.state)
      if (fs.matches.length) view.dispatch(selectMatch(editor.state, 0))
    },
    findNext: () => editor.view.dispatch(selectMatch(editor.state, getFindState(editor.state).index + 1)),
    findPrev: () => editor.view.dispatch(selectMatch(editor.state, getFindState(editor.state).index - 1)),
    replace: (x) => {
      const fs = getFindState(editor.state)
      const m = fs.matches[fs.index]
      if (!m) return
      const rep = String(x.replacement ?? '')
      const tr = editor.state.tr
      if (rep) tr.insertText(rep, m.from, m.to)
      else tr.delete(m.from, m.to)
      editor.view.dispatch(tr)
      const next = getFindState(editor.state)
      if (next.matches.length) editor.view.dispatch(selectMatch(editor.state, Math.min(fs.index, next.matches.length - 1)))
    },
    replaceAll: (x) => {
      const fs = getFindState(editor.state)
      if (!fs.matches.length) return
      const rep = String(x.replacement ?? '')
      const tr = editor.state.tr
      for (const m of [...fs.matches].reverse()) {
        if (rep) tr.insertText(rep, m.from, m.to)
        else tr.delete(m.from, m.to)
      }
      editor.view.dispatch(tr)
    },
    clearFind: () => editor.view.dispatch(editor.state.tr.setMeta(findKey, { query: '', index: -1 })),

    // History (Yjs undo manager: only this user's own changes)
    undo: () => void editor.commands.undo(),
    redo: () => void editor.commands.redo(),

    // Comments
    addComment: (x) => {
      const { state } = editor
      const { from, to, empty } = state.selection
      if (empty) throw new Error('Für einen Kommentar zuerst Text markieren.')
      if (x.text == null || x.text === '') {
        env.openDraft()
        return
      }
      const binding = ySyncPluginKey.getState(state)?.binding
      if (!binding) throw new Error('Editor ist noch nicht mit dem Dokument verbunden.')
      const frag = getFragment(ydoc)
      const id = addCommentThread(ydoc, {
        from: toRelative(from, frag, binding.mapping),
        to: toRelative(to, frag, binding.mapping),
        quote: state.doc.textBetween(from, to, ' '),
        user,
        text: String(x.text),
        known: env.knownNames(),
      })
      env.setActiveComment(id)
    },
    replyComment: (x) => replyToComment(ydoc, String(x.id), user, String(x.text ?? ''), env.knownNames()),
    resolveComment: (x) => {
      setCommentResolved(ydoc, String(x.id), true, user)
      if (env.getActiveComment() === x.id) env.setActiveComment(null)
    },
    reopenComment: (x) => setCommentResolved(ydoc, String(x.id), false, user),
    deleteComment: (x) => {
      deleteCommentThread(ydoc, String(x.id))
      if (env.getActiveComment() === x.id) env.setActiveComment(null)
    },
    setActiveComment: (x) => env.setActiveComment(x.id ? String(x.id) : null),

    // Suggestions (track changes)
    setMode: (x) => {
      const m = String(x.mode ?? 'edit') as SuggestionMode
      if (!['edit', 'suggest', 'view'].includes(m)) throw new Error(`Unbekannter Modus: ${m}`)
      env.setMode(m)
    },
    acceptSuggestion: (x) => decide(x, true),
    rejectSuggestion: (x) => decide(x, false),
    acceptAll: () => decide({}, true, true),
    rejectAll: () => decide({}, false, true),

    // View
    zoom: (x) => env.setZoom(Math.max(ZOOM_MIN, Math.min(ZOOM_MAX, Number(x.value ?? 100)))),
    zoomIn: () => env.setZoom(Math.min(ZOOM_MAX, Math.round(env.getZoom() / 10) * 10 + 10)),
    zoomOut: () => env.setZoom(Math.max(ZOOM_MIN, Math.round(env.getZoom() / 10) * 10 - 10)),
    setPageless: (x) => env.setPageless(!!x.value),
    togglePageless: () => env.setPageless(!env.getPageless()),
    setHeader: (x) => setSetting(ydoc, 'header', String(x.text ?? '')),
    setFooter: (x) => setSetting(ydoc, 'footer', String(x.text ?? '')),
    setTitle: (x) => setSetting(ydoc, 'title', String(x.text ?? '')),
    focus: () => void editor.commands.focus(),
    selectAll: () => void editor.chain().focus().selectAll().run(),
    selectText: (x) => {
      // Select the n-th occurrence of a text (tests, AI helpers).
      const q = String(x.text ?? '')
      let n = Number(x.occurrence ?? 1)
      let done = false
      editor.state.doc.descendants((node, pos) => {
        if (done || !node.isText) return !done
        let i = (node.text ?? '').indexOf(q)
        while (i >= 0 && !done) {
          if (--n === 0) {
            editor.view.dispatch(editor.state.tr.setSelection(TextSelection.create(editor.state.doc, pos + i, pos + i + q.length)))
            done = true
          }
          i = (node.text ?? '').indexOf(q, i + 1)
        }
        return false
      })
      if (!done) throw new Error(`„${q}“ nicht gefunden.`)
    },
  }

  function decide(x: Args, accept: boolean, all = false) {
    const ids = all ? null : new Set<string>(Array.isArray(x.ids) ? x.ids.map(String) : x.id ? [String(x.id)] : [])
    if (ids && !ids.size) throw new Error('id fehlt')
    const tr = decideSuggestions(editor.state, ids, accept)
    if (tr) editor.view.dispatch(tr)
  }

  return {
    names: Object.keys(commands),
    run(name: string, args?: unknown) {
      const fn = commands[name]
      if (!fn) throw new Error(`Unbekannter Befehl: ${name}`)
      if (editor.isDestroyed) throw new Error('Editor ist geschlossen.')
      fn(a(args))
    },
  }
}

const STYLE_OF = (editor: Editor): string => {
  if (editor.isActive('codeBlock')) return 'code'
  if (editor.isActive('blockquote')) return 'quote'
  if (editor.isActive('heading', { isTitle: true })) return 'title'
  for (const l of [1, 2, 3, 4]) if (editor.isActive('heading', { level: l })) return `heading${Math.min(l, 3)}`
  return 'standard'
}

/** Toolbar state for getState(). */
export function editorState(editor: Editor, env: Pick<CommandEnv, 'getMode' | 'getZoom' | 'getPageless' | 'getActiveComment' | 'ydoc'>) {
  const ts = editor.getAttributes('textStyle')
  const para = editor.isActive('heading') ? editor.getAttributes('heading') : editor.getAttributes('paragraph')
  const undo = yUndoPluginKey.getState(editor.state) as { hasUndoOps?: boolean; hasRedoOps?: boolean } | undefined
  const fs = getFindState(editor.state)
  const { from, to, empty } = editor.state.selection
  const ranges = commentRanges(editor.state)
  return {
    bold: editor.isActive('bold'),
    italic: editor.isActive('italic'),
    underline: editor.isActive('underline'),
    strike: editor.isActive('strike'),
    code: editor.isActive('code'),
    subscript: editor.isActive('subscript'),
    superscript: editor.isActive('superscript'),
    highlight: editor.isActive('highlight') ? editor.getAttributes('highlight').color ?? '#fff59d' : null,
    color: ts.color ?? null,
    fontFamily: ts.fontFamily ?? 'Geist',
    fontSize: ts.fontSize ?? '11pt',
    style: STYLE_OF(editor),
    align: para.textAlign ?? 'left',
    lineHeight: para.lineHeight ?? null,
    spaceBefore: para.spaceBefore ?? null,
    spaceAfter: para.spaceAfter ?? null,
    indent: para.indent ?? 0,
    list: editor.isActive('taskList') ? 'task' : editor.isActive('orderedList') ? 'ordered' : editor.isActive('bulletList') ? 'bullet' : null,
    inTable: editor.isActive('table'),
    link: editor.isActive('link') ? editor.getAttributes('link').href ?? null : null,
    canUndo: !!undo?.hasUndoOps,
    canRedo: !!undo?.hasRedoOps,
    selectionEmpty: empty,
    selectionFrom: from,
    selectionTo: to,
    selectedText: empty ? '' : editor.state.doc.textBetween(from, to, ' '),
    mode: env.getMode(),
    zoom: env.getZoom(),
    pageless: env.getPageless(),
    find: { query: fs.query, count: fs.matches.length, index: fs.index },
    activeComment: env.getActiveComment(),
    comments: listComments(env.ydoc).map((c) => ({ id: c.id, author: c.author, text: c.text, resolved: c.resolved, replies: c.replies.length, anchored: ranges.has(c.id) })),
    suggestions: collectSuggestions(editor.state.doc).map((s) => ({ id: s.id, type: s.type, author: s.author, kind: s.kind, text: s.text })),
    commentsPlugin: !!commentsKey.getState(editor.state),
  }
}
