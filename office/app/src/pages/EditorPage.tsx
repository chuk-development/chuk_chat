import { ArrowLeft, Eye, FileQuestion, RotateCcw, Type, X } from 'lucide-react'
import { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore, type CSSProperties } from 'react'
import { useLocation, useNavigate, useParams, useSearchParams } from 'react-router'
import { toast } from 'sonner'
import type * as Y from 'yjs'

import { bridge } from '@/bridge/bridge'
import { findCommand, INITIAL_STATE } from '@/commands/maps'
import { PHONE_TOOLBAR } from '@/commands/ribbon'
import { commandForEvent, IN_INPUT } from '@/commands/shortcuts'
import { Backstage, type BackstageSection } from '@/components/shell/Backstage'
import { IconButton } from '@/components/shell/common'
import { EditorContextMenu } from '@/components/shell/EditorContextMenu'
import { CommentsPane } from '@/components/shell/panes/CommentsPane'
import { HistoryPane } from '@/components/shell/panes/HistoryPane'
import { InfoPane } from '@/components/shell/panes/InfoPane'
import { Ribbon, renderItem, type RibbonCtx } from '@/components/shell/ribbon/Ribbon'
import { RibbonTabs } from '@/components/shell/RibbonTabs'
import { ShareDialog } from '@/components/shell/ShareDialog'
import { StatusBar } from '@/components/shell/StatusBar'
import { TitleBar, type Presence } from '@/components/shell/TitleBar'
import { Button } from '@/components/ui/button'
import { Sheet, SheetContent, SheetDescription, SheetTitle } from '@/components/ui/sheet'
import { useLayoutMode } from '@/hooks/useLayoutMode'
import { AiPane } from '@/integration/ai'
import { commentsOf } from '@/integration/comments'
import { fingerprint as keyFingerprint, parseShareFragment } from '@/integration/crypto'
import { EDITORS } from '@/integration/editors'
import { nameVersion, openDocument } from '@/integration/sync'
import type { EditorApi, OpenedDocument, PresenceState, SyncStatus, VersionInfo } from '@/integration/types'
import { APPS } from '@/lib/apps'
import { cn } from '@/lib/utils'
import { demoComments, demoPeers, demoVersions, DEMO_ENABLED } from '@/stores/demo'
import { createDoc, loadIndex, markEdited, me, renameDoc, takePendingImport, touchDoc, upsertSharedDoc, useIndex, type DocEntry } from '@/stores/documents'
import { AI_MODELS, updateAi, updateSettings, useSettings } from '@/stores/settings'

type Pane = 'ai' | 'comments' | 'history' | 'info'

export function EditorPage() {
  const { docId } = useParams()
  const location = useLocation()
  const loaded = useIndex((s) => s.loaded)
  const doc = useIndex((s) => s.docs.find((d) => d.id === docId))
  const navigate = useNavigate()
  const [claiming, setClaiming] = useState(false)

  useEffect(() => {
    void loadIndex()
  }, [])

  // Opened through a share link (#k=…) that is not in the local index yet.
  useEffect(() => {
    if (!loaded || doc || !docId || claiming) return
    const frag = parseShareFragment(location.hash)
    if (!frag.key) return
    setClaiming(true)
    void upsertSharedDoc({ id: docId, app: 'docs', title: 'Geteiltes Dokument', keys: { docKey: frag.key, verifyKey: frag.key } }).then(() => {
      navigate(`/d/${docId}`, { replace: true })
    })
  }, [loaded, doc, docId, location.hash, claiming, navigate])

  if (!loaded || claiming) return <div className="h-full bg-background" aria-busy="true" />
  if (!doc || doc.trashedAt != null)
    return (
      <div className="flex h-full flex-col items-center justify-center gap-3 bg-background p-6 text-center" data-page="not-found">
        <FileQuestion className="size-8 text-muted-foreground" strokeWidth={1.5} />
        <h1 className="text-base font-semibold">{doc ? 'Dieses Dokument liegt im Papierkorb' : 'Dokument nicht gefunden'}</h1>
        <p className="max-w-sm text-[13px] leading-5 text-muted-foreground">
          {doc ? 'Stelle es im Papierkorb wieder her, um es zu öffnen.' : 'Der Link ist unvollständig oder das Dokument wurde gelöscht. Ein geteilter Link braucht den Schlüssel nach dem #.'}
        </p>
        <Button variant="outline" className="h-9 gap-2 text-[13px]" onClick={() => navigate(doc ? '/trash' : '/')}>
          <ArrowLeft className="size-4" strokeWidth={1.75} /> {doc ? 'Zum Papierkorb' : 'Zur Startseite'}
        </Button>
      </div>
    )
  return <EditorShell key={doc.id} doc={doc} />
}

