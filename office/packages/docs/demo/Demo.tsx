import { useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react'
import * as Y from 'yjs'
import JSZip from 'jszip'
import { Awareness, applyAwarenessUpdate, encodeAwarenessUpdate } from 'y-protocols/awareness'
import {
  AlignCenter,
  AlignLeft,
  AlignRight,
  Bold,
  Columns3,
  Download,
  FileUp,
  Italic,
  List,
  ListChecks,
  ListOrdered,
  MessageSquarePlus,
  Minus,
  Plus,
  Redo2,
  Rows3,
  Search,
  Sparkles,
  Strikethrough,
  Table,
  Underline,
  Undo2,
} from 'lucide-react'
import { DocsEditor, type EditorApi, type OfficeUser } from '../src'
import { OFFER_MD, longMarkdown } from './seed'

const REMOTE = Symbol('remote')

export const ANNA: OfficeUser = { id: 'anna', name: 'Anna Berg', color: '#0d9488' }
export const JONAS: OfficeUser = { id: 'jonas', name: 'Jonas Keller', color: '#2563eb' }

/** Two Y.Docs and two awareness instances, linked in memory (stands in for the sync server). */
function createPair() {
  const docA = new Y.Doc()
  const docB = new Y.Doc()
  const link = (from: Y.Doc, to: Y.Doc) =>
    from.on('update', (u: Uint8Array, origin: unknown) => {
      if (origin !== REMOTE) Y.applyUpdate(to, u, REMOTE)
    })
  link(docA, docB)
  link(docB, docA)
  const awA = new Awareness(docA)
  const awB = new Awareness(docB)
  const linkAw = (from: Awareness, to: Awareness) =>
    from.on('update', ({ added, updated, removed }: { added: number[]; updated: number[]; removed: number[] }, origin: unknown) => {
      if (origin === REMOTE) return
      applyAwarenessUpdate(to, encodeAwarenessUpdate(from, [...added, ...updated, ...removed]), REMOTE)
    })
  linkAw(awA, awB)
  linkAw(awB, awA)
  return { docA, docB, awA, awB }
}

/** In-memory stand-in for the encrypted blob store of @office/sync (same shape). */
function createMemoryBlobs() {
  const store = new Map<string, { bytes: Uint8Array; mime: string }>()
  const urls = new Map<string, string>()
  let n = 0
  return {
    store,
    async put(bytes: Uint8Array, mime: string) {
      const ref = `office-blob:1:demo-${++n}`
      store.set(ref, { bytes: new Uint8Array(bytes), mime })
      return ref
    },
    async get(ref: string) {
      const b = store.get(ref)
      if (!b) throw new Error('Blob fehlt')
      return b.bytes
    },
    async url(ref: string) {
      const b = store.get(ref)
      if (!b) throw new Error('Blob fehlt')
      let u = urls.get(ref)
      if (!u) urls.set(ref, (u = URL.createObjectURL(new Blob([b.bytes as BlobPart], { type: b.mime }))))
      return u
    },
  }
}

const DEMO_DOCS = [
  { id: 'd1', title: 'Projektplan 2027', app: 'docs' as const, url: '#doc-d1' },
  { id: 'd2', title: 'Budget Website', app: 'sheets' as const, url: '#doc-d2' },
  { id: 'd3', title: 'Kick-off Präsentation', app: 'slides' as const, url: '#doc-d3' },
]
const searchDocuments = async (q: string) => DEMO_DOCS.filter((d) => d.title.toLowerCase().includes(q.toLowerCase()))

declare global {
  interface Window {
    __docs: { a?: EditorApi; b?: EditorApi; docA: Y.Doc; docB: Y.Doc; ready: boolean; seeded: boolean; blobs?: ReturnType<typeof createMemoryBlobs>; snapshot: () => Uint8Array; zipNames: (b: ArrayBuffer) => Promise<string[]> }
  }
}

function download(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob)
  const el = document.createElement('a')
  el.href = url
  el.download = name
  document.body.appendChild(el)
  el.click()
  el.remove()
  setTimeout(() => URL.revokeObjectURL(url), 2000)
}

function useApiState(api: EditorApi | undefined) {
  const cache = useRef<{ s: Record<string, unknown>; st: Record<string, string | number> } | null>(null)
  const sub = useMemo(
    () => (l: () => void) => {
      if (!api) return () => {}
      return api.subscribe(() => {
        cache.current = null
        l()
      })
    },
    [api],
  )
  return useSyncExternalStore(sub, () => {
    if (!api) return null
    if (!cache.current) cache.current = { s: api.getState(), st: api.getStatus() }
    return cache.current
  })
}

