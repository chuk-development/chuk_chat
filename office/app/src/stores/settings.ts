import { createStore, useStore } from '@/lib/store'
import type { OfficeUser } from '@/integration/types'
import { applyTheme, isThemeId, resolveTheme, type ThemeId, type ThemeSetting } from '@/themes/themes'

export type Language = 'de' | 'en'

export type AiProviderKind = 'chuk' | 'openai' | 'anthropic' | 'test'

export interface AiSettings {
  /** Which API: the Chuk account (api.chuk.chat), any OpenAI- or Anthropic-compatible API. "test" = scripted model (dev and e2e builds only). */
  provider: AiProviderKind
  /** Base URL of the API, empty = the provider default. */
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
  /** Sort of the home list. */
  homeSort: { key: 'updated' | 'opened' | 'name' | 'owner' | 'created'; dir: 'asc' | 'desc' } | null
  /** People for the share dialog (besides the host app's contacts). Stored in this browser only. */
  contacts: { id: string; name: string; email?: string; color?: string; publicKey?: string }[]
  /** Folders open in the sidebar tree. */
  openFolders: string[]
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
  ai: { provider: 'chuk', baseUrl: '', model: AI_MODELS[0].id, apiKey: '' },
  user: { id: 'me', name: 'Du', color: '#3f3f46' },
  ribbonCollapsed: false,
  homeView: 'list',
  homeSort: null,
  contacts: [],
  openFolders: [],
}

const PERSON_COLORS = ['#0f766e', '#57534e', '#9f1239', '#1e40af', '#854d0e', '#3f6212', '#6b21a8', '#0e7490']

/** A person id for this browser (presence, comments, versions). Real accounts replace it via the bridge (setUser). */
export function newLocalUser(): OfficeUser {
  const b = typeof crypto !== 'undefined' && crypto.getRandomValues ? crypto.getRandomValues(new Uint8Array(6)) : Uint8Array.from({ length: 6 }, () => Math.floor(Math.random() * 256))
  const hex = Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('')
  return { id: `u-${hex}`, name: `Gast ${hex.slice(0, 4).toUpperCase()}`, color: PERSON_COLORS[b[0] % PERSON_COLORS.length] }
}

function load(): Settings {
  const s = loadRaw()
  if (s.user.id === 'me') {
    const u = newLocalUser()
    s.user = { ...u, name: s.user.name && s.user.name !== 'Du' ? s.user.name : u.name }
    try {
      localStorage.setItem(SETTINGS_KEY, JSON.stringify(s))
    } catch {
      /* private mode */
    }
  }
  return s
}

function loadRaw(): Settings {
  try {
    const raw = typeof localStorage !== 'undefined' ? localStorage.getItem(SETTINGS_KEY) : null
    if (!raw) return { ...DEFAULT_SETTINGS, ai: { ...DEFAULT_SETTINGS.ai }, user: { ...DEFAULT_SETTINGS.user } }
    const p = JSON.parse(raw) as Partial<Settings>
    const s: Settings = { ...DEFAULT_SETTINGS, ...p, ai: { ...DEFAULT_SETTINGS.ai, ...p.ai }, user: { ...DEFAULT_SETTINGS.user, ...p.user } }
    if (s.theme !== 'system' && !isThemeId(s.theme)) s.theme = 'system'
    if (s.language !== 'de' && s.language !== 'en') s.language = 'de'
    if (!['chuk', 'openai', 'anthropic', 'test'].includes(s.ai.provider)) s.ai.provider = 'chuk'
    if (!Array.isArray(s.contacts)) s.contacts = []
    if (!Array.isArray(s.openFolders)) s.openFolders = []
    return s
  } catch {
    return { ...DEFAULT_SETTINGS, ai: { ...DEFAULT_SETTINGS.ai }, user: { ...DEFAULT_SETTINGS.user } }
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
