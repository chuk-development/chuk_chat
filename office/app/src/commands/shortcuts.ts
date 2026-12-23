/*
 * Keyboard shortcuts, derived from the `shortcut` field of the command maps.
 * The shell handles a shortcut only when the editor did not (event.defaultPrevented):
 * editors call preventDefault() on keys they handle themselves.
 */
import type { AppId } from '@/integration/types'
import { lang } from '@/lib/i18n'

import { EDITOR_COMMANDS, SHELL_COMMANDS, type CommandDef } from './maps'

export interface ParsedShortcut {
  mod: boolean
  shift: boolean
  alt: boolean
  key: string
}

export function parseShortcut(s: string): ParsedShortcut {
  const parts = s.split('+')
  // "Mod+=" and "Mod+-" keep their key; a trailing "+" would be split away.
  const key = (parts.pop() || '+').toLowerCase()
  return { mod: parts.includes('Mod'), shift: parts.includes('Shift'), alt: parts.includes('Alt'), key }
}

export const isMac = () => typeof navigator !== 'undefined' && /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent)

export function shortcutLabel(s: string, mac = isMac(), l: 'de' | 'en' = lang()): string {
  const en = l === 'en'
  return s
    .split('+')
    .map((p) => (p === 'Mod' ? (mac ? '⌘' : en ? 'Ctrl' : 'Strg') : p === 'Shift' ? (mac ? '⇧' : en ? 'Shift' : 'Umschalt') : p === 'Alt' ? (mac ? '⌥' : 'Alt') : p.length === 1 ? p.toUpperCase() : p))
    .join(mac ? '' : '+')
}

export interface KeyLike {
  key: string
  ctrlKey: boolean
  metaKey: boolean
  shiftKey: boolean
  altKey: boolean
}

export function matches(e: KeyLike, s: ParsedShortcut, mac = isMac()): boolean {
  const mod = mac ? e.metaKey : e.ctrlKey
  if (mod !== s.mod || e.altKey !== s.alt) return false
  const k = e.key.toLowerCase()
  // Shift changes the key for symbols (">" "<" "%"): accept either.
  if (s.shift !== e.shiftKey && !(s.shift && /[^a-z0-9]/.test(s.key))) return false
  if (k === s.key) return true
  if (s.key === '=' && (k === '+' || k === '=')) return true
  return false
}

/** Commands the shell must never take from the editor or the browser (native clipboard, Tab, Enter). */
const NATIVE = new Set(['clipboard.cut', 'clipboard.copy', 'clipboard.paste', 'edit.selectAll', 'paragraph.indent', 'paragraph.outdent', 'insert.pageBreak'])

/** Commands allowed while typing in a shell input (title, search). */
export const IN_INPUT = new Set(['file.save', 'file.print', 'view.focusSearch', 'view.commands'])

export function shortcutCommands(app: AppId): CommandDef[] {
  const all = [...Object.values(SHELL_COMMANDS), ...Object.values(EDITOR_COMMANDS[app])]
  return all.filter((c) => c.shortcut && !NATIVE.has(c.id))
}

/** Find the command for a key event; extra: Mod+Shift+Z is redo too. */
export function commandForEvent(app: AppId, e: KeyLike, mac = isMac()): CommandDef | undefined {
  const list = shortcutCommands(app)
  const hit = list.find((c) => matches(e, parseShortcut(c.shortcut!), mac))
  if (hit) return hit
  if (matches(e, parseShortcut('Mod+Shift+Z'), mac)) return EDITOR_COMMANDS[app]['edit.redo']
  return undefined
}

/** All shortcuts for the settings list, grouped. */
export function shortcutTable(app: AppId): { label: string; keys: string }[] {
  const seen = new Set<string>()
  const out: { label: string; keys: string }[] = []
  for (const c of [...Object.values(SHELL_COMMANDS), ...Object.values(EDITOR_COMMANDS[app])]) {
    if (!c.shortcut || seen.has(c.id)) continue
    seen.add(c.id)
    out.push({ label: c.label, keys: shortcutLabel(c.shortcut) })
  }
  return out
}
