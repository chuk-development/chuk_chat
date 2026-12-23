/*
 * Theme token sets (shadcn variable names). Source of truth for all themes:
 * `applyTheme` writes them as CSS custom properties on <html>.
 * "light" and "dark" are the mockup tokens (office/mockup/DESIGN.md); light
 * muted-foreground is one step darker (#6b6b74) for WCAG AA on muted surfaces.
 */
import type { AppId } from '@/integration/types'

export const TOKEN_NAMES = [
  'background',
  'foreground',
  'card',
  'card-foreground',
  'popover',
  'popover-foreground',
  'primary',
  'primary-foreground',
  'secondary',
  'secondary-foreground',
  'muted',
  'muted-foreground',
  'accent',
  'accent-foreground',
  'destructive',
  'border',
  'input',
  'ring',
  'canvas',
  'page',
  'page-foreground',
  'page-muted',
  'page-border',
  'page-subtle',
] as const

export type TokenName = (typeof TOKEN_NAMES)[number]
export type Tokens = Record<TokenName, string>
export type ThemeId = 'light' | 'dark' | 'graphit' | 'nachtblau' | 'sepia' | 'kontrast'
export type ThemeSetting = ThemeId | 'system'

export interface ThemeDef {
  id: ThemeId
  label: string
  labelEn: string
  description: string
  descriptionEn: string
  dark: boolean
  tokens: Tokens
  /** Page tokens when "dark paper" is on (dark themes only). */
  darkPaper?: Pick<Tokens, 'page' | 'page-foreground' | 'page-muted' | 'page-border' | 'page-subtle'>
  /** Type accents, if the theme needs other shades than the default. */
  accents?: Partial<Record<AppId, string>>
}

export const DEFAULT_ACCENTS: Record<AppId, string> = {
  docs: '#2563eb',
  sheets: '#16a34a',
  slides: '#ea580c',
}

const WHITE_PAPER = {
  page: '#ffffff',
  'page-foreground': '#09090b',
  'page-muted': '#71717a',
  'page-border': '#e4e4e7',
  'page-subtle': '#f4f4f5',
} as const

