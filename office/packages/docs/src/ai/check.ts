import type { Node as PMNode } from '@tiptap/pm/model'
import { collectSuggestions } from '../extensions/suggestions'

export interface Issue {
  id: string | null
  kind: string
  message: string
}

/** Measurements from the live view (pages, overflow). */
export interface LayoutMeasure {
  pages: number
  /** Blocks taller than one page (they run over the page gap). */
  tallBlocks: string[]
  /** Blocks wider than the text area (tables, code, images). */
  wideBlocks: string[]
}

const LIST = new Set(['bulletList', 'orderedList', 'taskList'])

/** Layout and content checks for the AI (cheap, text only). */
export function checkDocument(doc: PMNode, measure: LayoutMeasure | null): Issue[] {
  const issues: Issue[] = []
  let lastLevel = 0
  let emptyRun = 0
  let hasHeadings = false
  let hasToc = false
  doc.forEach((node) => {
    const id = node.attrs.bid ?? null
    const name = node.type.name
    if (name === 'heading' && !node.attrs.isTitle) {
      hasHeadings = true
      const level = node.attrs.level as number
      if (!node.textContent.trim()) issues.push({ id, kind: 'leere-ueberschrift', message: `Leere Überschrift (Ebene ${level}).` })
      if (lastLevel && level > lastLevel + 1) issues.push({ id, kind: 'gliederung', message: `Überschrift springt von Ebene ${lastLevel} auf ${level}.` })
      lastLevel = level
    }
    if (name === 'tableOfContents') hasToc = true
    if (name === 'paragraph' && node.content.size === 0) {
      emptyRun++
      if (emptyRun === 3) issues.push({ id, kind: 'leerzeilen', message: 'Drei oder mehr leere Absätze hintereinander.' })
    } else emptyRun = 0
    if (name === 'paragraph') {
      const t = node.textContent
      if (/^\s*([-*•]|\d+[.)])\s+\S/.test(t)) issues.push({ id, kind: 'falsche-liste', message: 'Absatz sieht aus wie ein Listenpunkt, ist aber keine Liste.' })
    }
    if (LIST.has(name)) {
      node.descendants((item) => {
        if ((item.type.name === 'listItem' || item.type.name === 'taskItem') && !item.textContent.trim()) {
          issues.push({ id: item.attrs.bid ?? id, kind: 'leerer-listenpunkt', message: 'Leerer Listenpunkt.' })
        }
        return true
      })
    }
    if (name === 'table') {
      const counts: number[] = []
      node.forEach((row) => {
        let c = 0
        row.forEach((cell) => (c += cell.attrs.colspan ?? 1))
        counts.push(c)
      })
      if (new Set(counts).size > 1) issues.push({ id, kind: 'tabelle', message: `Zeilen haben unterschiedlich viele Spalten (${[...new Set(counts)].join(', ')}).` })
      let empty = 0
      node.descendants((c) => {
        if ((c.type.name === 'tableCell' || c.type.name === 'tableHeader') && !c.textContent.trim()) empty++
        return c.type.name === 'table' || c.type.name === 'tableRow'
      })
      if (empty) issues.push({ id, kind: 'tabelle-leer', message: `${empty} leere Tabellenzelle(n).` })
    }
    if (name === 'image') {
      if (!node.attrs.alt) issues.push({ id, kind: 'bild-alt', message: 'Bild ohne Alternativtext.' })
      if ((node.attrs.width ?? 0) > 602) issues.push({ id, kind: 'bild-breit', message: 'Bild ist breiter als der Textbereich.' })
    }
  })
  doc.descendants((node) => {
    if (node.isText) {
      for (const m of node.marks) {
        if (m.type.name === 'link') {
          const href = String(m.attrs.href ?? '')
          if (!/^(https?:|mailto:|tel:|#)/i.test(href)) issues.push({ id: null, kind: 'link', message: `Link ohne gültiges Ziel: „${href}“.` })
        }
      }
    }
    return true
  })
  if (hasToc && !hasHeadings) issues.push({ id: null, kind: 'inhaltsverzeichnis', message: 'Inhaltsverzeichnis, aber keine Überschriften.' })
  if (measure) {
    for (const id of measure.tallBlocks) issues.push({ id, kind: 'ueberlauf', message: 'Block ist höher als eine Seite und läuft über den Seitenrand.' })
    for (const id of measure.wideBlocks) issues.push({ id, kind: 'zu-breit', message: 'Block ist breiter als der Textbereich.' })
  }
  const sugg = collectSuggestions(doc)
  if (sugg.length) issues.push({ id: null, kind: 'vorschlaege', message: `${sugg.length} offene Vorschläge (annehmen oder ablehnen).` })
  return issues
}

export function formatIssues(issues: Issue[]): string {
  if (!issues.length) return 'Keine Probleme gefunden.'
  return `${issues.length} Hinweis(e):\n` + issues.map((i) => `- ${i.id ? `[${i.id}] ` : ''}${i.message}`).join('\n')
}
