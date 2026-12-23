import { ArrowLeft, Eye, FileQuestion, KeyRound, Loader2, RotateCcw, Type, WifiOff, X } from 'lucide-react'
import { lazy, Suspense, useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore, type CSSProperties } from 'react'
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
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'
import { Sheet, SheetContent, SheetDescription, SheetTitle } from '@/components/ui/sheet'
import { useLayoutMode } from '@/hooks/useLayoutMode'
import { canWrite, fingerprint as keyFingerprint, parseShareFragment, toStoredKeys, type ParsedFragment } from '@/integration/crypto'
import { EDITORS } from '@/integration/editors'
import { createAutoVersion, fetchDocMeta, nameVersion, openDocument, readMeta, setTitleRecord, unlockWithPassword, writeMeta, type RealOpened } from '@/integration/sync'
import { applyTemplate, isEmptyDoc } from '@/integration/templates'
import type { AppEditorApi, AppId, PresenceState, SyncStatus, VersionInfo } from '@/integration/types'
import { APPS } from '@/lib/apps'
import { cn } from '@/lib/utils'
import { clearPendingTemplate, createDoc, indexStore, loadIndex, markEdited, me, patchDoc, renameDoc, takePendingImport, touchDoc, upsertSharedDoc, useIndex, type DocEntry } from '@/stores/documents'
import { AI_MODELS, updateAi, updateSettings, useSettings } from '@/stores/settings'

const AiPane = lazy(() => import('@/integration/ai').then((m) => ({ default: m.AiPane })))

type Pane = 'ai' | 'comments' | 'history' | 'info'

/** Sync errors the person should read (German), by @office/sync error code. */
const SYNC_ERRORS: Record<string, [string, string]> = {
  not_found: ['Kein Zugriff', 'Der Server kennt dieses Dokument mit diesem Schlüssel nicht: Der Link ist veraltet oder das Dokument wurde gelöscht.'],
  rotated: ['Zugang erneuert', 'Die Schlüssel dieses Dokuments wurden erneuert. Für weiteren Zugriff braucht es einen neuen Link.'],
  deleted: ['Dokument gelöscht', 'Dieses Dokument gibt es auf dem Server nicht mehr.'],
  bad_signature: ['Änderung abgelehnt', 'Mit diesem Link darfst du nur lesen.'],
  integrity: ['Prüfung fehlgeschlagen', 'Eine Änderung vom Server ließ sich nicht prüfen. Das Dokument synchronisiert vorerst nicht.'],
  bad_entry: ['Prüfung fehlgeschlagen', 'Eine Änderung vom Server hatte keine gültige Signatur und wurde verworfen.'],
  bad_snapshot: ['Prüfung fehlgeschlagen', 'Ein Stand vom Server ließ sich nicht prüfen und wurde verworfen.'],
  too_large: ['Zu groß', 'Eine Änderung ist größer als der Server erlaubt. Sie bleibt nur in diesem Browser.'],
  doc_too_large: ['Dokument zu groß', 'Das Dokument hat die Größengrenze des Servers erreicht.'],
}
/** Errors that only mean "try again later" (the status shows it). */
const QUIET_ERRORS = new Set(['rate_limited', 'connect_failed', 'snapshot_failed', 'conflict', 'not_ready', 'offline', 'timeout'])

/** Auto version: at most every 10 minutes while someone edits. */
const AUTO_VERSION_MS = 10 * 60_000

