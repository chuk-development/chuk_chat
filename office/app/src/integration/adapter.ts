/*
 * Turns a package EditorApi into the shell's AppEditorApi.
 *
 * The shell speaks the command ids of src/commands/maps.ts; every package
 * has its own names. Each adapter (docs.tsx, sheets.tsx, slides.tsx) gives a
 * table: shell id -> handler that calls the package, or a string with the
 * reason the command is not there yet ("Folgt"). The ribbon shows those
 * disabled with the reason as tooltip. getState() is mapped to the shell's
 * state keys and cached (the packages build a new object per call).
 */
import { toast } from 'sonner'
import { t, trLabel } from '@/lib/i18n'

import { EDITOR_COMMANDS } from '@/commands/maps'

import type { CommentsApi } from './comments'
import type { AppEditorApi, AppId, EditorApi, OfficeToolset, ToolCallContext } from './types'

export const FOLGT = 'Folgt'

export class NotAvailableError extends Error {
  constructor(what: string, reason = FOLGT) {
    super(`${what}: ${reason}`)
    this.name = 'NotAvailableError'
  }
}

export type Args = Record<string, unknown>

export interface HandlerCtx {
  /** Run a package command. */
  run(command: string, args?: unknown): void
  /** Raw package state (fresh). */
  pkgState(): Record<string, unknown>
  /** Mapped shell state. */
  state(): Record<string, unknown>
}

export type Handler = (args: Args, ctx: HandlerCtx) => void | Promise<void>

export interface AdapterSpec {
  app: AppId
  /** Every shell editor command of this app: a handler, or the reason it is not available. */
  commands: Record<string, Handler | string>
  mapState(pkg: Record<string, unknown>): Record<string, unknown>
  mapStatus?(pkg: Record<string, string | number>): Record<string, string | number>
  importFormats: string[]
  exportFormats: string[]
  comments: CommentsApi
  follow(clientId: number | null): void
  /** Extra listeners whose changes should refresh the state (e.g. awareness). */
  extraSubscribe?: (cb: () => void) => () => void
  suggestions?: AppEditorApi['suggestions']
  /** Shell-side state keys (e.g. following). */
  local?: () => Record<string, unknown>
}

/** Toolset that passes the AI run context through and marks read-only tools. */
export function toolsetWithContext(t: OfficeToolset, opts: { readOnly?: (name: string) => boolean } = {}): OfficeToolset {
  return {
    app: t.app,
    tools: t.tools.map((d) => ({ ...d, ...(opts.readOnly?.(d.name) ? { readOnly: true } : {}) })),
    readView: (o) => t.readView(o),
    execute: (name: string, args: unknown, ctx?: ToolCallContext) => t.execute(name, args, ctx),
  }
}

