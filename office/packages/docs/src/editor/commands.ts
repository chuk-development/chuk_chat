import type { Editor } from '@tiptap/core'
import { safeLinkUrl } from '../security/url'
import { NodeSelection, TextSelection } from '@tiptap/pm/state'
import type { Mark, Node as PMNode } from '@tiptap/pm/model'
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
import {
  addSource,
  getSettings,
  getTheme,
  listSources,
  marginPreset,
  MARGIN_PRESETS,
  normalizePage,
  setSetting,
  setSettings,
  THEMES,
  LANGUAGES,
  type DocSettings,
  type MarginPreset,
  type PageSetup,
  type Restriction,
} from '../collab/ydoc'
import { MAX_INDENT, MAX_IMAGE_BYTES, IMAGE_WRAPS, todayIso, formatDate, refTargets, captionLabels, CAPTION_KINDS, collectHeadings, type ImageWrap } from '../extensions'
import { collectSuggestions, decideSuggestions, type SuggestionInfo, type SuggestionMode } from '../extensions/suggestions'
import { findKey, getFindState, selectMatch } from '../extensions/findReplace'
import { bytesToBase64 } from '../convert/image'
import { iconSvg, shapeSvg } from './icons'
import type { BlobStore } from '../extensions/runtime'

/** View options that belong to one person (not shared in the document). */
export interface ViewOptions {
  ruler: boolean
  navigation: boolean
  focus: boolean
  gridlines: boolean
  darkPaper: boolean
  showMarks: boolean
  spellcheck: boolean
}

export const DEFAULT_VIEW: ViewOptions = { ruler: true, navigation: false, focus: false, gridlines: false, darkPaper: false, showMarks: false, spellcheck: true }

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
  // Optional (the component has them; tests may leave them out).
  getView?(): ViewOptions
  setView?(patch: Partial<ViewOptions>): void
  blobs?: BlobStore | null
  /** Select a suggestion group in the margin (next/previous change). */
  setActiveSuggestion?(ids: string[] | null): void
  getActiveSuggestion?(): string[] | null
  /** Show a compare view (redline) of an older version against the current document. */
  openCompare?(version: unknown, label?: string): void
  closeCompare?(): void
  /** Open the in-place editor of the header or footer. */
  editHeaderFooter?(which: 'header' | 'footer'): void
  /** Format painter: copy the format of the selection, apply it to the next selection. */
  getPainter?(): PainterFormat | null
  setPainter?(f: PainterFormat | null): void
  /** Scroll a document position into view. */
  scrollTo?(pos: number): void
  relayout?(): void
}

export interface PainterFormat {
  marks: Mark[]
  block: Record<string, unknown> | null
  sticky: boolean
}

export const STYLES: Record<string, string> = {
  standard: 'standard',
  Standard: 'standard',
  normal: 'standard',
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
  heading4: 'heading4',
  h4: 'heading4',
  'Überschrift 4': 'heading4',
  heading5: 'heading5',
  h5: 'heading5',
  'Überschrift 5': 'heading5',
  heading6: 'heading6',
  h6: 'heading6',
  'Überschrift 6': 'heading6',
  title: 'title',
  Titel: 'title',
  subtitle: 'subtitle',
  Untertitel: 'subtitle',
  quote: 'quote',
  Zitat: 'quote',
  code: 'code',
  Code: 'code',
  caption: 'caption',
  Beschriftung: 'caption',
}

/** Characters for the "Sonderzeichen" picker. */
export const SPECIAL_CHARS = ['„', '“', '‚', '‘', '«', '»', '–', '—', '…', '€', '£', '$', '§', '¶', '©', '®', '™', '°', '±', '×', '÷', '≈', '≠', '≤', '≥', '½', '¼', '¾', '²', '³', 'µ', '→', '←', '↑', '↓', '•', '·', '†', '‰', 'ß', 'ẞ', 'Ä', 'Ö', 'Ü', 'ä', 'ö', 'ü', '\u00a0']