export function EditorPage() {
  const { docId } = useParams()
  const location = useLocation()
  const loaded = useIndex((s) => s.loaded)
  const doc = useIndex((s) => s.docs.find((d) => d.id === docId))
  const navigate = useNavigate()
  const [claim, setClaim] = useState<ParsedFragment | null>(null)
  const [claimError, setClaimError] = useState<string | null>(null)

  useEffect(() => {
    void loadIndex()
  }, [])

  // Opened through a share link: keys (or a password slot) in the fragment.
  useEffect(() => {
    if (!loaded || !docId) return
    const frag = parseShareFragment(location.hash)
    if (frag.kind === 'none') return
    if (frag.kind === 'invalid') {
      setClaimError('Der Link ist beschädigt: Der Schlüssel nach dem # fehlt oder ist unvollständig.')
      return
    }
    if (frag.kind === 'password') {
      setClaim(frag)
      return
    }
    void (async () => {
      const cur = doc
      // A link never downgrades the keys this device already has (edit stays edit).
      const keys = cur && canWrite(cur.keys) && !canWrite(frag.keys) && cur.keys.docKey === frag.keys.docKey ? cur.keys : frag.keys
      // Title, type and owner from the encrypted metadata record (the link's keys open it).
      const meta = await fetchDocMeta(docId, keys)
      await upsertSharedDoc({
        id: docId,
        app: meta?.app ?? frag.app ?? cur?.app ?? 'docs',
        keys,
        title: meta?.title ?? cur?.title ?? 'Geteiltes Dokument',
        ...(meta?.ownerName && !cur ? { owner: { id: 'unknown', name: meta.ownerName, color: '#52525b' } } : {}),
      })
      navigate(`/d/${docId}${location.search}`, { replace: true })
    })()
  }, [loaded, docId, location.hash]) // eslint-disable-line react-hooks/exhaustive-deps

  if (claimError)
    return <Problem title="Link ungültig" text={claimError} onBack={() => navigate('/')} />
  if (claim?.kind === 'password' && docId)
    return (
      <PasswordGate
        docId={docId}
        slot={claim.slot}
        onUnlocked={async (keys) => {
          const meta = await fetchDocMeta(docId, keys)
          await upsertSharedDoc({
            id: docId,
            app: meta?.app ?? claim.app ?? doc?.app ?? 'docs',
            keys,
            title: meta?.title ?? doc?.title ?? 'Geteiltes Dokument',
            ...(meta?.ownerName && !doc ? { owner: { id: 'unknown', name: meta.ownerName, color: '#52525b' } } : {}),
          })
          setClaim(null)
          navigate(`/d/${docId}${location.search}`, { replace: true })
        }}
      />
    )
  if (!loaded || parseShareFragment(location.hash).kind === 'keys') return <div className="h-full bg-background" aria-busy="true" />
  if (!doc || doc.trashedAt != null)
    return (
      <Problem
        title={doc ? 'Dieses Dokument liegt im Papierkorb' : 'Dokument nicht gefunden'}
        text={doc ? 'Stelle es im Papierkorb wieder her, um es zu öffnen.' : 'Der Link ist unvollständig oder das Dokument wurde gelöscht. Ein geteilter Link braucht den Schlüssel nach dem #.'}
        back={doc ? 'Zum Papierkorb' : 'Zur Startseite'}
        onBack={() => navigate(doc ? '/trash' : '/')}
      />
    )
  return <EditorShell key={`${doc.id}:${doc.keys.docKey}`} doc={doc} />
}

function Problem({ title, text, back = 'Zur Startseite', onBack }: { title: string; text: string; back?: string; onBack: () => void }) {
  return (
    <div className="flex h-full flex-col items-center justify-center gap-3 bg-background p-6 text-center" data-page="not-found">
      <FileQuestion className="size-8 text-muted-foreground" strokeWidth={1.5} />
      <h1 className="text-base font-semibold">{title}</h1>
      <p className="max-w-sm text-[13px] leading-5 text-muted-foreground">{text}</p>
      <Button variant="outline" className="h-9 gap-2 text-[13px]" onClick={onBack}>
        <ArrowLeft className="size-4" strokeWidth={1.75} /> {back}
      </Button>
    </div>
  )
}

