/*
 * Round 3 integration logic: version compare (diff), sharing (contacts,
 * safety numbers, capabilities), comments over an editor model.
 */
import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { editorComments, mergedComments, shellComments, type PkgThread } from './comments'
import { colLetters, countChanges, diffCells, diffDecks, diffSheets, diffText, extractSheetCells, paragraphs, parseRef, tokenize } from './diff'
import { capabilities, filterContacts, isEmail, keyFingerprint, listSource, registerContactsSource, safetyNumber, searchContacts } from './sharing'

const side = (segs: { op: string; text: string }[], keep: 'ins' | 'del') => segs.filter((s) => s.op === 'eq' || s.op === keep).map((s) => s.text).join('')

describe('diff: text', () => {
  it('rebuilds both sides from the runs and counts words', () => {
    const a = 'Das Angebot gilt bis Ende Januar.\nPreise netto.'
    const b = 'Das neue Angebot gilt bis Ende Februar.\nPreise netto.\nZahlbar in 14 Tagen.'
    const d = diffText(a, b)
    expect(side(d, 'del')).toBe(a)
    expect(side(d, 'ins')).toBe(b)
    const c = countChanges(d)
    expect(c.ins).toBe(1 + 1 + 4)
    expect(c.del).toBe(1)
    expect(d.some((s) => s.op === 'ins' && s.text.includes('Februar'))).toBe(true)
    expect(d.some((s) => s.op === 'del' && s.text.includes('Januar'))).toBe(true)
  })
  it('handles empty sides and splits paragraphs', () => {
    expect(diffText('', '')).toEqual([])
    expect(diffText('', 'neu')).toEqual([{ op: 'ins', text: 'neu' }])
    expect(diffText('alt', '')).toEqual([{ op: 'del', text: 'alt' }])
    expect(tokenize('Hallo, Welt!\nZwei')).toEqual(['Hallo', ',', ' ', 'Welt', '!', '\n', 'Zwei'])
    const p = paragraphs(diffText('a\nb', 'a\nc'))
    expect(p).toHaveLength(2)
    expect(p[1]).toEqual([
      { op: 'del', text: 'b' },
      { op: 'ins', text: 'c' },
    ])
  })
  it('is fast enough for long documents', () => {
    const words = Array.from({ length: 4000 }, (_, i) => `wort${i % 97}`)
    const a = words.join(' ')
    const b = words.map((w, i) => (i % 400 === 0 ? 'NEU' : w)).join(' ')
    const t0 = performance.now()
    const d = diffText(a, b)
    expect(performance.now() - t0).toBeLessThan(1500)
    expect(side(d, 'ins')).toBe(b)
  })
})

describe('diff: sheets and slides', () => {
  it('finds changed, added and removed cells', () => {
    expect(diffCells({ A1: '1', B2: 'x', C3: '=SUM(A1:A2)' }, { A1: '2', C3: '=SUM(A1:A2)', D4: 'neu' })).toEqual([
      { ref: 'A1', kind: 'changed', before: '1', after: '2' },
      { ref: 'B2', kind: 'removed', before: 'x' },
      { ref: 'D4', kind: 'added', after: 'neu' },
    ])
    const s = diffSheets([{ name: 'Tabelle1', cells: { A1: '1' } }, { name: 'Alt', cells: {} }], [{ name: 'Tabelle1', cells: { A1: '1' } }, { name: 'Neu', cells: { A1: 'a' } }])
    expect(s.map((x) => `${x.name}:${x.status}`)).toEqual(['Tabelle1:same', 'Neu:added', 'Alt:removed'])
    expect(parseRef('AB12')).toEqual([11, 27])
    expect(colLetters(27)).toBe('AB')
    expect(colLetters(0)).toBe('A')
  })
  it('finds added, removed and changed elements and slides', () => {
    const el = (id: string, x = 0, text = '') => ({ id, x, y: 0, w: 10, h: 10, text })
    const a = [
      { id: 's1', layout: 'titel', elements: [el('e1', 0, 'Titel'), el('e2')] },
      { id: 's2', layout: 'leer', elements: [] },
    ]
    const b = [
      { id: 's1', layout: 'titel', elements: [el('e1', 0, 'Neuer Titel'), el('e3', 50)] },
      { id: 's3', layout: 'leer', elements: [el('e4')] },
    ]
    const d = diffDecks(a, b)
    const s1 = d.find((x) => x.id === 's1')!
    expect(s1.status).toBe('changed')
    expect(s1.changes.map((c) => `${c.id}:${c.kind}`).sort()).toEqual(['e1:changed', 'e2:removed', 'e3:added'])
    expect(d.find((x) => x.id === 's3')!.status).toBe('added')
    expect(d.find((x) => x.id === 's2')!.status).toBe('removed')
    expect(diffDecks(a, a).every((x) => x.status === 'same')).toBe(true)
  })
  // Docs text extraction runs in the e2e compare test: under Vitest, y-tiptap loads its own yjs copy.
  it('reads the input values of a Sheets document', async () => {
    const { Workbook, loadWorkbookData } = await import('@office/sheets')
    const sdoc = new Y.Doc()
    const wb = new Workbook(sdoc)
    loadWorkbookData(wb, { sheets: [{ name: 'Blatt', frozenRows: 0, cells: [{ row: 0, col: 0, v: 'Monat' }, { row: 1, col: 1, v: 42 }, { row: 2, col: 1, v: { f: 'SUM(B2:B2)' } }] as never, colWidths: new Map(), rowHeights: new Map(), hiddenRows: [], hiddenCols: [], merges: [], cf: [], validations: [], charts: [] }], names: [] } as never, null)
    wb.destroy()
    expect(await extractSheetCells(sdoc)).toEqual([{ name: 'Blatt', cells: { A1: 'Monat', B2: '42', B3: '=SUM(B2:B2)' } }])
  })
})

