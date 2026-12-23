import { afterEach, describe, expect, it, vi } from 'vitest'

import { createBridge, type Bridge } from './bridge'
import { base64ToBytes, bytesToBase64, hostChrome, hostConfig, installHost, mimeForName, type HostDocs } from './host'
import { moduleBase, setModuleBase, DEFAULT_ASSET_BASE } from './modules'
import { parseCommand } from './protocol'

type Doc = ReturnType<HostDocs['docs']>[number]

function fakeDocs(initial: Doc[] = []) {
  let docs = initial
  const listeners = new Set<() => void>()
  const imported: { name: string; bytes: Uint8Array }[] = []
  const api: HostDocs & { set(d: Doc[]): void; imported: typeof imported } = {
    loadIndex: async () => {},
    subscribe: (l) => {
      listeners.add(l)
      return () => listeners.delete(l)
    },
    docs: () => docs,
    async importFile(name, data) {
      if (!name.endsWith('.docx') && !name.endsWith('.md')) throw new Error('Format nicht unterstützt')
      imported.push({ name, bytes: new Uint8Array(data) })
      return { id: 'new-doc' }
    },
    set(d) {
      docs = d
      listeners.forEach((l) => l())
    },
    imported,
  }
  return api
}

function hostWindow() {
  const posted: unknown[] = []
  const w = {
    ChukOfficeHost: { postMessage: (m: string) => posted.push(JSON.parse(m)) },
    addEventListener: () => {},
    removeEventListener: () => {},
    document,
    HTMLAnchorElement: window.HTMLAnchorElement,
  } as unknown as Window
  return { w, posted: posted as { name?: string; type: string; data: Record<string, unknown> }[] }
}

const cmd = (name: string, data: unknown, id?: string) => ({ v: 1, type: 'command', ...(id ? { id } : {}), name, data })
const tick = () => new Promise((r) => setTimeout(r, 0))

let undo: (() => void) | null = null
let bridgeUnderTest: Bridge | null = null
afterEach(() => {
  undo?.()
  undo = null
  bridgeUnderTest?.dispose()
  bridgeUnderTest = null
  hostConfig.set({ syncUrl: undefined, assetBaseUrl: undefined, features: undefined })
  setModuleBase(DEFAULT_ASSET_BASE)
})

function setup(docs = fakeDocs(), extra: { navigate?: (p: string) => void; partBytes?: number } = {}) {
  const { w, posted } = hostWindow()
  const b = createBridge(w)
  bridgeUnderTest = b
  undo = installHost(b, { win: w, docs: async () => docs, ...extra })
  return { b, w, posted, docs }
}

describe('protocol: new commands', () => {
  it('validates setConfig', () => {
    expect(parseCommand(cmd('setConfig', { syncUrl: 'wss://office.chuk.chat', assetBaseUrl: 'https://cdn.example/assets/', features: { ai: true } }))).not.toBeNull()
    expect(parseCommand(cmd('setConfig', {}))).not.toBeNull()
    expect(parseCommand(cmd('setConfig', { syncUrl: 'javascript:alert(1)' }))).toBeNull()
    expect(parseCommand(cmd('setConfig', { assetBaseUrl: 'https://cdn.example/assets' }))).toBeNull()
    expect(parseCommand(cmd('setConfig', { features: { ai: 'yes' } }))).toBeNull()
  })

  it('validates setChrome and importFile', () => {
    expect(parseCommand(cmd('setChrome', { hostTitleBar: true, hostBack: false }))).not.toBeNull()
    expect(parseCommand(cmd('setChrome', { hostTitleBar: 'yes', hostBack: false }))).toBeNull()
    expect(parseCommand(cmd('importFile', { transferId: 't', name: 'a.docx', index: 0, count: 1, data: '' }))).not.toBeNull()
    expect(parseCommand(cmd('importFile', { transferId: 't', name: 'a.docx', index: 1, count: 1, data: '' }))).toBeNull()
    expect(parseCommand(cmd('importFile', { transferId: '', name: 'a.docx', index: 0, count: 1, data: '' }))).toBeNull()
    expect(parseCommand(cmd('importFile', { transferId: 't', name: 'a.docx', index: 0, count: 0, data: '' }))).toBeNull()
  })
})

