/*
 * Round 3 logic: mentions, i18n completeness (UI strings and every ribbon
 * label), notifications, the command palette, print helpers, links.
 */
import { beforeEach, describe, expect, it } from 'vitest'

import { EDITOR_COMMANDS, SHELL_COMMANDS, VIEW_MODES } from '@/commands/maps'
import { paletteEntries, searchEntries } from '@/commands/palette'
import { RIBBONS, flattenGroup } from '@/commands/ribbon'
import { CONTEXT_MENUS } from '@/components/shell/EditorContextMenu'
import { parseCsv, printArea, tableHtml } from '@/integration/print'
import { APPS } from '@/lib/apps'
import { DICTIONARIES, formatBytes, plainLabel, translate, trLabel } from '@/lib/i18n'
import { RIBBON_EN } from '@/lib/i18n/ribbon.en'
import { mentionQuery, mentionsPerson, parseMentions, splitMentions } from '@/lib/mentions'
import { endOfDay, isExpired, isoDay } from '@/stores/links'
import { addNotifications, clearNotifications, deriveCommentNotifications, markAllRead, markRead, notificationsStore, resetNotificationsForTests, shareNotification, unreadCount } from '@/stores/notifications'
import type { CommentThread } from '@/integration/comments'

describe('mentions', () => {
  it('finds known full names first, else one word', () => {
    expect(parseMentions('Hallo @Anna Berg, kannst du', ['Anna Berg', 'Jonas Keller'])).toEqual(['Anna Berg'])
    expect(parseMentions('@Jonas bitte prüfen')).toEqual(['Jonas'])
    expect(parseMentions('mail an test@beispiel.de')).toEqual(['beispiel.de'])
    expect(parseMentions('kein Name')).toEqual([])
  })
  it('knows when a person is meant (full name, first name, editor list)', () => {
    expect(mentionsPerson('@Anna Berg schau mal', 'Anna Berg')).toBe(true)
    expect(mentionsPerson('@anna schau mal', 'Anna Berg')).toBe(true)
    expect(mentionsPerson('@Annabell schau mal', 'Anna Berg')).toBe(false)
    expect(mentionsPerson('ohne', 'Anna Berg', ['Anna Berg'])).toBe(true)
    expect(mentionsPerson('@Anna', '')).toBe(false)
  })
  it('splits text for highlighting and finds the query at the caret', () => {
    expect(splitMentions('Hi @Anna Berg!', ['Anna Berg'])).toEqual([
      { text: 'Hi ', mention: false },
      { text: '@Anna Berg', mention: true },
      { text: '!', mention: false },
    ])
    expect(mentionQuery('Hallo @An', 9)).toEqual({ query: 'An', start: 6 })
    expect(mentionQuery('@', 1)).toEqual({ query: '', start: 0 })
    expect(mentionQuery('Hallo Anna', 10)).toBeNull()
  })
})

