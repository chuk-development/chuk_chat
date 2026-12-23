/*
 * Heavy WASM modules on demand (docs/OFFICE.md, "Bundle size").
 *
 * The app build (scripts/build_office_bundle.sh) leaves the two big WASM
 * files out of the Flutter assets: pandoc (odt, about 60 MB) and the Typst
 * compiler (PDF, about 28 MB). It writes `office-modules.json` next to
 * index.html with name, size and SHA-256 of each file left out.
 *
 * The packages load these files with a plain `fetch(<url from Vite>)`
 * (packages/docs/src/convert/odt.ts and pdf.ts), so this file wraps
 * `window.fetch`: a request for a listed WASM path of our own origin is
 * answered from Cache Storage, or fetched once from the asset base URL
 * (setConfig `assetBaseUrl`, default https://office.chuk.chat/assets/),
 * checked against its SHA-256 and kept in Cache Storage. Every other
 * request goes to the real fetch untouched. Without a manifest (the web
 * site, a build with --with-heavy-wasm) nothing changes.
 */
import { toast } from 'sonner'

export const DEFAULT_ASSET_BASE = 'https://office.chuk.chat/assets/'
export const MODULE_CACHE = 'chuk-office-modules-v1'
export const MANIFEST_PATH = 'office-modules.json'

export interface ModuleEntry {
  /** Path in the bundle, e.g. "assets/pandoc-DyIoB-m5.wasm". */
  file: string
  size: number
  /** Lower-case hex SHA-256 of the file. */
  sha256: string
}

export interface ModuleNotice {
  start(entry: ModuleEntry): void
  progress(entry: ModuleEntry, loaded: number): void
  done(entry: ModuleEntry): void
  failed(entry: ModuleEntry, offline: boolean): void
}

type FetchFn = typeof fetch

interface LoaderWindow {
  fetch: FetchFn
  location: { href: string; origin: string }
  caches?: CacheStorage
  crypto?: Crypto
  __chukOfficeModules?: { installed: true }
}

let base = DEFAULT_ASSET_BASE

/** The asset base for modules left out of the bundle (setConfig `assetBaseUrl`). */
export function setModuleBase(url: string) {
  if (/^https?:\/\/.+\/$/.test(url)) base = url
}

export function moduleBase() {
  return base
}

export const megabytes = (bytes: number) => Math.max(1, Math.round(bytes / (1024 * 1024)))

/** Toasts in the page (sonner). Texts as asked for in the app (German UI). */
export const toastNotice: ModuleNotice = {
  start(e) {
    toast.loading(`Für diesen Export wird einmalig ein Modul geladen (${megabytes(e.size)} MB)`, { id: e.file, description: 'Danach geht es auch ohne Internet.' })
  },
  progress(e, loaded) {
    const pct = Math.min(100, Math.round((loaded / e.size) * 100))
    toast.loading(`Für diesen Export wird einmalig ein Modul geladen (${megabytes(e.size)} MB)`, { id: e.file, description: `${pct} %` })
  },
  done(e) {
    toast.success('Modul geladen', { id: e.file, description: undefined })
  },
  failed(e, offline) {
    toast.error('Modul konnte nicht geladen werden', {
      id: e.file,
      description: offline ? 'Keine Internetverbindung. Bitte später noch einmal versuchen.' : 'Bitte später noch einmal versuchen.',
    })
  },
}

export class ModuleUnavailableError extends Error {
  constructor(readonly offline: boolean) {
    super(offline ? 'Das Modul für diesen Export braucht einmalig eine Internetverbindung.' : 'Das Modul für diesen Export konnte nicht geladen werden.')
    this.name = 'ModuleUnavailableError'
  }
}

function hex(buf: ArrayBuffer) {
  return Array.from(new Uint8Array(buf), (b) => b.toString(16).padStart(2, '0')).join('')
}

function requestUrl(input: RequestInfo | URL): string | null {
  if (typeof input === 'string') return input
  if (input instanceof URL) return input.href
  if (input && typeof (input as Request).url === 'string') return (input as Request).url
  return null
}

export interface LoaderOptions {
  notice?: ModuleNotice
}

/**
 * Wraps `w.fetch` once. Returns false when it was installed already.
 * Exposed for tests with a fake window.
 */
