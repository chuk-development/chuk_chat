/*
 * Placeholder EditorApi: implements the command map of one app without a real
 * editor. Toggle commands flip their state key, value commands store
 * args.value, everything is logged (window.__chukOffice.commandLog in dev).
 */
import { EDITOR_COMMANDS, INITIAL_STATE } from '@/commands/maps'
import { findTemplate } from '@/lib/templates'

import type { AppId, EditorApi } from '../types'

export interface CommandCall {
  app: AppId
  command: string
  args?: unknown
  at: number
}

export const commandLog: CommandCall[] = []

if (typeof window !== 'undefined' && (import.meta.env?.DEV || import.meta.env?.MODE === 'e2e')) {
  const w = window as unknown as { __chukOffice?: Record<string, unknown> }
  w.__chukOffice = { ...w.__chukOffice, commandLog }
}

export class NotAvailableError extends Error {
  constructor(what: string) {
    super(`${what} ist im Platzhalter-Editor noch nicht verfügbar`)
    this.name = 'NotAvailableError'
  }
}

function statusFor(app: AppId, template: string, state: Record<string, unknown>): Record<string, string | number> {
  const t = findTemplate(template)
  const lang = 'Deutsch (Deutschland)'
  if (app === 'docs') {
    if (template === 'docs-offer') return { page: 1, pages: 3, words: 412, language: lang }
    const words = (t?.doc ?? []).reduce((n, b) => n + ('text' in b ? b.text.split(/\s+/).length : 'rows' in b ? b.rows.flat().length : 0), 0)
    return { page: 1, pages: 1, words, language: lang }
  }
  if (app === 'sheets') {
    if (template === 'sheets-budget') return { mode: 'Bereit', average: '34.358 €', count: 12, sum: '412.300 €', language: lang }
    return { mode: 'Bereit', language: lang }
  }
  const slides = template === 'slides-roadmap' ? 6 : t ? 2 : 1
  return { slide: Number(state.slide ?? (template === 'slides-roadmap' ? 2 : 1)), slides, language: lang }
}

function textExport(title: string, template: string, format: string): Blob | null {
  const t = findTemplate(template)
  const lines: string[] = []
  if (t?.doc) {
    for (const b of t.doc) {
      if (b.t === 'table') lines.push(...b.rows.map((r) => (format === 'md' ? `| ${r.join(' | ')} |` : r.join('\t'))))
      else if ('text' in b) lines.push(format === 'md' ? (b.t === 'h1' ? `# ${b.text}` : b.t === 'h2' ? `## ${b.text}` : b.t === 'li' ? `- ${b.text}` : b.text) : b.text)
    }
  } else if (t?.sheet) {
    for (const r of [t.sheet.header, ...t.sheet.rows]) lines.push(r.map((c) => (/[;"\n]/.test(c) ? `"${c.replace(/"/g, '""')}"` : c)).join(';'))
  }
  if (lines.length === 0) lines.push(title)
  const body = lines.join('\n')
  switch (format) {
    case 'md':
      return new Blob([body + '\n'], { type: 'text/markdown' })
    case 'txt':
      return new Blob([body + '\n'], { type: 'text/plain' })
    case 'csv':
      return new Blob([body + '\n'], { type: 'text/csv' })
    case 'html':
      return new Blob([`<!doctype html><meta charset="utf-8"><title>${title}</title><pre>${body.replace(/</g, '&lt;')}</pre>`], { type: 'text/html' })
    default:
      return null
  }
}

export interface PlaceholderApi extends EditorApi {
  /** Template id the placeholder shows. */
  template: string
}

export function createPlaceholderApi(app: AppId, template: string, title: () => string): PlaceholderApi {
  const map = EDITOR_COMMANDS[app]
  const state: Record<string, unknown> = { ...INITIAL_STATE[app] }
  const listeners = new Set<() => void>()
  let snapshot = { ...state }
  const emit = () => {
    snapshot = { ...state }
    listeners.forEach((l) => l())
  }
  return {
    template,
    run(command, args) {
      const def = map[command]
      if (!def) throw new Error(`Unbekannter Befehl für ${app}: ${command}`)
      commandLog.push({ app, command, args, at: Date.now() })
      const a = (args ?? {}) as { value?: unknown }
      if (def.kind === 'toggle' && def.state) state[def.state] = !state[def.state]
      else if (def.kind === 'value' && def.state) state[def.state] = a.value
      if (command === 'format.fontGrow') state.fontSize = Number(state.fontSize ?? 11) + 1
      if (command === 'format.fontShrink') state.fontSize = Math.max(1, Number(state.fontSize ?? 11) - 1)
      if (command === 'slide.new') state.slide = Number(state.slide ?? 1) + 1
      emit()
    },
    getState: () => snapshot,
    subscribe(listener) {
      listeners.add(listener)
      return () => listeners.delete(listener)
    },
    async importFile(data, format) {
      state.importedFormat = format
      state.importedBytes = data.byteLength
      emit()
    },
    async exportFile(format) {
      const blob = textExport(title(), template, format)
      if (!blob) throw new NotAvailableError(`Export als ${format.toUpperCase()}`)
      return blob
    },
    ai: {
      app,
      tools: [],
      readView: () => '',
      execute: async () => ({ ok: false, result: 'Platzhalter: keine KI-Werkzeuge' }),
    },
    getStatus: () => statusFor(app, template, state),
  }
}