describe('setConfig', () => {
  it('without a registry sets the sync URL and the module base itself', async () => {
    const { b, w } = setup()
    const res = await b.receive(cmd('setConfig', { syncUrl: 'ws://127.0.0.1:8787', assetBaseUrl: 'https://mirror.example/a/' }, 'c0'))
    expect(res).toMatchObject({ ok: true })
    expect((w as unknown as { __chukOfficeServer: string }).__chukOfficeServer).toBe('ws://127.0.0.1:8787')
    expect(moduleBase()).toBe('https://mirror.example/a/')
  })

  it('hands the merged config to the registry (integration/config.ts)', async () => {
    const { b, w } = setup()
    const apply = vi.fn()
    ;(w as unknown as { __officeConfig: unknown }).__officeConfig = { apply }
    const res = await b.receive(cmd('setConfig', { syncUrl: 'ws://127.0.0.1:8787', assetBaseUrl: 'https://mirror.example/a/', features: { ai: false } }, 'c1'))
    expect(res).toMatchObject({ ok: true })
    expect(apply).toHaveBeenCalledWith(expect.objectContaining({ syncUrl: 'ws://127.0.0.1:8787', assetBaseUrl: 'https://mirror.example/a/', features: { ai: false } }))
    // The registry owns the URLs then (setSyncConfig moves open documents).
    expect((w as unknown as { __chukOfficeServer?: string }).__chukOfficeServer).toBeUndefined()
    // Merged, not replaced.
    await b.receive(cmd('setConfig', { features: { comments: true } }))
    expect(hostConfig.get().features).toEqual({ ai: false, comments: true })
    expect(hostConfig.get().syncUrl).toBe('ws://127.0.0.1:8787')
    expect((w as unknown as { __chukOfficeHostConfig: unknown }).__chukOfficeHostConfig).toEqual(hostConfig.get())
  })

  it('reports a failing registry', async () => {
    const { b, w } = setup()
    ;(w as unknown as { __officeConfig: unknown }).__officeConfig = {
      apply: () => {
        throw new Error('bad url')
      },
    }
    expect(await b.receive(cmd('setConfig', { syncUrl: 'wss://x.example' }, 'c2'))).toMatchObject({ ok: false, error: 'bad url' })
  })
})

describe('setChrome', () => {
  it('keeps the state and marks <html>', async () => {
    const { b } = setup()
    await b.receive(cmd('setChrome', { hostTitleBar: true, hostBack: true }))
    expect(hostChrome.get()).toEqual({ hostTitleBar: true, hostBack: true })
    expect(document.documentElement.dataset.hostTitleBar).toBe('true')
    expect(document.documentElement.dataset.hostBack).toBe('true')
    await b.receive(cmd('setChrome', { hostTitleBar: false, hostBack: true }))
    expect(document.documentElement.dataset.hostTitleBar).toBe('false')
  })
})

