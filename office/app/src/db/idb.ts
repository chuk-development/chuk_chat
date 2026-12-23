/*
 * Tiny promise wrapper around IndexedDB for the local document index.
 * Stores: documents (DocEntry), folders (Folder), imports (pending file imports).
 * The encrypted index sync comes with @office/sync; this stays the local cache.
 */
export const DB_NAME = 'chuk-office'
export const DB_VERSION = 1
export type StoreName = 'documents' | 'folders' | 'imports'

let dbPromise: Promise<IDBDatabase> | null = null

export function openDb(): Promise<IDBDatabase> {
  if (dbPromise) return dbPromise
  dbPromise = new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, DB_VERSION)
    req.onupgradeneeded = () => {
      const db = req.result
      if (!db.objectStoreNames.contains('documents')) db.createObjectStore('documents', { keyPath: 'id' })
      if (!db.objectStoreNames.contains('folders')) db.createObjectStore('folders', { keyPath: 'id' })
      if (!db.objectStoreNames.contains('imports')) db.createObjectStore('imports')
    }
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => reject(req.error)
  })
  return dbPromise
}

/** For tests: forget the open connection. */
export function resetDbConnection() {
  dbPromise?.then((db) => db.close()).catch(() => {})
  dbPromise = null
}

function wrap<T>(req: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => reject(req.error)
  })
}

export async function getAll<T>(store: StoreName): Promise<T[]> {
  const db = await openDb()
  return wrap(db.transaction(store).objectStore(store).getAll() as IDBRequest<T[]>)
}

export async function get<T>(store: StoreName, key: string): Promise<T | undefined> {
  const db = await openDb()
  return wrap(db.transaction(store).objectStore(store).get(key) as IDBRequest<T | undefined>)
}

export async function put<T>(store: StoreName, value: T, key?: string): Promise<void> {
  const db = await openDb()
  await wrap(db.transaction(store, 'readwrite').objectStore(store).put(value, key))
}

export async function putMany<T>(store: StoreName, values: T[]): Promise<void> {
  const db = await openDb()
  const tx = db.transaction(store, 'readwrite')
  const os = tx.objectStore(store)
  for (const v of values) os.put(v)
  await new Promise<void>((resolve, reject) => {
    tx.oncomplete = () => resolve()
    tx.onerror = () => reject(tx.error)
  })
}

export async function del(store: StoreName, key: string): Promise<void> {
  const db = await openDb()
  await wrap(db.transaction(store, 'readwrite').objectStore(store).delete(key))
}