const PROMPTS: Record<string, string> = {
  'ai.summarize': 'Fasse den Inhalt kurz zusammen.',
  'ai.rewrite': 'Formuliere die markierte Stelle klarer und kürzer.',
  'ai.translate': 'Übersetze die markierte Stelle ins Englische.',
  'ai.suggestions': 'Prüfe das Dokument und schlage Verbesserungen vor.',
  'ai.answerComments': 'Beantworte die offenen Kommentare.',
  'ai.cleanup': 'Räume Formatierung und Leerzeilen auf.',
}

const seededComments = new Set<string>()

function useEditorState(api: EditorApi | null, app: DocEntry['app']) {
  const fallback = useMemo(() => INITIAL_STATE[app], [app])
  const sub = useCallback((cb: () => void) => (api ? api.subscribe(cb) : () => {}), [api])
  return useSyncExternalStore(sub, () => (api ? api.getState() : fallback))
}

function usePresence(awareness: OpenedDocument['awareness'] | null): Presence[] {
  const [people, setPeople] = useState<Presence[]>([])
  useEffect(() => {
    if (!awareness) return
    const update = () => {
      const out: Presence[] = []
      awareness.getStates().forEach((st, clientId) => {
        if (clientId === awareness.clientID) return
        const u = (st as PresenceState).user
        if (u) out.push({ clientId, name: u.name, color: u.color, ai: u.ai })
      })
      out.sort((a, b) => Number(!!a.ai) - Number(!!b.ai))
      setPeople(out)
    }
    update()
    awareness.on('change', update)
    return () => awareness.off('change', update)
  }, [awareness])
  return people
}