describe('importFile', () => {
  it('puts parts together, creates the document and opens it', async () => {
    const navigate = vi.fn()
    const { b, docs } = setup(fakeDocs(), { navigate })
    const bytes = new TextEncoder().encode('PK fake docx content that is long enough')
    const a = bytesToBase64(bytes.subarray(0, 10))
    const c = bytesToBase64(bytes.subarray(10))
    // Parts may come in any order.
    expect(await b.receive(cmd('importFile', { transferId: 't1', name: 'Brief.docx', mime: 'application/x', index: 1, count: 2, data: c }, 'p1'))).toMatchObject({ ok: true })
    expect(docs.imported).toHaveLength(0)
    expect(await b.receive(cmd('importFile', { transferId: 't1', name: 'Brief.docx', index: 0, count: 2, data: a }, 'p0'))).toMatchObject({ ok: true })
    expect(docs.imported).toHaveLength(1)
    expect(docs.imported[0].name).toBe('Brief.docx')
    expect(Array.from(docs.imported[0].bytes)).toEqual(Array.from(bytes))
    expect(navigate).toHaveBeenCalledWith('/d/new-doc')
  })

  it('opens through the navigate handler by default', async () => {
    const { w } = hostWindow()
    const b = createBridge(w)
    bridgeUnderTest = b
    undo = installHost(b, { win: w, docs: async () => fakeDocs() })
    const nav = vi.fn()
    b.on({ navigate: nav })
    await b.receive(cmd('importFile', { transferId: 't', name: 'x.md', index: 0, count: 1, data: bytesToBase64(new TextEncoder().encode('# Hi')) }))
    expect(nav).toHaveBeenCalledWith({ path: '/d/new-doc' })
  })

  it('answers with an error for an unknown format or bad data', async () => {
    const { b } = setup()
    expect(await b.receive(cmd('importFile', { transferId: 't2', name: 'x.exe', index: 0, count: 1, data: '' }, 'e1'))).toMatchObject({ ok: false, error: 'Format nicht unterstützt' })
    expect(await b.receive(cmd('importFile', { transferId: 't3', name: 'x.docx', index: 0, count: 1, data: '%%%' }, 'e2'))).toMatchObject({ ok: false })
    // A part that does not match its transfer.
    await b.receive(cmd('importFile', { transferId: 't4', name: 'x.docx', index: 0, count: 2, data: 'AA==' }))
    expect(await b.receive(cmd('importFile', { transferId: 't4', name: 'y.docx', index: 1, count: 2, data: 'AA==' }, 'e3'))).toMatchObject({ ok: false })
  })
})

describe('documentKeys', () => {
  const doc = (over: Partial<Doc> = {}): Doc => ({ id: 'd1', app: 'docs', title: 'Angebot', keys: { docKey: 'K', signKey: 'S', verifyKey: 'V' }, ...over })

  it('reports each document once and again on a change', async () => {
    const docs = fakeDocs([doc()])
    const { posted } = setup(docs)
    await tick()
    await tick()
    const keyEvents = () => posted.filter((m) => m.name === 'documentKeys')
    expect(keyEvents()).toHaveLength(1)
    expect(keyEvents()[0].data).toEqual({ docId: 'd1', app: 'docs', title: 'Angebot', keys: { docKey: 'K', signKey: 'S', verifyKey: 'V' } })
    docs.set([doc()])
    expect(keyEvents()).toHaveLength(1)
    docs.set([doc({ title: 'Angebot 2' }), doc({ id: 'd2', app: 'sheets', keys: { docKey: 'K2', verifyKey: 'V2' } })])
    expect(keyEvents()).toHaveLength(3)
    expect(keyEvents()[2].data).toEqual({ docId: 'd2', app: 'sheets', title: 'Angebot', keys: { docKey: 'K2', verifyKey: 'V2' } })
  })

  it('stays quiet without a host', async () => {
    const docs = fakeDocs([doc()])
    const w = { addEventListener: () => {}, removeEventListener: () => {}, document } as unknown as Window
    ;(w as unknown as { parent: unknown }).parent = w
    const b = createBridge(w)
    bridgeUnderTest = b
    const emit = vi.spyOn(b, 'emit')
    undo = installHost(b, { win: w, docs: async () => docs })
    await tick()
    expect(emit).not.toHaveBeenCalled()
  })
})