/** Words like Word counts them: letters or digits, with inner apostrophes, dots and hyphens. */
export function countWords(text: string) {
  return (text.match(/[\p{L}\p{N}][\p{L}\p{N}'’.-]*/gu) ?? []).length
}

export interface TextCounts {
  words: number
  characters: number
  charactersWithSpaces: number
  paragraphs: number
}

const countCache = new WeakMap<PMNode, TextCounts>()

/** Counts of one top-level block, cached by node (unchanged blocks are not counted again). */
function blockCounts(node: PMNode): TextCounts {
  let c = countCache.get(node)
  if (!c) {
    const text = node.textBetween(0, node.content.size, ' ', ' ')
    let paragraphs = 0
    node.descendants((n) => {
      if (n.isTextblock && n.content.size > 0) paragraphs++
      return !n.isTextblock
    })
    if (node.isTextblock && node.content.size > 0) paragraphs = 1
    c = { words: countWords(text), characters: text.replace(/\s/g, '').length, charactersWithSpaces: node.textBetween(0, node.content.size, '\n').length, paragraphs }
    countCache.set(node, c)
  }
  return c
}

/** Word, character and paragraph counts of a document (cached per block). */
export function documentCounts(doc: PMNode): TextCounts {
  const out: TextCounts = { words: 0, characters: 0, charactersWithSpaces: 0, paragraphs: 0 }
  let first = true
  doc.forEach((n) => {
    const c = blockCounts(n)
    out.words += c.words
    out.characters += c.characters
    out.charactersWithSpaces += c.charactersWithSpaces + (first ? 0 : 1)
    out.paragraphs += c.paragraphs
    first = false
  })
  return out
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

function bool(v: unknown, cur: boolean): boolean {
  return v === undefined ? !cur : !!v
}

/** Set attributes on all text blocks in the selection. */
function setBlockAttrs(editor: Editor, fn: (attrs: Record<string, unknown>, node: PMNode) => Record<string, unknown>, types = ['paragraph', 'heading']) {
  const { state, view } = editor
  const tr = state.tr
  const { from, to } = state.selection
  state.doc.nodesBetween(from, to, (node, pos) => {
    if (node.isTextblock && types.includes(node.type.name)) {
      tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...fn(node.attrs, node) })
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

/** Position after the top-level block that holds `pos`. */
function afterTopBlock(doc: PMNode, pos: number): number {
  const $p = doc.resolve(Math.min(pos, doc.content.size))
  return $p.depth >= 1 ? $p.after(1) : pos
}

function svgDataUrl(svg: string) {
  return `data:image/svg+xml;base64,${bytesToBase64(new TextEncoder().encode(svg))}`
}

const CASE: Record<string, (s: string) => string> = {
  upper: (s) => s.toLocaleUpperCase('de-DE'),
  lower: (s) => s.toLocaleLowerCase('de-DE'),
  title: (s) => s.toLocaleLowerCase('de-DE').replace(/(^|[\s\-–(„"])(\p{L})/gu, (_m, p, c: string) => p + c.toLocaleUpperCase('de-DE')),
  sentence: (s) => s.toLocaleLowerCase('de-DE').replace(/(^\s*|[.!?]\s+)(\p{L})/gu, (_m, p, c: string) => p + c.toLocaleUpperCase('de-DE')),
}

const FORMAT_MARKS = ['bold', 'italic', 'underline', 'strike', 'code', 'subscript', 'superscript', 'highlight', 'textStyle']
const PARA_FORMAT = ['textAlign', 'lineHeight', 'spaceBefore', 'spaceAfter', 'indent', 'firstLine', 'shading']

/** Group suggestions like the margin cards do: neighbours of one author belong together. */
export function groupSuggestions(list: SuggestionInfo[]): SuggestionInfo[][] {
  const groups: SuggestionInfo[][] = []
  for (const s of list) {
    const g = groups[groups.length - 1]
    const last = g?.[g.length - 1]
    if (last && last.authorId === s.authorId && s.from <= last.to + 1) g.push(s)
    else groups.push([s])
  }
  return groups
}

export function createCommandRunner(env: CommandEnv) {
  const { editor, ydoc, user } = env
  const chain = () => editor.chain().focus()
  const settings = () => getSettings(ydoc)

  async function storeImage(bytes: Uint8Array, mime: string): Promise<string> {
    if (env.blobs) return env.blobs.put(bytes, mime)
    return `data:${mime};base64,${bytesToBase64(bytes)}`
  }

  function insertImageNode(src: string, attrs: Record<string, unknown> = {}) {
    const { state } = editor
    const node = state.schema.nodes.image.create({ src, alt: attrs.alt ?? null, width: attrs.width ?? null, wrap: attrs.wrap ?? 'inline', title: attrs.title ?? null })
    const sel = state.selection
    const $from = sel.$from
    const tr = state.tr
    let at: number
    if (sel instanceof NodeSelection && sel.node.isBlock) {
      // A selected image (or other object): the new one goes after it.
      at = sel.to
      tr.insert(at, node)
    } else if ($from.parent.isTextblock && $from.parent.content.size === 0 && $from.depth === 1) {
      // In an empty paragraph the image takes its place.
      at = $from.before()
      tr.replaceWith(at, $from.after(), node)
    } else if ($from.parent.isTextblock && $from.depth === 1 && $from.parentOffset === $from.parent.content.size) {
      at = $from.after()
      tr.insert(at, node)
    } else {
      // Inside text: split there, like Google Docs.
      tr.replaceSelectionWith(node)
      at = tr.mapping.map(sel.from, -1)
      const found = tr.doc.nodeAt(at)?.type.name === 'image' ? at : tr.doc.resolve(Math.min(at + 1, tr.doc.content.size)).before()
      at = found
    }
    // The cursor goes after the image, so typing or inserting continues there.
    const after = at + node.nodeSize
    if (after >= tr.doc.content.size || !tr.doc.resolve(after).nodeAfter?.isTextblock) tr.insert(after, state.schema.nodes.paragraph.create())
    tr.setSelection(TextSelection.near(tr.doc.resolve(Math.min(after + 1, tr.doc.content.size)))).scrollIntoView()
    editor.view.dispatch(tr)
    editor.commands.focus()
  }

  function selectedImage(): { pos: number; node: PMNode } | null {
    const sel = editor.state.selection
    if (sel instanceof NodeSelection && sel.node.type.name === 'image') return { pos: sel.from, node: sel.node }
    return null
  }

  function setImageAttrs(attrs: Record<string, unknown>) {
    const img = selectedImage()
    if (!img) throw new Error('Kein Bild ausgewählt.')
    editor.view.dispatch(editor.state.tr.setNodeMarkup(img.pos, undefined, { ...img.node.attrs, ...attrs }))
  }

  function setPage(patch: Partial<PageSetup>) {
    const cur = settings().page
    setSetting(ydoc, 'page', normalizePage({ ...cur, ...patch, margins: { ...cur.margins, ...(patch.margins ?? {}) } }))
    env.relayout?.()
  }

  function view(): ViewOptions {
    return env.getView?.() ?? DEFAULT_VIEW
  }
  function setView(patch: Partial<ViewOptions>) {
    if (!env.setView) throw new Error('Ansicht ist hier nicht verfügbar.')
    env.setView(patch)
  }

  function insertInline(node: { type: string; attrs?: Record<string, unknown> }, trailingSpace = true) {
    const c = chain().insertContent(node)
    ;(trailingSpace ? c.insertContent(' ') : c).run()
  }

  /**
   * Insert a block object like Word: an empty line becomes the object; otherwise it goes after
   * the current block (selected text stays). The cursor goes into it (`inside`) or after it.
   */
  function insertBlock(node: PMNode, inside = 0) {
    const { state } = editor
    const sel = state.selection
    const $from = sel.$from
    const tr = state.tr
    let at: number
    if (sel.empty && $from.parent.isTextblock && $from.parent.content.size === 0 && $from.depth === 1) {
      at = $from.before()
      tr.replaceWith(at, $from.after(), node)
    } else if (sel instanceof NodeSelection && sel.node.isBlock && sel.$from.depth === 0) {
      at = sel.to
      tr.insert(at, node)
    } else {
      at = afterTopBlock(state.doc, sel.to)
      tr.insert(at, node)
    }
    const after = at + node.nodeSize
    if (after >= tr.doc.content.size) tr.insert(after, state.schema.nodes.paragraph.create())
    tr.setSelection(TextSelection.near(tr.doc.resolve(inside ? at + inside : Math.min(after + 1, tr.doc.content.size)))).scrollIntoView()
    editor.view.dispatch(tr)
    editor.commands.focus()
  }

  /** Word puts notes, citations and references after the selection, it does not replace it. */
  function collapseToEnd() {
    const sel = editor.state.selection
    if (!sel.empty && !(sel instanceof NodeSelection)) editor.view.dispatch(editor.state.tr.setSelection(TextSelection.create(editor.state.doc, sel.to)))
  }

  function suggestionGroups() {
    return groupSuggestions(collectSuggestions(editor.state.doc))
  }

  function gotoChange(dir: 1 | -1): string[] | null {
    const groups = suggestionGroups()
    if (!groups.length) return null
    const cur = env.getActiveSuggestion?.()
    const head = editor.state.selection.from
    let idx: number
    const ci = cur ? groups.findIndex((g) => g.some((s) => cur.includes(s.id))) : -1
    if (ci >= 0) idx = (ci + dir + groups.length) % groups.length
    else if (dir === 1) {
      idx = groups.findIndex((g) => g[0].from > head)
      if (idx < 0) idx = 0
    } else {
      idx = -1
      for (let i = groups.length - 1; i >= 0; i--) if (groups[i][0].from < head) {
        idx = i
        break
      }
      if (idx < 0) idx = groups.length - 1
    }
    const g = groups[idx]
    const pos = Math.min(g[0].from + (g[0].node ? 0 : 0), editor.state.doc.content.size)
    try {
      editor.view.dispatch(editor.state.tr.setSelection(TextSelection.near(editor.state.doc.resolve(pos))).scrollIntoView())
    } catch {
      /* position not valid */
    }
    const ids = g.map((s) => s.id)
    env.setActiveSuggestion?.(ids)
    env.scrollTo?.(pos)
    return ids
  }

  function currentChange(): string[] | null {
    const cur = env.getActiveSuggestion?.()
    if (cur?.length) return cur
    const head = editor.state.selection.from
    const g = suggestionGroups().find((x) => head >= x[0].from && head <= x[x.length - 1].to)
    return g ? g.map((s) => s.id) : null
  }

  const commands: Record<string, (args: Args) => unknown> = {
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
      setBlockAttrs(editor, () => ({ textAlign: null, indent: 0, firstLine: null, lineHeight: null, spaceBefore: null, spaceAfter: null, shading: null }))
      if (editor.isActive('heading')) chain().setParagraph().run()
    },
    changeCase: (x) => {
      const fn = CASE[String(x.value ?? 'upper')]
      if (!fn) throw new Error(`Unbekannte Schreibweise: ${x.value}`)
      const { from, to, empty } = editor.state.selection
      if (empty) throw new Error('Zuerst Text markieren.')
      const tr = editor.state.tr
      // Whole selected text at once (sentence and title case need the context).
      const text = editor.state.doc.textBetween(from, to, '\n', '\uFFFC')
      const nt = fn(text)
      let off = 0
      editor.state.doc.nodesBetween(from, to, (n, pos) => {
        if (!n.isText) {
          if (n.isInline) off++
          return true
        }
        const a0 = Math.max(from, pos)
        const b0 = Math.min(to, pos + n.nodeSize)
        // Text offsets: blocks add a newline between them in textBetween.
        const start = text.indexOf(n.text!.slice(a0 - pos, b0 - pos), off)
        if (start < 0) return false
        const piece = nt.slice(start, start + (b0 - a0))
        off = start + (b0 - a0)
        if (piece !== n.text!.slice(a0 - pos, b0 - pos) && piece.length === b0 - a0) tr.replaceWith(a0, b0, editor.schema.text(piece, n.marks))
        return false
      })
      if (tr.docChanged) {
        tr.setSelection(TextSelection.create(tr.doc, from, to))
        editor.view.dispatch(tr)
      }
    },
    formatPainter: (x) => {
      if (!env.setPainter) throw new Error('Format übertragen ist hier nicht verfügbar.')
      const on = env.getPainter?.()
      if (on && x.value !== true) return env.setPainter(null)
      const { $from } = editor.state.selection
      const marks = (editor.state.storedMarks ?? $from.marks()).filter((m) => FORMAT_MARKS.includes(m.type.name))
      const p = $from.parent
      const block = p.isTextblock ? Object.fromEntries(PARA_FORMAT.map((k) => [k, p.attrs[k] ?? null])) : null
      env.setPainter({ marks: [...marks], block, sticky: !!x.sticky })
    },
    applyFormat: () => {
      const f = env.getPainter?.()
      if (!f) throw new Error('Format übertragen ist nicht aktiv.')
      let { from, to, empty } = editor.state.selection
      const tr = editor.state.tr
      if (empty) {
        // A click without selection: the word under the cursor.
        const $p = editor.state.selection.$from
        const text = $p.parent.textContent
        let s = $p.parentOffset
        let e = $p.parentOffset
        while (s > 0 && /[\p{L}\p{N}]/u.test(text[s - 1])) s--
        while (e < text.length && /[\p{L}\p{N}]/u.test(text[e])) e++
        from = $p.start() + s
        to = $p.start() + e
      }
      if (to > from) {
        for (const m of FORMAT_MARKS) tr.removeMark(from, to, editor.schema.marks[m])
        for (const m of f.marks) tr.addMark(from, to, m)
      }
      if (f.block) {
        tr.doc.nodesBetween(from, Math.max(from, to), (n, pos) => {
          if (n.isTextblock && 'textAlign' in n.attrs) {
            tr.setNodeMarkup(pos, undefined, { ...n.attrs, ...Object.fromEntries(Object.entries(f.block!).filter(([k]) => k in n.attrs)) })
            return false
          }
          return true
        })
      }
      if (tr.docChanged) editor.view.dispatch(tr)
      if (!f.sticky) env.setPainter?.(null)
    },

    // Paragraph styles
    setStyle: (x) => {
      const style = STYLES[String(x.style ?? x.value ?? '')]
      if (!style) throw new Error(`Unbekannter Stil: ${x.style ?? x.value}`)
      if (style !== 'quote' && editor.isActive('blockquote')) chain().lift('blockquote').run()
      if (style !== 'code' && editor.isActive('codeBlock')) chain().setParagraph().run()
      switch (style) {
        case 'standard':
          chain().setParagraph().updateAttributes('paragraph', { subtitle: false, caption: null }).run()
          break
        case 'subtitle':
          chain().setParagraph().updateAttributes('paragraph', { subtitle: true, caption: null }).run()
          break
        case 'caption':
          chain().setParagraph().updateAttributes('paragraph', { subtitle: false, caption: editor.getAttributes('paragraph').caption ?? 'figure' }).run()
          break
        case 'heading1':
        case 'heading2':
        case 'heading3':
        case 'heading4':
        case 'heading5':
        case 'heading6':
          chain()
            .setHeading({ level: Number(style.slice(-1)) as 1 | 2 | 3 | 4 | 5 | 6 })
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
    orderedList: () => {
      if (editor.isActive('orderedList', { multilevel: true })) return chain().updateAttributes('orderedList', { multilevel: false }).run()
      chain().toggleOrderedList().run()
    },
    multilevelList: () => {
      if (editor.isActive('orderedList')) {
        const on = !!editor.getAttributes('orderedList').multilevel
        if (on) return chain().toggleOrderedList().run()
        return chain().updateAttributes('orderedList', { multilevel: true }).run()
      }
      chain().toggleOrderedList().updateAttributes('orderedList', { multilevel: true }).run()
    },
    taskList: () => chain().toggleTaskList().run(),
    checklist: () => chain().toggleTaskList().run(),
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
    /** Left indent in cm (steps of 1.25 cm in the document). */
    indentLeft: (x) => setBlockAttrs(editor, () => ({ indent: Math.max(0, Math.min(MAX_INDENT, Math.round(Number(x.value ?? 0) / 1.25))) })),
    /** First-line indent in cm; negative = hanging. */
    firstLineIndent: (x) => setBlockAttrs(editor, () => ({ firstLine: x.value == null || Number(x.value) === 0 ? null : Math.round(Number(x.value) * 28.3465 * 10) / 10 })),
    align: (x) => {
      const v = String(x.value ?? 'left')
      if (!['left', 'center', 'right', 'justify'].includes(v)) throw new Error(`Unbekannte Ausrichtung: ${v}`)
      const img = selectedImage()
      if (img) return setImageAttrs({ wrap: v === 'center' ? 'center' : v === 'right' ? 'right' : 'inline' })
      chain().setTextAlign(v).run()
    },
    lineSpacing: (x) => setBlockAttrs(editor, () => ({ lineHeight: x.value == null ? null : Number(x.value) })),
    paragraphSpacing: (x) =>
      setBlockAttrs(editor, (at) => ({
        spaceBefore: 'before' in x ? (x.before == null ? null : Number(x.before)) : at.spaceBefore,
        spaceAfter: 'after' in x ? (x.after == null ? null : Number(x.after)) : at.spaceAfter,
      })),
    shading: (x) => setBlockAttrs(editor, () => ({ shading: x.color ?? x.value ?? null })),

    // Insert
    link: (x) => {
      const raw = String(x.href ?? x.url ?? '').trim()
      if (!raw) return void chain().extendMarkRange('link').unsetLink().run()
      // One URL check (SEC-12); a bare host gets https://.
      const href = safeLinkUrl(raw) ?? (/^[\w.-]+\.[a-z]{2,}(\/|$)/i.test(raw) ? safeLinkUrl('https://' + raw) : null)
      if (!href) throw new Error('Dieser Link ist nicht erlaubt (nur http, https, mailto, tel und Sprungziele im Dokument).')
      if (editor.state.selection.empty && x.text) {
        chain().insertContent({ type: 'text', text: String(x.text), marks: [{ type: 'link', attrs: { href } }] }).run()
      } else if (editor.state.selection.empty && !editor.isActive('link')) {
        chain().insertContent({ type: 'text', text: href, marks: [{ type: 'link', attrs: { href } }] }).run()
      } else chain().extendMarkRange('link').setLink({ href }).run()
    },
    unlink: () => chain().extendMarkRange('link').unsetLink().run(),
    /** Link to a heading, caption or bookmark in this document. */
    linkToTarget: (x) => {
      const id = String(x.target ?? '')
      if (!refTargets(editor.state.doc).some((t) => t.id === id)) throw new Error(`Ziel ${id} nicht gefunden.`)
      commands.link({ href: '#' + id, text: x.text })
    },
    image: (x) => {
      const src = String(x.src ?? x.ref ?? '')
      if (!src) throw new Error('image: src fehlt')
      if (src.startsWith('data:') && (src.length * 3) / 4 > MAX_IMAGE_BYTES) throw new Error('Bild ist größer als 5 MB.')
      insertImageNode(src, x)
    },
    imageFile: (x) => {
      const file = x.file as Blob | undefined
      if (!file) throw new Error('imageFile: file fehlt')
      if (file.size > MAX_IMAGE_BYTES) {
        env.setError('Bild ist größer als 5 MB.')
        return
      }
      return file.arrayBuffer().then(async (buf) => {
        const src = await storeImage(new Uint8Array(buf), file.type || 'image/png')
        if (!editor.isDestroyed) insertImageNode(src, { alt: x.alt ?? (file as File).name ?? null })
      }).catch((e: Error) => env.setError(`Bild konnte nicht gespeichert werden: ${e.message}`))
    },
    imageWrap: (x) => {
      const v = String(x.value ?? 'inline') as ImageWrap
      if (!IMAGE_WRAPS.includes(v)) throw new Error(`Unbekannter Umbruch: ${v}`)
      setImageAttrs({ wrap: v })
    },
    imageAlt: (x) => setImageAttrs({ alt: x.alt ? String(x.alt) : null }),
    imageWidth: (x) => setImageAttrs({ width: x.width == null ? null : Math.max(16, Math.round(Number(x.width))) }),
    shape: async (x) => {
      const svg = shapeSvg(String(x.shape ?? 'rect'), { fill: x.fill as string | undefined, stroke: x.stroke as string | undefined })
      const src = env.blobs ? await storeImage(new TextEncoder().encode(svg), 'image/svg+xml') : svgDataUrl(svg)
      insertImageNode(src, { alt: String(x.alt ?? `Form: ${x.shape ?? 'rect'}`), width: x.width ?? null })
    },
    icon: async (x) => {
      const svg = await iconSvg(String(x.name ?? 'star'), String(x.color ?? '#09090b'), Number(x.size ?? 48))
      const src = env.blobs ? await storeImage(new TextEncoder().encode(svg), 'image/svg+xml') : svgDataUrl(svg)
      insertImageNode(src, { alt: String(x.alt ?? x.name ?? 'Symbol'), width: Number(x.size ?? 48) })
    },
    table: (x) => {
      const rows = Math.max(1, Number(x.rows ?? 3))
      const cols = Math.max(1, Number(x.cols ?? 3))
      const { state } = editor
      const sel = state.selection
      const $from = sel.$from
      // Like Word: an empty line becomes the table; otherwise the table goes after the block.
      if (sel.empty && $from.parent.isTextblock && $from.parent.content.size === 0 && $from.depth === 1) {
        chain().insertTable({ rows, cols, withHeaderRow: x.header !== false }).run()
        const last = editor.state.doc.lastChild
        if (last?.type.name === 'table') {
          const tr = editor.state.tr.insert(editor.state.doc.content.size, editor.schema.nodes.paragraph.create())
          editor.view.dispatch(tr)
        }
        return
      }
      if (editor.isActive('table')) throw new Error('In einer Tabelle kann keine Tabelle eingefügt werden.')
      const at = afterTopBlock(state.doc, sel.to)
      const S = state.schema
      const header = x.header !== false
      const table = S.nodes.table.create(
        null,
        Array.from({ length: rows }, (_, r) =>
          S.nodes.tableRow.create(null, Array.from({ length: cols }, () => (header && r === 0 ? S.nodes.tableHeader : S.nodes.tableCell).create(null, S.nodes.paragraph.create()))),
        ),
      )
      const tr = state.tr.insert(at, table)
      // A paragraph after a table at the end, so one can write on.
      if (at + table.nodeSize >= tr.doc.content.size) tr.insert(tr.doc.content.size, S.nodes.paragraph.create())
      tr.setSelection(TextSelection.near(tr.doc.resolve(at + 4))).scrollIntoView()
      editor.view.dispatch(tr)
      editor.commands.focus()
    },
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
    cellColor: (x) => {
      if (!editor.isActive('table')) throw new Error('Nicht in einer Tabelle.')
      chain().setCellAttribute('background', x.color ?? x.value ?? null).run()
    },
    tableBorders: (x) => {
      if (!editor.isActive('table')) throw new Error('Nicht in einer Tabelle.')
      const v = String(x.value ?? 'all')
      if (!['all', 'outer', 'horizontal', 'none'].includes(v)) throw new Error(`Unbekannte Rahmen: ${v}`)
      chain().updateAttributes('table', { borders: v }).run()
    },
    horizontalRule: (x) => {
      chain().setHorizontalRule().run()
      if (x.variant && x.variant !== 'solid') {
        const before = editor.state.selection.from
        let hr = -1
        editor.state.doc.nodesBetween(0, before, (n, p) => {
          if (n.type.name === 'horizontalRule') hr = p
          return !n.isTextblock
        })
        const node = hr >= 0 ? editor.state.doc.nodeAt(hr) : null
        if (node) editor.view.dispatch(editor.state.tr.setNodeMarkup(hr, undefined, { ...node.attrs, variant: String(x.variant) }))
      }
    },
    divider: (x) => commands.horizontalRule(x),
    pageBreak: () => chain().insertContent({ type: 'pageBreak' }).run(),
    columnBreak: () => chain().insertContent({ type: 'pageBreak', attrs: { kind: 'column' } }).run(),
    blankPage: () => chain().insertContent([{ type: 'pageBreak' }, { type: 'paragraph' }, { type: 'pageBreak' }]).run(),
    coverPage: (x) => {
      const title = String(x.title ?? settings().title ?? '') || 'Titel des Dokuments'
      const content = [
        { type: 'paragraph', attrs: { spaceBefore: 160 } },
        { type: 'heading', attrs: { level: 1, isTitle: true }, content: [{ type: 'text', text: title }] },
        { type: 'paragraph', attrs: { subtitle: true }, content: [{ type: 'text', text: String(x.subtitle ?? 'Untertitel') }] },
        { type: 'paragraph', attrs: { spaceBefore: 24 }, content: [{ type: 'text', text: `${String(x.author ?? user.name)} · ${formatDate(todayIso())}` }] },
        { type: 'pageBreak' },
      ]
      editor.chain().focus().insertContentAt(0, content).run()
      // Continue after the cover page (the page break would stay selected otherwise).
      let after = 0
      editor.state.doc.forEach((n, off) => {
        if (!after && n.type.name === 'pageBreak') after = off + n.nodeSize
      })
      if (after) editor.view.dispatch(editor.state.tr.setSelection(TextSelection.near(editor.state.doc.resolve(Math.min(after + 1, editor.state.doc.content.size)))))
    },
    textBox: (x) => {
      const text = String(x.text ?? '')
      const S = editor.schema
      insertBlock(S.nodes.textBox.create(null, S.nodes.paragraph.create(null, text ? S.text(text) : null)), 2)
    },
    footnote: (x) => {
      collapseToEnd()
      chain().insertContent({ type: 'footnote', attrs: { text: String(x.text ?? ''), kind: 'footnote' } }).run()
    },
    endnote: (x) => {
      collapseToEnd()
      chain().insertContent({ type: 'footnote', attrs: { text: String(x.text ?? ''), kind: 'endnote' } }).run()
    },
    tableOfContents: () => insertBlock(editor.schema.nodes.tableOfContents.create()),
    updateToc: () => {
      env.relayout?.()
      // Node views redraw on the next update.
      editor.view.dispatch(editor.state.tr.setMeta('tocUpdate', true))
    },
    specialChar: (x) => chain().insertContent(String(x.char ?? '')).run(),
    symbol: (x) => chain().insertContent(String(x.char ?? '')).run(),
    insertText: (x) => chain().insertContent(String(x.text ?? '')).run(),
    equation: (x) => {
      const sel = editor.state.selection
      // Selected text becomes the formula when no LaTeX is given.
      const latex = x.latex != null && x.latex !== '' ? String(x.latex) : sel.empty ? '' : editor.state.doc.textBetween(sel.from, sel.to, ' ')
      insertInline({ type: 'equation', attrs: { latex, display: !!x.display } }, !x.display)
    },
    editEquation: (x) => {
      const sel = editor.state.selection
      if (!(sel instanceof NodeSelection) || sel.node.type.name !== 'equation') throw new Error('Keine Formel ausgewählt.')
      editor.view.dispatch(editor.state.tr.setNodeMarkup(sel.from, undefined, { ...sel.node.attrs, latex: String(x.latex ?? '') }))
    },
    insertDate: (x) => {
      const f = String(x.format ?? 'long')
      const d = new Date()
      const text =
        f === 'short'
          ? d.toLocaleDateString('de-DE')
          : f === 'time'
            ? d.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })
            : f === 'datetime'
              ? `${d.toLocaleDateString('de-DE')} ${d.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })}`
              : d.toLocaleDateString('de-DE', { day: 'numeric', month: 'long', year: 'numeric' })
      chain().insertContent(text).run()
    },
    dateChip: (x) => insertInline({ type: 'dateChip', attrs: { date: String(x.date ?? todayIso(Number(x.offset ?? 0))) } }),
    mention: (x) => insertInline({ type: 'mention', attrs: { id: x.id ?? null, name: String(x.name ?? ''), color: x.color ?? null } }),
    docChip: (x) => insertInline({ type: 'docChip', attrs: { docId: x.id ?? x.docId ?? null, title: String(x.title ?? 'Dokument'), url: x.url ?? null, app: x.app ?? 'docs' } }),
    bookmark: (x) => {
      const name = String(x.name ?? '').trim() || `Lesezeichen ${refTargets(editor.state.doc).filter((t) => t.kind === 'bookmark').length + 1}`
      const id = String(x.id ?? 'bm' + Math.random().toString(36).slice(2, 8))
      collapseToEnd()
      chain().insertContent({ type: 'bookmark', attrs: { id, name } }).run()
      return id
    },
    crossReference: (x) => {
      const target = String(x.target ?? '')
      if (!refTargets(editor.state.doc).some((t) => t.id === target)) throw new Error(`Ziel ${target} nicht gefunden.`)
      const show = ['text', 'page', 'number', 'above'].includes(String(x.show)) ? String(x.show) : 'text'
      collapseToEnd()
      insertInline({ type: 'crossRef', attrs: { target, show } }, false)
    },
    caption: (x) => {
      const kind = String(x.kind ?? 'figure')
      if (!CAPTION_KINDS[kind]) throw new Error(`Unbekannte Beschriftung: ${kind}`)
      const text = String(x.text ?? '')
      const { state } = editor
      const sel = state.selection
      // After the selected image/table, else after the current block.
      let at: number
      if (sel instanceof NodeSelection && sel.node.isBlock) at = sel.to
      else if (editor.isActive('table')) at = afterTopBlock(state.doc, sel.from)
      else at = afterTopBlock(state.doc, sel.to)
      const p = state.schema.nodes.paragraph.create({ caption: kind }, text ? state.schema.text(text) : null)
      const tr = state.tr.insert(at, p)
      tr.setSelection(TextSelection.near(tr.doc.resolve(at + 1 + text.length)))
      editor.view.dispatch(tr)
      editor.commands.focus()
    },
    addSource: (x) => {
      if (!x.author || !x.title) throw new Error('Quelle braucht Autor und Titel.')
      return addSource(ydoc, { id: x.id as string | undefined, author: String(x.author), title: String(x.title), year: String(x.year ?? 'o. J.'), publisher: x.publisher as string | undefined, url: x.url as string | undefined })
    },
    citation: (x) => {
      let id = x.source ? String(x.source) : ''
      if (!id && x.author) id = commands.addSource(x) as string
      if (!id || !listSources(ydoc).some((s) => s.id === id)) throw new Error('Quelle nicht gefunden.')
      collapseToEnd()
      insertInline({ type: 'citation', attrs: { source: id, page: x.page ?? null } }, false)
      return id
    },
    bibliography: () => insertBlock(editor.schema.nodes.bibliography.create()),

    // Header and footer
    setHeader: (x) => setSetting(ydoc, 'header', String(x.text ?? '')),
    setFooter: (x) => setSetting(ydoc, 'footer', String(x.text ?? '')),
    setTitle: (x) => setSetting(ydoc, 'title', String(x.text ?? '')),
    headerFooter: (x) => {
      const patch: Partial<DocSettings> = {}
      for (const k of ['header', 'footer', 'headerFirst', 'footerFirst'] as const) if (k in x) patch[k] = String(x[k] ?? '')
      for (const k of ['headerAlign', 'footerAlign'] as const) if (k in x) {
        const v = String(x[k])
        if (!['left', 'center', 'right'].includes(v)) throw new Error(`Unbekannte Ausrichtung: ${v}`)
        patch[k] = v as DocSettings['headerAlign']
      }
      if ('firstPageDifferent' in x) patch.firstPageDifferent = !!x.firstPageDifferent
      setSettings(ydoc, patch)
    },
    editHeader: () => env.editHeaderFooter?.('header'),
    editFooter: () => env.editHeaderFooter?.('footer'),
    pageNumber: (x) => {
      const where = x.position === 'header' ? 'header' : 'footer'
      const text = x.format === 'n' ? '{page}' : x.format === 'page-n' ? 'Seite {page}' : 'Seite {page} von {pages}'
      const align = ['left', 'center', 'right'].includes(String(x.align)) ? String(x.align) : 'center'
      commands.headerFooter({ [where]: text, [`${where}Align`]: align })
    },

    // Design
    setTheme: (x) => {
      const id = String(x.value ?? x.theme ?? 'standard')
      if (!THEMES.some((t) => t.id === id)) throw new Error(`Unbekanntes Design: ${id}`)
      setSetting(ydoc, 'theme', id)
      env.relayout?.()
    },
    setDocFont: (x) => {
      setSettings(ydoc, { font: (x.body ?? x.value ?? null) as string | null, headingFont: (x.heading ?? null) as string | null })
      env.relayout?.()
    },
    pageColor: (x) => setSetting(ydoc, 'pageColor', (x.color ?? x.value ?? null) as string | null),
    watermark: (x) => {
      const text = x.text == null && x.value == null ? null : String(x.text ?? x.value ?? '')
      if (!text) return setSetting(ydoc, 'watermark', null)
      setSetting(ydoc, 'watermark', { text, color: String(x.color ?? '#a1a1aa'), opacity: Math.max(0.05, Math.min(1, Number(x.opacity ?? 0.25))), layout: x.layout === 'horizontal' ? 'horizontal' : 'diagonal' })
    },
    pageBorder: (x) => {
      const style = x.style ?? x.value
      if (!style || style === 'none') return setSetting(ydoc, 'pageBorder', null)
      if (!['single', 'double', 'dashed', 'dotted'].includes(String(style))) throw new Error(`Unbekannter Rahmen: ${style}`)
      setSetting(ydoc, 'pageBorder', { style: String(style) as 'single', color: String(x.color ?? '#71717a'), width: Math.max(0.25, Math.min(6, Number(x.width ?? 1))) })
    },

    // Layout
    pageSetup: (x) => {
      const patch: Partial<PageSetup> = {}
      if (x.size) patch.size = String(x.size) as PageSetup['size']
      if (x.orientation) patch.orientation = String(x.orientation) as PageSetup['orientation']
      if (x.margins) patch.margins = typeof x.margins === 'string' ? MARGIN_PRESETS[x.margins as MarginPreset] : (x.margins as PageSetup['margins'])
      if (x.columns != null) patch.columns = Number(x.columns)
      if (x.columnGap != null) patch.columnGap = Number(x.columnGap)
      if (patch.size && !['A4', 'A5', 'Letter', 'Legal'].includes(patch.size)) throw new Error(`Unbekanntes Format: ${patch.size}`)
      if (typeof x.margins === 'string' && !patch.margins) throw new Error(`Unbekannte Seitenränder: ${x.margins}`)
      setPage(patch)
    },
    margins: (x) => {
      const v = x.value
      const m = typeof v === 'string' ? MARGIN_PRESETS[v as MarginPreset] : (v as PageSetup['margins'])
      if (!m) throw new Error(`Unbekannte Seitenränder: ${String(v)}`)
      setPage({ margins: m })
    },
    orientation: (x) => {
      const v = String(x.value ?? 'portrait')
      if (!['portrait', 'landscape'].includes(v)) throw new Error(`Unbekannte Ausrichtung: ${v}`)
      setPage({ orientation: v as PageSetup['orientation'] })
    },
    pageSize: (x) => commands.pageSetup({ size: x.value }),
    columns: (x) => setPage({ columns: Number(x.value ?? 1) }),
    lineNumbers: (x) => setSetting(ydoc, 'lineNumbers', bool(x.value, settings().lineNumbers)),

    // Find and replace
    find: (x) => {
      const { view: v, state } = editor
      v.dispatch(state.tr.setMeta(findKey, { query: String(x.query ?? ''), caseSensitive: !!x.caseSensitive, index: 0 }))
      const fs = getFindState(editor.state)
      if (fs.matches.length) v.dispatch(selectMatch(editor.state, 0))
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
      const frag = ydoc.getXmlFragment('default')
      const id = addCommentThread(ydoc, {
        from: toRelative(from, frag, binding.mapping),
        to: toRelative(to, frag, binding.mapping),
        quote: state.doc.textBetween(from, to, ' '),
        user,
        text: String(x.text),
        known: env.knownNames(),
      })
      env.setActiveComment(id)
      return id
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
      const m = String(x.mode ?? x.value ?? 'edit') as SuggestionMode
      if (!['edit', 'suggest', 'view', 'comment'].includes(m)) throw new Error(`Unbekannter Modus: ${m}`)
      env.setMode(m)
    },
    trackChanges: (x) => env.setMode(bool(x.value, env.getMode() === 'suggest') ? 'suggest' : 'edit'),
    acceptSuggestion: (x) => decide(x, true),
    rejectSuggestion: (x) => decide(x, false),
    acceptAll: () => decide({}, true, true),
    rejectAll: () => decide({}, false, true),
    nextChange: () => gotoChange(1),
    prevChange: () => gotoChange(-1),
    /** Word "Annehmen": the current change (or the next one), then move on. */
    acceptAndNext: () => {
      const ids = currentChange() ?? gotoChange(1)
      if (!ids) throw new Error('Keine Änderungen im Dokument.')
      decide({ ids }, true)
      env.setActiveSuggestion?.(null)
      gotoChange(1)
    },
    rejectAndNext: () => {
      const ids = currentChange() ?? gotoChange(1)
      if (!ids) throw new Error('Keine Änderungen im Dokument.')
      decide({ ids }, false)
      env.setActiveSuggestion?.(null)
      gotoChange(1)
    },
    compareVersions: (x) => {
      if (!env.openCompare) throw new Error('Vergleichen ist hier nicht verfügbar.')
      const v = x.doc ?? x.update ?? x.version
      if (!v) throw new Error('compareVersions: doc fehlt')
      env.openCompare(v, x.label ? String(x.label) : undefined)
    },
    closeCompare: () => env.closeCompare?.(),
    protect: (x) => {
      const v = String(x.value ?? 'none')
      if (!['none', 'comment', 'suggest', 'view'].includes(v)) throw new Error(`Unbekannte Einschränkung: ${v}`)
      setSetting(ydoc, 'restrict', v as Restriction)
    },
    setLanguage: (x) => {
      const lang = String(x.lang ?? x.value ?? 'de-DE')
      if (!/^[a-z]{2}(-[A-Z]{2})?$/.test(lang)) throw new Error(`Unbekannte Sprache: ${lang}`)
      setSetting(ydoc, 'language', lang)
    },
    spellcheck: (x) => setView({ spellcheck: bool(x.value, view().spellcheck) }),

    // View
    zoom: (x) => env.setZoom(Math.max(ZOOM_MIN, Math.min(ZOOM_MAX, Number(x.value ?? 100)))),
    zoomIn: () => env.setZoom(Math.min(ZOOM_MAX, Math.round(env.getZoom() / 10) * 10 + 10)),
    zoomOut: () => env.setZoom(Math.max(ZOOM_MIN, Math.round(env.getZoom() / 10) * 10 - 10)),
    setPageless: (x) => env.setPageless(!!x.value),
    togglePageless: () => env.setPageless(!env.getPageless()),
    ruler: (x) => setView({ ruler: bool(x.value, view().ruler) }),
    navigation: (x) => setView({ navigation: bool(x.value, view().navigation) }),
    focusMode: (x) => setView({ focus: bool(x.value, view().focus) }),
    gridlines: (x) => setView({ gridlines: bool(x.value, view().gridlines) }),
    darkPaper: (x) => setView({ darkPaper: bool(x.value, view().darkPaper) }),
    showMarks: (x) => setView({ showMarks: bool(x.value, view().showMarks) }),
    goTo: (x) => {
      const target = String(x.target ?? x.bid ?? '')
      const t = refTargets(editor.state.doc).find((r) => r.id === target) ?? collectHeadings(editor.state.doc, 6).map((h) => ({ id: h.bid, pos: h.pos! })).find((h) => h.id === target)
      if (!t) throw new Error(`Ziel ${target} nicht gefunden.`)
      editor.view.dispatch(editor.state.tr.setSelection(TextSelection.near(editor.state.doc.resolve(Math.min(t.pos + 1, editor.state.doc.content.size)))).scrollIntoView())
      env.scrollTo?.(t.pos)
      editor.commands.focus()
    },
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
    /** Select the node at a position (images, chips; tests). */
    selectNode: (x) => {
      const pos = Number(x.pos)
      editor.view.dispatch(editor.state.tr.setSelection(NodeSelection.create(editor.state.doc, pos)))
    },
  }

  function decide(x: Args, accept: boolean, all = false) {
    const ids = all ? null : new Set<string>(Array.isArray(x.ids) ? x.ids.map(String) : x.id ? [String(x.id)] : [])
    if (ids && !ids.size) throw new Error('id fehlt')
    const tr = decideSuggestions(editor.state, ids, accept)
    if (tr) editor.view.dispatch(tr)
  }

  // App command ids (office/app COMMANDS.md) -> package commands. Args use `{ value }` like the app.
  const appIds: Record<string, (x: Args) => unknown> = {
    'format.painter': (x) => commands.formatPainter(x),
    'format.subscript': () => commands.subscript({}),
    'format.superscript': () => commands.superscript({}),
    'format.highlight': (x) => commands.highlight({ color: x.value ?? null }),
    'paragraph.multilevelList': () => commands.multilevelList({}),
    'paragraph.showMarks': (x) => commands.showMarks(x),
    'paragraph.shading': (x) => commands.shading({ color: x.value ?? null }),
    'insert.shape': (x) => commands.shape({ shape: x.shape ?? x.value ?? 'rect' }),
    'insert.icon': (x) => commands.icon({ name: x.name ?? x.value ?? 'star' }),
    'insert.textbox': (x) => commands.textBox(x),
    'insert.coverPage': (x) => commands.coverPage(x),
    'insert.blankPage': () => commands.blankPage({}),
    'insert.pageBreak': () => commands.pageBreak({}),
    'insert.pageNumber': (x) => commands.pageNumber(x),
    'insert.header': () => commands.editHeader({}),
    'insert.footer': () => commands.editFooter({}),
    'insert.date': (x) => (x.chip ? commands.dateChip(x) : commands.insertDate(x)),
    'insert.equation': (x) => commands.equation({ latex: x.latex ?? x.value ?? '', display: x.display }),
    'insert.bookmark': (x) => commands.bookmark(x),
    'insert.crossReference': (x) => commands.crossReference(x),
    'insert.mention': (x) => commands.mention(x),
    'insert.checklist': () => commands.taskList({}),
    'insert.divider': (x) => commands.horizontalRule({ variant: x.value }),
    'design.theme': (x) => commands.setTheme({ value: x.value }),
    'design.fonts': (x) => commands.setDocFont({ body: x.value ?? x.body ?? null, heading: x.heading ?? null }),
    'design.pageColor': (x) => commands.pageColor({ color: x.value ?? null }),
    'design.watermark': (x) => commands.watermark(x),
    'design.pageBorders': (x) => commands.pageBorder({ style: x.style ?? x.value ?? 'single', color: x.color, width: x.width }),
    'layout.margins': (x) => commands.margins(x),
    'layout.orientation': (x) => commands.orientation(x),
    'layout.size': (x) => commands.pageSize(x),
    'layout.columns': (x) => commands.columns(x),
    'layout.breaks': (x) => (x.value === 'column' ? commands.columnBreak({}) : commands.pageBreak({})),
    'layout.lineNumbers': (x) => commands.lineNumbers(x),
    'layout.position': (x) => commands.imageWrap({ value: x.value === 'center' ? 'center' : x.value === 'right' ? 'right' : x.value === 'left' ? 'left' : 'inline' }),
    'layout.wrap': (x) => commands.imageWrap({ value: x.value ?? 'left' }),
    'layout.indentLeft': (x) => commands.indentLeft(x),
    'layout.firstLine': (x) => commands.firstLineIndent(x),
    'layout.spacing': (x) => commands.paragraphSpacing(x),
    'references.toc': () => commands.tableOfContents({}),
    'references.updateToc': () => commands.updateToc({}),
    'references.footnote': (x) => commands.footnote(x),
    'references.endnote': (x) => commands.endnote(x),
    'references.citation': (x) => commands.citation(x),
    'references.bibliography': () => commands.bibliography({}),
    'references.caption': (x) => commands.caption(x),
    'references.crossReference': (x) => commands.crossReference(x),
    'review.spelling': (x) => commands.spellcheck(x),
    'review.language': (x) => commands.setLanguage(x),
    'review.trackChanges': (x) => commands.trackChanges(x),
    'review.accept': () => commands.acceptAndNext({}),
    'review.reject': () => commands.rejectAndNext({}),
    'review.acceptAll': () => commands.acceptAll({}),
    'review.rejectAll': () => commands.rejectAll({}),
    'review.nextChange': () => commands.nextChange({}),
    'review.prevChange': () => commands.prevChange({}),
    'review.compare': (x) => commands.compareVersions(x),
    'review.protect': (x) => commands.protect(x),
    'view.ruler': (x) => commands.ruler(x),
    'view.gridlines': (x) => commands.gridlines(x),
    'view.navigation': (x) => commands.navigation(x),
    'view.focus': (x) => commands.focusMode(x),
    'view.darkPaper': (x) => commands.darkPaper(x),
    'view.zoom': (x) => commands.zoom(x),
  }

  return {
    names: [...Object.keys(commands), ...Object.keys(appIds)],
    run(name: string, args?: unknown): unknown {
      const fn = commands[name] ?? appIds[name]
      if (!fn) throw new Error(`Unbekannter Befehl: ${name}`)
      if (editor.isDestroyed) throw new Error('Editor ist geschlossen.')
      return fn(a(args))
    },
  }
}

const STYLE_OF = (editor: Editor): string => {
  if (editor.isActive('codeBlock')) return 'code'
  if (editor.isActive('blockquote')) return 'quote'
  if (editor.isActive('heading', { isTitle: true })) return 'title'
  for (const l of [1, 2, 3, 4, 5, 6]) if (editor.isActive('heading', { level: l })) return `heading${l}`
  if (editor.isActive('paragraph', { subtitle: true })) return 'subtitle'
  const cap = editor.getAttributes('paragraph').caption
  if (cap) return 'caption'
  return 'standard'
}

// Values derived from the document only, cached per document (one key press = one new document).
const docDerived = new WeakMap<PMNode, { suggestions?: unknown[]; captions?: Record<string, string> }>()
function derived(doc: PMNode) {
  let d = docDerived.get(doc)
  if (!d) docDerived.set(doc, (d = {}))
  return d
}

/** Toolbar state for getState(). */
export function editorState(editor: Editor, env: Pick<CommandEnv, 'getMode' | 'getZoom' | 'getPageless' | 'getActiveComment' | 'ydoc' | 'getView' | 'getPainter'>) {
  const ts = editor.getAttributes('textStyle')
  const para = editor.isActive('heading') ? editor.getAttributes('heading') : editor.getAttributes('paragraph')
  const undo = yUndoPluginKey.getState(editor.state) as { hasUndoOps?: boolean; hasRedoOps?: boolean } | undefined
  const fs = getFindState(editor.state)
  const { from, to, empty } = editor.state.selection
  const ranges = commentRanges(editor.state)
  const s = getSettings(env.ydoc)
  const v = env.getView?.() ?? DEFAULT_VIEW
  const sel = editor.state.selection
  const image = sel instanceof NodeSelection && sel.node.type.name === 'image' ? { wrap: sel.node.attrs.wrap, alt: sel.node.attrs.alt, width: sel.node.attrs.width } : null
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
    fontFamily: ts.fontFamily ?? s.font ?? getTheme(s.theme).exportBody,
    fontSize: ts.fontSize ?? '11pt',
    style: STYLE_OF(editor),
    align: para.textAlign ?? 'left',
    lineHeight: para.lineHeight ?? null,
    spaceBefore: para.spaceBefore ?? null,
    spaceAfter: para.spaceAfter ?? null,
    indent: para.indent ?? 0,
    firstLine: para.firstLine ?? null,
    shading: para.shading ?? null,
    list: editor.isActive('taskList') ? 'task' : editor.isActive('orderedList') ? 'ordered' : editor.isActive('bulletList') ? 'bullet' : null,
    multilevelList: editor.isActive('orderedList', { multilevel: true }),
    inTable: editor.isActive('table'),
    link: editor.isActive('link') ? editor.getAttributes('link').href ?? null : null,
    image,
    canUndo: !!undo?.hasUndoOps,
    canRedo: !!undo?.hasRedoOps,
    selectionEmpty: empty,
    selectionFrom: from,
    selectionTo: to,
    selectedText: empty ? '' : editor.state.doc.textBetween(from, to, ' '),
    mode: env.getMode(),
    trackChanges: env.getMode() === 'suggest',
    zoom: env.getZoom(),
    pageless: env.getPageless(),
    find: { query: fs.query, count: fs.matches.length, index: fs.index },
    activeComment: env.getActiveComment(),
    comments: listComments(env.ydoc).map((c) => ({ id: c.id, author: c.author, text: c.text, resolved: c.resolved, replies: c.replies.length, anchored: ranges.has(c.id) })),
    suggestions: (derived(editor.state.doc).suggestions ??= collectSuggestions(editor.state.doc).map((x) => ({ id: x.id, type: x.type, author: x.author, kind: x.kind, text: x.text, ...(x.node ? { node: x.node } : {}), ...(x.detail ? { detail: x.detail } : {}) }))),
    commentsPlugin: !!commentsKey.getState(editor.state),
    // Page setup and design (shared settings)
    pageSize: s.page.size,
    orientation: s.page.orientation,
    margins: marginPreset(s.page.margins),
    marginsCm: s.page.margins,
    columns: s.page.columns,
    designTheme: s.theme,
    themes: THEMES.map((t) => ({ id: t.id, label: t.label })),
    docFont: s.font,
    headingFont: s.headingFont,
    pageColor: s.pageColor,
    watermark: s.watermark,
    pageBorder: s.pageBorder,
    lineNumbers: s.lineNumbers,
    language: s.language,
    languages: LANGUAGES,
    restrict: s.restrict,
    headerAlign: s.headerAlign,
    footerAlign: s.footerAlign,
    firstPageDifferent: s.firstPageDifferent,
    // Person-only view options
    ruler: v.ruler,
    navigation: v.navigation,
    focus: v.focus,
    gridlines: v.gridlines,
    darkPaper: v.darkPaper,
    showMarks: v.showMarks,
    spellcheck: v.spellcheck,
    formatPainter: !!env.getPainter?.(),
    captions: (derived(editor.state.doc).captions ??= Object.fromEntries(captionLabels(editor.state.doc))),
    sources: listSources(env.ydoc),
  }
}
