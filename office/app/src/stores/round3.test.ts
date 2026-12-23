/* Round 3 store logic: folder tree, sort, recent, bulk, owner adoption. */
import { describe, expect, it } from 'vitest'

import { adoptOwner, childFolders, descendantIds, flatFolderTree, folderPath, isGuestId, queryDocs, sortDocs, type DocEntry, type Folder } from './documents'

const f = (id: string, name: string, parentId: string | null = null): Folder => ({ id, name, parentId, createdAt: 1 })
const folders = [f('a', 'Projekte'), f('b', '2027', 'a'), f('c', 'Angebote', 'b'), f('d', 'Archiv')]

const doc = (p: Partial<DocEntry> & { id: string }): DocEntry => ({
  app: 'docs',
  title: p.id,
  owner: { id: 'me', name: 'Ich', color: '#000' },
  createdAt: 1,
  updatedAt: 1,
  lastOpenedAt: null,
  starred: false,
  trashedAt: null,
  folderId: null,
  members: [],
  links: [],
  template: 'docs-blank',
  keys: { docKey: 'k', verifyKey: 'v' },
  ...p,
})

describe('folder tree', () => {
  it('children, path, descendants and tree order', () => {
    expect(childFolders(folders, null).map((x) => x.name)).toEqual(['Archiv', 'Projekte'])
    expect(childFolders(folders, 'a').map((x) => x.id)).toEqual(['b'])
    expect(folderPath(folders, 'c').map((x) => x.name)).toEqual(['Projekte', '2027', 'Angebote'])
    expect([...descendantIds(folders, 'a')].sort()).toEqual(['a', 'b', 'c'])
    expect(flatFolderTree(folders).map((x) => `${x.depth}:${x.folder.name}`)).toEqual(['0:Archiv', '0:Projekte', '1:2027', '2:Angebote'])
  })
  it('survives a broken parent cycle', () => {
    const bad = [f('x', 'X', 'y'), f('y', 'Y', 'x')]
    expect(folderPath(bad, 'x').length).toBe(2)
    expect(flatFolderTree(bad)).toEqual([])
  })
})

describe('sort and views', () => {
  const docs = [doc({ id: 'b', title: 'Beta', updatedAt: 3, lastOpenedAt: 10, owner: { id: 'o', name: 'Zora', color: '#0' } }), doc({ id: 'a', title: 'alpha', updatedAt: 5, createdAt: 9 }), doc({ id: 'c', title: 'Gamma', updatedAt: 4, lastOpenedAt: 20 })]
  it('sorts by name, owner, opened, created, change', () => {
    expect(sortDocs(docs, 'name', 'asc').map((d) => d.id)).toEqual(['a', 'b', 'c'])
    expect(sortDocs(docs, 'name', 'desc').map((d) => d.id)).toEqual(['c', 'b', 'a'])
    expect(sortDocs(docs, 'owner', 'asc').map((d) => d.id)).toEqual(['a', 'c', 'b'])
    expect(sortDocs(docs, 'opened', 'desc').map((d) => d.id)).toEqual(['c', 'b', 'a'])
    expect(sortDocs(docs, 'created', 'desc')[0].id).toBe('a')
    expect(queryDocs(docs, { view: 'home', sort: 'name' }, 'me').map((d) => d.id)).toEqual(['a', 'b', 'c'])
  })
  it('recent lists opened documents, last opened first', () => {
    expect(queryDocs(docs, { view: 'recent' }, 'me').map((d) => d.id)).toEqual(['c', 'b'])
  })
})

describe('owner adoption', () => {
  it('documents of a local guest go to the signed-in person; other accounts stay; renames follow', () => {
    const cur = { id: 'acc-1', name: 'Lena Vogt', color: '#123' }
    const docs = [doc({ id: '1', owner: { id: 'u-0123456789ab', name: 'Gast 0123', color: '#0' } }), doc({ id: '2', owner: { id: 'me', name: 'Du', color: '#0' } }), doc({ id: '3', owner: { id: 'acc-2', name: 'Jonas', color: '#0' } }), doc({ id: '4', owner: { id: 'acc-1', name: 'Lena', color: '#123' } })]
    const out = adoptOwner(docs, new Set(['me', 'u-0123456789ab']), cur)
    expect(out.map((d) => d.id)).toEqual(['1', '2', '4'])
    for (const d of out) expect(d.owner).toEqual(cur)
    expect(isGuestId('u-0123456789ab')).toBe(true)
    expect(isGuestId('acc-1')).toBe(false)
  })
})
