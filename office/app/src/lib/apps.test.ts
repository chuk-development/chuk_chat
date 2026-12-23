import { describe, expect, it } from 'vitest'

import { IMPORT_ACCEPT, routeImport } from './apps'
import { formatRelative, DICTIONARIES } from './i18n'
import { TEMPLATES, templatesFor } from './templates'

describe('import routing', () => {
  it.each([
    ['Angebot.docx', 'docs', 'docx', 'Angebot'],
    ['brief.odt', 'docs', 'odt', 'brief'],
    ['README.md', 'docs', 'md', 'README'],
    ['Budget 2027.xlsx', 'sheets', 'xlsx', 'Budget 2027'],
    ['tabelle.ods', 'sheets', 'ods', 'tabelle'],
    ['export.CSV', 'sheets', 'csv', 'export'],
    ['Deck.pptx', 'slides', 'pptx', 'Deck'],
  ])('%s opens in %s', (name, app, format, title) => {
    expect(routeImport(name)).toEqual({ app, format, title })
  })

  it('rejects other formats', () => {
    expect(routeImport('folien.odp')).toBeNull()
    expect(routeImport('bild.png')).toBeNull()
    expect(routeImport('noext')).toBeNull()
  })

  it('accepts exactly the import formats the editors read', () => {
    expect(IMPORT_ACCEPT.split(',').sort()).toEqual(['.csv', '.docx', '.html', '.md', '.ods', '.odt', '.pptx', '.txt', '.xlsx'])
  })
})

describe('templates', () => {
  it('has six templates per app with preview data', () => {
    for (const app of ['docs', 'sheets', 'slides'] as const) {
      const list = templatesFor(app)
      expect(list.length).toBe(6)
      for (const t of list) expect(t.doc ?? t.sheet ?? t.slide, t.id).toBeTruthy()
    }
    expect(new Set(TEMPLATES.map((t) => t.id)).size).toBe(TEMPLATES.length)
  })
})

describe('i18n', () => {
  it('English has every German key', () => {
    expect(Object.keys(DICTIONARIES.en).sort()).toEqual(Object.keys(DICTIONARIES.de).sort())
    for (const v of Object.values(DICTIONARIES.en)) expect(v.length).toBeGreaterThan(0)
  })

  it('formats relative times', () => {
    const now = new Date(2026, 11, 23, 12, 0).getTime()
    expect(formatRelative(now - 10_000, 'de', now)).toBe('gerade eben')
    expect(formatRelative(now - 5 * 60_000, 'de', now)).toBe('vor 5 Minuten')
    expect(formatRelative(new Date(2026, 11, 23, 8, 15).getTime(), 'de', now)).toBe('heute, 08:15')
    expect(formatRelative(new Date(2026, 11, 22, 14, 12).getTime(), 'de', now)).toBe('gestern, 14:12')
    expect(formatRelative(new Date(2026, 11, 22, 14, 12).getTime(), 'en', now)).toBe('yesterday, 14:12')
  })
})
