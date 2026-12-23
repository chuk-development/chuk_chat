import { describe, expect, it, vi } from 'vitest'

describe('settings store', () => {
  it('persists changes to localStorage and loads them again', async () => {
    vi.resetModules()
    const m = await import('./settings')
    expect(m.settingsStore.get().theme).toBe('system')
    m.updateSettings({ theme: 'sepia', language: 'en' })
    m.updateAi({ model: 'z-ai/glm-5.3', apiKey: 'sk-test' })
    const raw = JSON.parse(localStorage.getItem(m.SETTINGS_KEY)!)
    expect(raw.theme).toBe('sepia')
    expect(raw.ai.apiKey).toBe('sk-test')
    vi.resetModules()
    const m2 = await import('./settings')
    expect(m2.settingsStore.get()).toMatchObject({ theme: 'sepia', language: 'en', ai: { model: 'z-ai/glm-5.3', apiKey: 'sk-test', baseUrl: '' } })
  })

  it('falls back to defaults for broken or unknown values', async () => {
    localStorage.setItem('chuk-office.settings.v1', '{"theme":"neon","language":"fr","ai":{"model":"x"}}')
    vi.resetModules()
    const m = await import('./settings')
    expect(m.settingsStore.get().theme).toBe('system')
    expect(m.settingsStore.get().language).toBe('de')
    expect(m.settingsStore.get().ai.baseUrl).toBe('')
    localStorage.setItem('chuk-office.settings.v1', 'not json')
    vi.resetModules()
    expect((await import('./settings')).settingsStore.get().theme).toBe('system')
  })
})
