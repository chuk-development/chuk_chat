import { useSyncExternalStore } from 'react'

/** desktop: full ribbon and inline panes. tablet: simplified toolbar, panes as sheets. phone: view + simple edit toolbar. */
export type LayoutMode = 'desktop' | 'tablet' | 'phone'

export const BREAKPOINTS = { desktop: 1200, tablet: 700 }

export function layoutFor(width: number): LayoutMode {
  if (width >= BREAKPOINTS.desktop) return 'desktop'
  if (width >= BREAKPOINTS.tablet) return 'tablet'
  return 'phone'
}

function subscribe(cb: () => void) {
  window.addEventListener('resize', cb)
  return () => window.removeEventListener('resize', cb)
}

export function useLayoutMode(): LayoutMode {
  return useSyncExternalStore(subscribe, () => layoutFor(window.innerWidth), () => 'desktop')
}
