import { createStore, useStore } from '@/lib/store'
import type { OfficeUser } from '@/integration/types'
import { applyTheme, isThemeId, resolveTheme, type ThemeId, type ThemeSetting } from '@/themes/themes'

export type Language = 'de' | 'en'

export interface AiSettings {
  /** OpenAI-compatible base URL, empty = the Chuk API default. */
  baseUrl: string
  model: string
  /** Stored only in this browser (localStorage). Never synced. */
  apiKey: string
}

export interface Settings {
  theme: ThemeSetting
  darkPaper: boolean
  language: Language
  defaultFont: string
  ai: AiSettings
  user: OfficeUser
  ribbonCollapsed: boolean
  homeView: 'list' | 'grid'
}

export const SETTINGS_KEY = 'chuk-office.settings.v1'

export const FONTS = ['Geist', 'Inter', 'Source Serif', 'Arial', 'Times New Roman', 'Georgia', 'Courier New']

export const AI_MODELS = [
  { id: 'z-ai/glm-5.3-flash', label: 'GLM 5.3 Flash' },
  { id: 'deepseek/deepseek-v4.1-flash-1017', label: 'DeepSeek V4.1 Flash' },
  { id: 'deepseek/deepseek-v4.1-flash-1214', label: 'DeepSeek V4.1 Flash 1214' },
]

export const DEFAULT_SETTINGS: Settings = {
  theme: 'system',
  darkPaper: false,
  language: 'de',
  defaultFont: 'Geist',
  ai: { baseUrl: '', model: AI_MODELS[0].id, apiKey: '' },
  user: { id: 'me', name: 'Du', color: '#3f3f46' },
  ribbonCollapsed: false,
  homeView: 'list',
}

function load(): Settings {
  try {
    const raw = typeof localStorage !== 'undefined' ? localStorage.getItem(SETTINGS_KEY) : null
    if (!raw) return DEFAULT_SETTINGS
    const p = JSON.parse(raw) as Partial<Settings>
    const s: Settings = { ...DEFAULT_SETTINGS, ...p, ai: { ...DEFAULT_SETTINGS.ai, ...p.ai }, user: { ...DEFAULT_SETTINGS.user, ...p.user } }
    if (s.theme !== 'system' && !isThemeId(s.theme)) s.theme = 'system'
    if (s.language !== 'de' && s.language !== 'en') s.language = 'de'
    return s
  } catch {
    return DEFAULT_SETTINGS
  }
}

export const settingsStore = createStore<Settings>(load())

settingsStore.subscribe(() => {
  try {
    localStorage.setItem(SETTINGS_KEY, JSON.stringify(settingsStore.get()))
  } catch {
    /* private mode: settings live for this session only */
  }
})

export function updateSettings(patch: Partial<Settings>) {
  settingsStore.set(patch)
}

export function updateAi(patch: Partial<AiSettings>) {
  settingsStore.set((s) => ({ ai: { ...s.ai, ...patch } }))
}

export function useSettings<S>(selector: (s: Settings) => S): S {
  return useStore(settingsStore, selector)
}

/** The theme in effect now (resolves "system"). */
export function currentThemeId(): ThemeId {
  return resolveTheme(settingsStore.get().theme)
}

/** Keep <html> in sync with the settings and the OS (when the theme follows the system). */
export function startThemeSync() {
  const apply = () => {
    const s = settingsStore.get()
    applyTheme(resolveTheme(s.theme), s.darkPaper)
    document.documentElement.lang = s.language
  }
  apply()
  settingsStore.subscribe(apply)
  const queries = ['(prefers-color-scheme: dark)', '(prefers-contrast: more)'].map((q) => window.matchMedia?.(q))
  for (const q of queries) q?.addEventListener?.('change', apply)
}
