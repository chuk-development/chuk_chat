import type { Theme } from './schema'

/* Built-in themes. A deck stores a full copy of its theme, so an imported or
 * edited theme needs no entry here. */

export const THEMES: Theme[] = [
  {
    id: 'hell',
    name: 'Hell',
    headingFont: 'Geist Variable',
    bodyFont: 'Geist Variable',
    background: '#ffffff',
    text: '#09090b',
    muted: '#71717a',
    accent: '#ea580c',
    accent2: '#18181b',
    accent3: '#a1a1aa',
  },
  {
    id: 'dunkel',
    name: 'Dunkel',
    headingFont: 'Geist Variable',
    bodyFont: 'Geist Variable',
    background: '#18181b',
    text: '#fafafa',
    muted: '#a1a1aa',
    accent: '#f97316',
    accent2: '#fafafa',
    accent3: '#52525b',
  },
  {
    id: 'papier',
    name: 'Papier',
    headingFont: 'Georgia',
    bodyFont: 'Geist Variable',
    background: '#faf7f2',
    text: '#1c1917',
    muted: '#78716c',
    accent: '#b45309',
    accent2: '#44403c',
    accent3: '#d6d3d1',
  },
  {
    id: 'blau',
    name: 'Blau',
    headingFont: 'Geist Variable',
    bodyFont: 'Geist Variable',
    background: '#ffffff',
    text: '#0f172a',
    muted: '#64748b',
    accent: '#2563eb',
    accent2: '#0f172a',
    accent3: '#cbd5e1',
  },
]

export const DEFAULT_THEME = THEMES[0]

export function themeById(id: string): Theme | undefined {
  return THEMES.find((t) => t.id === id || t.name.toLowerCase() === id.toLowerCase())
}
