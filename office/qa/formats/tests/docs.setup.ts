// happy-dom globals, set up after the worker started (the happy-dom test
// environment alone needed ~60 s to load on the loaded build machine, which hit
// vitest's fixed worker start timeout).
import { Window } from 'happy-dom'

const w = new Window({ url: 'http://localhost/' }) as unknown as Record<string, unknown>
const g = globalThis as Record<string, unknown>
for (const k of Object.getOwnPropertyNames(w)) {
  if (k in g || k.startsWith('_')) continue
  try {
    g[k] = w[k]
  } catch {
    /* read-only */
  }
}
for (const k of ['window', 'document', 'navigator', 'DOMParser', 'XMLSerializer', 'Node', 'Element', 'HTMLElement', 'getComputedStyle']) {
  try {
    Object.defineProperty(g, k, { value: k === 'window' ? w : w[k], configurable: true, writable: true })
  } catch {
    /* keep Node's own */
  }
}
