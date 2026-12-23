import { Extension } from '@tiptap/core'
import { Plugin, PluginKey, type EditorState, type Transaction } from '@tiptap/pm/state'
import { ReplaceStep } from '@tiptap/pm/transform'
import type { Node as PMNode } from '@tiptap/pm/model'
import { ySyncPluginKey } from '@tiptap/y-tiptap'
import { ID_BLOCK_TYPES } from './blockAttrs'
import { SKIP_SUGGESTION } from './suggestions'

const ID_TYPES = new Set(ID_BLOCK_TYPES)

export function newBlockId(): string {
  // 6 base36 chars, enough for one document; duplicates are repaired below.
  let s = ''
  const bytes = new Uint8Array(6)
  crypto.getRandomValues(bytes)
  for (const b of bytes) s += (b % 36).toString(36)
  return 'b' + s
}

const DESCEND = new Set(['bulletList', 'orderedList', 'taskList', 'listItem', 'taskItem', 'textBox'])

function walk(node: PMNode, pos: number, topLevel: boolean, fn: (node: PMNode, pos: number) => void) {
  // Text blocks inside list items do not get their own id (the item has one).
  if (ID_TYPES.has(node.type.name) && !(node.isTextblock && !topLevel)) fn(node, pos)
  // Descend into lists, list items and text boxes; not into table cells or text blocks.
  if (!DESCEND.has(node.type.name)) return
  node.forEach((child, offset) => walk(child, pos + 1 + offset, false, fn))
}

/** Walk the blocks that have ids: top-level blocks and list items (any depth). */
export function forEachIdBlock(doc: PMNode, fn: (node: PMNode, pos: number) => void) {
  doc.forEach((child, offset) => walk(child, offset, true, fn))
}

// Per top-level block: its ids and whether one is missing (unchanged blocks keep their node object).
const blockInfo = new WeakMap<PMNode, { ids: string[]; missing: boolean }>()
function infoOf(block: PMNode) {
  let inf = blockInfo.get(block)
  if (!inf) {
    const ids: string[] = []
    let missing = false
    walk(block, 0, true, (n) => {
      if (n.attrs.bid) ids.push(n.attrs.bid)
      else missing = true
    })
    blockInfo.set(block, (inf = { ids, missing }))
  }
  return inf
}

/** Add missing ids and fix duplicates. Returns the transaction, or null if nothing changed. */
export function ensureBlockIds(state: EditorState, tr?: Transaction): Transaction | null {
  const t = tr ?? state.tr
  const doc = t.doc
  // Quick check with the per-block cache.
  const all = new Set<string>()
  let fix = false
  doc.forEach((b) => {
    const inf = infoOf(b)
    if (inf.missing) fix = true
    for (const id of inf.ids) {
      if (all.has(id)) fix = true
      all.add(id)
    }
  })
  if (!fix) return null
  const seen = new Set<string>()
  let changed = false
  forEachIdBlock(doc, (node, pos) => {
    const id = node.attrs.bid as string | null
    if (!id || seen.has(id)) {
      const nid = newBlockId()
      t.setNodeAttribute(pos, 'bid', nid)
      seen.add(nid)
      changed = true
    } else seen.add(id)
  })
  return changed ? t : null
}

/** All steps replace text inside one text block with inline content only. */
function onlyInlineEdits(t: Transaction): boolean {
  if (!t.docChanged) return true
  return t.steps.every((step, i) => {
    if (!(step instanceof ReplaceStep)) return false
    const st = step as ReplaceStep & { from: number; to: number; slice: { openStart: number; openEnd: number; content: { forEach: (f: (n: PMNode) => void) => void } } }
    if (st.slice.openStart || st.slice.openEnd) return false
    let inline = true
    st.slice.content.forEach((n) => (inline = inline && n.isInline))
    if (!inline) return false
    const $a = t.docs[i].resolve(st.from)
    return $a.parent.isTextblock && $a.sameParent(t.docs[i].resolve(st.to))
  })
}

export const blockIdsKey = new PluginKey('blockIds')

export const BlockIds = Extension.create({
  name: 'blockIds',
  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: blockIdsKey,
        appendTransaction(trs, _old, state) {
          // Only repair after local changes, so two clients do not fight over remote content.
          const local = trs.some((t) => t.docChanged && !t.getMeta(ySyncPluginKey)?.isChangeOrigin)
          if (!local) return null
          // Typing inside one text block makes no new blocks: nothing to check.
          if (trs.every((t) => onlyInlineEdits(t))) return null
          const tr = ensureBlockIds(state)
          if (tr) tr.setMeta('addToHistory', true).setMeta(SKIP_SUGGESTION, true)
          return tr
        },
      }),
    ]
  },
})
