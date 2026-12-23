import type { ToolDef } from '../types'

const READ_NAME = /(^read_|_read(_|$)|_check$|_render$|_overview$|_find$|^read$)/

/**
 * True when the tool does not change the document. `ToolDef.readOnly` wins;
 * without it the naming convention of ARCHITECTURE.md decides
 * (`read_*`, `*_read*`, `*_check`, `*_render`, `*_overview`, `*_find`).
 */
export function isReadOnlyTool(def: ToolDef): boolean {
  if (typeof def.readOnly === 'boolean') return def.readOnly
  return READ_NAME.test(def.name)
}

const TARGET_KEYS = ['target', 'id', 'block', 'blockId', 'after', 'range', 'cell', 'element', 'elementId', 'slide', 'sheet', 'find']

/** Short target label for a review row, from the change info or the arguments. */
export function targetOf(args: unknown, explicit?: string): string {
  if (explicit) return explicit
  if (!args || typeof args !== 'object') return ''
  const a = args as Record<string, unknown>
  for (const k of TARGET_KEYS) {
    const v = a[k]
    if (typeof v === 'string' && v) return v.length > 24 ? `${v.slice(0, 23)}…` : v
    if (typeof v === 'number') return String(v)
  }
  return ''
}
