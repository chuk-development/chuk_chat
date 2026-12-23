import { describe, expect, it } from 'vitest'

import { CONTEXT_MENUS } from '@/components/shell/EditorContextMenu'
import { createPlaceholderApi } from '@/integration/placeholders/api'
import { APP_ORDER, APPS } from '@/lib/apps'

import { EDITOR_COMMANDS, findCommand, INITIAL_STATE, SHELL_COMMANDS, VIEW_MODES } from './maps'
import { flattenGroup, PHONE_TOOLBAR, RIBBONS } from './ribbon'
import { commandForEvent, matches, parseShortcut, shortcutCommands, shortcutLabel } from './shortcuts'

describe('command maps', () => {
  it.each(APP_ORDER)('%s: every command has an id, label, icon and a state key when it needs one', (app) => {
    for (const [id, c] of Object.entries({ ...EDITOR_COMMANDS[app], ...SHELL_COMMANDS })) {
      expect(c.id).toBe(id)
      expect(c.label.length).toBeGreaterThan(1)
      expect(c.icon, id).toBeTruthy()
      if (c.kind !== 'action') expect(c.state, id).toBeTruthy()
      expect(id).toMatch(/^[a-z]+\.[a-zA-Z0-9]+$/)
    }
  })

  it('editor maps never reuse shell ids', () => {
    for (const app of APP_ORDER) for (const id of Object.keys(EDITOR_COMMANDS[app])) expect(SHELL_COMMANDS[id], id).toBeUndefined()
  })

  it.each(APP_ORDER)('%s: the ribbon has every Office tab (Datei = backstage)', (app) => {
    const tabs = APPS[app].tabs.filter((t) => t !== 'Datei')
    expect(Object.keys(RIBBONS[app]).sort()).toEqual([...tabs].sort())
    for (const t of tabs) expect(RIBBONS[app][t].length, `${app}/${t}`).toBeGreaterThanOrEqual(2)
  })

  it.each(APP_ORDER)('%s: every ribbon, context menu and phone control names a known command', (app) => {
    for (const [tab, groups] of Object.entries(RIBBONS[app]))
      for (const g of groups) {
        expect(g.label).toBeTruthy()
        for (const it of flattenGroup(g)) {
          expect(findCommand(app, it.cmd), `${app}/${tab}/${g.label}: ${it.cmd}`).toBeTruthy()
          if (it.k === 'styles' && it.more) expect(findCommand(app, it.more)).toBeTruthy()
        }
      }
    for (const e of CONTEXT_MENUS[app]) if (e !== '-') expect(findCommand(app, e[0]), e[0]).toBeTruthy()
    for (const it of PHONE_TOOLBAR[app]) expect(findCommand(app, it.cmd), it.cmd).toBeTruthy()
  })

  it.each(APP_ORDER)('%s: toggle and value state keys exist in the initial state where the ribbon reads them', (app) => {
    const used = new Set<string>()
    for (const groups of Object.values(RIBBONS[app])) for (const g of groups) for (const it of flattenGroup(g)) used.add(it.cmd)
    for (const id of ['format.bold', 'format.italic', 'format.underline', 'format.fontFamily', 'format.fontSize']) {
      const st = EDITOR_COMMANDS[app][id].state!
      expect(INITIAL_STATE[app], `${app}: ${st}`).toHaveProperty(st)
    }
    expect(INITIAL_STATE[app].zoom).toBe(100)
    expect(VIEW_MODES[app].map((m) => m.value)).toContain(INITIAL_STATE[app].viewMode)
  })

  it.each(APP_ORDER)('%s: no two commands share a shortcut', (app) => {
    const seen = new Map<string, string>()
    for (const c of shortcutCommands(app)) {
      const k = c.shortcut!.toLowerCase()
      expect(seen.get(k), `${c.id} vs ${seen.get(k)}`).toBeUndefined()
      seen.set(k, c.id)
    }
  })
})

