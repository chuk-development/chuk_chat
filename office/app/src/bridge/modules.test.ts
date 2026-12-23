import { createHash } from 'node:crypto'
import { afterEach, describe, expect, it, vi } from 'vitest'

import { DEFAULT_ASSET_BASE, installModuleLoader, MODULE_CACHE, setModuleBase, type ModuleEntry, type ModuleNotice } from './modules'

const ORIGIN = 'http://127.0.0.1:47180'
const WASM = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 9, 9, 9])
const sha = (b: Uint8Array) => createHash('sha256').update(b).digest('hex')

class FakeCache {
  store = new Map<string, Uint8Array>()
  async match(k: string) {
    const v = this.store.get(k)
    return v ? new Response(v.slice()) : undefined
  }
  async put(k: string, r: Response) {
    this.store.set(k, new Uint8Array(await r.arrayBuffer()))
  }
  async delete(k: string) {
    return this.store.delete(k)
  }
}

function setup(opts: { manifest?: ModuleEntry[] | null; remote?: (url: string) => Promise<Response> } = {}) {
  const cache = new FakeCache()
  const calls: string[] = []
  const manifest = opts.manifest === undefined ? [{ file: 'assets/pandoc-abc.wasm', size: WASM.byteLength, sha256: sha(WASM) }] : opts.manifest
  const realFetch = vi.fn(async (input: RequestInfo | URL) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url
    calls.push(url)
    if (url === `${ORIGIN}/office-modules.json`) return manifest ? Response.json({ version: 1, files: manifest }) : new Response('nope', { status: 404 })
    if (url.startsWith(ORIGIN)) return new Response('local', { status: url.endsWith('ironcalc.wasm') ? 200 : 404 })
    if (opts.remote) return opts.remote(url)
    return new Response(WASM.slice())
  })
  const notice: ModuleNotice & { log: string[] } = {
    log: [],
    start: (e) => notice.log.push(`start ${e.size}`),
    progress: () => {},
    done: () => notice.log.push('done'),
    failed: (_e, offline) => notice.log.push(`failed ${offline}`),
  }
  const w = {
    fetch: realFetch as unknown as typeof fetch,
    location: { href: `${ORIGIN}/d/x`, origin: ORIGIN },
    caches: { open: async (name: string) => (name === MODULE_CACHE ? cache : new FakeCache()) } as unknown as CacheStorage,
    crypto: globalThis.crypto,
  }
  expect(installModuleLoader(w, { notice })).toBe(true)
  return { w, cache, calls, notice }
}

afterEach(() => setModuleBase(DEFAULT_ASSET_BASE))

describe('module loader', () => {
  it('loads a listed module once from the asset base and then from the cache', async () => {
    const { w, calls, cache, notice } = setup()
    const res = await w.fetch(`${ORIGIN}/assets/pandoc-abc.wasm`)
    expect(res.headers.get('Content-Type')).toBe('application/wasm')
    expect(new Uint8Array(await res.arrayBuffer())).toEqual(WASM)
    expect(calls).toContain(`${DEFAULT_ASSET_BASE}pandoc-abc.wasm`)
    expect(cache.store.size).toBe(1)
    expect(notice.log).toEqual([`start ${WASM.byteLength}`, 'done'])
    calls.length = 0
    // A relative URL (as Vite writes it) is the same module.
    const again = await w.fetch('/assets/pandoc-abc.wasm')
    expect(new Uint8Array(await again.arrayBuffer())).toEqual(WASM)
    expect(calls.filter((c) => c.startsWith('https://'))).toHaveLength(0)
  })

  it('uses the base from setConfig', async () => {
    setModuleBase('https://mirror.example/m/')
    const { w, calls } = setup()
    await w.fetch(`${ORIGIN}/assets/pandoc-abc.wasm`)
    expect(calls).toContain('https://mirror.example/m/pandoc-abc.wasm')
  })

  it('passes other requests through', async () => {
    const { w, calls } = setup()
    expect(await (await w.fetch(`${ORIGIN}/assets/ironcalc.wasm`)).text()).toBe('local')
    await w.fetch('https://api.example/v1/x')
    expect(calls).toContain('https://api.example/v1/x')
    expect(calls.filter((c) => c.includes('office.chuk.chat'))).toHaveLength(0)
  })

  it('does nothing without a manifest', async () => {
    const { w, calls } = setup({ manifest: null })
    const res = await w.fetch(`${ORIGIN}/assets/pandoc-abc.wasm`)
    expect(res.status).toBe(404)
    expect(calls.filter((c) => c.startsWith('https://'))).toHaveLength(0)
  })

  it('refuses a module with the wrong hash', async () => {
    const { w, cache, notice } = setup({ remote: async () => new Response(new Uint8Array(WASM.byteLength)) })
    await expect(w.fetch(`${ORIGIN}/assets/pandoc-abc.wasm`)).rejects.toThrow(/nicht geladen/)
    expect(cache.store.size).toBe(0)
    expect(notice.log.at(-1)).toBe('failed false')
  })

  it('reports offline and allows a retry', async () => {
    let online = false
    const { w, notice } = setup({
      remote: async () => {
        if (!online) throw new TypeError('Failed to fetch')
        return new Response(WASM.slice())
      },
    })
    await expect(w.fetch(`${ORIGIN}/assets/pandoc-abc.wasm`)).rejects.toThrow(/Internetverbindung/)
    expect(notice.log.at(-1)).toBe('failed true')
    online = true
    const res = await w.fetch(`${ORIGIN}/assets/pandoc-abc.wasm`)
    expect(new Uint8Array(await res.arrayBuffer())).toEqual(WASM)
  })

  it('installs only once per window', () => {
    const { w } = setup()
    expect(installModuleLoader(w)).toBe(false)
  })
})
