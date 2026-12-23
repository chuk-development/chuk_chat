/*
 * What the bridge does in the page for the newer host messages
 * (office/app/README.md, "Bridge protocol"; docs/OFFICE.md):
 *
 *  - setConfig: keeps the host settings in `hostConfig` and hands the whole
 *    merged config to `window.__officeConfig.apply(config)`, the registry
 *    that src/integration/config.ts installs (sync URL -> setSyncConfig,
 *    which moves open documents; module base URL -> ./modules.ts). Without a
 *    registry (bridge tests, a page without the sync side) it sets
 *    window.__chukOfficeServer and the module base itself. A registry that
 *    comes later finds the last config in `window.__chukOfficeHostConfig`.
 *  - setChrome: keeps it in `hostChrome` and as data attributes on <html>
 *    (data-host-title-bar, data-host-back), so page components and CSS can
 *    leave out their duplicate title row or back chip.
 *  - importFile: puts the parts together, creates the document (the same
 *    path as "Hochladen" on the start page) and opens it.
 *  - documentKeys: one event per known document (and again when its title or
 *    keys change), so the host keeps its sealed index.
 *  - saveFile: a download of a blob or data URL (exports) goes to the host
 *    instead of the WebView, which has no download UI.
 *
 * Nothing here logs content, keys or links.
 */
import { createStore, type Store } from '@/lib/store'

import type { Bridge } from './bridge'
import { MAX_IMPORT_BYTES, type BridgeCommands, type HostConfig } from './protocol'
import { setModuleBase } from './modules'

/** The page's view of the document index (injected for tests). */
export interface HostDocs {
  loadIndex(): Promise<void>
  subscribe(listener: () => void): () => void
  docs(): { id: string; app: 'docs' | 'sheets' | 'slides'; title: string; keys: { docKey: string; signKey?: string; verifyKey: string } }[]
  /** Creates a document from a file. Throws when the format is not supported. */
  importFile(name: string, data: ArrayBuffer): Promise<{ id: string }>
}

export interface HostOptions {
  win?: Window
  docs?: () => Promise<HostDocs>
  navigate?: (path: string) => void | Promise<unknown>
  /** Bytes per saveFile part before base64 (default 512 KB). */
  partBytes?: number
}

export const hostConfig: Store<HostConfig> = createStore<HostConfig>({})
export interface HostChrome {
  hostTitleBar: boolean
  hostBack: boolean
}
export const hostChrome: Store<HostChrome> = createStore<HostChrome>({ hostTitleBar: false, hostBack: false })

interface ConfigWindow {
  __chukOfficeServer?: string
  __chukOfficeHostConfig?: HostConfig
  __officeConfig?: { apply?: (config: HostConfig) => unknown }
}

export function bytesToBase64(bytes: Uint8Array): string {
  let s = ''
  const step = 0x8000
  for (let i = 0; i < bytes.length; i += step) s += String.fromCharCode(...bytes.subarray(i, i + step))
  return btoa(s)
}

export function base64ToBytes(b64: string): Uint8Array {
  const bin = atob(b64)
  const out = new Uint8Array(bin.length)
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i)
  return out
}

const MIME_BY_EXT: Record<string, string> = {
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  odt: 'application/vnd.oasis.opendocument.text',
  ods: 'application/vnd.oasis.opendocument.spreadsheet',
  odp: 'application/vnd.oasis.opendocument.presentation',
  pdf: 'application/pdf',
  md: 'text/markdown',
  csv: 'text/csv',
  txt: 'text/plain',
  html: 'text/html',
  png: 'image/png',
}

export function mimeForName(name: string): string {
  const ext = name.slice(name.lastIndexOf('.') + 1).toLowerCase()
  return MIME_BY_EXT[ext] ?? 'application/octet-stream'
}

interface Transfer {
  name: string
  count: number
  parts: (Uint8Array | undefined)[]
  received: number
  bytes: number
  timer: ReturnType<typeof setTimeout> | null
}

const IMPORT_TIMEOUT_MS = 60_000

