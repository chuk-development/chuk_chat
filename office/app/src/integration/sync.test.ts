import { describe, expect, it } from 'vitest'

import { commentsOf } from './comments'
import { createShareLink, maskLink, parseShareFragment } from './crypto'
import { createDocument, nameVersion, openDocument } from './sync'

const user = { id: 'me', name: 'Du', color: '#333333' }

describe('sync adapter (placeholder)', () => {
  it('creates ids and keys, opens an in-memory Y.Doc and becomes synced', async () => {
    const { docId, keys } = await createDocument()
    expect(docId).toMatch(/^[A-Za-z0-9_-]{8,}$/)
    const o = await openDocument({ docId, keys, user })
    expect(o.status()).toBe('connecting')
    const seen: string[] = []
    o.onStatus((s) => seen.push(s))
    await new Promise((r) => setTimeout(r, 400))
    expect(o.status()).toBe('synced')
    o.doc.getText('t').insert(0, 'Hallo')
    expect(o.status()).toBe('online')
    await new Promise((r) => setTimeout(r, 800))
    expect(seen).toEqual(['synced', 'online', 'synced'])
    o.destroy()
  })

  it('shows demo peers in awareness', async () => {
    const o = await openDocument({ docId: 'p1', keys: { docKey: 'a', verifyKey: 'b' }, user, demoPeers: [{ id: 'anna', name: 'Anna Berg', color: '#0f766e' }] })
    const names = [...o.awareness.getStates().values()].map((s) => (s as { user: { name: string } }).user.name).sort()
    expect(names).toEqual(['Anna Berg', 'Du'])
    o.destroy()
  })

  it('lists, creates, names, restores and loads versions', async () => {
    const o = await openDocument({ docId: 'v1', keys: { docKey: 'a', verifyKey: 'b' }, user, seedVersions: [{ id: 'old', createdAt: 1, author: { id: 'x', name: 'X' } }] })
    o.doc.getText('t').insert(0, 'eins')
    await o.versions.create('Entwurf')
    let list = await o.versions.list()
    expect(list.map((v) => v.label)).toEqual(['Entwurf', undefined])
    const snap = await o.versions.load(list[0].id)
    expect(snap.getText('t').toString()).toBe('eins')
    await nameVersion(o, 'v1', 'old', 'Original')
    await o.versions.restore('old')
    list = await o.versions.list()
    expect(list.length).toBe(3)
    expect(list[0].summary).toMatch(/^Wiederhergestellt/)
    expect(list.find((v) => v.id === 'old')!.label).toBe('Original')
    await expect(o.versions.restore('nope')).rejects.toThrow()
    o.destroy()
  })
})

describe('comments in the Y.Doc', () => {
  it('adds, replies, resolves and removes threads', async () => {
    const o = await openDocument({ docId: 'c1', keys: { docKey: 'a', verifyKey: 'b' }, user })
    const c = commentsOf(o.doc)
    let calls = 0
    c.subscribe(() => calls++)
    const id = c.add('Zitat', 'Bitte prüfen', user)
    c.reply(id, 'Erledigt', user)
    c.setResolved(id, true)
    expect(c.list()[0]).toMatchObject({ anchor: 'Zitat', text: 'Bitte prüfen', resolved: true })
    expect(c.list()[0].replies[0].text).toBe('Erledigt')
    c.remove(id)
    expect(c.list()).toEqual([])
    expect(calls).toBe(4)
    o.destroy()
  })
})

describe('share links (placeholder crypto)', () => {
  const keys = { docKey: 'DOCKEY', verifyKey: 'V' }
  it('puts the key only into the fragment, never for password links', async () => {
    const l = await createShareLink({ docId: 'd1', keys, role: 'viewer', origin: 'https://docs.chuk.chat' })
    expect(l.url).toMatch(/^https:\/\/docs\.chuk\.chat\/d\/d1#k=[A-Za-z0-9_-]+$/)
    expect(l.url).not.toContain('DOCKEY')
    expect(parseShareFragment(new URL(l.url).hash).key).toBeTruthy()
    expect(maskLink(l.url)).toBe('docs.chuk.chat/d/d1#k=••••••')
    const pw = await createShareLink({ docId: 'd1', keys, role: 'editor', password: 'geheim-2027', origin: 'https://x' })
    expect(pw.url).toBe('https://x/d/d1#pw')
    expect(pw.passwordProtected).toBe(true)
    expect(parseShareFragment('#pw')).toEqual({ password: true })
  })
})
