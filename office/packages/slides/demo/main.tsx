import '@fontsource-variable/geist'
import './demo.css'

import { Download, FileUp, Presentation } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Awareness, applyAwarenessUpdate, encodeAwarenessUpdate } from 'y-protocols/awareness'
import * as Y from 'yjs'

import { SlidesEditor } from '../src/editor/SlidesEditor'
import { SlidesModel } from '../src/model/deck'
import type { BlobStore, EditorApi, OfficeUser } from '../src/types'
import { seedRoadmap } from './sample'
import { Toolbar } from './Toolbar'
import { Toolbar2 } from './Toolbar2'

/*
 * Demo: two editors on two Y.Docs that exchange every update and every
 * awareness change, like two users on the sync server.
 *   ?seed=empty      start with an empty deck (one title slide)
 *   ?single=1        one editor only (Anna), full width
 */

const params = new URLSearchParams(location.search)
const docA = new Y.Doc()
const docB = new Y.Doc()
docA.on('update', (u: Uint8Array, origin: unknown) => origin !== 'remote' && Y.applyUpdate(docB, u, 'remote'))
docB.on('update', (u: Uint8Array, origin: unknown) => origin !== 'remote' && Y.applyUpdate(docA, u, 'remote'))
const awA = new Awareness(docA)
const awB = new Awareness(docB)
awA.on('update', ({ added, updated, removed }: { added: number[]; updated: number[]; removed: number[] }, origin: unknown) => {
  if (origin !== 'remote') applyAwarenessUpdate(awB, encodeAwarenessUpdate(awA, [...added, ...updated, ...removed]), 'remote')
})
awB.on('update', ({ added, updated, removed }: { added: number[]; updated: number[]; removed: number[] }, origin: unknown) => {
  if (origin !== 'remote') applyAwarenessUpdate(awA, encodeAwarenessUpdate(awB, [...added, ...updated, ...removed]), 'remote')
})

const modelA = new SlidesModel(docA)
if (params.get('seed') === 'empty') modelA.init()
else seedRoadmap(modelA)

/* ?blobs=1: an in-memory stand-in for the encrypted blob store of @office/sync (shared by both editors, like the server). */
const blobBytes = new Map<string, { bytes: Uint8Array; mime: string }>()
const blobUrls = new Map<string, string>()
const blobs: BlobStore | undefined =
  params.get('blobs') === '1'
    ? {
        async put(data, mime) {
          const bytes = data instanceof Blob ? new Uint8Array(await data.arrayBuffer()) : data instanceof ArrayBuffer ? new Uint8Array(data) : data
          const ref = `office-blob:1:demo${blobBytes.size + 1}`
          blobBytes.set(ref, { bytes, mime })
          return ref
        },
        async url(ref) {
          const have = blobUrls.get(ref)
          if (have) return have
          const b = blobBytes.get(ref)
          if (!b) throw new Error('unbekannter Blob')
          const u = URL.createObjectURL(new Blob([b.bytes as BlobPart], { type: b.mime }))
          blobUrls.set(ref, u)
          return u
        },
        async get(ref) {
          const b = blobBytes.get(ref)
          if (!b) throw new Error('unbekannter Blob')
          return b.bytes
        },
      }
    : undefined

const anna: OfficeUser = { id: 'anna', name: 'Anna Berg', color: '#0d9488' }
const jonas: OfficeUser = { id: 'jonas', name: 'Jonas Keller', color: '#7c3aed' }

declare global {
  interface Window {
    __slides: { a?: EditorApi; b?: EditorApi; docA: Y.Doc; docB: Y.Doc; blobs?: BlobStore }
  }
}
window.__slides = { docA, docB, blobs }

function download(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = name
  a.click()
  setTimeout(() => URL.revokeObjectURL(url), 2000)
}

function Pane({ user, doc, aw, slot }: { user: OfficeUser; doc: Y.Doc; aw: Awareness; slot: 'a' | 'b' }) {
  const [api, setApi] = useState<EditorApi>()
  const [status, setStatus] = useState('')
  useEffect(() => api?.subscribe(() => setStatus(String(api.getStatus().text))), [api])
  return (
    <section className="demo-pane" data-testid={`pane-${slot}`}>
      <div className="demo-user">
        <span className="demo-avatar" style={{ background: user.color }}>
          {user.name
            .split(' ')
            .map((x) => x[0])
            .join('')}
        </span>
        <b>{user.name}</b>
        <span>{status}</span>
      </div>
      <Toolbar api={api} />
      <Toolbar2 api={api} />
      <div className="demo-editor">
        <SlidesEditor
          doc={doc}
          awareness={aw}
          user={user}
          blobs={blobs}
          onReady={(x) => {
            window.__slides[slot] = x
            setApi(x)
            setStatus(String(x.getStatus().text))
          }}
        />
      </div>
    </section>
  )
}

function App() {
  const fileRef = useRef<HTMLInputElement>(null)
  const [toast, setToast] = useState('')
  const single = params.get('single') === '1'
  const flash = (t: string) => {
    setToast(t)
    setTimeout(() => setToast(''), 2500)
  }
  const exp = async (format: string, name: string) => {
    const api = window.__slides.a
    if (!api) return
    try {
      download(await api.exportFile(format), name)
      flash(`${name} exportiert`)
    } catch (e) {
      flash(`Export fehlgeschlagen: ${(e as Error).message}`)
    }
  }
  return (
    <div className="demo">
      <header className="demo-bar">
        <span className="demo-tile">
          <Presentation size={16} />
        </span>
        <span className="demo-title">
          Roadmap 2027<span className="demo-ext">.pptx</span>
        </span>
        <span className="demo-spacer" />
        <button type="button" className="demo-btn" data-testid="import" onClick={() => fileRef.current?.click()}>
          <FileUp size={16} /> pptx importieren
        </button>
        <button type="button" className="demo-btn" data-testid="export-pptx" onClick={() => exp('pptx', 'Roadmap 2027.pptx')}>
          <Download size={16} /> pptx
        </button>
        <button type="button" className="demo-btn" data-testid="export-pdf" onClick={() => exp('pdf', 'Roadmap 2027.pdf')}>
          <Download size={16} /> PDF
        </button>
        <button type="button" className="demo-btn" data-testid="export-png" onClick={() => exp('png', 'Folie.png')}>
          <Download size={16} /> PNG
        </button>
        <button type="button" className="demo-btn is-primary" data-testid="present-main" onClick={() => window.__slides.a?.run('present.start', { from: 0 })}>
          <Presentation size={16} /> Präsentieren
        </button>
        <input
          ref={fileRef}
          type="file"
          hidden
          accept=".pptx"
          data-testid="import-input"
          onChange={async (e) => {
            const f = e.target.files?.[0]
            e.target.value = ''
            if (!f || !window.__slides.a) return
            try {
              await window.__slides.a.importFile(await f.arrayBuffer(), 'pptx')
              flash(`${f.name} importiert`)
            } catch (err) {
              flash(`Import fehlgeschlagen: ${(err as Error).message}`)
            }
          }}
        />
      </header>
      <div className="demo-panes">
        <Pane user={anna} doc={docA} aw={awA} slot="a" />
        {!single && <Pane user={jonas} doc={docB} aw={awB} slot="b" />}
      </div>
      {toast && <div className="demo-toast">{toast}</div>}
    </div>
  )
}

createRoot(document.getElementById('root')!).render(<App />)
