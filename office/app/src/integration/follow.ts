/*
 * Follow mode: keep another person's place in view. The editors draw remote
 * carets and selections themselves; this finds that element (by the
 * person's name label) after every awareness change and scrolls it into
 * view. Sheets and slides move to the person's sheet or slide instead.
 */
import type { Awareness } from 'y-protocols/awareness'

import type { PresenceState } from './types'

export function followDom(awareness: Awareness, clientId: number, find: (name: string) => HTMLElement | null, onState?: (state: Record<string, unknown>) => void): () => void {
  let raf = 0
  const update = () => {
    const st = awareness.getStates().get(clientId) as (PresenceState & Record<string, unknown>) | undefined
    if (!st) return
    onState?.(st)
    cancelAnimationFrame(raf)
    raf = requestAnimationFrame(() => {
      const name = st.user?.name
      const el = name ? find(name) : null
      el?.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'smooth' })
    })
  }
  update()
  awareness.on('change', update)
  return () => {
    cancelAnimationFrame(raf)
    awareness.off('change', update)
  }
}
