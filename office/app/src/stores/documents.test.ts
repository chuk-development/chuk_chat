import { describe, expect, it } from 'vitest'

import { resetDbConnection } from '@/db/idb'

import {
  createDoc,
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

describe('document index', () => {
  it('seeds demo files and folders once', async () => {
    await loadIndex()
    expect(docs().length).toBe(10)
    expect(indexStore.get().folders.map((f) => f.name)).toEqual(['Privat', 'Projekte', 'Vertrieb'])
    // Deleting everything does not bring the demo back.
    for (const d of docs()) await deleteForever(d.id)
    await reload()
    expect(docs().length).toBe(0)
  })

  it('creates, renames, stars, trashes, restores and deletes, and persists it', async () => {
    await loadIndex()
    const d = await createDoc({ app: 'sheets', template: 'sheets-invoice' })
    expect(d.title).toBe('Unbenannte Tabelle')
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
    expect(q({ view: 'home' })[0].id).toBe(d.id)
    await deleteForever(d.id)
    await reload()
    expect(docs().some((x) => x.id === d.id)).toBe(false)
  })

  it('filters by view, type, owner and search', async () => {
    await loadIndex()
    expect(q({ view: 'starred' }).map((d) => d.title).sort()).toEqual(['Angebot Q1 2027', 'Pitch Nordlicht'])
    expect(q({ view: 'shared' }).every((d) => d.owner.id !== me().id)).toBe(true)
    expect(q({ view: 'shared' }).length).toBe(3)
    expect(q({ view: 'home', type: 'sheets' }).every((d) => d.app === 'sheets')).toBe(true)
    expect(q({ view: 'home', owner: 'others' }).length).toBe(3)
    expect(q({ view: 'home', search: 'budget' }).map((d) => d.title)).toEqual(['Budget 2027'])
    expect(q({ view: 'home', search: 'anna protokoll' }).map((d) => d.title)).toEqual(['Protokoll Wochenrunde'])
    expect(q({ view: 'home', search: 'präsentation' }).every((d) => d.app === 'slides')).toBe(true)
    expect(q({ view: 'folder', folderId: 'f-privat' }).length).toBe(2)
    expect(q({ view: 'trash' }).map((d) => d.title)).toEqual(['Alter Entwurf Kundenportal'])
    // Newest first.
    const home = q({ view: 'home' })
    expect(home[0].title).toBe('Angebot Q1 2027')
    for (let i = 1; i < home.length; i++) expect(home[i - 1].updatedAt).toBeGreaterThanOrEqual(home[i].updatedAt)
  })

  it('manages folders; deleting a folder keeps its files', async () => {
    await loadIndex()
    const f = await createFolder('Archiv')
    const d = await createDoc({ app: 'docs', folderId: f.id })
    await renameFolder(f.id, 'Archiv 2026')
    expect(indexStore.get().folders.find((x) => x.id === f.id)!.name).toBe('Archiv 2026')
    await moveToFolder('demo-budget', f.id)
    expect(q({ view: 'folder', folderId: f.id }).length).toBe(2)
    await deleteFolder(f.id)
    expect(indexStore.get().folders.some((x) => x.id === f.id)).toBe(false)
    expect(docs().find((x) => x.id === d.id)!.folderId).toBeNull()
    expect(docs().find((x) => x.id === 'demo-budget')!.folderId).toBeNull()
  })

  it('empties the trash and duplicates', async () => {
    await loadIndex()
    const c = await duplicateDoc('demo-angebot')
    expect(c.title).toBe('Angebot Q1 2027 (Kopie)')
    expect(c.id).not.toBe('demo-angebot')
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