function Btn({ title, onClick, active, children, testId }: { title: string; onClick: () => void; active?: boolean; children: React.ReactNode; testId?: string }) {
  return (
    <button type="button" className={`tb-btn${active ? ' on' : ''}`} title={title} aria-label={title} data-testid={testId} onMouseDown={(e) => e.preventDefault()} onClick={onClick}>
      {children}
    </button>
  )
}

function Toolbar({ api, label }: { api: EditorApi | undefined; label: string }) {
  const st = useApiState(api)
  const fileRef = useRef<HTMLInputElement>(null)
  const [fmt, setFmt] = useState('docx')
  const [query, setQuery] = useState('')
  const s = st?.s ?? {}
  const run = (c: string, a?: unknown) => {
    try {
      api?.run(c, a)
    } catch (e) {
      alert((e as Error).message)
    }
  }
  const I = { size: 16, strokeWidth: 1.75 }
  return (
    <div className="tb" data-testid={`toolbar-${label}`}>
      <Btn title="Rückgängig" onClick={() => run('undo')} testId="undo">
        <Undo2 {...I} />
      </Btn>
      <Btn title="Wiederholen" onClick={() => run('redo')}>
        <Redo2 {...I} />
      </Btn>
      <span className="tb-sep" />
      <select className="tb-select" value={String(s.style ?? 'standard')} onChange={(e) => run('setStyle', { style: e.target.value })} aria-label="Formatvorlage">
        <option value="standard">Standard</option>
        <option value="title">Titel</option>
        <option value="heading1">Überschrift 1</option>
        <option value="heading2">Überschrift 2</option>
        <option value="heading3">Überschrift 3</option>
        <option value="quote">Zitat</option>
        <option value="code">Code</option>
      </select>
      <Btn title="Fett" onClick={() => run('bold')} active={!!s.bold}>
        <Bold {...I} />
      </Btn>
      <Btn title="Kursiv" onClick={() => run('italic')} active={!!s.italic}>
        <Italic {...I} />
      </Btn>
      <Btn title="Unterstrichen" onClick={() => run('underline')} active={!!s.underline}>
        <Underline {...I} />
      </Btn>
      <Btn title="Durchgestrichen" onClick={() => run('strike')} active={!!s.strike}>
        <Strikethrough {...I} />
      </Btn>
      <span className="tb-sep" />
      <Btn title="Aufzählung" onClick={() => run('bulletList')} active={s.list === 'bullet'}>
        <List {...I} />
      </Btn>
      <Btn title="Nummerierung" onClick={() => run('orderedList')} active={s.list === 'ordered'}>
        <ListOrdered {...I} />
      </Btn>
      <Btn title="Aufgabenliste" onClick={() => run('taskList')} active={s.list === 'task'}>
        <ListChecks {...I} />
      </Btn>
      <Btn title="Links" onClick={() => run('align', { value: 'left' })} active={s.align === 'left'}>
        <AlignLeft {...I} />
      </Btn>
      <Btn title="Zentriert" onClick={() => run('align', { value: 'center' })} active={s.align === 'center'}>
        <AlignCenter {...I} />
      </Btn>
      <Btn title="Rechts" onClick={() => run('align', { value: 'right' })} active={s.align === 'right'}>
        <AlignRight {...I} />
      </Btn>
      <span className="tb-sep" />
      <Btn title="Tabelle einfügen" onClick={() => run('table', { rows: 3, cols: 3 })} testId="insert-table">
        <Table {...I} />
      </Btn>
      <Btn title="Zeile darunter" onClick={() => run('addRowAfter')} testId="add-row">
        <Rows3 {...I} />
      </Btn>
      <Btn title="Spalte rechts" onClick={() => run('addColumnAfter')} testId="add-col">
        <Columns3 {...I} />
      </Btn>
      <Btn title="Kommentar" onClick={() => run('addComment')} testId="add-comment">
        <MessageSquarePlus {...I} />
      </Btn>
      <button type="button" className={`tb-text${s.mode === 'suggest' ? ' on' : ''}`} data-testid="suggest-toggle" onMouseDown={(e) => e.preventDefault()} onClick={() => run('setMode', { mode: s.mode === 'suggest' ? 'edit' : 'suggest' })}>
        <Sparkles size={14} strokeWidth={1.75} />
        {s.mode === 'suggest' ? 'Vorschlagen' : 'Bearbeiten'}
      </button>
      <button type="button" className="tb-text" data-testid="accept-all" onClick={() => run('acceptAll')}>
        Alle annehmen
      </button>
      <button type="button" className="tb-text" data-testid="reject-all" onClick={() => run('rejectAll')}>
        Alle ablehnen
      </button>
      <span className="tb-sep" />
      <span className="tb-find">
        <Search size={14} strokeWidth={1.75} />
        <input
          value={query}
          placeholder="Suchen"
          onChange={(e) => {
            setQuery(e.target.value)
            run('find', { query: e.target.value })
          }}
          onKeyDown={(e) => e.key === 'Enter' && run('findNext')}
        />
        <span className="tb-count">{(s.find as { count?: number })?.count ? `${(s.find as { index: number }).index + 1}/${(s.find as { count: number }).count}` : ''}</span>
      </span>
      <span className="tb-sep" />
      <Btn title="Verkleinern" onClick={() => run('zoomOut')}>
        <Minus {...I} />
      </Btn>
      <span className="tb-count" style={{ width: 40, textAlign: 'center' }}>
        {String(s.zoom ?? 100)} %
      </span>
      <Btn title="Vergrößern" onClick={() => run('zoomIn')}>
        <Plus {...I} />
      </Btn>
      <button type="button" className={`tb-text${s.pageless ? ' on' : ''}`} onClick={() => run('togglePageless')} data-testid="pageless">
        Seitenlos
      </button>
      <span className="tb-sep" />
      <input
        ref={fileRef}
        type="file"
        accept=".docx,.odt,.md,.markdown,.html,.htm,.txt"
        style={{ display: 'none' }}
        data-testid={`import-${label}`}
        onChange={async (e) => {
          const f = e.target.files?.[0]
          if (!f || !api) return
          const ext = f.name.split('.').pop() ?? 'txt'
          try {
            await api.importFile(await f.arrayBuffer(), ext)
            document.body.dataset.imported = String(Date.now())
          } catch (err) {
            alert('Import fehlgeschlagen: ' + (err as Error).message)
          }
          e.target.value = ''
        }}
      />
      <Btn title="Importieren" onClick={() => fileRef.current?.click()}>
        <FileUp {...I} />
      </Btn>
      <select className="tb-select" value={fmt} onChange={(e) => setFmt(e.target.value)} aria-label="Exportformat" data-testid={`export-format-${label}`}>
        {['docx', 'odt', 'pdf', 'md', 'html', 'txt', 'typ'].map((f) => (
          <option key={f} value={f}>
            {f}
          </option>
        ))}
      </select>
      <Btn
        title="Exportieren"
        testId={`export-${label}`}
        onClick={async () => {
          if (!api) return
          try {
            const blob = await api.exportFile(fmt)
            download(blob, `Dokument.${fmt}`)
          } catch (err) {
            alert('Export fehlgeschlagen: ' + (err as Error).message)
          }
        }}
      >
        <Download {...I} />
      </Btn>
    </div>
  )
}