/** Registers the handlers on [b]. Returns a function that removes them again. */
export function installHost(b: Bridge, opts: HostOptions = {}): () => void {
  const w = (opts.win ?? window) as Window & ConfigWindow
  const docsP = opts.docs ?? (() => import('./host-docs').then((m) => m.defaultHostDocs))
  const navigate = opts.navigate ?? ((path: string) => b.receive({ v: 1, type: 'command', name: 'navigate', data: { path } }))
  const partBytes = opts.partBytes ?? 512 * 1024
  const transfers = new Map<string, Transfer>()
  const cleanups: (() => void)[] = []

  const drop = (id: string) => {
    const t = transfers.get(id)
    if (t?.timer) clearTimeout(t.timer)
    transfers.delete(id)
  }

  async function onImport(d: BridgeCommands['importFile']) {
    let t = transfers.get(d.transferId)
    if (!t) {
      t = { name: d.name, count: d.count, parts: Array.from({ length: d.count }), received: 0, bytes: 0, timer: null }
      transfers.set(d.transferId, t)
    }
    if (t.count !== d.count || t.name !== d.name) {
      drop(d.transferId)
      throw new Error('importFile: parts do not match')
    }
    let part: Uint8Array
    try {
      part = base64ToBytes(d.data)
    } catch {
      drop(d.transferId)
      throw new Error('importFile: data is not base64')
    }
    if (!t.parts[d.index]) {
      t.parts[d.index] = part
      t.received++
      t.bytes += part.byteLength
    }
    if (t.bytes > MAX_IMPORT_BYTES) {
      drop(d.transferId)
      throw new Error('importFile: file too large')
    }
    if (t.timer) clearTimeout(t.timer)
    if (t.received < t.count) {
      t.timer = setTimeout(() => drop(d.transferId), IMPORT_TIMEOUT_MS)
      return
    }
    drop(d.transferId)
    const all = new Uint8Array(t.bytes)
    let at = 0
    for (const p of t.parts) {
      all.set(p!, at)
      at += p!.byteLength
    }
    const docs = await docsP()
    await docs.loadIndex()
    const entry = await docs.importFile(t.name, all.buffer)
    await navigate(`/d/${entry.id}`)
  }

  cleanups.push(
    b.on({
      async setConfig(c) {
        const prev = hostConfig.get()
        const next: HostConfig = { ...prev, ...c, ...(c.features || prev.features ? { features: { ...prev.features, ...c.features } } : {}) }
        hostConfig.set(next)
        w.__chukOfficeHostConfig = next
        const reg = w.__officeConfig
        if (reg && typeof reg.apply === 'function') return void (await reg.apply(next))
        if (c.syncUrl) w.__chukOfficeServer = c.syncUrl
        if (c.assetBaseUrl) setModuleBase(c.assetBaseUrl)
      },
      setChrome(c) {
        hostChrome.set({ hostTitleBar: c.hostTitleBar, hostBack: c.hostBack })
        const root = w.document?.documentElement
        if (root) {
          root.dataset.hostTitleBar = String(c.hostTitleBar)
          root.dataset.hostBack = String(c.hostBack)
        }
      },
      importFile: onImport,
    }),
  )

  // documentKeys: only towards a real host.
  if (b.transport !== 'none') {
    let stopped = false
    const sent = new Map<string, string>()
    const flush = (docs: HostDocs) => {
      for (const d of docs.docs()) {
        if (!d.keys?.docKey || !d.keys.verifyKey) continue
        const sig = `${d.app}\u0000${d.title}\u0000${d.keys.docKey}\u0000${d.keys.signKey ?? ''}\u0000${d.keys.verifyKey}`
        if (sent.get(d.id) === sig) continue
        sent.set(d.id, sig)
        b.emit('documentKeys', {
          docId: d.id,
          app: d.app,
          title: d.title,
          keys: { docKey: d.keys.docKey, ...(d.keys.signKey ? { signKey: d.keys.signKey } : {}), verifyKey: d.keys.verifyKey },
        })
      }
    }
    void docsP()
      .then(async (docs) => {
        if (stopped) return
        const off = docs.subscribe(() => flush(docs))
        cleanups.push(off)
        await docs.loadIndex()
        if (!stopped) flush(docs)
      })
      .catch(() => {
        /* no index (tests, broken IndexedDB): nothing to report */
      })
    cleanups.push(() => {
      stopped = true
    })
    cleanups.push(installDownloadCapture(b, w, partBytes))
  }

  return () => {
    for (const c of cleanups.splice(0)) c()
    for (const id of Array.from(transfers.keys())) drop(id)
  }
}