function PasswordGate({ docId, slot, onUnlocked }: { docId: string; slot: string; onUnlocked: (keys: DocEntry['keys']) => void }) {
  const [pw, setPw] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  return (
    <div className="flex h-full items-center justify-center bg-canvas p-6" data-page="password">
      <form
        className="flex w-full max-w-sm flex-col gap-4 rounded-xl border bg-background p-6"
        onSubmit={async (e) => {
          e.preventDefault()
          if (!pw) return
          setBusy(true)
          setError(null)
          const r = await unlockWithPassword({ docId, slot, password: pw })
          setBusy(false)
          if (r.ok) onUnlocked(r.keys)
          else setError(r.error)
        }}
      >
        <div className="flex size-10 items-center justify-center rounded-full bg-muted">
          <KeyRound className="size-5" strokeWidth={1.75} />
        </div>
        <div className="flex flex-col gap-1">
          <h1 className="text-base font-semibold">Passwort eingeben</h1>
          <p className="text-[13px] leading-5 text-muted-foreground">Dieses Dokument ist mit einem Passwort geschützt. Das Passwort wird nur in diesem Browser geprüft und nie gesendet.</p>
        </div>
        <Input type="password" autoFocus value={pw} onChange={(e) => setPw(e.target.value)} aria-label="Passwort" aria-invalid={!!error} autoComplete="current-password" className="h-9 text-[13px] md:text-[13px]" />
        {error && (
          <p role="alert" className="-mt-2 text-xs text-destructive" data-password-error="">
            {error}
          </p>
        )}
        <Button type="submit" className="h-9 gap-2 text-[13px]" disabled={busy || !pw}>
          {busy && <Loader2 className="size-4 animate-spin" strokeWidth={1.75} />}
          Öffnen
        </Button>
      </form>
    </div>
  )
}

const PROMPTS: Record<string, string> = {
  'ai.summarize': 'Fasse den Inhalt kurz zusammen.',
  'ai.rewrite': 'Formuliere die markierte Stelle klarer und kürzer.',
  'ai.translate': 'Übersetze die markierte Stelle ins Englische.',
  'review.translate': 'Übersetze die markierte Stelle ins Englische.',
  'ai.suggestions': 'Prüfe das Dokument und schlage Verbesserungen vor.',
  'ai.answerComments': 'Beantworte die offenen Kommentare.',
  'ai.cleanup': 'Räume Formatierung und Leerzeilen auf.',
}

function useEditorState(api: AppEditorApi | null, app: DocEntry['app']) {
  const fallback = useMemo(() => INITIAL_STATE[app], [app])
  const sub = useCallback((cb: () => void) => (api ? api.subscribe(cb) : () => {}), [api])
  return useSyncExternalStore(sub, () => (api ? api.getState() : fallback))
}

function usePresence(awareness: RealOpened['awareness'] | null): Presence[] {
  const [people, setPeople] = useState<Presence[]>([])
  useEffect(() => {
    if (!awareness) return
    const update = () => {
      // One avatar per person: the same person in two tabs shows once (the newest tab).
      const byUser = new Map<string, Presence>()
      const myId = (awareness.getLocalState() as PresenceState | null)?.user?.id
      awareness.getStates().forEach((st, clientId) => {
        if (clientId === awareness.clientID) return
        const u = (st as PresenceState).user
        if (!u || (u.id && u.id === myId)) return
        const key = u.id || String(clientId)
        const cur = byUser.get(key)
        if (!cur || clientId > cur.clientId) byUser.set(key, { clientId, name: u.name, color: u.color, ai: u.ai })
      })
      const out = [...byUser.values()]
      out.sort((a, b) => Number(!!a.ai) - Number(!!b.ai) || a.clientId - b.clientId)
      setPeople((prev) => (prev.length === out.length && prev.every((p, i) => p.clientId === out[i].clientId && p.name === out[i].name && p.color === out[i].color) ? prev : out))
    }
    update()
    awareness.on('change', update)
    return () => awareness.off('change', update)
  }, [awareness])
  return people
}

