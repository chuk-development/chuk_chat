/*
 * "Was möchten Sie tun?": every ribbon command of the current app plus the
 * shell commands, searchable by label (German and English), tab, group and id.
 * Used by the title bar search and the command palette (Alt+Q).
 */
import type { LucideIcon } from 'lucide-react'

import type { AppId } from '@/integration/types'
import { APPS } from '@/lib/apps'
import { plainLabel, trLabel } from '@/lib/i18n'
import type { Language } from '@/stores/settings'

import { findCommand, SHELL_COMMANDS } from './maps'
import { RIBBONS, flattenGroup, type RItem } from './ribbon'

export interface PaletteEntry {
  key: string
  cmd: string
  args?: unknown
  /** Label in the current language. */
  label: string
  /** "Start › Schriftart" in the current language. */
  path: string
  icon?: LucideIcon
  shortcut?: string
  /** Lower-case search text: both languages, tab, group, id. */
  hay: string
}

const norm = (s: string) =>
  s
    .toLocaleLowerCase('de')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/ß/g, 'ss')

function push(out: Map<string, PaletteEntry>, e: Omit<PaletteEntry, 'key' | 'hay'> & { de: string; extra?: string }) {
  const key = `${e.cmd}:${JSON.stringify(e.args ?? null)}`
  if (out.has(key)) return
  const hay = norm([e.label, e.de, trLabel(e.de, 'en'), e.path, e.cmd, e.extra ?? '', e.extra ? trLabel(e.extra, 'en') : ''].join(' '))
  out.set(key, { key, cmd: e.cmd, args: e.args, label: e.label, path: e.path, icon: e.icon, shortcut: e.shortcut, hay })
}

/** Every command a person can run from the ribbon of this app, plus file, panes and zoom. */
export function paletteEntries(app: AppId, lang: Language): PaletteEntry[] {
  const out = new Map<string, PaletteEntry>()
  const tr = (s: string) => trLabel(s, lang)
  for (const tab of APPS[app].tabs) {
    if (tab === 'Datei') continue
    for (const group of RIBBONS[app][tab] ?? []) {
      const path = `${tr(tab)} › ${tr(group.label)}`
      for (const it of flattenGroup(group)) addItem(out, app, it, path, tr)
    }
  }
  const file = tr('Datei')
  for (const def of Object.values(SHELL_COMMANDS)) {
    const path = def.id.startsWith('file.') ? file : def.id.startsWith('pane.') ? tr('Ansicht') : def.id.startsWith('ai.') ? tr('KI') : tr('Ansicht')
    push(out, { cmd: def.id, label: tr(def.label), de: def.label, path, icon: def.icon, shortcut: def.shortcut })
  }
  return [...out.values()]
}

function addItem(out: Map<string, PaletteEntry>, app: AppId, it: RItem, path: string, tr: (s: string) => string) {
  const def = findCommand(app, it.cmd)
  if (!def) return
  const base = 'label' in it && it.label ? it.label : def.label
  if (it.k === 'select') {
    if (typeof it.options[0]?.value === 'number') {
      push(out, { cmd: it.cmd, label: tr(base), de: base, path, icon: def.icon })
      return
    }
    for (const o of it.options) push(out, { cmd: it.cmd, args: { value: o.value }, label: `${tr(plainLabel(base))}: ${tr(o.label)}`, de: `${plainLabel(base)}: ${o.label}`, path, icon: def.icon })
    return
  }
  if (it.k === 'align') {
    for (const o of it.options) push(out, { cmd: it.cmd, args: { value: o.value }, label: tr(o.label), de: o.label, path, icon: o.icon, extra: def.label })
    return
  }
  if (it.k === 'styles') {
    for (const s of it.styles) push(out, { cmd: it.cmd, args: { value: s.value }, label: `${tr(def.label)}: ${tr(s.name)}`, de: `${def.label}: ${s.name}`, path, icon: def.icon })
    if (it.more) {
      const more = findCommand(app, it.more)
      if (more) push(out, { cmd: more.id, label: tr(more.label), de: more.label, path, icon: more.icon })
    }
    return
  }
  const args = 'args' in it ? it.args : it.k === 'color' ? { value: it.color } : undefined
  const icon = ('icon' in it && it.icon) || def.icon
  push(out, { cmd: it.cmd, args, label: tr(plainLabel(base)), de: plainLabel(base), path, icon, shortcut: def.shortcut, extra: def.label })
}

/**
 * Rank entries for a query: label starts with the query, then a word of the
 * label starts with it, then the label contains it, then any search text
 * (other language, tab, group, id) contains every word.
 */
export function searchEntries(entries: PaletteEntry[], query: string, limit = 50): PaletteEntry[] {
  const q = norm(query.trim())
  if (!q) return entries.slice(0, limit)
  const words = q.split(/\s+/).filter(Boolean)
  const scored: { e: PaletteEntry; s: number }[] = []
  for (const e of entries) {
    const l = norm(e.label)
    let s = 0
    if (l.startsWith(q)) s = 100
    else if (l.split(/[\s:›/-]+/).some((w) => w.startsWith(q))) s = 80
    else if (l.includes(q)) s = 60
    else if (words.every((w) => e.hay.includes(w))) s = 30
    if (s === 0) continue
    s -= Math.min(20, l.length / 10)
    scored.push({ e, s })
  }
  return scored
    .sort((a, b) => b.s - a.s || a.e.label.localeCompare(b.e.label, 'de'))
    .slice(0, limit)
    .map((x) => x.e)
}