export const THEMES: Record<ThemeId, ThemeDef> = {
  light: {
    id: 'light',
    label: 'Hell',
    labelEn: 'Light',
    description: 'Klar und neutral, wie das Original.',
    descriptionEn: 'Clear and neutral, like the original.',
    dark: false,
    tokens: {
      background: '#ffffff',
      foreground: '#09090b',
      card: '#ffffff',
      'card-foreground': '#09090b',
      popover: '#ffffff',
      'popover-foreground': '#09090b',
      primary: '#18181b',
      'primary-foreground': '#fafafa',
      secondary: '#f4f4f5',
      'secondary-foreground': '#18181b',
      muted: '#f4f4f5',
      // #71717a (mockup) reads 4.4:1 on muted surfaces (tabs, kbd, selected rows); this is the nearest grey with AA (4.8:1).
      'muted-foreground': '#6b6b74',
      accent: '#f4f4f5',
      'accent-foreground': '#18181b',
      destructive: '#dc2626',
      border: '#e4e4e7',
      input: '#e4e4e7',
      ring: '#a1a1aa',
      canvas: '#f4f4f5',
      ...WHITE_PAPER,
    },
  },
  dark: {
    id: 'dark',
    label: 'Dunkel',
    labelEn: 'Dark',
    description: 'Dunkle Oberfläche, weißes Papier.',
    descriptionEn: 'Dark surface, white paper.',
    dark: true,
    tokens: {
      background: '#09090b',
      foreground: '#fafafa',
      card: '#09090b',
      'card-foreground': '#fafafa',
      popover: '#09090b',
      'popover-foreground': '#fafafa',
      primary: '#fafafa',
      'primary-foreground': '#18181b',
      secondary: '#27272a',
      'secondary-foreground': '#fafafa',
      muted: '#27272a',
      'muted-foreground': '#a1a1aa',
      accent: '#27272a',
      'accent-foreground': '#fafafa',
      destructive: '#dc2626',
      border: '#27272a',
      input: '#27272a',
      ring: '#52525b',
      canvas: '#18181b',
      ...WHITE_PAPER,
    },
    darkPaper: {
      page: '#1c1c1f',
      'page-foreground': '#e4e4e7',
      'page-muted': '#a1a1aa',
      'page-border': '#3f3f46',
      'page-subtle': '#27272a',
    },
  },
  graphit: {
    id: 'graphit',
    label: 'Graphit',
    labelEn: 'Graphite',
    description: 'Fast schwarz, für OLED-Bildschirme.',
    descriptionEn: 'Near black, for OLED screens.',
    dark: true,
    tokens: {
      background: '#000000',
      foreground: '#f4f4f5',
      card: '#0a0a0a',
      'card-foreground': '#f4f4f5',
      popover: '#0c0c0d',
      'popover-foreground': '#f4f4f5',
      primary: '#f4f4f5',
      'primary-foreground': '#0a0a0a',
      secondary: '#161617',
      'secondary-foreground': '#f4f4f5',
      muted: '#141415',
      'muted-foreground': '#a1a1aa',
      accent: '#1c1c1e',
      'accent-foreground': '#f4f4f5',
      destructive: '#ef4444',
      border: '#1f1f22',
      input: '#2a2a2d',
      ring: '#52525b',
      canvas: '#0b0b0c',
      ...WHITE_PAPER,
    },
    darkPaper: {
      page: '#121213',
      'page-foreground': '#e4e4e7',
      'page-muted': '#a1a1aa',
      'page-border': '#2a2a2d',
      'page-subtle': '#1c1c1e',
    },
    accents: { docs: '#3b82f6', sheets: '#22c55e', slides: '#f97316' },
  },
  nachtblau: {
    id: 'nachtblau',
    label: 'Nacht-Blau',
    labelEn: 'Night blue',
    description: 'Tiefes Blaugrau, ruhig am Abend.',
    descriptionEn: 'Deep blue grey, calm in the evening.',
    dark: true,
    tokens: {
      background: '#0b1220',
      foreground: '#e2e8f0',
      card: '#0e1626',
      'card-foreground': '#e2e8f0',
      popover: '#0e1626',
      'popover-foreground': '#e2e8f0',
      primary: '#e2e8f0',
      'primary-foreground': '#0b1220',
      secondary: '#1a2438',
      'secondary-foreground': '#e2e8f0',
      muted: '#162035',
      'muted-foreground': '#94a3b8',
      accent: '#1c2840',
      'accent-foreground': '#e2e8f0',
      destructive: '#ef4444',
      border: '#1e2a40',
      input: '#26344d',
      ring: '#475569',
      canvas: '#121b2d',
      ...WHITE_PAPER,
    },
    darkPaper: {
      page: '#131d31',
      'page-foreground': '#e2e8f0',
      'page-muted': '#94a3b8',
      'page-border': '#26344d',
      'page-subtle': '#1a2438',
    },
    accents: { docs: '#60a5fa', sheets: '#4ade80', slides: '#fb923c' },
  },
  sepia: {
    id: 'sepia',
    label: 'Sepia',
    labelEn: 'Sepia',
    description: 'Warmes Papier, schont die Augen.',
    descriptionEn: 'Warm paper, easy on the eyes.',
    dark: false,
    tokens: {
      background: '#f8f3e8',
      foreground: '#33291d',
      card: '#fbf7ef',
      'card-foreground': '#33291d',
      popover: '#fbf7ef',
      'popover-foreground': '#33291d',
      primary: '#3d3123',
      'primary-foreground': '#fbf7ef',
      secondary: '#efe6d3',
      'secondary-foreground': '#33291d',
      muted: '#efe6d3',
      'muted-foreground': '#6e5f4b',
      accent: '#ebe0c9',
      'accent-foreground': '#33291d',
      destructive: '#b91c1c',
      border: '#e2d5b9',
      input: '#dccdae',
      ring: '#a8957a',
      canvas: '#efe7d6',
      page: '#fdf9f1',
      'page-foreground': '#2b2218',
      'page-muted': '#6e5f4b',
      'page-border': '#e2d5b9',
      'page-subtle': '#f3ecdc',
    },
    accents: { docs: '#1d4ed8', sheets: '#15803d', slides: '#c2410c' },
  },
  kontrast: {
    id: 'kontrast',
    label: 'Hoher Kontrast',
    labelEn: 'High contrast',
    description: 'Schwarz auf Weiß, kräftige Linien.',
    descriptionEn: 'Black on white, strong lines.',
    dark: false,
    tokens: {
      background: '#ffffff',
      foreground: '#000000',
      card: '#ffffff',
      'card-foreground': '#000000',
      popover: '#ffffff',
      'popover-foreground': '#000000',
      primary: '#000000',
      'primary-foreground': '#ffffff',
      secondary: '#ededed',
      'secondary-foreground': '#000000',
      muted: '#ededed',
      'muted-foreground': '#262626',
      accent: '#e0e0e0',
      'accent-foreground': '#000000',
      destructive: '#b00000',
      border: '#575757',
      input: '#000000',
      ring: '#000000',
      canvas: '#e5e5e5',
      page: '#ffffff',
      'page-foreground': '#000000',
      'page-muted': '#262626',
      'page-border': '#575757',
      'page-subtle': '#ededed',
    },
    accents: { docs: '#1d4ed8', sheets: '#166534', slides: '#9a3412' },
  },
}