describe('saveFile', () => {
  it('sends a blob download to the host in parts', async () => {
    const { posted } = setup(fakeDocs(), { partBytes: 4 })
    const body = new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8, 9])
    const url = 'blob:http://localhost:3000/5d0c0b9e'
    const realFetch = globalThis.fetch
    globalThis.fetch = vi.fn(async () => new Response(body, { headers: { 'Content-Type': 'application/pdf' } })) as typeof fetch
    try {
      const a = document.createElement('a')
      a.href = url
      a.download = 'Angebot.pdf'
      document.body.appendChild(a)
      a.click()
      a.remove()
      for (let i = 0; i < 10 && posted.filter((m) => m.name === 'saveFile').length < 3; i++) await tick()
    } finally {
      globalThis.fetch = realFetch
    }
    const parts = posted.filter((m) => m.name === 'saveFile')
    expect(parts).toHaveLength(3)
    expect(parts.map((p) => p.data.index)).toEqual([0, 1, 2])
    expect(parts[0].data).toMatchObject({ name: 'Angebot.pdf', mime: 'application/pdf', size: 9, count: 3 })
    const joined = parts.flatMap((p) => Array.from(base64ToBytes(p.data.data as string)))
    expect(joined).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
    expect(new Set(parts.map((p) => p.data.transferId)).size).toBe(1)
  })

  it('reads an object URL blob without fetch (no blob: in connect-src)', async () => {
    const posted: { name?: string; data: Record<string, unknown> }[] = []
    const created = new Map<string, Blob>()
    let n = 0
    const fakeUrl = {
      createObjectURL: (b: Blob) => {
        const u = `blob:http://localhost:3000/${++n}`
        created.set(u, b)
        return u
      },
      revokeObjectURL: (u: string) => void created.delete(u),
    }
    const w = {
      ChukOfficeHost: { postMessage: (m: string) => posted.push(JSON.parse(m)) },
      addEventListener: () => {},
      removeEventListener: () => {},
      document,
      HTMLAnchorElement: window.HTMLAnchorElement,
      URL: fakeUrl,
    } as unknown as Window
    const b = createBridge(w)
    bridgeUnderTest = b
    undo = installHost(b, { win: w, docs: async () => fakeDocs() })
    const realFetch = globalThis.fetch
    const fetchSpy = vi.fn(async () => {
      throw new TypeError('blocked by CSP')
    })
    globalThis.fetch = fetchSpy as unknown as typeof fetch
    try {
      const blob = new Blob([new Uint8Array([7, 8, 9])], { type: 'text/markdown' })
      const url = (w as unknown as { URL: typeof fakeUrl }).URL.createObjectURL(blob)
      const a = document.createElement('a')
      a.href = url
      a.download = 'Notiz.md'
      // Detached anchor: the prototype patch catches it.
      a.click()
      ;(w as unknown as { URL: typeof fakeUrl }).URL.revokeObjectURL(url)
      for (let i = 0; i < 10 && !posted.some((m) => m.name === 'saveFile'); i++) await tick()
    } finally {
      globalThis.fetch = realFetch
    }
    expect(fetchSpy).not.toHaveBeenCalled()
    const part = posted.find((m) => m.name === 'saveFile')!
    expect(part.data).toMatchObject({ name: 'Notiz.md', mime: 'text/markdown', size: 3, count: 1 })
    expect(Array.from(base64ToBytes(part.data.data as string))).toEqual([7, 8, 9])
  })

  it('leaves normal links alone', () => {
    setup()
    const a = document.createElement('a')
    a.href = 'https://example.com/'
    document.body.appendChild(a)
    const ev = new MouseEvent('click', { bubbles: true, cancelable: true })
    a.dispatchEvent(ev)
    a.remove()
    // jsdom does not navigate; the point is that we did not cancel it.
    expect(ev.defaultPrevented).toBe(false)
  })
})

describe('helpers', () => {
  it('base64 round trip and mime types', () => {
    const bytes = new Uint8Array(70000).map((_, i) => i % 251)
    expect(Array.from(base64ToBytes(bytesToBase64(bytes)))).toEqual(Array.from(bytes))
    expect(mimeForName('a.DOCX')).toContain('wordprocessingml')
    expect(mimeForName('a.unknown')).toBe('application/octet-stream')
  })
})