function StatusBar({ api }: { api: EditorApi | undefined }) {
  const st = useApiState(api)
  if (!st) return <div className="sb" />
  return (
    <div className="sb" data-testid="status">
      <span>{String(st.st.pageLabel)}</span>
      <span>{String(st.st.wordLabel)}</span>
      <span>{String(st.st.language)}</span>
      <span style={{ marginLeft: 'auto' }}>{st.s.mode === 'suggest' ? 'Vorschlagsmodus' : st.s.mode === 'view' ? 'Lesemodus' : st.s.mode === 'comment' ? 'Kommentarmodus' : 'Bearbeitungsmodus'}</span>
    </div>
  )
}

async function seed(api: EditorApi) {
  await api.importFile(new TextEncoder().encode(OFFER_MD).buffer as ArrayBuffer, 'md')
  // Subtitle: small and muted like the mockup.
  api.run('selectText', { text: 'Für Muster GmbH · Stand 22.12.2026 · Version 3' })
  api.run('fontSize', { size: '10pt' })
  api.run('textColor', { color: '#71717a' })
  // Anna's comment on the prices paragraph.
  api.run('selectText', { text: 'Alle Preise verstehen sich netto' })
  api.run('addComment', { text: 'Rabatt prüfen?' })
  api.run('setActiveComment', { id: null })
  // An AI suggestion, like in the mockup.
  const view = api.ai.readView()
  const id = /\[(b\w+)\] Alle Preise/.exec(view)?.[1]
  if (id) {
    await api.ai.execute('doc_replace_block', {
      id,
      markdown: 'Alle Preise verstehen sich netto zuzüglich Umsatzsteuer. Wir rechnen pauschal ab: 50 % bei Auftrag, 50 % nach Abnahme.',
    })
  }
  api.run('selectText', { text: 'Ziel ist' })
}

