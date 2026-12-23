import { Extension } from '@tiptap/core'
import { Plugin, PluginKey, TextSelection, type EditorState } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import type { Node as PMNode } from '@tiptap/pm/model'

export interface FindState {
  query: string
  caseSensitive: boolean
  matches: { from: number; to: number }[]
  index: number
}

export const findKey = new PluginKey<FindState>('findReplace')

/** Text matches across text nodes of one text block. */
export function findMatches(doc: PMNode, query: string, caseSensitive = false): { from: number; to: number }[] {
  if (!query) return []
  const out: { from: number; to: number }[] = []
  const q = caseSensitive ? query : query.toLowerCase()
  doc.descendants((node, pos) => {
    if (!node.isTextblock) return true
    // Map each char of the block text to a document position.
    let text = ''
    const posMap: number[] = []
    node.forEach((child, offset) => {
      if (child.isText) {
        const t = child.text ?? ''
        for (let i = 0; i < t.length; i++) posMap.push(pos + 1 + offset + i)
        text += t
      } else {
        posMap.push(pos + 1 + offset)
        text += '\uFFFC'
      }
    })
    const hay = caseSensitive ? text : text.toLowerCase()
    let i = hay.indexOf(q)
    while (i >= 0) {
      out.push({ from: posMap[i], to: posMap[i + q.length - 1] + 1 })
      i = hay.indexOf(q, i + Math.max(1, q.length))
    }
    return false
  })
  return out
}

const empty: FindState = { query: '', caseSensitive: false, matches: [], index: -1 }

export function getFindState(state: EditorState): FindState {
  return findKey.getState(state) ?? empty
}

export const FindReplace = Extension.create({
  name: 'findReplace',
  addProseMirrorPlugins() {
    return [
      new Plugin<FindState>({
        key: findKey,
        state: {
          init: () => empty,
          apply(tr, value, _old, state) {
            const meta = tr.getMeta(findKey) as Partial<FindState> | undefined
            if (meta) {
              const query = meta.query ?? value.query
              const caseSensitive = meta.caseSensitive ?? value.caseSensitive
              const matches = findMatches(state.doc, query, caseSensitive)
              let index = meta.index ?? (matches.length ? 0 : -1)
              if (matches.length) index = ((index % matches.length) + matches.length) % matches.length
              else index = -1
              return { query, caseSensitive, matches, index }
            }
            if (tr.docChanged && value.query) {
              const matches = findMatches(state.doc, value.query, value.caseSensitive)
              return { ...value, matches, index: matches.length ? Math.min(Math.max(0, value.index), matches.length - 1) : -1 }
            }
            return value
          },
        },
        props: {
          decorations(state) {
            const fs = findKey.getState(state)
            if (!fs || !fs.matches.length) return null
            return DecorationSet.create(
              state.doc,
              fs.matches.map((m, i) => Decoration.inline(m.from, m.to, { class: i === fs.index ? 'od-find od-find-current' : 'od-find' })),
            )
          },
        },
      }),
    ]
  },
})

/** Move to match `index` (wraps) and select it. */
export function selectMatch(state: EditorState, index: number) {
  const fs = getFindState(state)
  const tr = state.tr.setMeta(findKey, { index })
  if (fs.matches.length) {
    const i = ((index % fs.matches.length) + fs.matches.length) % fs.matches.length
    const m = fs.matches[i]
    tr.setSelection(TextSelection.create(state.doc, m.from, m.to)).scrollIntoView()
  }
  return tr
}