/** Sends one file to the host in parts (saveFile events). */
export async function sendFileToHost(b: Bridge, name: string, blob: Blob, partBytes = 512 * 1024) {
  const bytes = new Uint8Array(await blob.arrayBuffer())
  const count = Math.max(1, Math.ceil(bytes.byteLength / partBytes))
  const transferId = (globalThis.crypto?.randomUUID?.() ?? `${Date.now()}-${Math.random()}`).replace(/[^a-zA-Z0-9-]/g, '')
  const mime = blob.type || mimeForName(name)
  for (let i = 0; i < count; i++) {
    const data = bytesToBase64(bytes.subarray(i * partBytes, (i + 1) * partBytes))
    b.emit('saveFile', { transferId, name, mime, size: bytes.byteLength, index: i, count, data })
    // Let the WebView breathe between parts.
    if (count > 1) await new Promise((r) => setTimeout(r, 0))
  }
}

/**
 * Catches downloads of blob:/data: links (Backstage `downloadBlob`, any
 * <a download>) and sends the file to the host. Returns the undo.
 */
function installDownloadCapture(b: Bridge, w: Window, partBytes: number): () => void {
  const doc = w.document
  const Anchor = (w as Window & { HTMLAnchorElement?: typeof HTMLAnchorElement }).HTMLAnchorElement
  if (!doc || !Anchor) return () => {}

  // Blobs by object URL: the download link gives only the URL, and a fetch
  // of a blob: URL needs `blob:` in the page's connect-src.
  const blobs = new Map<string, Blob>()
  const U = (w as Window & { URL?: typeof URL }).URL
  const realCreate = U?.createObjectURL
  const realRevoke = U?.revokeObjectURL
  if (U && realCreate && realRevoke) {
    U.createObjectURL = (obj: Blob | MediaSource) => {
      const url = realCreate.call(U, obj)
      if (obj instanceof Blob) blobs.set(url, obj)
      return url
    }
    U.revokeObjectURL = (url: string) => {
      blobs.delete(url)
      realRevoke.call(U, url)
    }
  }

  const isFileLink = (a: HTMLAnchorElement) => a.hasAttribute('download') && /^(blob|data):/.test(a.href)
  const forward = (a: HTMLAnchorElement) => {
    const name = a.getAttribute('download') || 'Datei'
    const href = a.href
    const known = blobs.get(href)
    const blob = known ? Promise.resolve(known) : fetch(href).then((r) => r.blob())
    void blob
      .then((data) => sendFileToHost(b, name, data, partBytes))
      .catch(() => {
        /* the blob URL was revoked already: nothing to send */
      })
  }

  const onClick = (e: Event) => {
    const target = e.target as Element | null
    const a = target?.closest?.('a') as HTMLAnchorElement | null
    if (!a || !isFileLink(a)) return
    e.preventDefault()
    forward(a)
  }
  doc.addEventListener('click', onClick, true)

  // Detached anchors (a.click() without adding to the page) fire no event
  // the document sees.
  const proto = Anchor.prototype
  const original = proto.click
  proto.click = function (this: HTMLAnchorElement) {
    if (!this.isConnected && isFileLink(this)) {
      forward(this)
      return
    }
    return original.call(this)
  }
  return () => {
    doc.removeEventListener('click', onClick, true)
    proto.click = original
    if (U && realCreate && realRevoke) {
      U.createObjectURL = realCreate
      U.revokeObjectURL = realRevoke
    }
    blobs.clear()
  }
}
