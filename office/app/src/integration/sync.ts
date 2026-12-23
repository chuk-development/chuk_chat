/*
 * Adapter for @office/sync. PLACEHOLDER: an in-memory Y.Doc per document,
 * a simulated status, in-memory versions and demo collaborators in awareness.
 * Integration: forward createDocument/openDocument to '@office/sync'
 * (signature in ARCHITECTURE.md) and delete the demo parts.
 */
import * as Y from 'yjs'
import { Awareness, applyAwarenessUpdate, encodeAwarenessUpdate } from 'y-protocols/awareness'

import { generateDocKeys, randomId, type StoredKeys } from './crypto'
import type { OfficeUser, OpenedDocument, SyncStatus, VersionInfo } from './types'

/** True while this adapter is the placeholder. The UI shows a small hint then. */
export const PLACEHOLDER = true

export const SERVER_URL: string = (import.meta.env?.VITE_OFFICE_SERVER as string | undefined) ?? 'ws://localhost:8787'

export async function createDocument(): Promise<{ docId: string; keys: StoredKeys }> {
  return { docId: randomId(8), keys: await generateDocKeys() }
}

interface Held {
  doc: Y.Doc
  versions: VersionInfo[]
  snapshots: Map<string, Uint8Array>
}

const held = new Map<string, Held>()

export interface DemoPeer extends OfficeUser {
  ai?: boolean
}

export interface OpenOptions {
  docId: string
  keys: StoredKeys
  user: OfficeUser
  offline?: boolean
  /** Placeholder only: versions to show for a new in-memory doc. */
  seedVersions?: VersionInfo[]
  /** Placeholder only: other people "in" the document. */
  demoPeers?: DemoPeer[]
}

export async function openDocument(opts: OpenOptions): Promise<OpenedDocument> {
  let h = held.get(opts.docId)
  if (!h) {
    const doc = new Y.Doc()
    h = { doc, versions: [...(opts.seedVersions ?? [])], snapshots: new Map() }
    for (const v of h.versions) h.snapshots.set(v.id, Y.encodeStateAsUpdate(doc))
    held.set(opts.docId, h)
  }
  const { doc } = h
  const awareness = new Awareness(doc)
  awareness.setLocalStateField('user', opts.user)

  // Demo peers: each has its own awareness, mirrored into ours.
  const peers = (opts.demoPeers ?? []).map((p) => {
    const pdoc = new Y.Doc()
    const pa = new Awareness(pdoc)
    pa.setLocalStateField('user', p)
    const forward = () => applyAwarenessUpdate(awareness, encodeAwarenessUpdate(pa, [pa.clientID]), 'demo')
    pa.on('update', forward)
    forward()
    return { pdoc, pa }
  })

  let status: SyncStatus = 'connecting'
  const listeners = new Set<(s: SyncStatus) => void>()
  const setStatus = (s: SyncStatus) => {
    if (s === status) return
    status = s
    listeners.forEach((l) => l(s))
  }
  const connectTimer = setTimeout(() => setStatus(navigator.onLine === false ? 'offline' : 'synced'), 350)
  let saveTimer: ReturnType<typeof setTimeout> | undefined
  const onUpdate = (_u: Uint8Array, origin: unknown) => {
    if (origin === 'remote') return
    if (status === 'offline') return
    setStatus('online')
    clearTimeout(saveTimer)
    saveTimer = setTimeout(() => setStatus('synced'), 700)
  }
  doc.on('update', onUpdate)
  const onOffline = () => setStatus('offline')
  const onOnline = () => setStatus('synced')
  window.addEventListener('offline', onOffline)
  window.addEventListener('online', onOnline)

  const H = h
  return {
    doc,
    awareness,
    status: () => status,
    onStatus(cb) {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    versions: {
      async list() {
        return [...H.versions].sort((a, b) => b.createdAt - a.createdAt)
      },
      async create(label?: string) {
        const v: VersionInfo = {
          id: randomId(6),
          createdAt: Date.now(),
          label,
          author: { id: opts.user.id, name: opts.user.name },
          summary: label ? 'Benannte Version' : 'Manuell gespeichert',
        }
        H.versions.push(v)
        H.snapshots.set(v.id, Y.encodeStateAsUpdate(doc))
      },
      async restore(id: string) {
        const src = H.versions.find((v) => v.id === id)
        if (!src) throw new Error(`unknown version ${id}`)
        const v: VersionInfo = {
          id: randomId(6),
          createdAt: Date.now(),
          author: { id: opts.user.id, name: opts.user.name },
          summary: `Wiederhergestellt: Version vom ${new Date(src.createdAt).toLocaleString('de-DE', { dateStyle: 'short', timeStyle: 'short' })}`,
        }
        H.versions.push(v)
        H.snapshots.set(v.id, H.snapshots.get(id) ?? Y.encodeStateAsUpdate(doc))
      },
      async load(id: string) {
        const snap = H.snapshots.get(id)
        if (!snap) throw new Error(`unknown version ${id}`)
        const d = new Y.Doc()
        Y.applyUpdate(d, snap)
        return d
      },
    },
    destroy() {
      clearTimeout(connectTimer)
      clearTimeout(saveTimer)
      doc.off('update', onUpdate)
      window.removeEventListener('offline', onOffline)
      window.removeEventListener('online', onOnline)
      for (const p of peers) {
        p.pa.destroy()
        p.pdoc.destroy()
      }
      awareness.destroy()
    },
  }
}

/** Placeholder: rename a version (the real API gets this with labels on create). */
export function renameVersion(docId: string, id: string, label: string) {
  const v = held.get(docId)?.versions.find((x) => x.id === id)
  if (v) v.label = label
}

/**
 * Name an existing version. Not in the ARCHITECTURE.md contract yet
 * (only create(label)); proposed as versions.rename(id, label).
 */
export async function nameVersion(opened: OpenedDocument, docId: string, id: string, label: string): Promise<void> {
  const v = opened.versions as OpenedDocument['versions'] & { rename?: (id: string, label: string) => Promise<void> }
  if (v.rename) return v.rename(id, label)
  renameVersion(docId, id, label)
}
