import { describe, expect, it, vi } from 'vitest'

import { del, put, putMany } from '@/db/idb'

import { resetDbConnection } from '@/db/idb'

// No server in unit tests: new documents get local random ids and keys.
vi.mock('@/integration/sync', () => ({
  createDocument: async () => ({ docId: `t-${Math.random().toString(36).slice(2, 10)}`, keys: { docKey: 'k'.repeat(43), signKey: 's'.repeat(43), verifyKey: 'v'.repeat(43) } }),
  copyContent: async () => {},
}))

import {
  createDoc,
  type DocEntry,
  createFolder,
  deleteFolder,
  deleteForever,
  duplicateDoc,
  emptyTrash,
  importFile,
  indexStore,
  loadIndex,
  me,
  moveToFolder,
  queryDocs,
  renameDoc,
  renameFolder,
  resetIndexForTests,
  restoreDoc,
  setStarred,
  takePendingImport,
  trashDoc,
  upsertSharedDoc,
} from './documents'

const docs = () => indexStore.get().docs
const q = (query: Parameters<typeof queryDocs>[1]) => queryDocs(docs(), query, me().id)

async function reload() {
  resetDbConnection()
  resetIndexForTests()
  await loadIndex()
}

const ME = () => me()
const OTHER = { id: 'anna', name: 'Anna Berg', color: '#0f766e' }
const keys = { docKey: 'k', signKey: 's', verifyKey: 'v' }
function entry(p: Partial<DocEntry> & Pick<DocEntry, 'id' | 'app' | 'title'>): DocEntry {
  return { owner: ME(), createdAt: 1, updatedAt: 1, lastOpenedAt: null, starred: false, trashedAt: null, folderId: null, members: [], links: [], template: `${p.app}-blank`, keys, ...p }
}

/** A small known index (what used to be the demo data). */
async function seed() {
  const now = Date.now()
  await putMany('folders', [{ id: 'f-privat', name: 'Privat', createdAt: 1 }])
  await putMany('documents', [
    entry({ id: 'd-angebot', app: 'docs', title: 'Angebot Q1 2027', updatedAt: now - 10, starred: true }),
    entry({ id: 'd-budget', app: 'sheets', title: 'Budget 2027', updatedAt: now - 20 }),
    entry({ id: 'd-protokoll', app: 'docs', title: 'Protokoll Wochenrunde', updatedAt: now - 30, owner: OTHER }),
    entry({ id: 'd-pitch', app: 'slides', title: 'Pitch Nordlicht', updatedAt: now - 40, starred: true, folderId: 'f-privat' }),
    entry({ id: 'd-alt', app: 'docs', title: 'Alter Entwurf', updatedAt: now - 50, trashedAt: now }),
  ])
  await reload()
}