export function wrapApi(pkg: EditorApi, spec: AdapterSpec): AppEditorApi {
  const all = EDITOR_COMMANDS[spec.app]
  for (const id of Object.keys(all)) if (!(id in spec.commands)) throw new Error(`adapter ${spec.app}: no entry for ${id}`)
  for (const id of Object.keys(spec.commands)) if (!all[id]) throw new Error(`adapter ${spec.app}: unknown shell command ${id}`)

  const listeners = new Set<() => void>()
  const status = () => (spec.mapStatus ? spec.mapStatus(pkg.getStatus()) : pkg.getStatus())
  // `__status`: the status bar (words, pages, selection sum) is part of the snapshot, so it updates too.
  const compute = () => ({ ...spec.mapState(pkg.getState()), ...spec.local?.(), __status: status() })
  let snapshot = compute()
  let queued = false
  // The packages notify on every awareness tick, caret move and remote change,
  // and return a new state object each time. The shell must only re-render
  // when a mapped value really changed: a new snapshot object per tick made
  // every subscriber (title bar, ribbon, open search results) render in a loop.
  const refresh = () => {
    const next = compute()
    if (sameState(snapshot, next)) return
    snapshot = next
    listeners.forEach((l) => l())
  }
  const onChange = () => {
    // Several package notifications in one tick become one shell update.
    if (queued) return
    queued = true
    queueMicrotask(() => {
      queued = false
      refresh()
    })
  }
  pkg.subscribe(onChange)
  spec.extraSubscribe?.(onChange)

  const ctx: HandlerCtx = {
    run: (c, a) => pkg.run(c, a),
    pkgState: () => pkg.getState(),
    state: () => snapshot,
  }

  const api: AppEditorApi = {
    run(command, args) {
      const h = spec.commands[command]
      if (h === undefined) throw new Error(t('common.unknownCommand', { cmd: `${spec.app}: ${command}` }))
      if (typeof h === 'string') throw new NotAvailableError(all[command]?.label ?? command, h)
      const out = h((args ?? {}) as Args, ctx)
      if (out && typeof (out as Promise<void>).then === 'function')
        (out as Promise<void>).then(onChange, (e: unknown) => toast.error(t('adapter.commandFailed'), { description: e instanceof Error ? e.message : String(e) }))
      else onChange()
    },
    getState: () => snapshot,
    subscribe(l) {
      listeners.add(l)
      return () => listeners.delete(l)
    },
    importFile: async (data, format) => {
      if (!spec.importFormats.includes(format)) throw new NotAvailableError(`Import ${format.toUpperCase()}`)
      await pkg.importFile(data, format)
      refresh()
    },
    exportFile: (format) => {
      if (!spec.exportFormats.includes(format)) return Promise.reject(new NotAvailableError(`Export ${format.toUpperCase()}`))
      return pkg.exportFile(format)
    },
    ai: pkg.ai,
    getStatus: status,
    unavailable(command) {
      const h = spec.commands[command]
      return typeof h === 'string' ? h : null
    },
    comments: spec.comments,
    follow: (id) => {
      spec.follow(id)
      refresh()
    },
    importFormats: spec.importFormats,
    exportFormats: spec.exportFormats,
    suggestions: spec.suggestions,
    raw: pkg,
  }
  return api
}

/** Shallow equality of two mapped states (values compared by JSON for small objects). */
export function sameState(a: Record<string, unknown>, b: Record<string, unknown>): boolean {
  const ka = Object.keys(a)
  if (ka.length !== Object.keys(b).length) return false
  for (const k of ka) {
    const x = a[k]
    const y = b[k]
    if (Object.is(x, y)) continue
    if (x && y && typeof x === 'object' && typeof y === 'object') {
      try {
        if (JSON.stringify(x) === JSON.stringify(y)) continue
      } catch {
        return false
      }
    }
    return false
  }
  return true
}

/** Number from "11pt", "16px", 11 … (pt). */
export function num(v: unknown, fallback?: number): number | undefined {
  if (typeof v === 'number') return v
  if (typeof v === 'string') {
    const n = parseFloat(v)
    if (Number.isFinite(n)) return v.endsWith('px') ? Math.round(n * 0.75 * 10) / 10 : n
  }
  return fallback
}

/** Pick a file from the disk (image insert and so on). */
export function pickFile(accept: string): Promise<File | null> {
  return new Promise((resolve) => {
    const input = document.createElement('input')
    input.type = 'file'
    input.accept = accept
    input.onchange = () => resolve(input.files?.[0] ?? null)
    input.addEventListener('cancel', () => resolve(null))
    input.click()
  })
}

/** Clipboard actions through the browser (the editors take the native events). */
export async function clipboardPaste(insertText: (t: string) => void) {
  try {
    const t = await navigator.clipboard.readText()
    if (t) insertText(t)
  } catch {
    toast(trLabel('Einfügen'), { description: t('adapter.pasteKeys') })
  }
}

export function execClipboard(kind: 'cut' | 'copy') {
  if (!document.execCommand(kind)) toast(trLabel(kind === 'cut' ? 'Ausschneiden' : 'Kopieren'), { description: t('adapter.useKeys', { k: kind === 'cut' ? 'X' : 'C' }) })
}

/** Font name for the ribbon select: theme tokens ($heading) and "Geist Variable" read as Geist. */
export function fontName(v: unknown): string {
  if (typeof v !== 'string' || !v.trim() || v.startsWith('$')) return 'Geist'
  const first = v.split(',')[0].trim().replace(/^['"]|['"]$/g, '')
  return first.replace(/ Variable$/, '') || 'Geist'
}