export const THEME_ORDER: ThemeId[] = ['light', 'dark', 'graphit', 'nachtblau', 'sepia', 'kontrast']

export function isThemeId(v: unknown): v is ThemeId {
  return typeof v === 'string' && v in THEMES
}

/** Resolve "system" with the OS preferences (dark, more contrast). */
export function resolveTheme(setting: ThemeSetting, env?: { dark: boolean; moreContrast: boolean }): ThemeId {
  if (setting !== 'system') return setting
  const e =
    env ??
    (typeof window !== 'undefined' && window.matchMedia
      ? {
          dark: window.matchMedia('(prefers-color-scheme: dark)').matches,
          moreContrast: window.matchMedia('(prefers-contrast: more)').matches,
        }
      : { dark: false, moreContrast: false })
  if (e.moreContrast && !e.dark) return 'kontrast'
  return e.dark ? 'dark' : 'light'
}

export function themeAccent(id: ThemeId, app: AppId): string {
  return THEMES[id].accents?.[app] ?? DEFAULT_ACCENTS[app]
}

/** Final token set for a theme, with dark paper applied when asked and possible. */
export function themeTokens(id: ThemeId, darkPaper = false): Tokens {
  const t = THEMES[id]
  return darkPaper && t.darkPaper ? { ...t.tokens, ...t.darkPaper } : t.tokens
}

export function applyTheme(id: ThemeId, darkPaper = false, root: HTMLElement = document.documentElement) {
  const t = THEMES[id]
  const tokens = themeTokens(id, darkPaper)
  for (const name of TOKEN_NAMES) root.style.setProperty(`--${name}`, tokens[name])
  for (const app of Object.keys(DEFAULT_ACCENTS) as AppId[]) {
    root.style.setProperty(`--accent-${app}`, themeAccent(id, app))
    // App tiles carry a white icon: dark themes keep the saturated default for contrast.
    root.style.setProperty(`--tile-${app}`, t.dark ? DEFAULT_ACCENTS[app] : themeAccent(id, app))
  }
  root.classList.toggle('dark', t.dark)
  root.dataset.theme = id
  root.dataset.paper = darkPaper && t.darkPaper ? 'dark' : 'white'
  root.style.colorScheme = t.dark ? 'dark' : 'light'
}

/* WCAG contrast, used by the tests and the settings preview. */
function lum(hex: string): number {
  const h = hex.replace('#', '')
  const c = [0, 2, 4].map((i) => parseInt(h.slice(i, i + 2), 16) / 255)
  const [r, g, b] = c.map((v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4))
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

export function contrast(a: string, b: string): number {
  const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m)
  return (x + 0.05) / (y + 0.05)
}