describe('document index', () => {
  it('removes the old placeholder demo files on load', async () => {
    await put('documents', entry({ id: 'demo-angebot', app: 'docs', title: 'Demo' }))
    await put('folders', { id: 'f-vertrieb', name: 'Vertrieb', createdAt: 1 })
    await reload()
    expect(docs().some((d) => d.id.startsWith('demo-'))).toBe(false)
    expect(indexStore.get().folders.some((f) => f.id === 'f-vertrieb')).toBe(false)
    await del('documents', 'nothing')
  })

  it('creates, renames, stars, trashes, restores and deletes, and persists it', async () => {
    await loadIndex()
    const d = await createDoc({ app: 'sheets', template: 'sheets-invoice' })
    expect(d.title).toBe('Rechnung')
    expect(d.pendingTemplate).toBe('sheets-invoice')
    expect((await createDoc({ app: 'docs' })).pendingTemplate).toBeNull()
    expect(d.keys.docKey.length).toBeGreaterThan(20)
    await renameDoc(d.id, '  Rechnung 118 ')
    await setStarred(d.id, true)
    await reload()
    let e = docs().find((x) => x.id === d.id)!
    expect(e.title).toBe('Rechnung 118')
    expect(e.starred).toBe(true)
    await renameDoc(d.id, '   ')
    expect(docs().find((x) => x.id === d.id)!.title).toBe('Rechnung 118')

    await trashDoc(d.id)
    e = docs().find((x) => x.id === d.id)!
    expect(e.trashedAt).not.toBeNull()
    expect(e.starred).toBe(false)
    expect(q({ view: 'home' }).some((x) => x.id === d.id)).toBe(false)
    expect(q({ view: 'trash' })[0].id).toBe(d.id)
    await restoreDoc(d.id)
    expect(q({ view: 'home' }).some((x) => x.id === d.id)).toBe(true)
    await deleteForever(d.id)
    await reload()
    expect(docs().some((x) => x.id === d.id)).toBe(false)
  })

  it('filters by view, type, owner and search', async () => {
    await seed()
    expect(q({ view: 'starred' }).map((d) => d.title).sort()).toEqual(['Angebot Q1 2027', 'Pitch Nordlicht'])
    expect(q({ view: 'shared' }).map((d) => d.title)).toEqual(['Protokoll Wochenrunde'])
    expect(q({ view: 'home', type: 'sheets' }).every((d) => d.app === 'sheets')).toBe(true)
    expect(q({ view: 'home', owner: 'others' }).length).toBe(1)
    expect(q({ view: 'home', search: 'budget' }).map((d) => d.title)).toEqual(['Budget 2027'])
    expect(q({ view: 'home', search: 'anna protokoll' }).map((d) => d.title)).toEqual(['Protokoll Wochenrunde'])
    expect(q({ view: 'home', search: 'präsentation' }).every((d) => d.app === 'slides')).toBe(true)
    expect(q({ view: 'folder', folderId: 'f-privat' }).length).toBe(1)
    expect(q({ view: 'trash' }).map((d) => d.title)).toEqual(['Alter Entwurf'])
    const home = q({ view: 'home' })
    for (let i = 1; i < home.length; i++) expect(home[i - 1].updatedAt).toBeGreaterThanOrEqual(home[i].updatedAt)
  })

  it('manages folders; deleting a folder keeps its files', async () => {
    await loadIndex()
    const f = await createFolder('Archiv')
    const d = await createDoc({ app: 'docs', folderId: f.id })
    await renameFolder(f.id, 'Archiv 2026')
    expect(indexStore.get().folders.find((x) => x.id === f.id)!.name).toBe('Archiv 2026')
    await seed()
    await moveToFolder('d-budget', f.id)
    expect(q({ view: 'folder', folderId: f.id }).length).toBe(2)
    await deleteFolder(f.id)
    expect(indexStore.get().folders.some((x) => x.id === f.id)).toBe(false)
    expect(docs().find((x) => x.id === d.id)!.folderId).toBeNull()
    expect(docs().find((x) => x.id === 'd-budget')!.folderId).toBeNull()
  })

  it('empties the trash and duplicates', async () => {
    await loadIndex()
    await seed()
    const c = await duplicateDoc('d-angebot')
    expect(c.title).toBe('Angebot Q1 2027 (Kopie)')
    expect(c.id).not.toBe('d-angebot')
    expect(c.members).toEqual([])
    await emptyTrash()
    expect(q({ view: 'trash' })).toEqual([])
  })

  it('keeps an imported file until the editor takes it', async () => {
    await loadIndex()
    const bytes = new TextEncoder().encode('# Hallo').buffer as ArrayBuffer
    const d = await importFile({ name: 'notiz.md', data: bytes }, { app: 'docs', format: 'md', title: 'notiz' })
    expect(d.pendingImport).toBe('md')
    expect(d.title).toBe('notiz')
    const got = await takePendingImport(d.id)
    expect(got?.format).toBe('md')
    expect(new TextDecoder().decode(got!.data)).toBe('# Hallo')
    expect(await takePendingImport(d.id)).toBeNull()
    expect(docs().find((x) => x.id === d.id)!.pendingImport).toBeNull()
  })

  it('adds documents opened from a link or the host app', async () => {
    await loadIndex()
    const d = await upsertSharedDoc({ id: 'abc', app: 'slides', keys: { docKey: 'k', verifyKey: 'v' } })
    expect(d.owner.name).toBe('Unbekannt')
    const again = await upsertSharedDoc({ id: 'abc', app: 'slides', title: 'Deck', keys: { docKey: 'k2', verifyKey: 'v' } })
    expect(again.title).toBe('Deck')
    expect(docs().filter((x) => x.id === 'abc').length).toBe(1)
  })
})
