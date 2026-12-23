import 'fake-indexeddb/auto'
import { IDBFactory } from 'fake-indexeddb'
import { beforeEach } from 'vitest'

import { resetDbConnection } from '@/db/idb'
import { resetIndexForTests } from '@/stores/documents'

// Fresh IndexedDB and localStorage for every test.
beforeEach(() => {
  resetDbConnection()
  globalThis.indexedDB = new IDBFactory()
  localStorage.clear()
  resetIndexForTests()
})
