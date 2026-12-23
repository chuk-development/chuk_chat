/*
 * Dev-only render counter: each counted component adds one per render to
 * window.__chukOfficeRenders[name]. The e2e test "idle shell" reads it to
 * prove that nothing re-renders while nobody types (two people connected).
 * In a production build `import.meta.env` folds the check away.
 */
const ON = import.meta.env.DEV || import.meta.env.MODE === 'e2e'

declare global {
  interface Window {
    __chukOfficeRenders?: Record<string, number>
  }
}

export function countRender(name: string): void {
  if (!ON || typeof window === 'undefined') return
  const r = (window.__chukOfficeRenders ??= {})
  r[name] = (r[name] ?? 0) + 1
}