describe('i18n', () => {
  it('English has every key, no empty strings, the same placeholders', () => {
    const de = DICTIONARIES.de
    const en = DICTIONARIES.en
    expect(Object.keys(en).sort()).toEqual(Object.keys(de).sort())
    for (const k of Object.keys(de) as (keyof typeof de)[]) {
      expect(en[k].trim().length, k).toBeGreaterThan(0)
      const ph = (s: string) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort()
      expect(ph(en[k]), k).toEqual(ph(de[k]))
    }
  })
  it('fills placeholders', () => {
    expect(translate('de', 'share.title', { title: 'Plan' })).toBe('„Plan“ teilen')
    expect(translate('en', 'share.title', { title: 'Plan' })).toBe('Share "Plan"')
  })
  it('every ribbon, command, tab, group and view label has English', () => {
    const labels = new Set<string>()
    for (const c of [...Object.values(SHELL_COMMANDS), ...Object.values(EDITOR_COMMANDS.docs), ...Object.values(EDITOR_COMMANDS.sheets), ...Object.values(EDITOR_COMMANDS.slides)]) labels.add(c.label)
    for (const app of ['docs', 'sheets', 'slides'] as const) {
      for (const tab of APPS[app].tabs) labels.add(tab)
      for (const m of VIEW_MODES[app]) labels.add(m.label)
      for (const groups of Object.values(RIBBONS[app]))
        for (const g of groups) {
          labels.add(g.label)
          for (const it of flattenGroup(g)) {
            if ('label' in it && it.label) labels.add(it.label)
            if (it.k === 'select' && typeof it.options[0]?.value === 'string') for (const o of it.options) labels.add(o.label)
            if (it.k === 'align') for (const o of it.options) labels.add(o.label)
            if (it.k === 'styles') for (const s of it.styles) labels.add(s.name)
          }
        }
    }
    for (const e of Object.values(CONTEXT_MENUS)) void e
    const missing = [...labels].map(plainLabel).filter((l) => !/^\d/.test(l) && !(l in RIBBON_EN))
    expect(missing).toEqual([])
    expect(trLabel('KI-\nAssistent', 'en')).toBe('AI Assistant')
    expect(trLabel('Neue-\nFolie', 'de')).toBe('Neue-\nFolie')
    expect(plainLabel('Seiten-\nränder')).toBe('Seitenränder')
  })
  it('formats bytes per language', () => {
    expect(formatBytes(1536, 'de')).toBe('1,5 KB')
    expect(formatBytes(1536, 'en')).toBe('1.5 KB')
    expect(formatBytes(12, 'en')).toBe('12 B')
  })
})

const author = (id: string, name: string) => ({ id, name, color: '#000' })
const thread = (p: Partial<CommentThread> & { id: string }): CommentThread => ({ anchor: 'x', author: author('u-a', 'Anna Berg'), text: '', createdAt: 1, resolved: false, replies: [], ...p })

describe('notifications', () => {
  beforeEach(() => {
    localStorage.clear()
    resetNotificationsForTests()
    notificationsStore.set({ userId: 'u-me' })
  })
  const me = { id: 'u-me', name: 'Lena Vogt' }
  const doc = { id: 'd1', title: 'Plan', app: 'docs' as const, mine: true }

  it('derives mentions, replies to my threads and new comments in my documents', () => {
    const list = deriveCommentNotifications(
      [
        thread({ id: 't1', text: '@Lena bitte prüfen' }),
        thread({ id: 't2', author: author('u-me', 'Lena Vogt'), text: 'Meine Frage', replies: [{ id: 'r1', author: author('u-j', 'Jonas'), text: 'Antwort', createdAt: 5 }] }),
        thread({ id: 't3', text: 'Allgemein' }),
        thread({ id: 't4', author: author('u-me', 'Lena Vogt'), text: 'ich selbst' }),
        thread({ id: 't5', text: 'x', replies: [{ id: 'r2', author: author('u-me', 'Lena Vogt'), text: 'mit dabei', createdAt: 2 }, { id: 'r3', author: author('u-j', 'Jonas'), text: 'weiter', createdAt: 3 }] }),
      ],
      me,
      doc,
    )
    const ids = list.map((n) => `${n.kind}:${n.id.split(':').slice(2).join(':')}`)
    expect(ids).toEqual(['mention:t1', 'reply:t2:r1', 'comment:t3', 'comment:t5', 'reply:t5:r3'])
    // Not my document: no plain "new comment" notifications.
    expect(deriveCommentNotifications([thread({ id: 't3', text: 'Allgemein' })], me, { ...doc, mine: false })).toEqual([])
  })

  it('adds each notification once (also after clearing), marks read, persists per person', () => {
    const n = deriveCommentNotifications([thread({ id: 't1', text: '@Lena hallo' })], me, doc)
    expect(addNotifications(n)).toHaveLength(1)
    expect(addNotifications(n)).toHaveLength(0)
    expect(unreadCount(notificationsStore.get().items)).toBe(1)
    markRead(n[0].id)
    expect(unreadCount(notificationsStore.get().items)).toBe(0)
    addNotifications([shareNotification({ id: 'd2', title: 'Budget', app: 'sheets' }, author('u-j', 'Jonas'))])
    markAllRead()
    expect(unreadCount(notificationsStore.get().items)).toBe(0)
    clearNotifications()
    expect(addNotifications(n)).toHaveLength(0)
    expect(JSON.parse(localStorage.getItem('chuk-office.notifications.v1.u-me')!).seen).toContain(n[0].id)
  })
})

