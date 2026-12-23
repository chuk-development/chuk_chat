import { describe, expect, it } from 'vitest'

import { applyTheme, contrast, resolveTheme, THEME_ORDER, THEMES, themeTokens, TOKEN_NAMES } from './themes'

describe('theme tokens', () => {
  it('has at least 6 themes (light, dark and 4 more)', () => {
    expect(THEME_ORDER.length).toBeGreaterThanOrEqual(6)
    for (const id of ['light', 'dark', 'graphit', 'nachtblau', 'sepia', 'kontrast']) expect(THEME_ORDER).toContain(id)
  })

  it.each(THEME_ORDER)('%s defines every token as a hex color', (id) => {
    const t = THEMES[id].tokens
    for (const n of TOKEN_NAMES) expect(t[n], `${id}.${n}`).toMatch(/^#[0-9a-f]{6}$/i)
  })

  it('light and dark are the mockup tokens (DESIGN.md), light muted text one step darker for AA', () => {
    const l = THEMES.light.tokens
    const d = THEMES.dark.tokens
    expect([l.background, l.foreground, l.muted, l['muted-foreground'], l.border, l.input, l.primary, l['primary-foreground'], l.accent, l.canvas, l.page, l.ring]).toEqual([
      '#ffffff', '#09090b', '#f4f4f5', '#6b6b74', '#e4e4e7', '#e4e4e7', '#18181b', '#fafafa', '#f4f4f5', '#f4f4f5', '#ffffff', '#a1a1aa',
    ])
    expect([d.background, d.foreground, d.muted, d['muted-foreground'], d.border, d.input, d.primary, d['primary-foreground'], d.accent, d.canvas, d.page, d.ring]).toEqual([
      '#09090b', '#fafafa', '#27272a', '#a1a1aa', '#27272a', '#27272a', '#fafafa', '#18181b', '#27272a', '#18181b', '#ffffff', '#52525b',
    ])
    expect(THEMES.dark.accents).toBeUndefined()
  })

  it('keeps white paper in every dark theme unless dark paper is on', () => {
    for (const id of THEME_ORDER.filter((i) => THEMES[i].dark)) {
      expect(themeTokens(id).page).toBe('#ffffff')
      expect(themeTokens(id, true).page).not.toBe('#ffffff')
    }
    expect(themeTokens('light', true).page).toBe('#ffffff')
  })

  it.each(THEME_ORDER)('%s has readable text (WCAG AA)', (id) => {
    for (const darkPaper of [false, true]) {
      const t = themeTokens(id, darkPaper)
      expect(contrast(t.foreground, t.background)).toBeGreaterThanOrEqual(7)
      expect(contrast(t['muted-foreground'], t.background)).toBeGreaterThanOrEqual(4.5)
      // Muted text also sits on muted and accent surfaces (tabs, keys, selected rows).
      expect(contrast(t['muted-foreground'], t.muted), `${id} muted on muted`).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t['muted-foreground'], t.accent), `${id} muted on accent`).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t['primary-foreground'], t.primary)).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t['page-foreground'], t.page)).toBeGreaterThanOrEqual(7)
      expect(contrast(t['page-muted'], t.page)).toBeGreaterThanOrEqual(4.5)
    }
  })

  it('high contrast reaches AAA everywhere', () => {
    const t = THEMES.kontrast.tokens
    expect(contrast(t.foreground, t.background)).toBeGreaterThanOrEqual(20)
    expect(contrast(t['muted-foreground'], t.background)).toBeGreaterThanOrEqual(7)
    expect(contrast(t.border, t.background)).toBeGreaterThanOrEqual(3)
  })

  it('resolves "system" from the OS preferences', () => {
    expect(resolveTheme('system', { dark: false, moreContrast: false })).toBe('light')
    expect(resolveTheme('system', { dark: true, moreContrast: false })).toBe('dark')
    expect(resolveTheme('system', { dark: false, moreContrast: true })).toBe('kontrast')
    expect(resolveTheme('sepia', { dark: true, moreContrast: true })).toBe('sepia')
  })

  it('applyTheme writes CSS variables, the dark class and data attributes', () => {
    const el = document.createElement('div')
    applyTheme('nachtblau', false, el)
    expect(el.style.getPropertyValue('--background')).toBe('#0b1220')
    expect(el.classList.contains('dark')).toBe(true)
    expect(el.dataset.theme).toBe('nachtblau')
    expect(el.style.getPropertyValue('--tile-docs')).toBe('#2563eb')
    applyTheme('sepia', true, el)
    expect(el.classList.contains('dark')).toBe(false)
    expect(el.dataset.paper).toBe('white')
  })
})
