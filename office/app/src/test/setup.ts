import 'fake-indexeddb/auto'
import { IDBFactory } from 'fake-indexeddb'
import { beforeEach } from 'vitest'

import { resetDbConnection } from '@/db/idb'

// Fresh IndexedDB and localStorage for every test.
// The store is imported lazily, so a test file can vi.mock its dependencies (the sync adapter).
beforeEach(async () => {
  resetDbConnection()
  globalThis.indexedDB = new IDBFactory()
  localStorage.clear()
  ;(await import('@/stores/documents')).resetIndexForTests()
})
