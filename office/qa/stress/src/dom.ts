/**
 * A DOM for the Docs editor in a plain Node test (like vitest's happy-dom
 * environment, which needs too long to start on a loaded machine). Copies
 * every window property that Node does not have; Node's own fetch,
 * WebSocket, URL, crypto, timers and streams stay.
 */
export async function installDom(): Promise<void> {
  if ((globalThis as { document?: unknown }).document) return
  const { Window } = await import('happy-dom')
  const win = new Window({ url: 'http://localhost/' }) as unknown as Record<string, unknown>
  const keep = new Set(['fetch', 'WebSocket', 'URL', 'URLSearchParams', 'crypto', 'setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'queueMicrotask', 'performance', 'TextEncoder', 'TextDecoder', 'ReadableStream', 'WritableStream', 'Blob', 'Response', 'Request', 'Headers', 'AbortController', 'AbortSignal', 'structuredClone', 'console', 'process', 'Buffer'])
  const names = new Set<string>()
  for (let o: object | null = win; o && o !== Object.prototype; o = Object.getPrototypeOf(o)) for (const k of Object.getOwnPropertyNames(o)) names.add(k)
  for (const k of names) {
    if (keep.has(k) || k in globalThis || k === 'constructor') continue
    try {
      const v = win[k]
      Object.defineProperty(globalThis, k, { value: typeof v === 'function' && !/^[A-Z]/.test(k) ? (v as (...a: unknown[]) => unknown).bind(win) : v, configurable: true, writable: true })
    } catch {
      /* getter that throws */
    }
  }
  Object.defineProperty(globalThis, 'window', { value: win, configurable: true, writable: true })
}