describe('shortcuts', () => {
  const ev = (key: string, mods: Partial<{ ctrlKey: boolean; metaKey: boolean; shiftKey: boolean; altKey: boolean }> = {}) => ({ key, ctrlKey: false, metaKey: false, shiftKey: false, altKey: false, ...mods })

  it('parses and labels', () => {
    expect(parseShortcut('Mod+Shift+L')).toEqual({ mod: true, shift: true, alt: false, key: 'l' })
    expect(parseShortcut('Mod+=').key).toBe('=')
    expect(shortcutLabel('Mod+B', false)).toBe('Strg+B')
    expect(shortcutLabel('Mod+Shift+L', true)).toBe('⌘⇧L')
  })

  it('maps key events to commands (Ctrl on Linux/Windows, Cmd on macOS)', () => {
    expect(commandForEvent('docs', ev('b', { ctrlKey: true }), false)?.id).toBe('format.bold')
    expect(commandForEvent('docs', ev('b', { metaKey: true }), true)?.id).toBe('format.bold')
    expect(commandForEvent('docs', ev('b', { metaKey: true }), false)).toBeUndefined()
    expect(commandForEvent('docs', ev('s', { ctrlKey: true }), false)?.id).toBe('file.save')
    expect(commandForEvent('docs', ev('f', { ctrlKey: true }), false)?.id).toBe('view.focusSearch')
    expect(commandForEvent('docs', ev('k', { ctrlKey: true }), false)?.id).toBe('insert.link')
    expect(commandForEvent('docs', ev('p', { ctrlKey: true }), false)?.id).toBe('file.print')
    expect(commandForEvent('docs', ev('z', { ctrlKey: true }), false)?.id).toBe('edit.undo')
    expect(commandForEvent('docs', ev('y', { ctrlKey: true }), false)?.id).toBe('edit.redo')
    expect(commandForEvent('docs', ev('Z', { ctrlKey: true, shiftKey: true }), false)?.id).toBe('edit.redo')
    expect(commandForEvent('sheets', ev('L', { ctrlKey: true, shiftKey: true }), false)?.id).toBe('data.filter')
    expect(commandForEvent('slides', ev('m', { ctrlKey: true }), false)?.id).toBe('slide.new')
    // Native clipboard keys stay with the browser/editor.
    expect(commandForEvent('docs', ev('c', { ctrlKey: true }), false)).toBeUndefined()
    expect(commandForEvent('docs', ev('b'), false)).toBeUndefined()
  })

  it('accepts shifted symbols', () => {
    expect(matches(ev('>', { ctrlKey: true, shiftKey: true }), parseShortcut('Mod+Shift+>'), false)).toBe(true)
    expect(matches(ev('+', { ctrlKey: true }), parseShortcut('Mod+='), false)).toBe(true)
  })
})

describe('placeholder EditorApi', () => {
  it.each(APP_ORDER)('%s: runs every command of its map and rejects unknown ones', (app) => {
    const api = createPlaceholderApi(app, `${app}-blank`, () => 'Test')
    for (const [id, c] of Object.entries(EDITOR_COMMANDS[app])) api.run(id, c.kind === 'value' ? { value: 'x' } : undefined)
    expect(() => api.run('nope.nothing')).toThrow(/Unbekannter Befehl/)
    expect(() => api.run('file.save')).toThrow()
  })

  it('reflects toggles and values in getState and notifies subscribers', () => {
    const api = createPlaceholderApi('docs', 'docs-blank', () => 'Test')
    let n = 0
    const off = api.subscribe(() => n++)
    expect(api.getState().bold).toBe(false)
    api.run('format.bold')
    expect(api.getState().bold).toBe(true)
    api.run('paragraph.align', { value: 'center' })
    expect(api.getState().align).toBe('center')
    api.run('format.fontGrow')
    expect(api.getState().fontSize).toBe(12)
    off()
    api.run('format.bold')
    expect(n).toBe(3)
  })

  it('exports text formats and refuses binary ones it cannot produce', async () => {
    const api = createPlaceholderApi('docs', 'docs-offer', () => 'Angebot')
    const md = await (await api.exportFile('md')).text()
    expect(md).toContain('# Angebot: Website-Relaunch')
    await expect(api.exportFile('docx')).rejects.toThrow(/noch nicht verfügbar/)
    const csv = await (await createPlaceholderApi('sheets', 'sheets-budget', () => 'B').exportFile('csv')).text()
    expect(csv.split('\n')[0]).toBe('Monat;Umsatz;Kosten;Gewinn;Marge')
  })

  it('reports status numbers per app', () => {
    expect(createPlaceholderApi('docs', 'docs-offer', () => '').getStatus()).toMatchObject({ page: 1, pages: 3, words: 412 })
    expect(createPlaceholderApi('slides', 'slides-roadmap', () => '').getStatus()).toMatchObject({ slide: 2, slides: 6 })
    expect(createPlaceholderApi('sheets', 'sheets-budget', () => '').getStatus()).toMatchObject({ sum: '412.300 €', count: 12 })
  })
})
