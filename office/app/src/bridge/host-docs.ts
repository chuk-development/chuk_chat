/*
 * The real document index for ./host.ts (loaded on first use, so the
 * bridge core stays free of IndexedDB and the sync packages in tests).
 */
import { routeImport } from '@/lib/apps'
import { importFile, indexStore, loadIndex } from '@/stores/documents'

import type { HostDocs } from './host'

export const defaultHostDocs: HostDocs = {
  loadIndex,
  subscribe: (l) => indexStore.subscribe(l),
  docs: () => indexStore.get().docs,
  async importFile(name, data) {
    const route = routeImport(name)
    if (!route) throw new Error(`Format nicht unterstützt: ${name.slice(name.lastIndexOf('.') + 1)}`)
    return importFile({ name, data }, route)
  },
}
