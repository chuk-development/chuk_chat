import { memo, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties } from 'react'
import { EditorContent, useEditor } from '@tiptap/react'
import type { UseEditorOptions } from '@tiptap/react'
import Collaboration from '@tiptap/extension-collaboration'
import CollaborationCaret from '@tiptap/extension-collaboration-caret'
import { ySyncPluginKey } from '@tiptap/y-tiptap'
import { EditorState } from '@tiptap/pm/state'
import type { Node as PMNode } from '@tiptap/pm/model'
import { Sparkles, X, Calendar, FileText, Sheet, Presentation, ListTree } from 'lucide-react'
import { AiOrigin, type EditorApi, type EditorProps } from '../types'
import {
  INDENT_PX,
  MAX_IMAGE_BYTES,
  Pagination,
  AtMenu,
  atMenuKey,
  ShowMarks,
  createDocsExtensions,
  ensureBlockIds,
  relayout,
  pageOfPos,
  collectHeadings,
  runtimeOf,
  todayIso,
  SKIP_SUGGESTION,
  type LayoutInfo,
  type PageLayout,
  type PageMap,
  type SuggestionMode,
} from '../extensions'
import { collectSuggestions } from '../extensions/suggestions'
import { CommentsHighlight, commentRanges, commentsKey, commentsMap, listComments, addCommentThread, replyToComment, setCommentResolved, deleteCommentThread, toRelative, type CommentThread } from '../collab/comments'
import { FRAGMENT, SETTINGS_KEY, getFragment, getSettings, getTheme, listSources, pageGeometry, setSettings, LANGUAGES, type DocSettings } from '../collab/ydoc'
import { diffDocs, versionDoc, type CompareStats } from '../collab/compare'
import { exportDoc, importDoc, MIME, normalizeFormat } from '../convert'
import { resolveImages, uploadDataImages } from '../convert/blobs'
import type { CommentExport } from '../convert/docx-export'
import { createDocsToolset } from '../ai/toolset'
import type { LayoutMeasure } from '../ai/check'
import { DEFAULT_VIEW, createCommandRunner, documentCounts, editorState, groupSuggestions, readFileAsDataUrl, type PainterFormat, type ViewOptions } from './commands'
import { Ruler } from './Ruler'
import { Avatar, Cards, type CardItem, type PersonInfo } from './Cards'
import { CompareView } from './CompareView'
import { LineNumbers } from './LineNumbers'
import { sanitizeHtmlString } from '../security/sanitizeHtml'
import { prepareImageBytes } from '../security/image'
import { safeLinkUrl } from '../security/url'

const COMMENT_GAP = 12
const COMMENT_W = 136
const PAD = 24

const STRENGTH: Record<SuggestionMode, number> = { edit: 0, suggest: 1, comment: 2, view: 3 }

