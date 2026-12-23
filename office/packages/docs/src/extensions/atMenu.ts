import { Extension } from '@tiptap/core'
import { Plugin, PluginKey } from '@tiptap/pm/state'

/**
 * The "@" menu (Google Docs smart chips): typing "@" starts a query; the
 * editor component shows the popup with people, dates and documents and
 * replaces "@query" with the chosen chip.
 */

export interface AtMenuState {
  active: boolean
  from: number
  to: number
  query: string
  dismissed: number
}

export const atMenuKey = new PluginKey<AtMenuState>('atMenu')

const INACTIVE: AtMenuState = { active: false, from: 0, to: 0, query: '', dismissed: -1 }

export interface AtMenuOptions {
  /** Keys while the menu is open; return true when handled. */
  onKey: (e: KeyboardEvent) => boolean
  enabled: () => boolean
}

export const AtMenu = Extension.create<AtMenuOptions>({
  name: 'atMenu',
  addOptions() {
    return { onKey: () => false, enabled: () => true }
  },
  addProseMirrorPlugins() {
    const opts = this.options
    return [
      new Plugin<AtMenuState>({
        key: atMenuKey,
        state: {
          init: () => INACTIVE,
          apply(tr, prev, _old, state) {
            const meta = tr.getMeta(atMenuKey) as { close?: boolean } | undefined
            if (meta?.close) return { ...INACTIVE, dismissed: prev.active ? prev.from : prev.dismissed }
            const sel = state.selection
            if (!sel.empty || !opts.enabled()) return prev.active ? { ...INACTIVE, dismissed: prev.dismissed } : prev
            const $p = sel.$from
            if (!$p.parent.isTextblock || $p.parent.type.spec.code) return prev.active ? { ...INACTIVE, dismissed: prev.dismissed } : prev
            const start = Math.max(0, $p.parentOffset - 40)
            const text = $p.parent.textBetween(start, $p.parentOffset, undefined, '\uFFFC')
            const m = /(?:^|[\s(„"])@([\p{L}\p{N}._-]{0,30})$/u.exec(text)
            if (!m) return prev.active || prev.dismissed >= 0 ? { ...INACTIVE, dismissed: -1 } : prev
            const from = sel.from - m[1].length - 1
            const dismissed = tr.docChanged ? tr.mapping.map(prev.dismissed) : prev.dismissed
            if (dismissed === from) return { ...INACTIVE, dismissed }
            return { active: true, from, to: sel.from, query: m[1], dismissed: -1 }
          },
        },
        props: {
          handleKeyDown(view, e) {
            const st = atMenuKey.getState(view.state)
            if (!st?.active) return false
            if (e.key === 'Escape') {
              view.dispatch(view.state.tr.setMeta(atMenuKey, { close: true }))
              return true
            }
            return opts.onKey(e)
          },
        },
      }),
    ]
  },
})
