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
    // Round 2 of the packages: only what a package says it does not do is left, each with its reason (no "Folgt").
    expect(unavailable.sort()).toEqual({ docs: ['layout.bringForward', 'layout.group'], sheets: ['review.spelling'], slides: [] as string[] }[app])
    for (const id of unavailable) expect(table[id]).not.toBe(FOLGT)
    expect(FOLGT).toBe('Folgt')
  })

  it.each(['docs', 'sheets', 'slides'] as const)('%s: every former "Folgt" id reaches the package under its app id', async (app) => {
    const mod = app === 'docs' ? await import('./docs') : app === 'sheets' ? await import('./sheets') : await import('./slides')
    const table = (mod.commands as (x?: unknown) => Record<string, unknown>)({ on: false })
    const ran: string[] = []
    const pkg = { ...fake(), run: (c: string) => void ran.push(c), getState: () => ({ fontSize: '12pt', zoom: 1, selection: ['e1'], orientation: 'portrait', sheets: [{ id: 's1' }], image: { wrap: 'inline' } }) }
    const api = wrapApi(pkg, { app, commands: table as never, mapState: (s) => s, importFormats: [], exportFormats: [], comments: shellComments(new Y.Doc()), follow: () => {} })
    const direct: Record<string, string[]> = {
      docs: ['format.painter', 'paragraph.multilevelList', 'paragraph.showMarks', 'insert.coverPage', 'insert.blankPage', 'insert.textbox', 'insert.header', 'insert.footer', 'insert.date', 'layout.lineNumbers', 'layout.orientation', 'references.updateToc', 'references.bibliography', 'review.trackChanges', 'review.accept', 'review.reject', 'view.ruler', 'view.gridlines', 'view.navigation', 'view.focus'],
      sheets: ['format.painter', 'insert.link', 'insert.image', 'insert.table', 'insert.symbol', 'style.asTable', 'style.cell', 'style.conditional', 'cells.format', 'insert.pivot', 'insert.sparkline', 'insert.function', 'formula.financial', 'formula.nameManager', 'formula.tracePrecedents', 'formula.showFormulas', 'data.get', 'data.sort', 'data.textToColumns', 'data.removeDuplicates', 'data.validation', 'data.group', 'page.margins', 'page.printArea', 'page.gridlines', 'review.protectSheet', 'review.protectWorkbook', 'view.gridlines', 'view.formulaBar', 'view.headings'],
      slides: ['format.painter', 'format.clear', 'insert.symbol', 'review.spelling', 'slide.section', 'arrange.quickStyle', 'insert.footer', 'insert.slideNumber', 'insert.video', 'insert.icon', 'design.variant', 'design.slideSize', 'design.background', 'transition.set', 'transition.preview', 'transition.onClick', 'transition.applyAll', 'animation.set', 'animation.preview', 'animation.pane', 'show.setup', 'show.rehearse', 'view.ruler', 'view.gridlines'],
    }
    for (const id of direct[app]) {
      ran.length = 0
      api.run(id, id === 'transition.set' || id === 'animation.set' ? { value: 'fade' } : undefined)
      expect(ran, id).toContain(id)
    }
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

describe('wrapApi snapshot', () => {
  it('keeps the same snapshot while the package notifies without a change (no render loop)', async () => {
    const { wrapApi, sameState } = await import('./adapter')
    const { EDITOR_COMMANDS } = await import('@/commands/maps')
    const listeners = new Set<() => void>()
    let bold = false
    let words = 3
    const pkg = {
      run: () => {},
      getState: () => ({ bold, comments: [], selection: { a: 1 } }),
      subscribe: (l: () => void) => (listeners.add(l), () => listeners.delete(l)),
      importFile: async () => {},
      exportFile: async () => new Blob(),
      ai: { app: 'docs', tools: [], readView: () => '', execute: async () => ({ ok: true, result: '' }) },
      getStatus: () => ({ words }),
    }
    const commands = Object.fromEntries(Object.keys(EDITOR_COMMANDS.docs).map((k) => [k, () => {}]))
    const api = wrapApi(pkg as never, { app: 'docs', commands, mapState: (s) => ({ bold: !!s.bold, sel: s.selection }), importFormats: [], exportFormats: [], comments: {} as never, follow: () => {} })
    let calls = 0
    api.subscribe(() => calls++)
    const first = api.getState()
    for (let i = 0; i < 20; i++) listeners.forEach((l) => l())
    await new Promise((r) => setTimeout(r, 0))
    expect(api.getState()).toBe(first)
    expect(calls).toBe(0)
    bold = true
    listeners.forEach((l) => l())
    await new Promise((r) => setTimeout(r, 0))
    expect(api.getState()).not.toBe(first)
    expect(api.getState().bold).toBe(true)
    expect(calls).toBe(1)
    // A status change (word count) is a change too.
    const second = api.getState()
    words = 4
    listeners.forEach((l) => l())
    await new Promise((r) => setTimeout(r, 0))
    expect(api.getState()).not.toBe(second)
    expect(calls).toBe(2)
    expect(sameState({ a: [1, { b: 2 }] }, { a: [1, { b: 2 }] })).toBe(true)
    expect(sameState({ a: 1 }, { a: 1, b: undefined })).toBe(false)
  })
})
