import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { EditorContent, useEditor } from '@tiptap/react'
import Collaboration from '@tiptap/extension-collaboration'
import CollaborationCaret from '@tiptap/extension-collaboration-caret'
import { ySyncPluginKey } from '@tiptap/y-tiptap'
import { Sparkles } from 'lucide-react'
import { AiOrigin, type EditorApi, type EditorProps } from '../types'
import { A4, INDENT_PX, MAX_IMAGE_BYTES, Pagination, createDocsExtensions, ensureBlockIds, relayout, type LayoutInfo, type SuggestionMode } from '../extensions'
import { collectSuggestions, type SuggestionInfo } from '../extensions/suggestions'
import { CommentsHighlight, commentRanges, commentsKey, commentsMap, listComments, addCommentThread, replyToComment, setCommentResolved, deleteCommentThread, toRelative, type CommentThread } from '../collab/comments'
import { FRAGMENT, SETTINGS_KEY, getFragment, getSettings, type DocSettings } from '../collab/ydoc'
import { exportDoc, importDoc, MIME, normalizeFormat } from '../convert'
import type { CommentExport } from '../convert/docx-export'
import { createDocsToolset } from '../ai/toolset'
import type { LayoutMeasure } from '../ai/check'
import { countWords, createCommandRunner, editorState, readFileAsDataUrl } from './commands'
import { Ruler } from './Ruler'
import { Avatar, Cards, type CardItem, type PersonInfo } from './Cards'
import { EditorState } from '@tiptap/pm/state'

const LAYOUT = A4
const STRIDE = LAYOUT.pageH + LAYOUT.gap
const COMMENT_GAP = 12
const COMMENT_W = 136
const SHEET_W = LAYOUT.pageW + COMMENT_GAP + COMMENT_W

