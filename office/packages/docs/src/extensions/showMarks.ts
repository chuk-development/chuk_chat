import { Extension } from '@tiptap/core'
import type { Node as PMNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'

/** "Alle anzeigen" (¶): dots for spaces; paragraph marks and breaks come from CSS. */
export const showMarksKey = new PluginKey('showMarks')

const MAX_SPACES = 60000
const cache = new WeakMap<PMNode, DecorationSet>()

function spaces(doc: PMNode): DecorationSet {
  const hit = cache.get(doc)
  if (hit) return hit
  const decos: Decoration[] = []
  doc.descendants((n, pos) => {
    if (decos.length > MAX_SPACES) return false
    if (!n.isText) return true
    const t = n.text ?? ''
    for (let i = t.indexOf(' '); i >= 0; i = t.indexOf(' ', i + 1)) decos.push(Decoration.inline(pos + i, pos + i + 1, { class: 'od-space' }))
    for (let i = t.indexOf('\u00a0'); i >= 0; i = t.indexOf('\u00a0', i + 1)) decos.push(Decoration.inline(pos + i, pos + i + 1, { class: 'od-nbsp' }))
    return false
  })
  const set = DecorationSet.create(doc, decos)
  cache.set(doc, set)
  return set
}

export const ShowMarks = Extension.create<{ enabled: () => boolean }>({
  name: 'showMarks',
  addOptions() {
    return { enabled: () => false }
  },
  addProseMirrorPlugins() {
    const opts = this.options
    return [
      new Plugin({
        key: showMarksKey,
        props: {
          decorations: (state) => (opts.enabled() ? spaces(state.doc) : null),
        },
      }),
    ]
  },
})
