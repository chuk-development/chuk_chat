/*
 * Parses a pptx off the UI thread. Two steps: "load" loads the parser code
 * (its time does not count against the file's budget), then "parse". The
 * page terminates the worker when the budget runs out, so a hostile file
 * cannot freeze the tab.
 */
import type { ImportLimits } from '../security/limits'

type Req = { id: number; kind: 'load' } | { id: number; kind: 'parse'; data: ArrayBuffer; limits: ImportLimits }

const post = (m: unknown) => (self as unknown as Worker).postMessage(m)

self.onmessage = async (ev: MessageEvent<Req>) => {
  const req = ev.data
  try {
    const mod = await import('./pptxImport')
    if (req.kind === 'load') {
      post({ id: req.id, ok: true, loaded: true })
      return
    }
    post({ id: req.id, ok: true, deck: await mod.importPptx(req.data, { limits: req.limits }) })
  } catch (e) {
    const err = e as { name?: string; code?: string; message?: string }
    post({ id: req.id, ok: false, name: err?.name, code: err?.code, message: String(err?.message ?? e) })
  }
}