function groupSuggestions(list: SuggestionInfo[]): SuggestionInfo[][] {
  const groups: SuggestionInfo[][] = []
  for (const s of list) {
    const g = groups[groups.length - 1]
    const last = g?.[g.length - 1]
    if (last && last.authorId === s.authorId && s.from <= last.to + 1) g.push(s)
    else groups.push([s])
  }
  return groups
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
  const [layoutInfo, setLayoutInfo] = useState<LayoutInfo>({ pages: 1, footnotes: [], contentHeight: LAYOUT.pageH })
  const layoutRef = useRef(layoutInfo)
  const [active, setActiveState] = useState<string | null>(null)
  const activeRef = useRef<string | null>(null)
  const [draft, setDraft] = useState(false)
  const [settings, setSettings] = useState<DocSettings>(() => getSettings(doc))
  const [, setTick] = useState(0)
  const [error, setErrorState] = useState<string | null>(null)
  const errorRef = useRef<string | null>(null)
  const aiSuggestRef = useRef(true)
  const listeners = useRef(new Set<() => void>())
  const sheetRef = useRef<HTMLDivElement>(null)
  const sizerRef = useRef<HTMLDivElement>(null)
  const rootRef = useRef<HTMLDivElement>(null)
  const [rulerLeft, setRulerLeft] = useState(0)
  const [cardRoom, setCardRoom] = useState(288)
  const cardsRef = useRef<HTMLDivElement>(null)

  const notify = useCallback(() => listeners.current.forEach((l) => l()), [])

  const editor = useEditor(
    {
      extensions: [
        ...createDocsExtensions({
          getMode: () => (modeRef.current === 'suggest' ? 'suggest' : 'edit'),
          getAuthor: () => ({ id: user.id, name: user.name, color: user.color, kind: 'user' }),
        }),
        Collaboration.configure({ document: doc, field: FRAGMENT, yUndoOptions: { trackedOrigins: [AiOrigin] } } as never),
        CollaborationCaret.configure({ provider: { awareness }, user: { id: user.id, name: user.name, color: user.color } }),
        CommentsHighlight.configure({ doc, fragment: getFragment(doc) }),
        Pagination.configure({
          layout: LAYOUT,
          getPageless: () => pagelessRef.current,
          onLayout: (info) => {
            layoutRef.current = info
            setLayoutInfo(info)
            notify()
          },
        }),
      ],
      editable: !readOnly && initialMode !== 'view',
      shouldRerenderOnTransaction: false,
      editorProps: {
        attributes: { class: 'od-doc', lang: 'de', spellcheck: 'true', 'aria-label': 'Dokument' },
        handlePaste: (view, event) => {
          const files = [...(event.clipboardData?.files ?? [])].filter((f) => f.type.startsWith('image/'))
          if (!files.length) return false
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
      },
    },
    [doc, awareness, user.id],
  )

  const setError = useCallback((msg: string | null) => {
    errorRef.current = msg
    setErrorState(msg)
    notify()
  }, [notify])

  function insertImageFile(file: File, pos: number) {
    if (file.size > MAX_IMAGE_BYTES) {
      setError(`Bild „${file.name}“ ist größer als 5 MB.`)
      return
    }
    void readFileAsDataUrl(file).then((src) => {
      if (!editor || editor.isDestroyed) return
      editor.chain().focus().insertContentAt(Math.min(pos, editor.state.doc.content.size), { type: 'image', attrs: { src, alt: file.name } }).run()
    })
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

  // Settings (header, footer) from the Y doc.
  useEffect(() => {
    const m = doc.getMap(SETTINGS_KEY)
    const on = () => {
      setSettings(getSettings(doc))
      notify()
    }
    m.observe(on)
    const cm = commentsMap(doc)
    const onC = () => {
      setTick((t) => t + 1)
      notify()
    }
    cm.observeDeep(onC)
    return () => {
      m.unobserve(on)
      cm.unobserveDeep(onC)
    }
  }, [doc, notify])

  // Re-render the chrome after each transaction (one frame at most).
  useEffect(() => {
    if (!editor) return
    let frame = 0
    const on = () => {
      if (frame) return
      frame = requestAnimationFrame(() => {
        frame = 0
        setTick((t) => t + 1)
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

  useEffect(() => {
    if (!editor) return
    editor.setEditable(!readOnly && mode !== 'view')
  }, [editor, readOnly, mode])

  useEffect(() => {
    if (props.mode && !readOnly) {
      modeRef.current = props.mode
      setModeState(props.mode)
    }
  }, [props.mode, readOnly])

  // Ruler follows the page horizontally.
  useLayoutEffect(() => {
    const root = rootRef.current
    const sizer = sizerRef.current
    if (!root || !sizer) return
    const scroller = sizer.parentElement!
    const update = () => {
      setRulerLeft(sizer.getBoundingClientRect().left - root.getBoundingClientRect().left)
      const cards = cardsRef.current
      if (cards) setCardRoom((scroller.getBoundingClientRect().right - 12 - cards.getBoundingClientRect().left) / (zoomRef.current / 100))
    }
    update()
    const ro = new ResizeObserver(update)
    ro.observe(root)
    scroller.addEventListener('scroll', update)
    return () => {
      ro.disconnect()
      scroller.removeEventListener('scroll', update)
    }
  }, [zoom, pageless])

  const z = zoom / 100

  const knownPeople = useCallback((): PersonInfo[] => {
    const map = new Map<string, PersonInfo>()
    awareness.getStates().forEach((s) => {
      const u = (s as { user?: { id?: string; name?: string; color?: string } }).user
      if (u?.name) map.set(u.id ?? u.name, { id: u.id ?? u.name, name: u.name, color: u.color ?? '#71717a' })
    })
    for (const c of listComments(doc)) if (!map.has(c.authorId)) map.set(c.authorId, { id: c.authorId, name: c.author, color: c.color })
    map.delete('ai')
    return [...map.values()]
  }, [awareness, doc])

  function renderPage(page: number): Promise<string> {
    const sheet = sheetRef.current
    if (!sheet) return Promise.reject(new Error('Keine Ansicht.'))
    const pages = layoutRef.current.pages
    if (!pagelessRef.current && page > pages) return Promise.reject(new Error(`Das Dokument hat nur ${pages} Seite(n).`))
    return import('html-to-image').then(({ toPng }) =>
      toPng(sheet, {
        width: LAYOUT.pageW,
        height: LAYOUT.pageH,
        pixelRatio: 1,
        backgroundColor: '#ffffff',
        style: { transform: `translateY(-${(page - 1) * STRIDE}px)`, transformOrigin: '0 0' },
        filter: (n) => !(n instanceof HTMLElement && (n.classList.contains('od-cards') || n.classList.contains('collaboration-carets__caret'))),
      }),
    )
  }

  function measure(): LayoutMeasure | null {
    if (!editor || editor.isDestroyed) return null
    const contentH = LAYOUT.pageH - LAYOUT.margin.top - LAYOUT.margin.bottom
    const contentW = LAYOUT.pageW - LAYOUT.margin.left - LAYOUT.margin.right
    const tall: string[] = []
    const wide: string[] = []
    editor.state.doc.forEach((node, offset) => {
      const el = editor.view.nodeDOM(offset) as HTMLElement | null
      if (!el || !(el instanceof HTMLElement)) return
      const id = node.attrs.bid
      if (el.offsetHeight > contentH) tall.push(id)
      const inner = (el.querySelector('table') as HTMLElement | null) ?? el
      if (inner.scrollWidth > contentW + 2 || el.scrollWidth > el.clientWidth + 2) wide.push(id)
    })
    return { pages: layoutRef.current.pages, tallBlocks: tall, wideBlocks: wide }
  }

  const api = useMemo<EditorApi | null>(() => {
    if (!editor) return null
    const env = {
      editor,
      ydoc: doc,
      user,
      getMode: () => modeRef.current,
      setMode: (m: SuggestionMode) => {
        modeRef.current = m
        setModeState(m)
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
        // Measure again with the new mode.
        requestAnimationFrame(() => !editor.isDestroyed && relayout(editor.view))
        notify()
      },
      setActiveComment: (id: string | null) => setActive(id ? 'c:' + id : null),
      getActiveComment: () => (activeRef.current?.startsWith('c:') ? activeRef.current.slice(2) : null),
      openDraft: () => {
        setDraft(true)
        setActive('draft')
      },
      knownNames: () => knownPeople().map((p) => p.name),
      setError,
    }
    const runner = createCommandRunner(env)
    const extra: Record<string, (x: Record<string, unknown>) => void> = {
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
    return {
      run(command, args) {
        if (extra[command]) return extra[command]((args ?? {}) as Record<string, unknown>)
        runner.run(command, args)
      },
      getState: () => ({
        ...editorState(editor, env),
        aiSuggestions: aiSuggestRef.current,
        error: errorRef.current,
        header: getSettings(doc).header,
        footer: getSettings(doc).footer,
        pages: layoutRef.current.pages,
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
        if (res.warnings.length) setError(null)
        notify()
      },
      async exportFile(format) {
        const f = normalizeFormat(format)
        const s = getSettings(doc)
        const bytes = await exportDoc(editor.state.doc, f, { comments: exportComments(), header: s.header, footer: s.footer, title: s.title })
        return new Blob([bytes as BlobPart], { type: MIME[f] ?? 'application/octet-stream' })
      },
      ai: toolset,
      getStatus() {
        const d = editor.state.doc
        const text = d.textBetween(0, d.content.size, ' ', ' ')
        const { from, to, empty, head } = editor.state.selection
        let page = 1
        try {
          const c = editor.view.coordsAtPos(head)
          const top = (c.top - editor.view.dom.getBoundingClientRect().top) / (zoomRef.current / 100)
          page = pagelessRef.current ? 1 : Math.min(layoutRef.current.pages, Math.floor(top / STRIDE) + 1)
        } catch {
          /* not rendered yet */
        }
        return {
          page,
          pages: pagelessRef.current ? 1 : layoutRef.current.pages,
          words: countWords(text),
          characters: text.replace(/\s/g, '').length,
          charactersWithSpaces: d.textBetween(0, d.content.size, '\n').length,
          selectionWords: empty ? 0 : countWords(d.textBetween(from, to, ' ')),
          language: 'Deutsch (Deutschland)',
          pageLabel: `Seite ${page} von ${pagelessRef.current ? 1 : layoutRef.current.pages}`,
          wordLabel: `${countWords(text)} Wörter`,
        }
      },
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [editor, doc])

  useEffect(() => {
    if (api) onReady?.(api)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [api])

  // Cards: comments, suggestions, draft.
  const items: CardItem[] = []
  const aiMarks: { key: string; y: number }[] = []
  const sheet = sheetRef.current
  if (editor && !editor.isDestroyed && sheet) {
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
      const y = yOf(g[0].from)
      items.push({ kind: 'suggestion', key, y: y - 4, parts: g })
      if (g[0].kind === 'ai') aiMarks.push({ key, y })
    }
    if (draft) {
      const sel = editor.state.selection
      items.push({ kind: 'draft', key: 'draft', y: yOf(sel.from) - 4 })
    }
  }

  const pages = pageless ? 1 : layoutInfo.pages
  const sheetH = pageless ? Math.max(LAYOUT.pageH, layoutInfo.contentHeight) : pages * STRIDE - LAYOUT.gap
  const me: PersonInfo = { id: user.id, name: user.name, color: user.color }
  const people = knownPeople()
  const indentPx = (() => {
    if (!editor || editor.isDestroyed) return 0
    const p = editor.isActive('heading') ? editor.getAttributes('heading') : editor.getAttributes('paragraph')
    return Number(p.indent ?? 0) * INDENT_PX
  })()
  const footer = (n: number) => settings.footer.replace(/\{page\}/g, String(n)).replace(/\{pages\}/g, String(pages))

  return (
    <div ref={rootRef} className={`od-root${pageless ? ' od-pageless' : ''}`} data-mode={mode}>
      <Ruler layout={LAYOUT} zoom={z} left={rulerLeft} indentPx={indentPx} />
      <div className="od-scroll" onMouseDown={(e) => {
        if (e.target === e.currentTarget) setActive(null)
      }}>
        <div ref={sizerRef} className="od-sizer" style={{ width: SHEET_W * z, height: sheetH * z }}>
          <div className="od-zoom" style={{ transform: `scale(${z})`, width: SHEET_W }}>
            <div ref={sheetRef} className="od-sheet" style={{ width: SHEET_W, height: sheetH }}>
              {!pageless &&
                Array.from({ length: pages }, (_, i) => (
                  <div key={i} className="od-page" style={{ top: i * STRIDE, width: LAYOUT.pageW, height: LAYOUT.pageH }} data-page={i + 1}>
                    {settings.header && <div className="od-page-header">{settings.header}</div>}
                    {layoutInfo.footnotes.some((f) => f.page === i) && (
                      <div className="od-page-notes">
                        {layoutInfo.footnotes
                          .filter((f) => f.page === i)
                          .map((f) => (
                            <div key={f.number}>
                              <sup>{f.number}</sup>
                              {f.text}
                            </div>
                          ))}
                      </div>
                    )}
                    {settings.footer && <div className="od-page-footer">{footer(i + 1)}</div>}
                  </div>
                ))}
              <div className="od-page-editor" style={{ width: LAYOUT.pageW }}>
                <EditorContent editor={editor} />
              </div>
              {aiMarks.map((m) => (
                <span key={m.key} className="od-ai-mark" style={{ left: LAYOUT.margin.left - 32, top: m.y + 2 }} title="Vorschlag der KI">
                  <Sparkles size={12} strokeWidth={1.75} />
                </span>
              ))}
              <div ref={cardsRef} className="od-cards" style={{ left: LAYOUT.pageW + COMMENT_GAP, width: COMMENT_W }}>
                <Cards
                  items={items}
                  active={draft ? 'draft' : active}
                  me={me}
                  people={people}
                  width={COMMENT_W}
                  room={cardRoom}
                  readOnly={readOnly || mode === 'view'}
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
      {error && (
        <div role="alert" style={{ position: 'absolute', display: 'none' }} data-testid="editor-error">
          {error}
        </div>
      )}
    </div>
  )
}

export { Avatar }
// Keep these exports for the app: deleting/resolving threads without the editor.
export { deleteCommentThread }