describe('command palette', () => {
  it('lists every ribbon command of the app and the shell commands', () => {
    const e = paletteEntries('docs', 'de')
    const cmds = new Set(e.map((x) => x.cmd))
    for (const groups of Object.values(RIBBONS.docs)) for (const g of groups) for (const it of flattenGroup(g)) expect(cmds.has(it.cmd), it.cmd).toBe(true)
    for (const id of Object.keys(SHELL_COMMANDS)) expect(cmds.has(id), id).toBe(true)
    expect(new Set(e.map((x) => x.key)).size).toBe(e.length)
  })
  it('ranks label prefix first and finds by English, tab or id', () => {
    const de = paletteEntries('docs', 'de')
    expect(searchEntries(de, 'fett')[0].cmd).toBe('format.bold')
    expect(searchEntries(de, 'bold')[0].cmd).toBe('format.bold')
    expect(searchEntries(de, 'kursiv')[0].cmd).toBe('format.italic')
    expect(searchEntries(de, 'uberschrift 1').some((x) => x.cmd === 'style.apply')).toBe(true)
    expect(searchEntries(de, 'zentriert')[0].args).toEqual({ value: 'center' })
    const en = paletteEntries('slides', 'en')
    expect(searchEntries(en, 'new slide')[0].cmd).toBe('slide.new')
    expect(searchEntries(en, 'neue folie')[0].cmd).toBe('slide.new')
    expect(searchEntries(de, 'qqqqqq')).toEqual([])
    // The command's own name counts too (the Insert tab calls it only "Kommentar").
    expect(searchEntries(paletteEntries('docs', 'en'), 'new comment')[0].cmd).toBe('insert.comment')
  })
})

describe('print helpers', () => {
  it('parses the CSV export (quotes, BOM, semicolons) and trims the print area', () => {
    const rows = parseCsv('\uFEFFName;Wert;;\r\n"A; B";"1,5"\r\n;;;\r\n')
    expect(rows[0]).toEqual(['Name', 'Wert', '', ''])
    expect(rows[1]).toEqual(['A; B', '1,5'])
    expect(printArea(rows)).toEqual([
      ['Name', 'Wert'],
      ['A; B', '1,5'],
    ])
  })
  it('builds a printable table (escaped, numbers right, landscape)', () => {
    const html = tableHtml('Budget <2027>', [
      ['Monat', 'Umsatz'],
      ['Jan', '28.400 €'],
    ])
    expect(html).toContain('<title>Budget &lt;2027&gt;</title>')
    expect(html).toContain('size: A4 landscape')
    expect(html).toContain('<td class="n">28.400 €</td>')
    expect(html).toContain('<th>Monat</th>')
  })
})

describe('link expiry', () => {
  it('ends at the end of the chosen day and knows when it passed', () => {
    const end = endOfDay('2027-01-31')
    expect(new Date(end).getDate()).toBe(31)
    expect(new Date(end).getHours()).toBe(23)
    expect(isoDay(end)).toBe('2027-01-31')
    expect(isExpired({ expiresAt: end }, end - 1)).toBe(false)
    expect(isExpired({ expiresAt: end }, end + 1)).toBe(true)
    expect(isExpired({ expiresAt: null })).toBe(false)
  })
})
