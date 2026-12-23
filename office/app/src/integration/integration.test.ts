import { exportDocKey, generateDocKey, generateSigningKeys } from '@office/crypto'
import { describe, expect, it } from 'vitest'
import * as Y from 'yjs'

import { EDITOR_COMMANDS } from '@/commands/maps'

import { FOLGT, num, wrapApi } from './adapter'
import { shellComments } from './comments'
import { canWrite, fingerprint, keyFragment, maskLink, parseShareFragment, passwordFragment } from './crypto'
import { readMeta, writeMeta } from './sync'
import { applyTemplate, docBlocksToHtml, isEmptyDoc, parseGermanCell } from './templates'
import type { EditorApi } from './types'

async function keys() {
  const { signKey, verifyKey } = generateSigningKeys()
  return { docKey: await exportDocKey(await generateDocKey()), signKey, verifyKey }
}

describe('share link fragments', () => {
  it('edit and view links carry the right keys and the app; the view link has no sign key', async () => {
    const k = await keys()
    const edit = parseShareFragment(keyFragment(k, 'editor', 'sheets'))
    expect(edit).toEqual({ kind: 'keys', keys: k, app: 'sheets' })
    const view = parseShareFragment(keyFragment(k, 'viewer', 'docs'))
    expect(view.kind).toBe('keys')
    if (view.kind !== 'keys') return
    expect(view.keys.signKey).toBeUndefined()
    expect(view.keys.verifyKey).toBe(k.verifyKey)
    expect(canWrite(view.keys)).toBe(false)
    expect(canWrite(k)).toBe(true)
  })

  it('password links have no key at all', () => {
    const f = passwordFragment('slot_1', 'slides')
    expect(f).not.toMatch(/k=/)
    expect(parseShareFragment(f)).toEqual({ kind: 'password', slot: 'slot_1', app: 'slides' })
  })

  it('broken and empty fragments', () => {
    expect(parseShareFragment('')).toEqual({ kind: 'none' })
    expect(parseShareFragment('#foo=1')).toEqual({ kind: 'none' })
    expect(parseShareFragment('#k=zu-kurz&v=x').kind).toBe('invalid')
  })

  it('masks keys for display and makes a stable fingerprint', async () => {
    const k = await keys()
    expect(maskLink(`https://o.example/d/abc${keyFragment(k, 'editor', 'docs')}`)).toBe('o.example/d/abc#k=••••••')
    expect(maskLink('https://o.example/d/abc#p=1&w=x')).toBe('o.example/d/abc#Passwort-Link')
    const fp = await fingerprint(k)
    expect(fp).toMatch(/^[0-9A-F]{4}( [0-9A-F]{4}){3}$/)
    expect(await fingerprint({ ...k, signKey: undefined })).toBe(fp)
  })
})

describe('document meta in the Y.Doc', () => {
  it('stores app and title encrypted with the content', () => {
    const d = new Y.Doc()
    expect(readMeta(d)).toEqual({ app: undefined, title: undefined })
    writeMeta(d, { app: 'slides', title: 'Roadmap' })
    const e = new Y.Doc()
    Y.applyUpdate(e, Y.encodeStateAsUpdate(d))
    expect(readMeta(e)).toEqual({ app: 'slides', title: 'Roadmap' })
  })
})

describe('shell comments (sheets, slides)', () => {
  it('add, reply, resolve, remove, focus', () => {
    const d = new Y.Doc()
    const seen: string[] = []
    const c = shellComments(d, (a) => seen.push(a))
    const a = { id: 'a', name: 'Anna', color: '#000' }
    const id = c.add('Tabelle1!B3', 'Prüfen?', a)
    c.reply(id, 'Ja', { ...a, id: 'b', name: 'Jonas' })
    c.setResolved(id, true)
    expect(c.list()[0]).toMatchObject({ anchor: 'Tabelle1!B3', resolved: true, replies: [{ text: 'Ja' }] })
    c.focus?.(id)
    expect(seen).toEqual(['Tabelle1!B3'])
    c.remove(id)
    expect(c.list()).toEqual([])
  })
})