/** Content state before the editor mounts. */
type Phase = 'opening' | 'waiting' | 'unavailable' | 'ready'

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

  const [opened, setOpened] = useState<RealOpened | null>(null)
  const [phase, setPhase] = useState<Phase>('opening')
  const [status, setStatus] = useState<SyncStatus>('connecting')
  const [api, setApi] = useState<AppEditorApi | null>(null)
  const [tab, setTab] = useState(() => (q.get('tab') && info.tabs.includes(q.get('tab')!) ? q.get('tab')! : 'Start'))
  const [pane, setPane] = useState<Pane | null>(() => {
    const p = q.get('pane')
    if (p === 'none') return null
    return p === 'history' || p === 'comments' || p === 'info' || p === 'ai' ? p : null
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
  const [wordCount, setWordCount] = useState(false)

  const meId = me().id
  const writer = canWrite(doc.keys)
  const readOnly = !writer || !!preview
  const canComment = !preview && writer
  const state = useEditorState(api, app)
  const people = usePresence(opened?.awareness ?? null)
  const lastVersionAt = useRef(0)
  const rotating = useRef(false)

  /* Open the document through @office/sync. */
  useEffect(() => {
    let alive = true
    let handle: RealOpened | null = null
    const offs: (() => void)[] = []
    void (async () => {
      let o: RealOpened
      try {
        o = await openDocument({ docId: doc.id, keys: doc.keys, user: { id: user.id, name: user.name, color: user.color } })
      } catch (e) {
        if (alive) toast.error('Dokument lässt sich nicht öffnen', { description: e instanceof Error ? e.message : String(e) })
        if (alive) setPhase('unavailable')
        return
      }
      if (!alive) return o.destroy()
      handle = o
      setOpened(o)
      setStatus(o.status())
      offs.push(
        o.onStatus((s) => {
          setStatus(s)
          bridge().emit('dirty', { docId: doc.id, dirty: s !== 'synced' })
        }),
        o.onError((e) => {
          if (rotating.current && (e.code === 'rotated' || e.code === 'connect_failed')) return
          const msg = SYNC_ERRORS[e.code] ?? (QUIET_ERRORS.has(e.code) ? null : ['Synchronisierung gestört', `Fehler „${e.code}“. Die Änderungen bleiben in diesem Browser.`])
          if (msg) toast.error(msg[0], { description: msg[1], id: `sync-${e.code}` })
        }),
      )

      // A document seen for the first time on this device: wait for the server copy,
      // so the editor does not seed an empty document of its own.
      // (Not for a document this person just created: the server copy is empty too.)
      const fresh = doc.owner.id === meId && doc.lastOpenedAt == null
      if (!fresh && isEmptyDoc(app, o.doc)) {
        setPhase('waiting')
        const synced = o.whenSynced().then(() => true)
        const timeout = new Promise<boolean>((r) => setTimeout(() => r(false), 15_000))
        const ok = await Promise.race([synced, timeout])
        if (!alive) return
        if (!ok && isEmptyDoc(app, o.doc) && doc.owner.id !== meId) {
          setPhase('unavailable')
          // Keep waiting in the background; open when it arrives.
          await synced
          if (!alive) return
        }
      }

      // Meta (app, title) lives encrypted in the document: share link users get the title from it.
      const meta = readMeta(o.doc)
      if (meta.app && meta.app !== doc.app) await patchDoc(doc.id, { app: meta.app })
      if (meta.title && meta.title !== doc.title && doc.owner.id !== meId) await patchDoc(doc.id, { title: meta.title })
      if (canWrite(doc.keys) && (!meta.app || meta.title === undefined)) writeMeta(o.doc, { app: doc.app, title: meta.title ?? doc.title })

      // Template content: written once by the creator, before the editor mounts.
      if (doc.pendingTemplate && canWrite(doc.keys)) {
        if (isEmptyDoc(app, o.doc)) await applyTemplate(app, o.doc, doc.pendingTemplate)
        await clearPendingTemplate(doc.id)
        // The first version, once the server has the content (versions need a connection).
        void o
          .whenSynced()
          .then(() => createAutoVersion(o, 'Dokument erstellt'))
          .then(() => o.versions.list())
          .then((v) => alive && setVersions(v))
          .catch(() => {})
      }
      if (!alive) return
      setPhase('ready')
      o.versions.list().then((v) => {
        if (!alive) return
        setVersions(v)
        lastVersionAt.current = v[0]?.createdAt ?? 0
      }, () => {})

      const offRecord = o.raw.meta?.onChange((m) => {
        const cur = indexDoc(doc.id)
        if (m.title && cur && m.title !== cur.title) void patchDoc(doc.id, { title: m.title })
      })
      if (offRecord) offs.push(offRecord)
      const metaMap = o.doc.getMap('officeMeta')
      const onMeta = () => {
        const m = readMeta(o.doc)
        const cur = indexDoc(doc.id)
        if (m.title && cur && m.title !== cur.title) void patchDoc(doc.id, { title: m.title })
      }
      metaMap.observe(onMeta)
      offs.push(() => metaMap.unobserve(onMeta))

      // Automatic versions while this person edits.
      let timer: ReturnType<typeof setTimeout> | undefined
      const onTx = (tr: Y.Transaction) => {
        if (!tr.local || tr.changed.size === 0 || !canWrite(doc.keys)) return
        const o2 = tr.origin as { kind?: string } | null
        if (o2?.kind === 'meta') return
        void markEdited(doc.id)
        if (Date.now() - lastVersionAt.current < AUTO_VERSION_MS) return
        clearTimeout(timer)
        timer = setTimeout(() => {
          if (o.status() === 'offline') return
          lastVersionAt.current = Date.now()
          createAutoVersion(o).then(() => o.versions.list().then((v) => alive && setVersions(v)), () => {})
        }, 20_000)
      }
      o.doc.on('afterTransaction', onTx)
      offs.push(() => {
        clearTimeout(timer)
        o.doc.off('afterTransaction', onTx)
      })
    })()
    void touchDoc(doc.id)
    return () => {
      alive = false
      offs.forEach((f) => f())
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
        if (opened) void createAutoVersion(opened, `Importiert aus ${f.name}`).then(() => opened.versions.list().then(setVersions))
      } catch (e) {
        toast.error('Import fehlgeschlagen', { description: e instanceof Error ? e.message : String(e) })
      }
    })()
  }, [api, doc.id, doc.pendingImport, opened])

  /* Phone: Docs reflows without pages (pageless), like Word's mobile view. */
  useEffect(() => {
    if (api && mode === 'phone' && app === 'docs') api.run('view.mode', { value: 'web' })
  }, [api, mode, app])

  /* Test hooks (dev and e2e builds). */
  useEffect(() => {
    if (!api || !(import.meta.env.DEV || import.meta.env.MODE === 'e2e')) return
    const w = window as unknown as { __chukOffice?: Record<string, unknown> }
    ;(w.__chukOffice ??= {}).api = api
    w.__chukOffice.doc = opened?.doc
    w.__chukOffice.awareness = opened?.awareness
    w.__chukOffice.opened = opened
  }, [api, opened])

  const refreshVersions = useCallback(async () => {
    if (opened) setVersions(await opened.versions.list())
  }, [opened])

  /* Versions come from the server: load them when the history opens and after (re)connecting. */
  useEffect(() => {
    if (!opened || status !== 'synced') return
    if (pane === 'history' || versions.length === 0) void refreshVersions().catch(() => {})
  }, [opened, status, pane]) // eslint-disable-line react-hooks/exhaustive-deps

  const openPane = (p: Pane) => setPane(p)
  const togglePane = (p: Pane) => setPane((cur) => (cur === p ? null : p))

  /** Reason a command cannot run (tooltip), or null. */
  const reason = useCallback(
    (cmd: string): string | null => {
      const def = findCommand(app, cmd)
      if (!def) return 'Unbekannt'
      if (def.scope === 'editor' && api) {
        const r = api.unavailable(cmd)
        if (r) return r
      }
      if ((cmd === 'view.zoomIn' || cmd === 'view.zoomOut' || cmd === 'view.zoom100') && api?.unavailable('view.zoom')) return api.unavailable('view.zoom')
      return null
    },
    [app, api],
  )

  const enabled = useCallback(
    (cmd: string) => {
      if (reason(cmd)) return false
      if (!readOnly) return true
      const def = findCommand(app, cmd)
      if (!def) return false
      if (def.scope === 'shell') return !cmd.startsWith('ai.') && cmd !== 'file.saveCopy' ? true : cmd === 'ai.summarize'
      if (cmd.startsWith('view.') || cmd.startsWith('review.prev') || cmd.startsWith('review.next') || cmd === 'review.wordCount') return true
      if (cmd === 'edit.find' || cmd === 'edit.findNext' || cmd === 'clipboard.copy' || cmd === 'slide.select' || cmd === 'sheet.select' || cmd === 'show.fromStart' || cmd === 'show.fromCurrent') return true
      if (cmd === 'insert.comment') return canComment
      return false
    },
    [readOnly, app, canComment, reason],
  )

  const zoom = Number(state.zoom ?? 100)

  const cycleComment = useCallback(
    (dir: 1 | -1) => {
      const list = api?.comments.list().filter((t) => !t.resolved) ?? []
      if (list.length === 0) return void toast('Keine offenen Kommentare')
      const el = document.querySelector('[data-pane="comments"] [data-thread][aria-current="true"]')
      const cur = list.findIndex((t) => t.id === el?.getAttribute('data-thread'))
      const next = list[(cur + dir + list.length) % list.length]
      openPane('comments')
      api?.comments.focus?.(next.id)
      setActiveThread(next.id)
    },
    [api],
  )
  const [activeThread, setActiveThread] = useState<string | null>(null)

  const exec = useCallback(
    (cmd: string, args?: unknown) => {
      const def = findCommand(app, cmd)
      if (!def) {
        toast.error(`Unbekannter Befehl: ${cmd}`)
        return
      }
      const why = reason(cmd)
      if (why) {
        toast(def.label, { description: why })
        return
      }
      if (!enabled(cmd)) return
      if (def.scope === 'shell') {
        switch (cmd) {
          case 'file.save':
            toast(status === 'synced' ? 'Alles gespeichert' : status === 'offline' ? 'Offline gespeichert' : 'Wird gespeichert …', {
              description: status === 'offline' ? 'Die Änderungen liegen verschlüsselt in diesem Browser und gehen raus, sobald wieder eine Verbindung besteht.' : 'Chuk Office speichert automatisch und verschlüsselt.',
            })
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
            if (!searchRef.current) api?.run('edit.find')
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
      // Editor commands the shell answers itself.
      if (cmd === 'review.wordCount') return setWordCount(true)
      if (cmd === 'review.translate') {
        openPane('ai')
        return setAiPrompt({ text: PROMPTS[cmd], nonce: Date.now() })
      }
      if (cmd === 'review.prevComment' || cmd === 'review.nextComment') return cycleComment(cmd === 'review.nextComment' ? 1 : -1)
      if (cmd === 'view.followUser') {
        const id = (args as { value?: number | null } | undefined)?.value ?? null
        api?.follow(id)
        return
      }
      if (!api) return
      try {
        api.run(cmd, args)
      } catch (e) {
        toast.error(def.label, { description: e instanceof Error ? e.message : String(e) })
        return
      }
      if (cmd === 'insert.comment') {
        openPane('comments')
        setComposing(true)
      }
    },
    [app, api, enabled, reason, zoom, doc.id, doc.title, doc.links, navigate, status, cycleComment],
  )

  /* Keyboard shortcuts (the editor handles its own keys first and calls preventDefault). */
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || backstage) return
      const def = commandForEvent(app, e)
      if (!def) return
      const target = e.target as HTMLElement | null
      const inEditor = !!target?.closest('[data-editor-root]')
      const inInput = !!target?.closest('input,textarea,select,[contenteditable=true]') && !inEditor
      if (inInput && !IN_INPUT.has(def.id)) return
      // Inside the editor, keys the editor did not take stay with the browser (typing, clipboard).
      if (inEditor && def.scope === 'editor' && !IN_INPUT.has(def.id)) return
      e.preventDefault()
      exec(def.id)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [app, exec, backstage])

  const ctx: RibbonCtx = { app, state, exec, enabled, reason }
  const status2 = api ? api.getStatus() : {}
  const Editor = EDITORS[app]
  const onReady = useCallback((a: AppEditorApi) => setApi(a), [])
  const onPreviewReady = useCallback(() => {}, [])
  const accent = `var(--accent-${app})`

  const follow = (p: Presence | null) => {
    setFollowing(p)
    api?.follow(p?.clientId ?? null)
    if (p) toast(`Du folgst ${p.name}`, { description: 'Die Ansicht springt mit, wenn sich die Person bewegt.' })
  }
  // Stop following when the person leaves.
  useEffect(() => {
    if (following && !people.some((p) => p.clientId === following.clientId)) {
      setFollowing(null)
      api?.follow(null)
    }
  }, [people, following, api])

  const composeAnchor = app === 'sheets' ? String(state.selection ?? 'A1') : app === 'slides' ? `Folie ${state.slide ?? 1}` : String(state.selectionText ?? '')

  const paneNode =
    pane === 'ai' ? (
      <Suspense fallback={<div className="h-full bg-background" aria-busy="true" />}>
        {opened && (
          <AiPane
            app={app}
            docId={doc.id}
            doc={opened.doc}
            api={readOnly ? null : api}
            settings={ai}
            models={AI_MODELS}
            onModelChange={(m) => updateAi({ model: m })}
            prompt={aiPrompt}
            onClose={() => setPane(null)}
          />
        )}
        {readOnly && <div className="p-6 text-[13px] text-muted-foreground">Die KI kann nur Dokumente bearbeiten, die du bearbeiten darfst.</div>}
      </Suspense>
    ) : pane === 'comments' && api ? (
      <CommentsPane
        api={api.comments}
        me={{ id: meId, name: user.name, color: user.color }}
        composing={composing}
        composeAnchor={composeAnchor}
        activeId={activeThread}
        onSelect={(id) => {
          setActiveThread(id)
          api.comments.focus?.(id)
        }}
        onCompose={() => {
          try {
            api.run('insert.comment')
            setComposing(true)
          } catch (e) {
            toast.error('Neuer Kommentar', { description: e instanceof Error ? e.message : String(e) })
          }
        }}
        onComposeDone={() => setComposing(false)}
        onError={(e) => toast.error('Kommentar', { description: e })}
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
        readOnly={!writer}
        onSelect={setSelectedVersion}
        onPreview={async (id) => {
          if (!id || !opened) return setPreview(null)
          setSelectedVersion(id)
          try {
            setPreview({ id, doc: await opened.versions.load(id) })
          } catch (e) {
            toast.error('Vorschau nicht möglich', { description: e instanceof Error && e.message === 'offline' ? 'Dafür braucht es eine Verbindung zum Server.' : String(e) })
          }
        }}
        onRestore={async (id) => {
          if (!opened) return
          try {
            await opened.versions.restore(id)
          } catch (e) {
            return toast.error('Wiederherstellen fehlgeschlagen', { description: String(e instanceof Error ? e.message : e) })
          }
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
          try {
            await opened.versions.create(label)
          } catch (e) {
            return toast.error('Version nicht gespeichert', { description: e instanceof Error && e.message === 'offline' ? 'Versionen brauchen eine Verbindung zum Server.' : String(e) })
          }
          lastVersionAt.current = Date.now()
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
    <div className="flex h-full min-h-0 flex-col bg-background" style={{ '--type': accent } as CSSProperties} data-page="editor" data-app={app} data-layout={mode} data-readonly={readOnly ? '' : undefined}>
      <div data-print-hide="">
        <TitleBar
          app={app}
          title={doc.title}
          status={status}
          fingerprint={fp}
          readOnly={!writer}
          people={people}
          following={following}
          pane={pane}
          canUndo={!readOnly && !!state.canUndo}
          canRedo={!readOnly && !!state.canRedo}
          onRename={async (v) => {
            await renameDoc(doc.id, v)
            if (opened && writer) {
              writeMeta(opened.doc, { title: v.trim() })
              void setTitleRecord(opened, v.trim())
            }
            toast.success('Umbenannt')
          }}
          onFollow={follow}
          onSearch={(query) => exec('edit.find', { query })}
          onExec={exec}
          onNewDoc={async (a: AppId) => {
            try {
              const d = await createDoc({ app: a })
              navigate(`/d/${d.id}`)
            } catch (e) {
              toast.error('Neues Dokument', { description: e instanceof Error ? e.message : String(e) })
            }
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

      {!writer && !preview && (
        <div className="flex h-9 shrink-0 items-center gap-2 border-b bg-muted px-4 text-[13px]" role="status" data-readonly-banner="" data-print-hide="">
          <Eye className="size-4" strokeWidth={1.75} />
          <span className="min-w-0 flex-1 truncate">Nur lesen: Du hast diesen Link zum Ansehen bekommen.</span>
        </div>
      )}
      {preview && (
        <div className="flex h-10 shrink-0 items-center gap-3 border-b bg-muted px-4 text-[13px]" role="status" data-preview-banner="" data-print-hide="">
          <Eye className="size-4" strokeWidth={1.75} />
          <span className="min-w-0 flex-1 truncate">
            Vorschau: Version vom {previewVersion ? new Date(previewVersion.createdAt).toLocaleString('de-DE', { dateStyle: 'short', timeStyle: 'short' }) : ''}
            {previewVersion?.label ? ` („${previewVersion.label}“)` : ''}, nur lesen
          </span>
          {writer && (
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
            {opened && phase === 'ready' ? (
              <Suspense fallback={<div className="flex-1 bg-canvas" aria-busy="true" />}>
                {preview ? (
                  <Editor key={preview.id} doc={preview.doc} awareness={opened.awareness} user={{ id: user.id, name: user.name, color: user.color }} readOnly mode="view" onReady={onPreviewReady} />
                ) : (
                  <Editor key="live" doc={opened.doc} awareness={opened.awareness} user={{ id: user.id, name: user.name, color: user.color }} readOnly={readOnly} mode={readOnly ? 'view' : 'edit'} onReady={onReady} />
                )}
              </Suspense>
            ) : phase === 'unavailable' ? (
              <div className="flex flex-1 flex-col items-center justify-center gap-2 bg-canvas p-6 text-center" data-phase="unavailable">
                <WifiOff className="size-6 text-muted-foreground" strokeWidth={1.5} />
                <p className="text-[13px] font-medium">Das Dokument ist noch nicht auf diesem Gerät</p>
                <p className="max-w-sm text-xs leading-5 text-muted-foreground">Es öffnet sich, sobald eine Verbindung zum Server besteht.</p>
              </div>
            ) : (
              <div className="flex-1 bg-canvas" aria-busy="true" data-phase={phase} />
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
            className={cn('gap-0 p-0 [&>button.absolute]:hidden', mode === 'phone' ? 'h-[85dvh] rounded-t-xl' : 'w-[380px] sm:max-w-[380px]')}
            data-pane-sheet=""
          >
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
        <StatusBar app={app} status={status2} sync={status} viewMode={String(state.viewMode ?? '')} zoom={zoom} zoomEnabled={!api?.unavailable('view.zoom')} onExec={exec} compact={mode === 'tablet'} />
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

      <Dialog open={wordCount} onOpenChange={setWordCount}>
        <DialogContent className="gap-4 rounded-xl p-6 shadow-sm sm:max-w-[360px]" data-dialog="word-count">
          <DialogHeader>
            <DialogTitle className="text-base font-semibold">Wörter zählen</DialogTitle>
            <DialogDescription className="sr-only">Statistik des Dokuments</DialogDescription>
          </DialogHeader>
          <dl className="grid grid-cols-[1fr_auto] gap-x-6 gap-y-2 text-[13px]">
            {[
              ['Seiten', status2.pages],
              ['Wörter', status2.words],
              ['Zeichen (ohne Leerzeichen)', status2.characters],
              ['Zeichen (mit Leerzeichen)', status2.charactersWithSpaces],
            ]
              .filter(([, v]) => v !== undefined)
              .map(([k, v]) => (
                <div key={String(k)} className="contents">
                  <dt className="text-muted-foreground">{k}</dt>
                  <dd className="text-right tabular-nums">{Number(v).toLocaleString('de-DE')}</dd>
                </div>
              ))}
          </dl>
        </DialogContent>
      </Dialog>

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
      <ShareDialog
        docId={doc.id}
        open={shareOpen}
        onOpenChange={setShareOpen}
        onRevokeAll={
          opened && writer && typeof (opened.raw as { rotate?: unknown }).rotate === 'function'
            ? async () => {
                rotating.current = true
                const r = await (opened.raw as unknown as { rotate(): Promise<{ keys: DocEntry['keys'] }> }).rotate()
                // New keys: the editor opens again with them (EditorShell is keyed by the doc key).
                await patchDoc(doc.id, { keys: toStoredKeys(r.keys), links: [] })
              }
            : undefined
        }
      />
    </div>
  )
}

/** Current index entry (outside React). */
function indexDoc(id: string): DocEntry | undefined {
  return indexStore.get().docs.find((d) => d.id === id)
}
