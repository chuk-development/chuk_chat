/*
 * Offline state of each document on this device, for the home list:
 *
 *   offline   a local copy exists and the server has every change
 *   pending   a local copy with changes the server has not confirmed yet
 *   none      not on this device yet (opens only with a connection)
 *   syncing   open in this tab right now and not synced yet
 *
 * Uses `localDocStatus` of the sync adapter when it has one
 * (INTEGRATION_REQUESTS.md, item 8); until then it reads the `meta` store
 * of the `office-sync` IndexedDB that @office/sync writes (one row per
 * document: lastSeq, pending). Only that small row is read, never content.
 */
import * as sync from './sync'

/** A function of the sync adapter that may not exist yet (looked up by name at run time). */
export function syncFn<F>(name: string): F | undefined {
  const mod: Record<string, unknown> = sync as never
  const v = mod[name]
  return typeof v === 'function' ? (v as F) : undefined
}

export type OfflineState = 'offline' | 'pending' | 'none' | 'syncing'

type LocalDocStatus = (ids: string[]) => Promise<Record<string, { local: boolean; pending: boolean }>>

async function readMetaRows(): Promise<Map<string, { pending: boolean }>> {
  const out = new Map<string, { pending: boolean }>()
  if (typeof indexedDB === 'undefined') return out
  const db = await new Promise<IDBDatabase | null>((resolve) => {
    const req = indexedDB.open('office-sync')
    // Do not create the database: if it does not exist yet, no document is local.
    req.onupgradeneeded = () => {
      req.transaction?.abort()
      resolve(null)
    }
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => resolve(null)
  })
  if (!db) return out
  try {
    if (!db.objectStoreNames.contains('meta')) return out
    const rows = await new Promise<{ docId: string; pending: Uint8Array | null }[]>((resolve, reject) => {
      const r = db.transaction('meta').objectStore('meta').getAll()
      r.onsuccess = () => resolve(r.result as { docId: string; pending: Uint8Array | null }[])
      r.onerror = () => reject(r.error)
    })
    for (const row of rows) out.set(row.docId, { pending: !!row.pending && row.pending.byteLength > 0 })
  } finally {
    db.close()
  }
  return out
}

/** State per document id. */
export async function offlineStates(ids: string[]): Promise<Record<string, OfflineState>> {
  const out: Record<string, OfflineState> = {}
  const fn = syncFn<LocalDocStatus>('localDocStatus')
  if (typeof fn === 'function') {
    const r = await fn(ids)
    for (const id of ids) out[id] = !r[id]?.local ? 'none' : r[id].pending ? 'pending' : 'offline'
    return out
  }
  const rows = await readMetaRows().catch(() => new Map<string, { pending: boolean }>())
  for (const id of ids) {
    const row = rows.get(id)
    out[id] = !row ? 'none' : row.pending ? 'pending' : 'offline'
  }
  return out
}

/** Storage of this browser (bytes), or null when the browser does not say. */
export async function localStorageUse(): Promise<{ usage: number; quota: number } | null> {
  try {
    const e = await navigator.storage?.estimate?.()
    if (!e || e.usage === undefined || e.quota === undefined) return null
    return { usage: e.usage, quota: e.quota }
  } catch {
    return null
  }
}

/** Storage of the Chuk account, when the sync adapter can tell (signed in). */
export async function accountStorageUse(): Promise<{ usedBytes: number; quotaBytes: number } | null> {
  const fn = syncFn<() => Promise<{ usedBytes: number; quotaBytes: number } | null>>('accountUsage')
  if (typeof fn !== 'function') return null
  try {
    return await fn()
  } catch {
    return null
  }
}