describe('sharing', () => {
  it('filters and merges contact sources without duplicates', async () => {
    const off1 = registerContactsSource(listSource('a', 'A', () => [{ id: 'u1', name: 'Anna Berg', email: 'anna@beispiel.de' }, { id: 'u2', name: 'Jonas Keller' }]))
    const off2 = registerContactsSource(listSource('b', 'B', () => [{ id: 'x', name: 'Anna B.', email: 'ANNA@beispiel.de' }, { id: 'u3', name: 'Lena Vogt' }]))
    expect(filterContacts([{ id: '1', name: 'Anna Berg' }], 'berg an')).toHaveLength(1)
    const r = await searchContacts('')
    expect(r.map((c) => c.id)).toEqual(['u1', 'u2', 'u3'])
    expect((await searchContacts('a', ['u1'])).map((c) => c.id)).toEqual(['u2', 'u3'])
    off1()
    off2()
    expect(isEmail('a@b.de')).toBe(true)
    expect(isEmail('a@b')).toBe(false)
  })
  it('safety numbers: 12 groups of 5 digits, the same for both sides, different for other keys', async () => {
    const x = await safetyNumber('key-a', 'key-b')
    const y = await safetyNumber('key-b', 'key-a')
    expect(x).toEqual(y)
    expect(x).toHaveLength(12)
    for (const g of x) expect(g).toMatch(/^\d{5}$/)
    expect(await safetyNumber('key-a', 'key-c')).not.toEqual(x)
    expect(await keyFingerprint('k')).toMatch(/^[0-9A-F]{4}( [0-9A-F]{4}){3}$/)
  })
  it('reports what the sync adapter can do', () => {
    expect(capabilities({}, false)).toEqual({ invite: false, roles: false, commenter: false, linkExpiry: false, keyLinkExpiry: false, revokeSingleKeyLink: false, serverMembers: false })
    const all = capabilities({ inviteMember: async () => ({ memberId: 'm' }), setMemberRole: async () => {}, setLinkExpiry: async () => {}, createKeyLink: async () => ({ fragment: '', linkId: '' }), revokeLink: async () => {}, listMembers: async () => [], commenterLinks: true }, false)
    expect(Object.values(all).every(Boolean)).toBe(true)
  })
})

describe('comments over an editor model', () => {
  it('reads threads in docs shape, routes commands, merges older shell threads', () => {
    const doc = new Y.Doc()
    const store: PkgThread[] = [{ id: 'p1', quote: 'Absatz', authorId: 'u1', author: 'Anna', color: '#111', text: '@Jonas ok?', mentions: ['Jonas'], createdAt: 2, resolved: false, replies: [] }]
    const listeners = new Set<() => void>()
    const ran: [string, Record<string, unknown>][] = []
    const own = editorComments({
      list: () => store,
      subscribe: (cb) => (listeners.add(cb), () => listeners.delete(cb)),
      run: (c, a) => {
        ran.push([c, a])
        if (c === 'resolveComment') {
          store[0] = { ...store[0], resolved: true }
          listeners.forEach((l) => l())
        }
      },
      activeId: () => 'p1',
    })
    const legacy = shellComments(doc)
    legacy.add('B3', 'alter Kommentar', { id: 'u2', name: 'Jonas', color: '#222' }, 1)
    const all = mergedComments(own, legacy)
    expect(all.list().map((x) => x.anchor)).toEqual(['B3', 'Absatz'])
    expect(all.list()[1].mentions).toEqual(['Jonas'])
    expect(all.add('x', 'neu', { id: 'u1', name: 'Anna', color: '#111' })).toBe('p1')
    expect(ran[0]).toEqual(['addComment', { text: 'neu' }])
    let changed = 0
    all.subscribe(() => changed++)
    all.setResolved('p1', true)
    expect(ran.at(-1)).toEqual(['resolveComment', { id: 'p1' }])
    expect(changed).toBe(1)
    expect(all.list().find((x) => x.id === 'p1')!.resolved).toBe(true)
    // A shell thread is answered in the shell store.
    const legacyId = legacy.list()[0].id
    all.reply(legacyId, 'Antwort @Anna', { id: 'u1', name: 'Anna', color: '#111' })
    expect(legacy.list()[0].replies[0].mentions).toEqual(['Anna'])
  })
})
