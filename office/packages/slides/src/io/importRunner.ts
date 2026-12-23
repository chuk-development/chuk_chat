/*
 * pptx import with limits and a wall-time budget. In the page it parses in
 * a Web Worker (terminated when the budget runs out); without a worker
 * (tests, Node, old WebViews) the same code runs here with the budget
 * checked between steps.
 */
import { Deadline, ImportLimitError, LIMIT_MESSAGES, limitsWith, withTimeBudget, type ImportLimits, type LimitCode } from '../security/limits'
import type { ImportedDeck } from './pptxImport'

export interface RunImportOptions {
  limits?: Partial<ImportLimits>
  /** false: never use a worker (default: use one when the page has Worker). */
  worker?: boolean
}

let seq = 0

/** Time the worker may take to load its parser code (not the file's budget). */
const LOAD_TIMEOUT_MS = 120_000

type Reply = { id: number; ok: boolean; loaded?: boolean; deck?: ImportedDeck; name?: string; code?: string; message?: string }

function inWorker(data: ArrayBuffer, limits: ImportLimits): Promise<ImportedDeck> {
  let worker: Worker
  try {
    worker = new Worker(new URL('./import.worker.ts', import.meta.url), { type: 'module' })
  } catch {
    return Promise.reject(Object.assign(new Error('no worker'), { workerFailed: true }))
  }
  const ask = (msg: Record<string, unknown>, transfer?: Transferable[]) =>
    new Promise<Reply>((resolve, reject) => {
      const id = ++seq
      worker.onmessage = (ev: MessageEvent<Reply>) => {
        if (ev.data.id === id) resolve(ev.data)
      }
      worker.onerror = (e) => {
        e.preventDefault?.()
        reject(Object.assign(new Error('no worker'), { workerFailed: true }))
      }
      worker.postMessage({ ...msg, id }, transfer ?? [])
    })
  return (async () => {
    try {
      // 1. Parser code: may be slow on a cold page, does not depend on the file.
      const loaded = await withTimeBudget(ask({ kind: 'load' }), LOAD_TIMEOUT_MS).catch(() => null)
      if (!loaded?.ok) throw Object.assign(new Error('no worker'), { workerFailed: true })
      // 2. The file, with the budget; on timeout the worker is terminated.
      const copy = data.slice(0)
      const r = await withTimeBudget(ask({ kind: 'parse', data: copy, limits }, [copy]), limits.timeBudgetMs, () => worker.terminate())
      if (!r.ok) throw r.name === 'ImportLimitError' ? new ImportLimitError(r.code as LimitCode, r.message ?? '') : new Error(r.message ?? 'Import fehlgeschlagen')
      return r.deck!
    } finally {
      worker.terminate()
    }
  })()
}

/** Imports a pptx. Throws ImportLimitError with a German message for hostile or too large files. */
export async function runPptxImport(data: ArrayBuffer, opts: RunImportOptions = {}): Promise<ImportedDeck> {
  const L = limitsWith(opts.limits)
  if (data.byteLength > L.maxFileBytes) throw new ImportLimitError('file_size', LIMIT_MESSAGES.fileSize(data.byteLength, L.maxFileBytes))
  if (opts.worker !== false && typeof Worker !== 'undefined' && typeof window !== 'undefined') {
    try {
      return await inWorker(data, L)
    } catch (e) {
      if (!(e as { workerFailed?: boolean }).workerFailed) throw e
    }
  }
  const deadline = new Deadline(L.timeBudgetMs)
  return withTimeBudget(async () => (await import('./pptxImport')).importPptx(data, { limits: L, deadline }), L.timeBudgetMs)
}