/** Performance tests: like an app shell, read the state once per change, draw nothing heavy. */
function ShellStandIn({ api }: { api: EditorApi | undefined }) {
  const st = useApiState(api)
  return <div className="tb" data-testid="toolbar-bare">{String(st?.s.style ?? '')}</div>
}

/** Without the hidden second editor (performance tests): a stand-in api so the demo starts. */
function SoloB({ onReady }: { onReady: (a: EditorApi) => void }) {
  useEffect(() => onReady({ run() {}, getState: () => ({}), subscribe: () => () => {}, importFile: async () => {}, exportFile: async () => new Blob(), ai: { app: 'docs', tools: [], readView: () => '', execute: async () => ({ ok: false, result: '' }) }, getStatus: () => ({}) }), [onReady])
  return null
}

export function Demo() {
  const params = new URLSearchParams(location.search)
  const layout = params.get('layout') ?? 'split'
  const seedMode = params.get('seed') ?? 'offer'
  const pair = useMemo(() => createPair(), [])
  const blobs = useMemo(() => (params.get('blobs') ? createMemoryBlobs() : undefined), [])
  const [apiA, setApiA] = useState<EditorApi>()
  const [apiB, setApiB] = useState<EditorApi>()
  const seeded = useRef(false)

  useEffect(() => {
    window.__docs = {
      a: apiA,
      b: apiB,
      docA: pair.docA,
      docB: pair.docB,
      ready: !!(apiA && apiB),
      seeded: window.__docs?.seeded ?? false,
      blobs,
      // Test helpers: a version of the shared doc, and the file names in a zip (docx).
      snapshot: () => Y.encodeStateAsUpdate(pair.docA),
      zipNames: async (b) => Object.keys((await JSZip.loadAsync(b)).files),
    }
  }, [apiA, apiB, pair, blobs])

  useEffect(() => {
    if (!apiA || !apiB || seeded.current) return
    seeded.current = true
    const zoom = layout === 'split' ? Number(params.get('zoom') ?? 60) : Number(params.get('zoom') ?? 100)
    apiA.run('zoom', { value: zoom })
    apiB.run('zoom', { value: zoom })
    const done = () => {
      window.__docs.seeded = true
      document.body.dataset.seeded = 'true'
    }
    const perf = Number(params.get('perf') ?? 0)
    if (perf > 0) void apiA.importFile(new TextEncoder().encode(longMarkdown(perf)).buffer as ArrayBuffer, 'md').then(done)
    else if (seedMode === 'offer') void seed(apiA).then(done)
    else done()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [apiA, apiB])

  if (layout === 'single') {
    return (
      <div className="demo single">
        <div className="pane" data-testid="pane-a">
          {params.get('bare') ? <ShellStandIn api={apiA} /> : <Toolbar api={apiA} label="a" />}
          <div className="editor-host">
            <DocsEditor doc={pair.docA} awareness={pair.awA} user={ANNA} onReady={setApiA} blobs={blobs} searchDocuments={searchDocuments} />
          </div>
          <StatusBar api={apiA} />
        </div>
        {params.get('solo') ? (
          <SoloB onReady={setApiB} />
        ) : (
          <div style={{ display: 'none' }}>
            <DocsEditor doc={pair.docB} awareness={pair.awB} user={JONAS} onReady={setApiB} blobs={blobs} searchDocuments={searchDocuments} mode={(params.get('modeB') as 'edit') ?? undefined} />
          </div>
        )}
      </div>
    )
  }
  return (
    <div className="demo split">
      <div className="pane" data-testid="pane-a">
        <div className="who">
          <span className="dot" style={{ background: ANNA.color }} />
          {ANNA.name}
        </div>
        <Toolbar api={apiA} label="a" />
        <div className="editor-host">
          <DocsEditor doc={pair.docA} awareness={pair.awA} user={ANNA} onReady={setApiA} blobs={blobs} searchDocuments={searchDocuments} />
        </div>
        <StatusBar api={apiA} />
      </div>
      <div className="pane" data-testid="pane-b">
        <div className="who">
          <span className="dot" style={{ background: JONAS.color }} />
          {JONAS.name}
        </div>
        <Toolbar api={apiB} label="b" />
        <div className="editor-host">
          <DocsEditor doc={pair.docB} awareness={pair.awB} user={JONAS} onReady={setApiB} blobs={blobs} searchDocuments={searchDocuments} mode={(params.get('modeB') as 'edit') ?? undefined} />
        </div>
        <StatusBar api={apiB} />
      </div>
    </div>
  )
}
