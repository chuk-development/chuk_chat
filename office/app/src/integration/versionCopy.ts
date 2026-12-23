/*
 * "Kopie erstellen" from an old version (version history): a new document
 * with its own keys and the content of that version. History, comments of
 * later versions and links stay behind.
 */
import * as Y from 'yjs'

import { createDoc, type DocEntry } from '@/stores/documents'

import { openDocument, writeMeta, type RealOpened } from './sync'
import type { OfficeUser } from './types'

export async function copyVersionToNewDoc(opts: { opened: RealOpened; versionId: string; from: DocEntry; title: string; user: OfficeUser }): Promise<DocEntry> {
  const version = await opts.opened.versions.load(opts.versionId)
  const tmp = new Y.Doc()
  Y.applyUpdate(tmp, Y.encodeStateAsUpdate(version))
  tmp.getMap('officeVersions').clear()
  const state = Y.encodeStateAsUpdate(tmp)
  tmp.destroy()
  const entry = await createDoc({ app: opts.from.app, template: 'import', title: opts.title, folderId: opts.from.folderId })
  const dst = await openDocument({ docId: entry.id, keys: entry.keys, user: opts.user })
  try {
    Y.applyUpdate(dst.doc, state, { kind: 'copy' })
    writeMeta(dst.doc, { app: entry.app, title: entry.title })
    const until = Date.now() + 10_000
    while (Date.now() < until && (dst.status() !== 'synced' || dst.pending() > 0)) await new Promise((r) => setTimeout(r, 100))
    await (dst.raw.provider as unknown as { persistNow?: () => Promise<void> }).persistNow?.()
  } finally {
    dst.destroy()
  }
  return entry
}
