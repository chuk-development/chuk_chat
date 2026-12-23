import { Extension } from '@tiptap/core'
import { Plugin, PluginKey, type EditorState, type Transaction } from '@tiptap/pm/state'
import type { Node as PMNode } from '@tiptap/pm/model'
import { ySyncPluginKey } from '@tiptap/y-tiptap'
import { ID_BLOCK_TYPES } from './blockAttrs'

const ID_TYPES = new Set(ID_BLOCK_TYPES)

export function newBlockId(): string {
  // 6 base36 chars, enough for one document; duplicates are repaired below.
  let s = ''
  const bytes = new Uint8Array(6)
  crypto.getRandomValues(bytes)
  for (const b of bytes) s += (b % 36).toString(36)
  return 'b' + s
}

/** Walk the blocks that have ids: top-level blocks and list items (any depth). */
export function forEachIdBlock(doc: PMNode, fn: (node: PMNode, pos: number) => void) {
  doc.descendants((node, pos, parent) => {
    // Text blocks inside list items do not get their own id (the item has one).
    if (ID_TYPES.has(node.type.name) && !(node.isTextblock && parent && parent.type.name !== 'doc')) {
      fn(node, pos)
    }
    // Descend into lists, list items and quotes; not into table cells or text blocks.
    return ['bulletList', 'orderedList', 'taskList', 'listItem', 'taskItem'].includes(node.type.name)
  })
}

/** Add missing ids and fix duplicates. Returns the transaction, or null if nothing changed. */
export function ensureBlockIds(state: EditorState, tr?: Transaction): Transaction | null {
  const t = tr ?? state.tr
  const doc = t.doc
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
          const tr = ensureBlockIds(state)
          if (tr) tr.setMeta('addToHistory', true)
          return tr
        },
      }),
    ]
  },
})