describe('adapter', () => {
  const fake = (): EditorApi => ({
    run() {},
    getState: () => ({ fontSize: '12pt', zoom: 1 }),
    subscribe: () => () => {},
    importFile: async () => {},
    exportFile: async () => new Blob(['x']),
    ai: { app: 'docs', tools: [], readView: () => '', execute: async () => ({ ok: true, result: '' }) },
    getStatus: () => ({}),
  })

  it.each(['docs', 'sheets', 'slides'] as const)('%s: the table names every shell command, unknown ids throw, "Folgt" is reported', async (app) => {
    const mod = app === 'docs' ? await import('./docs') : app === 'sheets' ? await import('./sheets') : await import('./slides')
    const table = (mod.commands as (x?: unknown) => Record<string, unknown>)({ on: false })
    expect(Object.keys(table).sort()).toEqual(Object.keys(EDITOR_COMMANDS[app]).sort())
    const api = wrapApi(fake(), {
      app,
      commands: table as never,
      mapState: (s) => s,
      importFormats: [],
      exportFormats: [],
      comments: shellComments(new Y.Doc()),
      follow: () => {},
    })
    expect(() => api.run('gibt.esNicht')).toThrow(/Unbekannter Befehl/)
    const unavailable = Object.keys(table).filter((k) => typeof table[k] === 'string')
    for (const id of unavailable) {
      expect(api.unavailable(id)).toBeTruthy()
      expect(() => api.run(id)).toThrow()
    }
    // Most commands are real (a handler, not a reason).
    expect(unavailable.length).toBeLessThan(Object.keys(table).length / 2)
    expect(FOLGT).toBe('Folgt')
  })

  it('reads sizes in pt', () => {
    expect(num('12pt')).toBe(12)
    expect(num('16px')).toBe(12)
    expect(num(undefined, 11)).toBe(11)
  })
})

describe('templates', () => {
  it('parses German numbers', () => {
    expect(parseGermanCell('28.400 €')).toEqual({ v: 28400, fmt: 'currency' })
    expect(parseGermanCell('15,1 %')).toEqual({ v: 0.151, fmt: 'percent' })
    expect(parseGermanCell('7,75')).toEqual({ v: 7.75, fmt: 'number' })
    expect(parseGermanCell('05.01.')).toEqual({ v: '05.01.' })
    expect(parseGermanCell('Jan')).toEqual({ v: 'Jan' })
  })

  it('builds HTML for Docs templates (lists grouped, tables with a header row)', () => {
    const html = docBlocksToHtml([
      { t: 'h1', text: 'Titel' },
      { t: 'li', text: 'a' },
      { t: 'li', text: 'b' },
      { t: 'table', rows: [['K', 'W'], ['x', '1']] },
      { t: 'right', text: 'Kiel <rechts>' },
    ])
    expect(html).toContain('<ul><li><p>a</p></li><li><p>b</p></li></ul>')
    expect(html).toContain('<th><p>K</p></th>')
    expect(html).toContain('Kiel &lt;rechts&gt;')
  })

  it('writes a sheet template with real numbers and sum formulas', async () => {
    const d = new Y.Doc()
    expect(isEmptyDoc('sheets', d)).toBe(true)
    expect(await applyTemplate('sheets', d, 'sheets-budget')).toBe(true)
    expect(isEmptyDoc('sheets', d)).toBe(false)
    const sid = d.getArray<string>('sheets').get(0)
    const cells = [...d.getMap(`cells:${sid}`).values()]
    expect(cells).toContain(28400)
    expect(cells.some((v) => typeof v === 'object' && v && 'f' in v)).toBe(true)
  })

  it('writes a slides template with several slides', async () => {
    const d = new Y.Doc()
    expect(await applyTemplate('slides', d, 'slides-workshop')).toBe(true)
    expect(isEmptyDoc('slides', d)).toBe(false)
    expect(d.getArray('order').length).toBeGreaterThanOrEqual(3)
  })

  it('ignores blank and foreign templates', async () => {
    expect(await applyTemplate('docs', new Y.Doc(), 'docs-blank')).toBe(false)
    expect(await applyTemplate('docs', new Y.Doc(), 'sheets-budget')).toBe(false)
  })
})