export function installModuleLoader(w: LoaderWindow = window as unknown as LoaderWindow, opts: LoaderOptions = {}): boolean {
  if (w.__chukOfficeModules) return false
  w.__chukOfficeModules = { installed: true }
  const realFetch: FetchFn = w.fetch.bind(w)
  const notice = opts.notice ?? toastNotice
  let manifest: Promise<Map<string, ModuleEntry>> | null = null
  const inflight = new Map<string, Promise<ArrayBuffer>>()

  const loadManifest = () =>
    (manifest ??= (async () => {
      const map = new Map<string, ModuleEntry>()
      try {
        const res = await realFetch(new URL('/' + MANIFEST_PATH, w.location.href).href, { cache: 'no-cache' })
        if (!res.ok) return map
        const json = (await res.json()) as { files?: ModuleEntry[] }
        for (const f of json.files ?? []) {
          if (typeof f.file === 'string' && typeof f.size === 'number' && /^[0-9a-f]{64}$/.test(f.sha256)) map.set(f.file.replace(/^\//, ''), f)
        }
      } catch {
        /* no manifest (web site, full build): nothing is left out */
      }
      return map
    })())

  const cacheKey = (e: ModuleEntry) => new URL('/__modules/' + e.file, w.location.href).href

  async function download(e: ModuleEntry): Promise<ArrayBuffer> {
    const name = e.file.slice(e.file.lastIndexOf('/') + 1)
    notice.start(e)
    let res: Response
    try {
      res = await realFetch(base + name, { mode: 'cors', credentials: 'omit', cache: 'no-store' })
    } catch {
      notice.failed(e, true)
      throw new ModuleUnavailableError(true)
    }
    if (!res.ok) {
      notice.failed(e, false)
      throw new ModuleUnavailableError(false)
    }
    let bytes: Uint8Array
    try {
      bytes = await readWithProgress(res, e, notice)
    } catch {
      notice.failed(e, true)
      throw new ModuleUnavailableError(true)
    }
    const subtle = w.crypto?.subtle ?? globalThis.crypto?.subtle
    const digest = subtle ? hex(await subtle.digest('SHA-256', bytes as BufferSource)) : null
    if (digest !== e.sha256 || bytes.byteLength !== e.size) {
      // Never run a module that is not the one of this build.
      notice.failed(e, false)
      throw new ModuleUnavailableError(false)
    }
    try {
      const cache = await w.caches?.open(MODULE_CACHE)
      await cache?.put(cacheKey(e), new Response(bytes as BodyInit, { headers: { 'Content-Type': 'application/wasm', 'Content-Length': String(bytes.byteLength) } }))
    } catch {
      /* no Cache Storage (quota, private mode): it loads again next time */
    }
    notice.done(e)
    return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer
  }

  async function load(e: ModuleEntry): Promise<ArrayBuffer> {
    try {
      const cache = await w.caches?.open(MODULE_CACHE)
      const hit = await cache?.match(cacheKey(e))
      if (hit) {
        const buf = await hit.arrayBuffer()
        if (buf.byteLength === e.size) return buf
        await cache?.delete(cacheKey(e))
      }
    } catch {
      /* fall through to the download */
    }
    return download(e)
  }

  const moduleFor = (e: ModuleEntry) => {
    let p = inflight.get(e.file)
    if (!p) {
      p = load(e)
      inflight.set(e.file, p)
      // A failed load may be tried again (back online); a good one stays.
      p.catch(() => inflight.delete(e.file))
    }
    return p
  }

  w.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const raw = requestUrl(input)
    if (!raw) return realFetch(input, init)
    let u: URL
    try {
      u = new URL(raw, w.location.href)
    } catch {
      return realFetch(input, init)
    }
    if (u.origin !== w.location.origin || !u.pathname.endsWith('.wasm')) return realFetch(input, init)
    const entry = (await loadManifest()).get(u.pathname.replace(/^\//, ''))
    if (!entry) return realFetch(input, init)
    const buf = await moduleFor(entry)
    return new Response(buf.slice(0), { status: 200, headers: { 'Content-Type': 'application/wasm' } })
  }) as FetchFn
  return true
}

async function readWithProgress(res: Response, e: ModuleEntry, notice: ModuleNotice): Promise<Uint8Array> {
  const reader = res.body?.getReader()
  if (!reader) return new Uint8Array(await res.arrayBuffer())
  const parts: Uint8Array[] = []
  let loaded = 0
  let lastPct = -1
  for (;;) {
    const { done, value } = await reader.read()
    if (done) break
    parts.push(value)
    loaded += value.byteLength
    const pct = Math.floor((loaded / e.size) * 20)
    if (pct !== lastPct) {
      lastPct = pct
      notice.progress(e, loaded)
    }
  }
  const out = new Uint8Array(loaded)
  let at = 0
  for (const p of parts) {
    out.set(p, at)
    at += p.byteLength
  }
  return out
}