function EditorShell({ doc }: { doc: DocEntry }) {
  const app = doc.app
  const info = APPS[app]
  const navigate = useNavigate()
  const [q] = useSearchParams()
  const mode = useLayoutMode()
  const user = useSettings((s) => s.user)
  const ai = useSettings((s) => s.ai)
  const collapsed = useSettings((s) => s.ribbonCollapsed)
  const searchRef = useRef<HTMLInputElement>(null)

  const [opened, setOpened] = useState<OpenedDocument | null>(null)
  const [status, setStatus] = useState<SyncStatus>('connecting')
  const [api, setApi] = useState<EditorApi | null>(null)
  const [tab, setTab] = useState(() => (q.get('tab') && info.tabs.includes(q.get('tab')!) ? q.get('tab')! : 'Start'))
  const [pane, setPane] = useState<Pane | null>(() => {
    const p = q.get('pane')
    if (p === 'none') return null
    return p === 'history' || p === 'comments' || p === 'info' || p === 'ai' ? p : mode === 'desktop' ? 'ai' : null
  })
  const [backstage, setBackstage] = useState<BackstageSection | null>(() => (q.get('backstage') as BackstageSection | null) ?? null)
  const [shareOpen, setShareOpen] = useState(q.get('dialog') === 'share')
  const [following, setFollowing] = useState<Presence | null>(null)
  const [versions, setVersions] = useState<VersionInfo[]>([])
  const [selectedVersion, setSelectedVersion] = useState<string | null>(null)
  const [preview, setPreview] = useState<{ id: string; doc: Y.Doc } | null>(null)
  const [composing, setComposing] = useState(false)
  const [aiPrompt, setAiPrompt] = useState<{ text: string; nonce: number } | undefined>()
  const [fp, setFp] = useState('')
  const [phoneTools, setPhoneTools] = useState(false)

  const meId = me().id
  const myRole = doc.owner.id === meId ? 'owner' : (doc.members.find((m) => m.person.id === meId)?.role ?? 'viewer')
  const readOnly = myRole === 'viewer' || !!preview
  const canComment = !preview && myRole !== 'viewer'
  const state = useEditorState(api, app)
  const people = usePresence(opened?.awareness ?? null)
  const comments = useMemo(() => (opened ? commentsOf(opened.doc) : null), [opened])

  /* Open the document through the sync adapter. */
  useEffect(() => {
    let alive = true
    let handle: OpenedDocument | null = null
    void (async () => {
      const o = await openDocument({
        docId: doc.id,
        keys: doc.keys,
        user: { id: user.id, name: user.name, color: user.color },
        seedVersions: demoVersions(doc),
        demoPeers: demoPeers(doc, meId),
      })
      if (!alive) return o.destroy()
      handle = o
      setOpened(o)
      setStatus(o.status())
      o.onStatus((s) => {
        setStatus(s)
        bridge().emit('dirty', { docId: doc.id, dirty: s === 'online' })
      })
      setVersions(await o.versions.list())
      if (DEMO_ENABLED && !seededComments.has(doc.id)) {
        seededComments.add(doc.id)
        const c = commentsOf(o.doc)
        if (c.list().length === 0)
          for (const t of demoComments(doc)) {
            const id = c.add(t.anchor, t.text, t.author, Date.now() - t.minutesAgo * 60000)
            for (const r of t.replies ?? []) c.reply(id, r, { id: meId, name: user.name, color: user.color })
            if (t.resolved) c.setResolved(id, true)
          }
      }
    })()
    void touchDoc(doc.id)
    return () => {
      alive = false
      handle?.destroy()
    }
  }, [doc.id]) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    void keyFingerprint(doc.keys).then(setFp)
  }, [doc.keys])

  useEffect(() => {
    bridge().emit('title', { docId: doc.id, title: doc.title, app })
    document.title = `${doc.title} – Chuk Office`
    return () => {
      document.title = 'Chuk Office'
    }
  }, [doc.id, doc.title, app])

  /* Pending import: hand the bytes to the editor once it is ready. */
  useEffect(() => {
    if (!api || !doc.pendingImport) return
    void (async () => {
      const f = await takePendingImport(doc.id)
      if (!f) return
      try {
        await api.importFile(f.data, f.format)
        toast.success(`${f.name} importiert`)
      } catch (e) {
        toast.error('Import fehlgeschlagen', { description: e instanceof Error ? e.message : String(e) })
      }
    })()
  }, [api, doc.id, doc.pendingImport])

  /* Phone: fit the docs page to the screen width. */
  useEffect(() => {
    if (api && mode === 'phone' && app === 'docs') api.run('view.zoom', { value: Math.max(30, Math.floor(((window.innerWidth - 16) / 826) * 100)) })
  }, [api, mode, app])

  const refreshVersions = useCallback(async () => {
    if (opened) setVersions(await opened.versions.list())
  }, [opened])

  const openPane = (p: Pane) => setPane(p)
  const togglePane = (p: Pane) => setPane((cur) => (cur === p ? null : p))

  const enabled = useCallback(
    (cmd: string) => {
      if (!readOnly) return true
      const def = findCommand(app, cmd)
      if (!def) return false
      if (def.scope === 'shell') return !cmd.startsWith('ai.') || cmd === 'ai.summarize'
      if (cmd.startsWith('view.') || cmd.startsWith('review.prev') || cmd.startsWith('review.next')) return true
      if (cmd === 'edit.find' || cmd === 'edit.findNext' || cmd === 'clipboard.copy' || cmd === 'slide.select' || cmd === 'sheet.select') return true
      if (cmd === 'insert.comment') return canComment
      return false
    },
    [readOnly, app, canComment],
  )

  const zoom = Number(state.zoom ?? 100)

  const exec = useCallback(
    (cmd: string, args?: unknown) => {
      const def = findCommand(app, cmd)
      if (!def) {
        toast.error(`Unbekannter Befehl: ${cmd}`)
        return
      }
      if (!enabled(cmd)) return
      if (def.scope === 'shell') {
        switch (cmd) {
          case 'file.save':
            toast('Alles gespeichert', { description: 'Chuk Office speichert automatisch und verschlüsselt.' })
            return
          case 'file.new':
            return setBackstage('new')
          case 'file.open':
            return setBackstage('open')
          case 'file.saveCopy':
            return setBackstage('saveCopy')
          case 'file.export':
          case 'file.download':
            return setBackstage('export')
          case 'file.info':
            return setBackstage('info')
          case 'file.print':
            window.print()
            return
          case 'file.share':
            bridge().emit('shareRequested', { docId: doc.id, title: doc.title, url: doc.links[0]?.url })
            return setShareOpen(true)
          case 'file.history':
            setBackstage(null)
            return openPane('history')
          case 'file.close':
            return navigate('/')
          case 'pane.ai':
          case 'pane.comments':
          case 'pane.history':
          case 'pane.info':
            return togglePane(cmd.slice(5) as Pane)
          case 'view.zoomIn':
            return api?.run('view.zoom', { value: Math.min(200, zoom + 10) })
          case 'view.zoomOut':
            return api?.run('view.zoom', { value: Math.max(10, zoom - 10) })
          case 'view.zoom100':
            return api?.run('view.zoom', { value: 100 })
          case 'view.focusSearch':
            searchRef.current?.focus()
            if (!searchRef.current) toast('Suche', { description: 'Auf dem Telefon über das Menü des Editors.' })
            return
          case 'ai.edit':
            return openPane('ai')
          default:
            if (PROMPTS[cmd]) {
              openPane('ai')
              setAiPrompt({ text: PROMPTS[cmd], nonce: Date.now() })
            }
            return
        }
      }
      if (cmd === 'edit.find' && !args) {
        searchRef.current?.focus()
        return
      }
      if (!api) return
      try {
        api.run(cmd, args)
      } catch (e) {
        toast.error('Befehl fehlgeschlagen', { description: e instanceof Error ? e.message : String(e) })
        return
      }
      if (cmd === 'insert.comment') {
        openPane('comments')
        setComposing(true)
      }
      if (cmd === 'edit.find') {
        const query = (args as { query?: string }).query
        toast(`Suche nach „${query}“`, { description: 'Treffer markiert der Editor, sobald er angebunden ist.' })
      }
      if (!cmd.startsWith('view.') && !cmd.startsWith('edit.find') && cmd !== 'clipboard.copy' && !readOnly) void markEdited(doc.id)
    },
    [app, api, enabled, zoom, doc.id, doc.title, doc.links, navigate, readOnly],
  )

  /* Keyboard shortcuts (the editor handles its own keys first and calls preventDefault). */
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || backstage) return
      const def = commandForEvent(app, e)
      if (!def) return
      const target = e.target as HTMLElement | null
      const inInput = !!target?.closest('input,textarea,select,[contenteditable=true]') && !target?.closest('[data-editor-root]')
      if (inInput && !IN_INPUT.has(def.id)) return
      e.preventDefault()
      exec(def.id)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [app, exec, backstage])

  const ctx: RibbonCtx = { app, state, exec, enabled }
  const status2 = api ? api.getStatus() : {}
  const Editor = EDITORS[app]
  const onReady = useCallback((a: EditorApi) => setApi(a), [])
  const demoAi = DEMO_ENABLED && ['docs-offer', 'sheets-budget', 'slides-roadmap'].includes(doc.template) && doc.id.startsWith('demo-')
  const accent = `var(--accent-${app})`

  const follow = (p: Presence | null) => {
    setFollowing(p)
    if (api) api.run('view.followUser', { value: p?.clientId ?? null })
    if (p) toast(`Du folgst ${p.name}`, { description: 'Die Ansicht springt mit, wenn sich die Person bewegt.' })
  }

  const paneNode =
    pane === 'ai' ? (
      <AiPane
        app={app}
        docId={doc.id}
        api={api}
        model={ai.model}
        models={AI_MODELS}
        onModelChange={(m) => updateAi({ model: m })}
        baseUrl={ai.baseUrl}
        apiKey={ai.apiKey}
        prompt={aiPrompt}
        onClose={() => setPane(null)}
        demo={demoAi}
      />
    ) : pane === 'comments' && comments ? (
      <CommentsPane
        api={comments}
        me={{ id: meId, name: user.name, color: user.color }}
        composing={composing}
        composeAnchor={app === 'sheets' ? String(state.selection ?? 'A1') : app === 'slides' ? `Folie ${state.slide ?? 1}` : String(state.selectionText ?? 'Markierter Text')}
        onCompose={() => setComposing(true)}
        onComposeDone={() => setComposing(false)}
        onClose={() => {
          setPane(null)
          setComposing(false)
        }}
        readOnly={!canComment}
      />
    ) : pane === 'history' ? (
      <HistoryPane
        versions={versions}
        selectedId={selectedVersion ?? versions[0]?.id ?? null}
        previewId={preview?.id ?? null}
        meId={meId}
        meColor={user.color}
        readOnly={myRole === 'viewer'}
        onSelect={setSelectedVersion}
        onPreview={async (id) => {
          if (!id || !opened) return setPreview(null)
          setSelectedVersion(id)
          setPreview({ id, doc: await opened.versions.load(id) })
        }}
        onRestore={async (id) => {
          if (!opened) return
          await opened.versions.restore(id)
          setPreview(null)
          await refreshVersions()
          setSelectedVersion(null)
          toast.success('Version wiederhergestellt', { description: 'Die alte Fassung ist jetzt die aktuelle. Nichts geht verloren.' })
        }}
        onName={async (id, label) => {
          if (!opened) return
          await nameVersion(opened, doc.id, id, label)
          await refreshVersions()
          toast.success(`Version „${label}“ benannt`)
        }}
        onCreate={async (label) => {
          if (!opened) return
          await opened.versions.create(label)
          await refreshVersions()
          toast.success(label ? `Version „${label}“ gespeichert` : 'Version gespeichert')
        }}
        onClose={() => {
          setPane(null)
          setPreview(null)
        }}
      />
    ) : pane === 'info' ? (
      <InfoPane doc={doc} fingerprint={fp} status={status2} versions={versions.length} onClose={() => setPane(null)} />
    ) : null

  const previewVersion = versions.find((v) => v.id === preview?.id)

  return (
    <div className="flex h-full min-h-0 flex-col bg-background" style={{ '--type': accent } as CSSProperties} data-page="editor" data-app={app} data-layout={mode}>
      <div data-print-hide="">
        <TitleBar
          app={app}
          title={doc.title}
          status={status}
          fingerprint={fp}
          readOnly={myRole === 'viewer'}
          people={people}
          following={following}
          pane={pane}
          canUndo={!readOnly && state.canUndo !== false}
          canRedo={!readOnly && !!state.canRedo}
          onRename={async (v) => {
            await renameDoc(doc.id, v)
            toast.success('Umbenannt')
          }}
          onFollow={follow}
          onSearch={(query) => exec('edit.find', { query })}
          onExec={exec}
          onNewDoc={async (a) => {
            const d = await createDoc({ app: a })
            navigate(`/d/${d.id}`)
          }}
          searchRef={searchRef}
          variant={mode}
        />
      </div>

      {mode !== 'phone' && (
        <RibbonTabs
          tabs={info.tabs}
          active={tab}
          onSelect={(t) => {
            if (t === 'Datei') return setBackstage('info')
            setTab(t)
            if (collapsed) updateSettings({ ribbonCollapsed: false })
            if (t === 'KI') openPane('ai')
          }}
          collapsed={collapsed}
          onToggleCollapsed={() => updateSettings({ ribbonCollapsed: !collapsed })}
          showCollapse={mode === 'desktop'}
        />
      )}
      {mode === 'desktop' && !collapsed && (
        <div data-print-hide="">
          <Ribbon tab={tab} ctx={ctx} />
        </div>
      )}
      {mode === 'tablet' && (
        <div data-print-hide="">
          <Ribbon tab={tab} ctx={ctx} variant="simplified" />
        </div>
      )}

      {preview && (
        <div className="flex h-10 shrink-0 items-center gap-3 border-b bg-muted px-4 text-[13px]" role="status" data-preview-banner="" data-print-hide="">
          <Eye className="size-4" strokeWidth={1.75} />
          <span className="min-w-0 flex-1 truncate">
            Vorschau: Version vom {previewVersion ? new Date(previewVersion.createdAt).toLocaleString('de-DE', { dateStyle: 'short', timeStyle: 'short' }) : ''}
            {previewVersion?.label ? ` („${previewVersion.label}“)` : ''}, nur lesen
          </span>
          {myRole !== 'viewer' && (
            <Button
              size="sm"
              className="h-7 gap-1.5 px-2.5 text-xs"
              onClick={async () => {
                if (!opened) return
                await opened.versions.restore(preview.id)
                setPreview(null)
                await refreshVersions()
                toast.success('Version wiederhergestellt')
              }}
            >
              <RotateCcw className="size-3.5" strokeWidth={1.75} /> Wiederherstellen
            </Button>
          )}
          <IconButton icon={X} label="Vorschau schließen" size={28} onClick={() => setPreview(null)} />
        </div>
      )}

      <main className="flex min-h-0 flex-1">
        <EditorContextMenu app={app} exec={exec} enabled={enabled}>
          <div className="flex min-w-0 flex-1" data-editor-root="" aria-label={`${info.label}: ${doc.title}`} role="region">
            {opened ? (
              <Editor
                key={preview?.id ?? 'live'}
                doc={preview?.doc ?? opened.doc}
                awareness={opened.awareness}
                user={{ id: user.id, name: user.name, color: user.color }}
                readOnly={readOnly}
                mode={readOnly ? 'view' : 'edit'}
                onReady={preview ? undefined : onReady}
                template={doc.template}
                title={doc.title}
                importInfo={doc.pendingImport ? `${doc.title}.${doc.pendingImport}` : doc.template === 'import' ? doc.title : undefined}
              />
            ) : (
              <div className="flex-1 bg-canvas" aria-busy="true" />
            )}
          </div>
        </EditorContextMenu>
        {mode === 'desktop' && paneNode && (
          <aside className="w-[360px] shrink-0 border-l" aria-label="Seitenbereich" data-print-hide="">
            {paneNode}
          </aside>
        )}
      </main>

      {mode !== 'desktop' && (
        <Sheet open={!!paneNode} onOpenChange={(o) => !o && setPane(null)}>
          <SheetContent
            side={mode === 'phone' ? 'bottom' : 'right'}
            // Focus the sheet itself, not its first button (its tooltip would eat the first Escape).
            onOpenAutoFocus={(e) => {
              e.preventDefault()
              ;(e.currentTarget as HTMLElement | null)?.focus()
            }}
            className={cn('gap-0 p-0 [&>button.absolute]:hidden', mode === 'phone' ? 'h-[85dvh] rounded-t-xl' : 'w-[380px] sm:max-w-[380px]')} data-pane-sheet="">
            <SheetTitle className="sr-only">Seitenbereich</SheetTitle>
            <SheetDescription className="sr-only">KI, Kommentare, Verlauf oder Info</SheetDescription>
            <div className="h-full min-h-0 overflow-hidden rounded-t-xl">{paneNode}</div>
          </SheetContent>
        </Sheet>
      )}

      {mode === 'phone' ? (
        <nav className="flex h-12 shrink-0 items-center gap-0.5 overflow-x-auto border-t px-2 [scrollbar-width:none]" role="toolbar" aria-label="Bearbeiten" data-phone-toolbar="" data-print-hide="">
          {readOnly ? (
            <span className="flex items-center gap-2 px-2 text-xs text-muted-foreground">
              <Eye className="size-4" strokeWidth={1.75} /> Nur lesen
            </span>
          ) : (
            <>
              <IconButton icon={Type} label="Alle Werkzeuge" size={36} iconSize={18} onClick={() => setPhoneTools(true)} />
              <span className="mx-1 h-5 w-px bg-border" />
              {PHONE_TOOLBAR[app].map((it, i) => (
                <span key={i} className="[&_button]:size-9 [&_svg]:size-[18px]">
                  {renderItem(it, ctx, i, true)}
                </span>
              ))}
            </>
          )}
        </nav>
      ) : (
        <StatusBar app={app} status={status2} sync={status} viewMode={String(state.viewMode ?? '')} zoom={zoom} onExec={exec} compact={mode === 'tablet'} />
      )}

      {mode === 'phone' && (
        <Sheet open={phoneTools} onOpenChange={setPhoneTools}>
          <SheetContent side="bottom" className="max-h-[70dvh] gap-0 rounded-t-xl p-0" data-phone-tools="">
            <SheetTitle className="px-4 pt-4 text-[13px] font-semibold">Werkzeuge</SheetTitle>
            <SheetDescription className="sr-only">Alle Befehle nach Registerkarte</SheetDescription>
            <div className="flex gap-1 overflow-x-auto px-3 pt-3 pb-2 [scrollbar-width:none]" role="tablist">
              {info.tabs
                .filter((t) => t !== 'Datei')
                .map((t) => (
                  <button key={t} type="button" role="tab" aria-selected={tab === t} onClick={() => setTab(t)} className={cn('h-8 shrink-0 rounded-md px-3 text-[13px]', tab === t ? 'bg-accent font-medium' : 'text-muted-foreground')}>
                    {t}
                  </button>
                ))}
            </div>
            <div className="overflow-y-auto px-3 pb-6">
              <Ribbon tab={tab} ctx={ctx} variant="wrap" />
            </div>
          </SheetContent>
        </Sheet>
      )}

      {backstage && (
        <Backstage
          app={app}
          doc={doc}
          api={api}
          status={status2}
          fingerprint={fp}
          versions={versions}
          initial={backstage}
          onClose={() => setBackstage(null)}
          onShare={() => {
            setBackstage(null)
            exec('file.share')
          }}
          onHistory={() => {
            setBackstage(null)
            openPane('history')
          }}
        />
      )}
      <ShareDialog docId={doc.id} open={shareOpen} onOpenChange={setShareOpen} />
    </div>
  )
}
