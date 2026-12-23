import { describe, expect, it, vi } from 'vitest'

import { createBridge, detectTransport } from './bridge'
import { parseCommand, secretBytes } from './protocol'

function fakeWindow(extra: Record<string, unknown> = {}) {
  const listeners: ((e: MessageEvent) => void)[] = []
  const w = {
    ...extra,
    addEventListener: (_: string, l: (e: MessageEvent) => void) => listeners.push(l),
    removeEventListener: () => {},
    dispatch: (data: unknown, source?: unknown) => listeners.forEach((l) => l({ data, source: source ?? null } as MessageEvent)),
  } as unknown as Window & { dispatch: (d: unknown) => void; parent: unknown }
  ;(w as { parent: unknown }).parent = w
  return w
}

describe('bridge protocol', () => {
  it('accepts valid commands as object or JSON', () => {
    const msg = { v: 1, type: 'command', id: '1', name: 'setTheme', data: { theme: 'dark' } }
    expect(parseCommand(msg)?.name).toBe('setTheme')
    expect(parseCommand(JSON.stringify(msg))?.name).toBe('setTheme')
  })

  it('rejects anything else', () => {
    expect(parseCommand(null)).toBeNull()
    expect(parseCommand('{bad')).toBeNull()
    expect(parseCommand({ v: 2, type: 'command', name: 'setTheme', data: { theme: 'x' } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'deleteAll', data: {} })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'openDocument', data: { docId: 'a', app: 'docs' } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'openDocument', data: { docId: 'a', app: 'mail', keys: { docKey: 'k', verifyKey: 'v' } } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'navigate', data: { path: 'https://evil' } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'setUser', data: { id: 1, name: 'x' } })).toBeNull()
  })
})

describe('bridge transports', () => {
  it('detects no host in a plain page', () => {
    expect(detectTransport(fakeWindow())).toBe('none')
  })

  it('sends events through flutter_inappwebview', () => {
    const callHandler = vi.fn(async () => undefined)
    const w = fakeWindow({ flutter_inappwebview: { callHandler } })
    const b = createBridge(w)
    expect(b.transport).toBe('inappwebview')
    b.emit('title', { docId: 'd1', title: 'Angebot', app: 'docs' })
    expect(callHandler).toHaveBeenCalledWith('chukOffice', { v: 1, type: 'event', name: 'title', data: { docId: 'd1', title: 'Angebot', app: 'docs' } })
  })

  it('sends JSON through a webview_flutter JavaScriptChannel', () => {
    const postMessage = vi.fn()
    const b = createBridge(fakeWindow({ ChukOfficeHost: { postMessage } }))
    expect(b.transport).toBe('channel')
    b.emit('dirty', { docId: 'd1', dirty: true })
    expect(JSON.parse(postMessage.mock.calls[0][0])).toEqual({ v: 1, type: 'event', name: 'dirty', data: { docId: 'd1', dirty: true } })
  })

  it('runs command handlers and answers with a result', async () => {
    const postMessage = vi.fn()
    const w = fakeWindow({ ChukOfficeHost: { postMessage } })
    const b = createBridge(w)
    const setTheme = vi.fn()
    b.on({ setTheme })
    const res = await b.receive({ v: 1, type: 'command', id: '7', name: 'setTheme', data: { theme: 'graphit' } })
    expect(setTheme).toHaveBeenCalledWith({ theme: 'graphit' })
    expect(res).toEqual({ v: 1, type: 'result', id: '7', ok: true })
    expect(JSON.parse(postMessage.mock.calls.at(-1)![0])).toMatchObject({ type: 'result', id: '7', ok: true })
    // window.chukOffice.receive is the entry for evaluateJavascript.
    const api = (w as unknown as { chukOffice: { receive: (m: unknown) => Promise<unknown>; version: number } }).chukOffice
    expect(api.version).toBe(1)
    const err = await api.receive(JSON.stringify({ v: 1, type: 'command', id: '8', name: 'navigate', data: { path: '/settings' } }))
    expect(err).toMatchObject({ ok: false, error: 'no handler for navigate' })
  })

  it('reports handler errors and accepts postMessage events', async () => {
    const w = fakeWindow({ ChukOfficeHost: { postMessage: vi.fn() } })
    const b = createBridge(w)
    const setUser = vi.fn()
    b.on({
      setTheme: () => {
        throw new Error('unknown theme neon')
      },
      setUser,
    })
    expect(await b.receive({ v: 1, type: 'command', id: '1', name: 'setTheme', data: { theme: 'neon' } })).toMatchObject({ ok: false, error: 'unknown theme neon' })
    ;(w as unknown as { dispatch: (d: unknown) => void }).dispatch({ v: 1, type: 'command', name: 'setUser', data: { id: 'u1', name: 'Lena' } })
    await new Promise((r) => setTimeout(r, 0))
    expect(setUser).toHaveBeenCalledWith({ id: 'u1', name: 'Lena' })
    b.dispose()
  })

  it('ignores postMessage commands from other windows', async () => {
    const w = fakeWindow({ ChukOfficeHost: { postMessage: vi.fn() } })
    const b = createBridge(w)
    const setUser = vi.fn()
    b.on({ setUser })
    const msg = { v: 1, type: 'command', name: 'setUser', data: { id: 'u1', name: 'Lena' } }
    const other = {}
    ;(w as unknown as { dispatch: (d: unknown, s?: unknown) => void }).dispatch(msg, other)
    await new Promise((r) => setTimeout(r, 0))
    expect(setUser).not.toHaveBeenCalled()
    ;(w as unknown as { dispatch: (d: unknown, s?: unknown) => void }).dispatch(msg, w)
    await new Promise((r) => setTimeout(r, 0))
    expect(setUser).toHaveBeenCalledTimes(1)
    b.dispose()
  })

  it('validates setAccount and setContacts', () => {
    const secret = btoa(String.fromCharCode(...new Uint8Array(32).fill(7)))
    expect(parseCommand({ v: 1, type: 'command', name: 'setAccount', data: { userId: 'u1', secret } })?.name).toBe('setAccount')
    expect(parseCommand({ v: 1, type: 'command', name: 'setAccount', data: { userId: 'u1', secret: null } })?.name).toBe('setAccount')
    expect(parseCommand({ v: 1, type: 'command', name: 'setAccount', data: { userId: 'u1', secret: btoa('short') } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'setAccount', data: { userId: '', secret } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'setAccount', data: { userId: 'u1', secret: 'not base64!' } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'setContacts', data: { contacts: [{ id: 'u2', name: 'Jonas', email: 'j@example.org' }] } })?.name).toBe('setContacts')
    expect(parseCommand({ v: 1, type: 'command', name: 'setContacts', data: { contacts: [{ name: 'ohne id' }] } })).toBeNull()
    expect(parseCommand({ v: 1, type: 'command', name: 'setContacts', data: { contacts: 'x' } })).toBeNull()
    // base64 and base64url decode to the same bytes
    const raw = Uint8Array.from({ length: 40 }, (_, i) => (i * 37 + 250) % 256)
    const b64 = btoa(String.fromCharCode(...raw))
    expect([...secretBytes(b64)]).toEqual([...raw])
    expect([...secretBytes(b64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''))]).toEqual([...raw])
  })

  it('is a no-op without host', () => {
    const b = createBridge(fakeWindow())
    expect(() => b.emit('ready', { version: 1, app: 'chuk-office', route: '/' })).not.toThrow()
  })
})