function romanLower(n: number) {
  const r: [number, string][] = [[10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i']]
  let out = ''
  for (const [v, s] of r) while (n >= v) {
    out += s
    n -= v
  }
  return out
}

function fillTokens(t: string, page: number, pages: number, title: string) {
  return t
    .replace(/\{page\}/g, String(page))
    .replace(/\{pages\}/g, String(pages))
    .replace(/\{title\}/g, title)
    .replace(/\{date\}/g, new Date().toLocaleDateString('de-DE'))
}

interface AtItem {
  key: string
  label: string
  hint?: string
  icon: 'person' | 'date' | 'docs' | 'sheets' | 'slides'
  color?: string
  run: () => void
}

export function DocsEditor(props: EditorProps) {
  const { doc, awareness, user, readOnly = false, onReady } = props
  const initialMode: SuggestionMode = readOnly ? 'view' : props.mode ?? 'edit'
  const modeRef = useRef<SuggestionMode>(initialMode)
  const [mode, setModeState] = useState<SuggestionMode>(initialMode)
  const [zoom, setZoomState] = useState(100)
  const zoomRef = useRef(100)
  const [pageless, setPagelessState] = useState(false)
  const pagelessRef = useRef(false)
  const [layoutInfo, setLayoutInfo] = useState<LayoutInfo>({ pages: 1, footnotes: [], endnotes: [], endnotesTop: -1, contentHeight: 1123 })
  const layoutRef = useRef(layoutInfo)
  const pageMapRef = useRef<PageMap>({ starts: [], pages: [] })
  const [active, setActiveState] = useState<string | null>(null)
  const activeRef = useRef<string | null>(null)
  const [draft, setDraft] = useState(false)
  const [settings, setSettingsState] = useState<DocSettings>(() => getSettings(doc))
  const settingsRef = useRef(settings)
  const [viewOpts, setViewOpts] = useState<ViewOptions>(DEFAULT_VIEW)
  const viewRef = useRef<ViewOptions>(DEFAULT_VIEW)
  const [compare, setCompare] = useState<{ doc: PMNode; stats: CompareStats; label: string } | null>(null)
  const [painter, setPainterState] = useState<PainterFormat | null>(null)
  const painterRef = useRef<PainterFormat | null>(null)
  const [hfEdit, setHfEdit] = useState<{ which: 'header' | 'footer'; page: number } | null>(null)
  const [, setTick] = useState(0)
  const [error, setErrorState] = useState<string | null>(null)
  const errorRef = useRef<string | null>(null)
  const aiSuggestRef = useRef(true)
  const listeners = useRef(new Set<() => void>())
  const sheetRef = useRef<HTMLDivElement>(null)
  const sizerRef = useRef<HTMLDivElement>(null)
  const scrollRef = useRef<HTMLDivElement>(null)
  const rootRef = useRef<HTMLDivElement>(null)
  const [rulerLeft, setRulerLeft] = useState(0)
  const [viewW, setViewW] = useState(1200)
  const [cardRoom, setCardRoom] = useState(288)
  const cardsRef = useRef<HTMLDivElement>(null)
  const [atIndex, setAtIndex] = useState(0)
  const atItemsRef = useRef<AtItem[]>([])
  const [docResults, setDocResults] = useState<{ q: string; list: { id: string; title: string; url?: string; app?: string }[] }>({ q: '', list: [] })
  const blobsRef = useRef(props.blobs ?? null)
  blobsRef.current = props.blobs ?? null
  const propsRef = useRef(props)
  propsRef.current = props

  const geo = useMemo(() => pageGeometry(settings.page), [settings.page])
  const layout: PageLayout = useMemo(() => ({ pageW: geo.pageW, pageH: geo.pageH, margin: geo.margin, gap: geo.gap, columns: geo.columns, colGap: geo.colGap }), [geo])
  const layoutPropRef = useRef(layout)
  layoutPropRef.current = layout
  const STRIDE = layout.pageH + layout.gap

  const notify = useCallback(() => listeners.current.forEach((l) => l()), [])

  /** Effective mode: the document restriction can make it stricter. */
  const effMode = (m: SuggestionMode): SuggestionMode => {
    const r = settingsRef.current.restrict
    if (r === 'none' || readOnly) return m
    return STRENGTH[r] > STRENGTH[m] ? r : m
  }

  // The options (extensions) are built once per document; rebuilding them on every render costs time while typing.
  const editorOptions = useMemo(
    (): UseEditorOptions => ({
      extensions: [
        ...createDocsExtensions({
          getMode: () => (effMode(modeRef.current) === 'suggest' ? 'suggest' : 'edit'),
          getAuthor: () => ({ id: user.id, name: user.name, color: user.color, kind: 'user' }),
        }),
        Collaboration.configure({ document: doc, field: FRAGMENT, yUndoOptions: { trackedOrigins: [AiOrigin] } } as never),
        CollaborationCaret.configure({ provider: { awareness }, user: { id: user.id, name: user.name, color: user.color } }),
        CommentsHighlight.configure({ doc, fragment: getFragment(doc) }),
        Pagination.configure({
          getLayout: () => layoutPropRef.current,
          getPageless: () => pagelessRef.current,
          onLayout: (info, map) => {
            pageMapRef.current = map
            const prev = layoutRef.current
            const same = prev.pages === info.pages && prev.endnotesTop === info.endnotesTop && JSON.stringify(prev.footnotes) === JSON.stringify(info.footnotes) && JSON.stringify(prev.endnotes) === JSON.stringify(info.endnotes) && Math.abs(prev.contentHeight - info.contentHeight) < 1
            layoutRef.current = info
            if (!same) {
              setLayoutInfo(info)
              notify()
            }
            if (editorRef.current) runtimeOf(editorRef.current).events.dispatchEvent(new Event('layout'))
          },
          onMeasure: (s) => {
            const w = window as unknown as { __docsMeasure?: { ms: number; measured: number; blocks: number; full: boolean }[] }
            if (w.__docsMeasure) w.__docsMeasure.push(s)
          },
        }),
        AtMenu.configure({
          enabled: () => STRENGTH[effMode(modeRef.current)] <= 1,
          onKey: (e) => {
            const items = atItemsRef.current
            if (!items.length) return false
            if (e.key === 'ArrowDown') setAtIndex((i) => (i + 1) % items.length)
            else if (e.key === 'ArrowUp') setAtIndex((i) => (i - 1 + items.length) % items.length)
            else if (e.key === 'Enter' || e.key === 'Tab') {
              setAtIndex((i) => {
                items[Math.min(i, items.length - 1)]?.run()
                return 0
              })
            } else return false
            return true
          },
        }),
        ShowMarks.configure({ enabled: () => viewRef.current.showMarks }),
      ],
      editable: !readOnly && STRENGTH[initialMode] <= 1,
      shouldRerenderOnTransaction: false,
      editorProps: {
        attributes: { class: 'od-doc', lang: 'de-DE', spellcheck: 'true', 'aria-label': 'Dokument' },
        // Pasted HTML is cleaned in an inert document before ProseMirror reads it (SEC-09).
        transformPastedHTML: (html) => {
          try {
            return sanitizeHtmlString(html)
          } catch {
            return ''
          }
        },
        handlePaste: (view, event) => {
          const files = [...(event.clipboardData?.files ?? [])].filter((f) => f.type.startsWith('image/'))
          if (!files.length) {
            // Pasted HTML with data-URL images: move them into the blob store afterwards.
            if (blobsRef.current && /<img[^>]+src="data:/i.test(event.clipboardData?.getData('text/html') ?? '')) setTimeout(() => void migrateImages(), 0)
            return false
          }
          for (const f of files) insertImageFile(f, view.state.selection.from)
          return true
        },
        handleDrop: (view, event, _slice, moved) => {
          if (moved) return false
          const files = [...(event.dataTransfer?.files ?? [])].filter((f) => f.type.startsWith('image/'))
          if (!files.length) return false
          const pos = view.posAtCoords({ left: event.clientX, top: event.clientY })?.pos ?? view.state.selection.from
          for (const f of files) insertImageFile(f, pos)
          event.preventDefault()
          return true
        },
        handleClickOn: (view, _pos, node, _nodePos, event) => {
          // Internal links (#block id or bookmark) jump with Ctrl+click or in read mode.
          const a = (event.target as HTMLElement).closest?.('a[href^="#"]')
          if (a && (event.ctrlKey || event.metaKey || !view.editable)) {
            const id = a.getAttribute('href')!.slice(1)
            try {
              apiRef.current?.run('goTo', { target: id })
            } catch {
              /* not found */
            }
            return true
          }
          void node
          return false
        },
      },
    }),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [doc, awareness, user.id],
  )
  const editor = useEditor(editorOptions, [doc, awareness, user.id])
  const editorRef = useRef(editor)
  editorRef.current = editor
  const apiRef = useRef<EditorApi | null>(null)

  // The runtime the node views read (blobs, page numbers, links).
  useEffect(() => {
    if (!editor) return
    const rt = runtimeOf(editor)
    rt.ydoc = doc
    rt.blobs = props.blobs ?? null
    rt.pageOf = (pos) => pageOfPos(pageMapRef.current, pos)
    rt.openLink = (url) => {
      const safe = safeLinkUrl(url, { fragment: false })
      if (!safe) return
      if (propsRef.current.onOpenLink) propsRef.current.onOpenLink(safe)
      else window.open(safe, '_blank', 'noopener,noreferrer')
    }
    rt.searchDocuments = props.searchDocuments ?? null
    rt.readOnly = () => STRENGTH[effMode(modeRef.current)] > 1
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [editor, doc, props.blobs, props.searchDocuments])

  const setError = useCallback((msg: string | null) => {
    errorRef.current = msg
    setErrorState(msg)
    notify()
  }, [notify])

  async function migrateImages() {
    const ed = editorRef.current
    const blobs = blobsRef.current
    if (!ed || ed.isDestroyed || !blobs) return
    try {
      const map = await uploadDataImages(ed.state.doc, blobs)
      if (!map.size || ed.isDestroyed) return
      const tr = ed.state.tr
      ed.state.doc.descendants((n, pos) => {
        if (n.type.name === 'image' && map.has(n.attrs.src)) tr.setNodeMarkup(pos, undefined, { ...n.attrs, src: map.get(n.attrs.src) })
        return !n.isTextblock
      })
      tr.setMeta(SKIP_SUGGESTION, true).setMeta('addToHistory', false)
      if (tr.docChanged) ed.view.dispatch(tr)
    } catch (e) {
      setError(`Bilder konnten nicht verschlüsselt gespeichert werden: ${(e as Error).message}`)
    }
  }

  function insertImageFile(file: File, pos: number) {
    if (file.size > MAX_IMAGE_BYTES) {
      setError(`Bild „${file.name}“ ist größer als 5 MB.`)
      return
    }
    const blobs = blobsRef.current
    // Size header checked (decode bombs), SVG sanitised, before it is stored.
    const load = file.arrayBuffer().then((b) => {
      const img = prepareImageBytes(new Uint8Array(b), file.type || 'image/png')
      return blobs ? blobs.put(img.bytes, img.mime) : readFileAsDataUrl(new Blob([img.bytes as BlobPart], { type: img.mime }))
    })
    void load.then(
      (src) => {
        const ed = editorRef.current
        if (!ed || ed.isDestroyed) return
        ed.chain().focus().insertContentAt(Math.min(pos, ed.state.doc.content.size), { type: 'image', attrs: { src, alt: file.name } }).run()
      },
      (e: Error) => setError(`Bild konnte nicht gespeichert werden: ${e.message}`),
    )
  }

  const setActive = useCallback(
    (key: string | null) => {
      activeRef.current = key
      setActiveState(key)
      if (editor && !editor.isDestroyed) {
        const id = key?.startsWith('c:') ? key.slice(2) : null
        editor.view.dispatch(editor.state.tr.setMeta(commentsKey, { active: id }))
      }
      notify()
    },
    [editor, notify],
  )

  // Settings (header, footer, page setup) and comments from the Y doc.
  useEffect(() => {
    const m = doc.getMap(SETTINGS_KEY)
    const on = () => {
      const s = getSettings(doc)
      const pageChanged = JSON.stringify(s.page) !== JSON.stringify(settingsRef.current.page) || s.theme !== settingsRef.current.theme || s.font !== settingsRef.current.font || s.headingFont !== settingsRef.current.headingFont
      const restrictChanged = s.restrict !== settingsRef.current.restrict
      settingsRef.current = s
      setSettingsState(s)
      if (pageChanged && editorRef.current && !editorRef.current.isDestroyed) requestAnimationFrame(() => editorRef.current && !editorRef.current.isDestroyed && relayout(editorRef.current.view))
      if (restrictChanged) setModeState((x) => x)
      notify()
    }
    m.observe(on)
    const cm = commentsMap(doc)
    const onC = () => {
      setTick((t) => t + 1)
      notify()
    }
    cm.observeDeep(onC)
    const sm = doc.getMap('docSources')
    sm.observe(onC)
    return () => {
      m.unobserve(on)
      cm.unobserveDeep(onC)
      sm.unobserve(onC)
    }
  }, [doc, notify])

  // Re-render the chrome after each transaction (one frame at most).
  useEffect(() => {
    if (!editor) return
    let frame = 0
    let lastChrome = ''
    // The editor chrome (margin cards, AI marks, ruler indent, "@" menu) only needs a new render
    // when there is something to place or that state changed; a long plain document skips it.
    const chromeKey = () => {
      const st = editor.state
      const hasCards = commentsMap(doc).size > 0 || collectSuggestions(st.doc).length > 0
      const p = st.selection.$from.parent
      const at = atMenuKey.getState(st)
      return `${hasCards ? st.doc.content.size + ':' + st.selection.from : '-'}|${p.attrs.indent ?? 0}|${at?.active ? at.query + at.from : ''}`
    }
    const on = () => {
      if (frame) return
      frame = requestAnimationFrame(() => {
        frame = 0
        const key = chromeKey()
        if (key !== lastChrome || key.startsWith('-') === false) {
          lastChrome = key
          setTick((t) => t + 1)
        }
        notify()
      })
    }
    const onSel = () => {
      const { from, to } = editor.state.selection
      const ranges = commentRanges(editor.state)
      let hit: string | null = null
      for (const [id, r] of ranges) if (from >= r.from && to <= r.to && from <= r.to) hit = 'c:' + id
      if (!hit) {
        const groups = groupSuggestions(collectSuggestions(editor.state.doc))
        for (const g of groups) if (from >= g[0].from && from <= g[g.length - 1].to) hit = 'sg:' + g.map((s) => s.id).join('+')
      }
      if (hit !== activeRef.current && (hit || (activeRef.current && !activeRef.current.startsWith('draft')))) {
        if (editor.view.hasFocus()) setActive(hit)
      }
    }
    editor.on('transaction', on)
    editor.on('selectionUpdate', onSel)
    return () => {
      editor.off('transaction', on)
      editor.off('selectionUpdate', onSel)
      if (frame) cancelAnimationFrame(frame)
    }
  }, [editor, notify, setActive])

  const eff = effMode(mode)
  useEffect(() => {
    if (!editor) return
    editor.setEditable(!readOnly && STRENGTH[eff] <= 1)
  }, [editor, readOnly, eff])

  useEffect(() => {
    if (props.mode && !readOnly) {
      modeRef.current = props.mode
      setModeState(props.mode)
    }
  }, [props.mode, readOnly])

  // Language and spell check on the editable element.
  useEffect(() => {
    if (!editor || editor.isDestroyed) return
    const dom = editor.view.dom as HTMLElement
    dom.setAttribute('lang', settings.language)
    dom.setAttribute('spellcheck', viewOpts.spellcheck ? 'true' : 'false')
  }, [editor, settings.language, viewOpts.spellcheck])

  // Format painter: apply on the next mouse-up in the text.
  useEffect(() => {
    if (!editor || !painter) return
    const dom = editor.view.dom as HTMLElement
    const up = () =>
      setTimeout(() => {
        if (!painterRef.current || editor.isDestroyed) return
        try {
          apiRef.current?.run('applyFormat')
        } catch (e) {
          setError((e as Error).message)
        }
      }, 0)
    dom.addEventListener('mouseup', up)
    return () => dom.removeEventListener('mouseup', up)
  }, [editor, painter, setError])

  // Ruler and comment column follow the page; the page stays centred when there is room.
  const measureChrome = useRef<() => void>(() => {})
  measureChrome.current = () => {
    const root = rootRef.current
    const sizer = sizerRef.current
    const scroller = scrollRef.current
    if (!root || !sizer || !scroller) return
    setViewW(scroller.clientWidth)
    setRulerLeft(sizer.getBoundingClientRect().left - root.getBoundingClientRect().left - (navRef.current?.offsetWidth ?? 0))
    const cards = cardsRef.current
    if (cards) setCardRoom((scroller.getBoundingClientRect().right - 12 - cards.getBoundingClientRect().left) / (zoomRef.current / 100))
  }
  useLayoutEffect(() => {
    const root = rootRef.current
    const scroller = scrollRef.current
    if (!root || !scroller) return
    const update = () => measureChrome.current()
    const ro = new ResizeObserver(update)
    ro.observe(root)
    ro.observe(scroller)
    scroller.addEventListener('scroll', update, { passive: true })
    return () => {
      ro.disconnect()
      scroller.removeEventListener('scroll', update)
    }
  }, [compare])
  const navRef = useRef<HTMLDivElement>(null)

  const z = zoom / 100

  const knownPeople = useCallback((): PersonInfo[] => {
    const map = new Map<string, PersonInfo>()
    awareness.getStates().forEach((s) => {
      const u = (s as { user?: { id?: string; name?: string; color?: string } }).user
      if (u?.name) map.set(u.id ?? u.name, { id: u.id ?? u.name, name: u.name, color: u.color ?? '#71717a' })
    })
    for (const p of propsRef.current.people ?? []) if (!map.has(p.id)) map.set(p.id, { id: p.id, name: p.name, color: p.color })
    for (const c of listComments(doc)) if (!map.has(c.authorId)) map.set(c.authorId, { id: c.authorId, name: c.author, color: c.color })
    map.delete('ai')
    return [...map.values()]
  }, [awareness, doc])

  function renderPage(page: number): Promise<string> {
    const sheet = sheetRef.current
    if (!sheet) return Promise.reject(new Error('Keine Ansicht.'))
    const pages = layoutRef.current.pages
    if (!pagelessRef.current && page > pages) return Promise.reject(new Error(`Das Dokument hat nur ${pages} Seite(n).`))
    const L = layoutPropRef.current
    return import('html-to-image').then(({ toPng }) =>
      toPng(sheet, {
        width: L.pageW,
        height: L.pageH,
        pixelRatio: 1,
        backgroundColor: settingsRef.current.pageColor ?? '#ffffff',
        style: { transform: `translateY(-${(page - 1) * (L.pageH + L.gap)}px)`, transformOrigin: '0 0' },
        filter: (n) => !(n instanceof HTMLElement && (n.classList.contains('od-cards') || n.classList.contains('collaboration-carets__caret') || n.classList.contains('od-img-bar'))),
      }),
    )
  }

  function measure(): LayoutMeasure | null {
    if (!editor || editor.isDestroyed) return null
    const L = layoutPropRef.current
    const contentH = L.pageH - L.margin.top - L.margin.bottom
    const contentW = L.pageW - L.margin.left - L.margin.right
    const tall: string[] = []
    const wide: string[] = []
    const children = (editor.view as unknown as { docView: { children: { node?: PMNode; dom: Node; widget?: unknown }[] } }).docView.children
    for (const d of children) {
      if (d.widget || !d.node) continue
      const el = d.dom as HTMLElement
      if (!(el instanceof HTMLElement)) continue
      const id = d.node.attrs.bid
      // Splittable blocks (tables, lists, long paragraphs) may be taller than a page.
      const splits = ['table', 'bulletList', 'orderedList', 'taskList', 'blockquote', 'paragraph', 'codeBlock'].includes(d.node.type.name)
      if (el.offsetHeight > contentH && !splits) tall.push(id)
      const inner = (el.querySelector('table') as HTMLElement | null) ?? el
      if (inner.scrollWidth > contentW + 2 || el.scrollWidth > el.clientWidth + 2) wide.push(id)
    }
    return { pages: layoutRef.current.pages, tallBlocks: tall, wideBlocks: wide }
  }

  const api = useMemo<EditorApi | null>(() => {
    if (!editor) return null
    const env = {
      editor,
      ydoc: doc,
      user,
      getMode: () => effMode(modeRef.current),
      setMode: (m: SuggestionMode) => {
        modeRef.current = m
        setModeState(m)
        if (STRENGTH[m] > 1) setDraft(false)
        notify()
      },
      getZoom: () => zoomRef.current,
      setZoom: (v: number) => {
        zoomRef.current = v
        setZoomState(v)
        notify()
      },
      getPageless: () => pagelessRef.current,
      setPageless: (v: boolean) => {
        pagelessRef.current = v
        setPagelessState(v)
        requestAnimationFrame(() => !editor.isDestroyed && relayout(editor.view))
        notify()
      },
      setActiveComment: (id: string | null) => setActive(id ? 'c:' + id : null),
      getActiveComment: () => (activeRef.current?.startsWith('c:') ? activeRef.current.slice(2) : null),
      setActiveSuggestion: (ids: string[] | null) => setActive(ids?.length ? 'sg:' + ids.join('+') : null),
      getActiveSuggestion: () => (activeRef.current?.startsWith('sg:') ? activeRef.current.slice(3).split('+') : null),
      openDraft: () => {
        setDraft(true)
        setActive('draft')
      },
      knownNames: () => knownPeople().map((p) => p.name),
      setError,
      getView: () => viewRef.current,
      setView: (patch: Partial<ViewOptions>) => {
        viewRef.current = { ...viewRef.current, ...patch }
        setViewOpts(viewRef.current)
        if ('showMarks' in patch) editor.view.dispatch(editor.state.tr.setMeta('showMarks', true))
        requestAnimationFrame(() => !editor.isDestroyed && relayout(editor.view))
        notify()
      },
      get blobs() {
        return blobsRef.current
      },
      openCompare: (version: unknown, label?: string) => {
        const older = versionDoc(version as never, editor.schema)
        const res = diffDocs(older, editor.state.doc)
        setCompare({ doc: res.doc, stats: res.stats, label: label ?? 'Frühere Version' })
        notify()
      },
      closeCompare: () => {
        setCompare(null)
        requestAnimationFrame(() => !editor.isDestroyed && relayout(editor.view))
        notify()
      },
      editHeaderFooter: (which: 'header' | 'footer') => {
        if (pagelessRef.current) env.setPageless(false)
        const page = Math.max(0, (Number(apiRef.current?.getStatus().page) || 1) - 1)
        setHfEdit({ which, page })
      },
      getPainter: () => painterRef.current,
      setPainter: (f: PainterFormat | null) => {
        painterRef.current = f
        setPainterState(f)
        notify()
      },
      scrollTo: (pos: number) => {
        try {
          const c = editor.view.coordsAtPos(Math.min(pos + 1, editor.state.doc.content.size))
          const sc = scrollRef.current
          if (sc) sc.scrollTop += c.top - sc.getBoundingClientRect().top - 120
        } catch {
          /* not rendered */
        }
      },
      relayout: () => requestAnimationFrame(() => !editor.isDestroyed && relayout(editor.view)),
    }
    const runner = createCommandRunner(env)
    const extra: Record<string, (x: Record<string, unknown>) => unknown> = {
      aiSuggestions: (x) => {
        aiSuggestRef.current = !!x.value
        notify()
      },
      editFootnote: (x) => {
        const sel = editor.state.selection as { node?: { type: { name: string }; attrs: Record<string, unknown> }; from: number }
        if (sel.node?.type.name !== 'footnote') throw new Error('Keine Fußnote ausgewählt.')
        editor.view.dispatch(editor.state.tr.setNodeMarkup(sel.from, undefined, { ...sel.node.attrs, text: String(x.text ?? '') }))
      },
      clearError: () => setError(null),
    }
    const toolset = createDocsToolset({
      doc,
      schema: editor.schema,
      getView: () => (editor.isDestroyed ? null : editor.view),
      asSuggestion: () => aiSuggestRef.current,
      render: renderPage,
      measure,
      outlinePages: () => pageMapRef.current,
      blobs: () => blobsRef.current,
    })
    const exportComments = (): CommentExport[] => {
      const ranges = commentRanges(editor.state)
      return listComments(doc)
        .filter((c) => ranges.has(c.id))
        .map((c) => ({
          id: c.id,
          author: c.author,
          date: c.createdAt,
          text: c.text,
          from: ranges.get(c.id)!.from,
          to: ranges.get(c.id)!.to,
          resolved: c.resolved,
          replies: c.replies.map((r) => ({ author: r.author, date: r.createdAt, text: r.text })),
        }))
    }
    let outlineCache: { doc: PMNode; map: PageMap; out: unknown[] } | null = null
    const outline = () => {
      const d = editor.state.doc
      if (outlineCache && outlineCache.doc === d && outlineCache.map === pageMapRef.current) return outlineCache.out
      const out = collectHeadings(d, 6).map((h) => ({ level: h.level, text: h.text, bid: h.bid, page: h.pos != null ? pageOfPos(pageMapRef.current, h.pos) : null }))
      outlineCache = { doc: d, map: pageMapRef.current, out }
      return out
    }
    const a: EditorApi = {
      run(command, args) {
        if (extra[command]) return extra[command]((args ?? {}) as Record<string, unknown>) as void
        return runner.run(command, args) as void
      },
      getState: () => ({
        ...editorState(editor, env),
        aiSuggestions: aiSuggestRef.current,
        error: errorRef.current,
        header: getSettings(doc).header,
        footer: getSettings(doc).footer,
        pages: layoutRef.current.pages,
        outline: outline(),
        compare: compareRef.current ? { active: true, label: compareRef.current.label, ...compareRef.current.stats } : { active: false },
        requestedMode: modeRef.current,
        commands: [...runner.names, ...Object.keys(extra)],
      }),
      subscribe(l) {
        listeners.current.add(l)
        return () => listeners.current.delete(l)
      },
      async importFile(data, format) {
        const f = normalizeFormat(format)
        const res = await importDoc(data, f, editor.schema)
        let st = EditorState.create({ schema: editor.schema, doc: res.doc })
        const idTr = ensureBlockIds(st)
        if (idTr) st = st.apply(idTr)
        // Old comments belong to the old content.
        doc.transact(() => {
          const cm = commentsMap(doc)
          for (const k of [...cm.keys()]) cm.delete(k)
          if (res.settings) setSettings(doc, res.settings)
        })
        editor.commands.setContent(st.doc.toJSON(), { emitUpdate: true })
        const binding = ySyncPluginKey.getState(editor.state)?.binding
        if (binding && res.comments.length) {
          const frag = getFragment(doc)
          const size = editor.state.doc.content.size
          for (const c of res.comments) {
            const from = Math.max(1, Math.min(c.from, size))
            const to = Math.max(from, Math.min(c.to, size))
            const author = { id: 'import:' + c.author, name: c.author, color: '#52525b' }
            const id = addCommentThread(doc, {
              from: toRelative(from, frag, binding.mapping),
              to: toRelative(to, frag, binding.mapping),
              quote: editor.state.doc.textBetween(from, to, ' '),
              user: author,
              text: c.text,
              createdAt: c.date,
            })
            for (const r of c.replies) replyToComment(doc, id, { id: 'import:' + r.author, name: r.author, color: '#52525b' }, r.text)
            if (c.resolved) setCommentResolved(doc, id, true, null)
          }
        }
        if (blobsRef.current) await migrateImages()
        if (res.warnings.length) setError(null)
        notify()
      },
      async exportFile(format) {
        const f = normalizeFormat(format)
        const s = getSettings(doc)
        const d = await resolveImages(editor.state.doc, blobsRef.current)
        const bytes = await exportDoc(d, f, { comments: exportComments(), header: s.header, footer: s.footer, title: s.title, settings: s, sources: listSources(doc), pageOf: (pos) => pageOfPos(pageMapRef.current, pos) })
        return new Blob([bytes as BlobPart], { type: MIME[f] ?? 'application/octet-stream' })
      },
      ai: toolset,
      getStatus() {
        const d = editor.state.doc
        const counts = documentCounts(d)
        const { from, to, empty, head } = editor.state.selection
        const L = layoutPropRef.current
        let page = 1
        try {
          if (!pagelessRef.current) page = pageOfPos(pageMapRef.current, head) ?? 1
          if (!pagelessRef.current && L.columns === 1) {
            const c = editor.view.coordsAtPos(head)
            const top = (c.top - editor.view.dom.getBoundingClientRect().top) / (zoomRef.current / 100)
            page = Math.min(layoutRef.current.pages, Math.floor(top / (L.pageH + L.gap)) + 1)
          }
        } catch {
          /* not rendered yet */
        }
        const pages = pagelessRef.current ? 1 : layoutRef.current.pages
        const sel = empty ? '' : d.textBetween(from, to, ' ')
        const lang = getSettings(doc).language
        return {
          page,
          pages,
          words: counts.words,
          characters: counts.characters,
          charactersWithSpaces: counts.charactersWithSpaces,
          paragraphs: counts.paragraphs,
          selectionWords: empty ? 0 : (sel.match(/[\p{L}\p{N}][\p{L}\p{N}'’.-]*/gu) ?? []).length,
          selectionCharacters: sel.replace(/\s/g, '').length,
          language: LANGUAGES[lang] ?? lang,
          languageCode: lang,
          pageLabel: `Seite ${page} von ${pages}`,
          wordLabel: `${counts.words} ${counts.words === 1 ? 'Wort' : 'Wörter'}`,
        }
      },
    }
    return a
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [editor, doc])
  apiRef.current = api
  const compareRef = useRef(compare)
  compareRef.current = compare

  useEffect(() => {
    if (api) onReady?.(api)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [api])

  // "@" menu: items for the current query.
  const atState = editor && !editor.isDestroyed ? atMenuKey.getState(editor.state) : null
  const atQuery = atState?.active ? atState.query : null
  useEffect(() => {
    const search = props.searchDocuments
    if (atQuery == null || !search) return
    let live = true
    const t = setTimeout(() => {
      void search(atQuery).then((list) => live && setDocResults({ q: atQuery, list: list.slice(0, 5) }), () => void 0)
    }, 120)
    return () => {
      live = false
      clearTimeout(t)
    }
  }, [atQuery, props.searchDocuments])
  const atItems: AtItem[] = []
  if (editor && atState?.active) {
    const q = atState.query.toLowerCase()
    const replace = (node: Record<string, unknown>) => {
      const st = atMenuKey.getState(editor.state)
      if (!st?.active) return
      editor.chain().focus().deleteRange({ from: st.from, to: st.to }).insertContent([node, { type: 'text', text: ' ' }]).run()
      setAtIndex(0)
    }
    for (const p of knownPeople().filter((x) => x.name.toLowerCase().split(/\s+/).some((w) => w.startsWith(q)) || x.name.toLowerCase().startsWith(q)).slice(0, 5)) {
      atItems.push({ key: 'p:' + p.id, label: p.name, hint: 'Person', icon: 'person', color: p.color, run: () => replace({ type: 'mention', attrs: { id: p.id, name: p.name, color: p.color } }) })
    }
    const dates: [string, string, number][] = [
      ['heute', 'Heute', 0],
      ['morgen', 'Morgen', 1],
      ['gestern', 'Gestern', -1],
      ['datum', 'Datum', 0],
    ]
    for (const [k, label, off] of dates) {
      if (!q || k.startsWith(q) || label.toLowerCase().startsWith(q)) atItems.push({ key: 'd:' + k, label, hint: new Date(todayIso(off) + 'T12:00:00').toLocaleDateString('de-DE'), icon: 'date', run: () => replace({ type: 'dateChip', attrs: { date: todayIso(off) } }) })
    }
    if (docResults.q === atState.query) {
      for (const d of docResults.list) atItems.push({ key: 'f:' + d.id, label: d.title, hint: 'Dokument', icon: (d.app as 'docs') ?? 'docs', run: () => replace({ type: 'docChip', attrs: { docId: d.id, title: d.title, url: d.url ?? null, app: d.app ?? 'docs' } }) })
    }
  }
  atItemsRef.current = atItems

  // Cards: comments, suggestions, draft.
  const items: CardItem[] = []
  const aiMarks: { key: string; y: number }[] = []
  const sheet = sheetRef.current
  const hideCards = viewOpts.focus
  if (editor && !editor.isDestroyed && sheet && !hideCards && !compare) {
    const sheetTop = sheet.getBoundingClientRect().top
    const yOf = (pos: number) => {
      try {
        return (editor.view.coordsAtPos(Math.min(pos, editor.state.doc.content.size)).top - sheetTop) / z
      } catch {
        return 0
      }
    }
    const ranges = commentRanges(editor.state)
    const threads = new Map<string, CommentThread>(listComments(doc).map((t) => [t.id, t]))
    for (const [id, r] of ranges) {
      const t = threads.get(id)
      if (t && !t.resolved) items.push({ kind: 'comment', key: 'c:' + id, y: yOf(r.from) - 4, thread: t })
    }
    for (const g of groupSuggestions(collectSuggestions(editor.state.doc))) {
      const key = 'sg:' + g.map((s) => s.id).join('+')
      const y = yOf(g[0].node ? g[0].from + 1 : g[0].from)
      items.push({ kind: 'suggestion', key, y: y - 4, parts: g })
      if (g[0].kind === 'ai') aiMarks.push({ key, y })
    }
    if (draft) {
      const sel = editor.state.selection
      items.push({ kind: 'draft', key: 'draft', y: yOf(sel.from) - 4 })
    }
  }

  const pages = pageless ? 1 : layoutInfo.pages
  const sheetH = pageless ? Math.max(layout.pageH, layoutInfo.contentHeight) : pages * STRIDE - layout.gap
  const me: PersonInfo = { id: user.id, name: user.name, color: user.color }
  const people = knownPeople()
  const indentPx = (() => {
    if (!editor || editor.isDestroyed) return 0
    const p = editor.isActive('heading') ? editor.getAttributes('heading') : editor.getAttributes('paragraph')
    return Number(p.indent ?? 0) * INDENT_PX
  })()
  const theme = getTheme(settings.theme)

  // Horizontal place: centred like Word; with margin cards the page moves left only as far as needed.
  const hasCards = items.length > 0
  const pageWz = layout.pageW * z
  const side = (COMMENT_GAP + COMMENT_W) * z
  let left = Math.max(PAD, (viewW - pageWz) / 2)
  if (hasCards && left < side + PAD) left = Math.max(PAD, Math.min(left, viewW - pageWz - side - PAD))
  const sizerW = pageWz + (hasCards ? side : 0) + PAD
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useLayoutEffect(() => measureChrome.current(), [left, zoom, pageless, viewOpts.navigation, viewOpts.ruler, viewOpts.focus, layout.pageW, hasCards, !!compare])

  const colW = layout.columns && layout.columns > 1 ? (layout.pageW - layout.margin.left - layout.margin.right - (layout.columns - 1) * (layout.colGap ?? 47)) / layout.columns : 0
  const rootStyle = {
    '--od-mt': `${layout.margin.top}px`,
    '--od-mr': `${colW ? layout.pageW - layout.margin.left - colW : layout.margin.right}px`,
    '--od-mb': `${layout.margin.bottom}px`,
    '--od-ml': `${layout.margin.left}px`,
    '--od-body-font': settings.font ? `'${settings.font}', ${theme.body}` : theme.body,
    '--od-heading-font': settings.headingFont ? `'${settings.headingFont}', ${theme.heading}` : settings.font ? `'${settings.font}', ${theme.heading}` : theme.heading,
    '--od-heading-color': theme.headingColor,
    '--od-heading-weight': String(theme.weight),
    '--od-space': String(theme.spacing),
    '--od-page-color': settings.pageColor ?? 'var(--od-page)',
    '--od-left': `${left}px`,
  } as CSSProperties

  const commitHf = useCallback(
    (which: 'header' | 'footer', page: number, value: string) => {
      const first = settingsRef.current.firstPageDifferent && page === 0
      const key = which === 'header' ? (first ? 'headerFirst' : 'header') : first ? 'footerFirst' : 'footer'
      setSettings(doc, { [key]: value } as Partial<DocSettings>)
      setHfEdit(null)
    },
    [doc],
  )
  const canEdit = !readOnly && STRENGTH[eff] <= 1
  const outline = editor && viewOpts.navigation && !viewOpts.focus ? collectHeadings(editor.state.doc, 6) : []
  const curHeading = (() => {
    if (!editor || !outline.length) return null
    const head = editor.state.selection.from
    let cur: string | null = null
    for (const h of outline) if ((h.pos ?? 0) <= head) cur = h.bid
    return cur
  })()
  const rootClass = [
    'od-root',
    pageless ? 'od-pageless' : '',
    viewOpts.focus ? 'od-focus' : '',
    viewOpts.darkPaper ? 'od-dark-paper' : '',
    viewOpts.showMarks ? 'od-show-marks' : '',
    viewOpts.gridlines ? 'od-gridlines' : '',
    painter ? 'od-painter' : '',
    theme.caps ? 'od-theme-caps' : '',
    layout.columns && layout.columns > 1 ? 'od-columns' : '',
  ]
    .filter(Boolean)
    .join(' ')

  return (
    <div ref={rootRef} className={rootClass} data-mode={eff} data-theme={theme.id} style={rootStyle}>
      {viewOpts.ruler && !viewOpts.focus && !compare && <Ruler layout={layout} zoom={z} left={rulerLeft + (navRef.current?.offsetWidth ?? 0)} indentPx={indentPx} />}
      <div className="od-body">
        {viewOpts.navigation && !viewOpts.focus && (
          <nav ref={navRef} className="od-nav" aria-label="Navigation" data-testid="navigation">
            <div className="od-nav-head">
              <ListTree size={16} strokeWidth={1.75} />
              <span>Navigation</span>
              <button type="button" className="od-icon-btn" title="Navigation schließen" aria-label="Navigation schließen" onClick={() => apiRef.current?.run('navigation', { value: false })}>
                <X size={16} strokeWidth={1.75} />
              </button>
            </div>
            <div className="od-nav-list">
              {!outline.length && <div className="od-nav-empty">Überschriften erscheinen hier.</div>}
              {outline.map((h) => (
                <button
                  type="button"
                  key={(h.bid ?? '') + h.pos}
                  className={`od-nav-item${h.bid === curHeading ? ' on' : ''}`}
                  style={{ paddingLeft: 12 + (h.level - 1) * 12 }}
                  onMouseDown={(e) => e.preventDefault()}
                  onClick={() => h.bid && apiRef.current?.run('goTo', { target: h.bid })}
                >
                  <span className="od-nav-text">{h.text}</span>
                  {h.pos != null && !pageless && <span className="od-nav-page">{pageOfPos(pageMapRef.current, h.pos) ?? ''}</span>}
                </button>
              ))}
            </div>
          </nav>
        )}
        {compare && editor && (
          <CompareView doc={compare.doc} stats={compare.stats} label={compare.label} schemaEditor={editor} onClose={() => apiRef.current?.run('closeCompare')} />
        )}
        <div
          ref={scrollRef}
          className="od-scroll"
          style={compare ? { display: 'none' } : undefined}
          onMouseDown={(e) => {
            if (e.target === e.currentTarget) setActive(null)
          }}
        >
          <div ref={sizerRef} className="od-sizer" style={{ width: sizerW, height: sheetH * z + PAD }}>
            <div className="od-zoom" style={{ transform: `scale(${z})`, width: layout.pageW + COMMENT_GAP + COMMENT_W }}>
              <div ref={sheetRef} className="od-sheet" style={{ width: layout.pageW, height: sheetH }}>
                {!pageless && <PageSheets pages={pages} layout={layout} settings={settings} footnotes={layoutInfo.footnotes} endnotes={layoutInfo.endnotes} endnotesTop={layoutInfo.endnotesTop} gridlines={viewOpts.gridlines} />}
                <div className="od-page-editor" style={{ width: layout.pageW, ...(layout.columns && layout.columns > 1 && !pageless ? { height: sheetH, overflow: 'clip' } : {}) }}>
                  <EditorContent editor={editor} />
                </div>
                {!pageless && settings.lineNumbers && editor && <LineNumbers editor={editor} layout={layout} pages={pages} zoom={z} scroller={scrollRef.current} map={pageMapRef.current} tick={layoutInfo} />}
                {!pageless && <HeaderFooterLayer pages={pages} layout={layout} settings={settings} hfEdit={hfEdit} canEdit={canEdit} onEdit={setHfEdit} onCommit={commitHf} />}
                {aiMarks.map((m) => (
                  <span key={m.key} className="od-ai-mark" style={{ left: layout.margin.left - 32, top: m.y + 2 }} title="Vorschlag der KI">
                    <Sparkles size={12} strokeWidth={1.75} />
                  </span>
                ))}
                <div ref={cardsRef} className="od-cards" style={{ left: layout.pageW + COMMENT_GAP, width: COMMENT_W }}>
                  <Cards
                    items={items}
                    active={draft ? 'draft' : active}
                    me={me}
                    people={people}
                    width={COMMENT_W}
                    room={cardRoom}
                    readOnly={readOnly || STRENGTH[eff] > 1}
                    canComment={!readOnly && STRENGTH[eff] <= 2}
                    onActivate={(k) => {
                      setDraft(false)
                      setActive(k)
                    }}
                    run={(c, x) => {
                      try {
                        api?.run(c, x)
                        if (c === 'addComment') setDraft(false)
                      } catch (e) {
                        setError((e as Error).message)
                      }
                    }}
                    onDraftCancel={() => {
                      setDraft(false)
                      setActive(null)
                    }}
                  />
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
      {atItems.length > 0 && editor && atState?.active && <AtMenuPopup editor={editor} from={atState.from} items={atItems} index={Math.min(atIndex, atItems.length - 1)} onHover={setAtIndex} />}
      {error && (
        <div role="alert" style={{ position: 'absolute', display: 'none' }} data-testid="editor-error">
          {error}
        </div>
      )}
    </div>
  )
}

function hfTextOf(settings: DocSettings, which: 'header' | 'footer', i: number) {
  const first = settings.firstPageDifferent && i === 0
  return which === 'header' ? (first ? settings.headerFirst : settings.header) : first ? settings.footerFirst : settings.footer
}

/** White pages with border, watermark, grid, footnotes and endnotes. Memoised: typing does not redraw them. */
const PageSheets = memo(function PageSheets({ pages, layout, settings, footnotes, endnotes, endnotesTop, gridlines }: { pages: number; layout: PageLayout; settings: DocSettings; footnotes: LayoutInfo['footnotes']; endnotes: LayoutInfo['endnotes']; endnotesTop: number; gridlines: boolean }) {
  const STRIDE = layout.pageH + layout.gap
  const border = settings.pageBorder
  const wm = settings.watermark
  const byPage = new Map<number, LayoutInfo['footnotes']>()
  for (const f of footnotes) byPage.set(f.page, [...(byPage.get(f.page) ?? []), f])
  return (
    <>
      {Array.from({ length: pages }, (_, i) => (
        <div key={i} className="od-page" style={{ top: i * STRIDE, width: layout.pageW, height: layout.pageH }} data-page={i + 1}>
          {border && <div className="od-page-border" style={{ borderStyle: border.style === 'single' ? 'solid' : border.style, borderColor: border.color, borderWidth: Math.max(1, border.width * (border.style === 'double' ? 3 : 1.333)) }} />}
          {wm && (
            <div className="od-watermark" style={{ color: wm.color, opacity: wm.opacity, transform: `translate(-50%, -50%) rotate(${wm.layout === 'diagonal' ? -45 : 0}deg)`, fontSize: Math.round(Math.min(layout.pageW, layout.pageH) / Math.max(4, wm.text.length * 0.62)) }}>
              {wm.text}
            </div>
          )}
          {gridlines && <div className="od-grid" style={{ left: layout.margin.left, right: layout.margin.right, top: layout.margin.top, bottom: layout.margin.bottom }} />}
          {byPage.has(i) && (
            <div className="od-page-notes" style={{ left: layout.margin.left, right: layout.margin.right, bottom: layout.margin.bottom }}>
              {byPage.get(i)!.map((f) => (
                <div key={f.number}>
                  <sup>{f.number}</sup>
                  {f.text}
                </div>
              ))}
            </div>
          )}
        </div>
      ))}
      {endnotes.length > 0 && endnotesTop >= 0 && (
        <div className="od-endnotes" style={{ top: endnotesTop, left: layout.margin.left, width: layout.pageW - layout.margin.left - layout.margin.right }} data-testid="endnotes">
          <div className="od-endnotes-title">Endnoten</div>
          {endnotes.map((e) => (
            <div key={e.number}>
              <sup>{romanLower(e.number)}</sup>
              {e.text}
            </div>
          ))}
        </div>
      )}
    </>
  )
})

/** Headers and footers of all pages, editable in place (double click). */
const HeaderFooterLayer = memo(function HeaderFooterLayer({ pages, layout, settings, hfEdit, canEdit, onEdit, onCommit }: { pages: number; layout: PageLayout; settings: DocSettings; hfEdit: { which: 'header' | 'footer'; page: number } | null; canEdit: boolean; onEdit: (x: { which: 'header' | 'footer'; page: number } | null) => void; onCommit: (which: 'header' | 'footer', page: number, value: string) => void }) {
  const STRIDE = layout.pageH + layout.gap
  return (
    <div className="od-hf-layer">
      {Array.from({ length: pages }, (_, i) =>
        (['header', 'footer'] as const).map((which) => {
          const text = hfTextOf(settings, which, i)
          const editing = hfEdit && hfEdit.which === which && hfEdit.page === i
          const align = which === 'header' ? settings.headerAlign : settings.footerAlign
          const top = which === 'header' ? i * STRIDE + Math.max(12, Math.round(layout.margin.top * 0.42) - 8) : i * STRIDE + layout.pageH - Math.max(12, Math.round(layout.margin.bottom * 0.42) - 8) - 18
          if (!text && !editing && !canEdit) return null
          return (
            <div
              key={which + i}
              className={`od-hf od-hf-${which} ${which === 'header' ? 'od-page-header' : 'od-page-footer'}${text ? '' : ' od-hf-empty'}${editing ? ' editing' : ''}`}
              style={{ top, left: layout.margin.left, width: layout.pageW - layout.margin.left - layout.margin.right, textAlign: align }}
              title={canEdit ? `Doppelklick: ${which === 'header' ? 'Kopfzeile' : 'Fußzeile'} bearbeiten` : undefined}
              data-testid={`${which}-${i + 1}`}
              onDoubleClick={() => canEdit && onEdit({ which, page: i })}
            >
              {editing ? (
                <input
                  className="od-hf-input"
                  autoFocus
                  defaultValue={text}
                  aria-label={which === 'header' ? 'Kopfzeile' : 'Fußzeile'}
                  placeholder={which === 'header' ? 'Kopfzeile – {page}, {pages}, {title}, {date}' : 'Fußzeile – {page}, {pages}, {title}, {date}'}
                  style={{ textAlign: align }}
                  data-testid={`${which}-input`}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter') onCommit(which, i, (e.target as HTMLInputElement).value)
                    if (e.key === 'Escape') onEdit(null)
                  }}
                  onBlur={(e) => onCommit(which, i, e.target.value)}
                />
              ) : (
                fillTokens(text, i + 1, pages, settings.title)
              )}
            </div>
          )
        }),
      )}
    </div>
  )
})

function AtMenuPopup({ editor, from, items, index, onHover }: { editor: NonNullable<ReturnType<typeof useEditor>>; from: number; items: AtItem[]; index: number; onHover: (i: number) => void }) {
  let pos = { left: 0, top: 0 }
  try {
    const c = editor.view.coordsAtPos(from)
    // Below the caret; above it when there is no room down there.
    const h = items.length * 32 + 10
    const below = c.bottom + 4
    const top = below + h > window.innerHeight - 8 && c.top - h - 4 > 8 ? c.top - h - 4 : below
    pos = { left: Math.min(c.left, window.innerWidth - 330), top }
  } catch {
    /* not rendered */
  }
  const I = { size: 14, strokeWidth: 1.75 }
  return (
    <div className="od-at-menu" role="listbox" style={{ left: pos.left, top: pos.top }} data-testid="at-menu" onMouseDown={(e) => e.preventDefault()}>
      {items.map((it, i) => (
        <button key={it.key} type="button" role="option" aria-selected={i === index} className={`od-at-item${i === index ? ' on' : ''}`} onMouseEnter={() => onHover(i)} onClick={() => it.run()}>
          <span className="od-at-icon">
            {it.icon === 'person' ? <Avatar name={it.label} color={it.color ?? '#71717a'} size={18} /> : it.icon === 'date' ? <Calendar {...I} /> : it.icon === 'sheets' ? <Sheet {...I} /> : it.icon === 'slides' ? <Presentation {...I} /> : <FileText {...I} />}
          </span>
          <span className="od-at-label">{it.label}</span>
          {it.hint && <span className="od-at-hint">{it.hint}</span>}
        </button>
      ))}
    </div>
  )
}

export { Avatar }
// Keep these exports for the app: deleting/resolving threads without the editor.
export { deleteCommentThread }
