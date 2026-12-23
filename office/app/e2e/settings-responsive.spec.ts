import { expect } from '@playwright/test'

import { createDoc, openHome, shareLink, test } from './helpers'

test('settings: theme, dark paper, language, AI settings, shortcuts persist', async ({ page }) => {
  await page.goto('/settings')
  await page.locator('[data-theme-card="sepia"]').click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'sepia')
  await page.locator('[data-theme-card="graphit"]').click()
  await page.getByRole('switch', { name: 'Dunkles Papier' }).click()
  await expect(page.locator('html')).toHaveAttribute('data-paper', 'dark')

  await page.getByRole('combobox', { name: 'Anbieter' }).click()
  await page.getByRole('option', { name: 'Chuk-Konto (api.chuk.chat)' }).click()
  await page.getByRole('textbox', { name: 'Basis-URL des Anbieters' }).fill('https://llm.example.org/v1')
  await page.getByRole('combobox', { name: 'Modell' }).click()
  await page.getByRole('option', { name: 'DeepSeek V4.1 Flash', exact: true }).click()
  await page.getByLabel('API-Schlüssel').fill('sk-test-123')
  await expect(page.getByLabel('API-Schlüssel')).toHaveAttribute('type', 'password')
  await page.getByRole('button', { name: 'Schlüssel anzeigen' }).click()
  await expect(page.getByLabel('API-Schlüssel')).toHaveAttribute('type', 'text')

  await expect(page.locator('[data-shortcuts="docs"]')).toContainText('Fett')
  await expect(page.locator('[data-shortcuts="docs"]')).toContainText('Strg+B')
  await page.getByRole('tab', { name: 'Tabelle' }).click()
  await expect(page.locator('[data-shortcuts="sheets"]')).toContainText('Filtern')

  await page.getByRole('combobox', { name: 'Standardschriftart' }).click()
  await page.getByRole('option', { name: 'Georgia' }).click()

  await page.reload()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'graphit')
  await expect(page.locator('html')).toHaveAttribute('data-paper', 'dark')
  await expect(page.getByRole('textbox', { name: 'Basis-URL des Anbieters' })).toHaveValue('https://llm.example.org/v1')
  await expect(page.getByLabel('API-Schlüssel')).toHaveValue('sk-test-123')
  await expect(page.getByRole('combobox', { name: 'Modell' })).toContainText('DeepSeek V4.1 Flash')
  await expect(page.getByRole('combobox', { name: 'Standardschriftart' })).toContainText('Georgia')

  // The AI pane uses the chosen model.
  await createDoc(page, 'docs', 'docs-offer')
  await page.locator('[data-pane-toggle="ai"]').click()
  await expect(page.locator('[data-testid="ai-pane"]')).toContainText('DeepSeek V4.1 Flash')

  // Language.
  await page.goto('/settings')
  await page.getByRole('combobox', { name: 'Sprache' }).click()
  await page.getByRole('option', { name: 'English' }).click()
  await expect(page.getByRole('heading', { name: 'Settings', level: 1 })).toBeVisible()
  await page.goto('/')
  await expect(page.getByRole('heading', { name: 'All files' })).toBeVisible()
  await expect(page.getByRole('link', { name: 'Shared with me' })).toBeVisible()
  await expect(page.locator('html')).toHaveAttribute('lang', 'en')
})

test('theme chooser in the title bar and system default', async ({ page }) => {
  await page.emulateMedia({ colorScheme: 'dark' })
  await page.goto('/?theme=system')
  await createDoc(page, 'sheets', 'sheets-budget')
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  await page.locator('[data-theme-menu]').click()
  await page.locator('[data-theme-option="nachtblau"]').click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'nachtblau')
  const bg = await page.evaluate(() => getComputedStyle(document.body).backgroundColor)
  expect(bg).toBe('rgb(11, 18, 32)')
  await expect(page.getByRole('menu')).toHaveCount(0)
  await page.locator('[data-theme-menu]').click()
  await page.locator('[data-theme-option="system"]').click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  await page.emulateMedia({ colorScheme: 'light' })
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')
})

test.describe('responsive', () => {
  test('desktop 1440x900: full ribbon, inline pane', async ({ page }) => {
    await page.setViewportSize({ width: 1440, height: 900 })
    await createDoc(page, 'docs', 'docs-offer')
    await expect(page.locator('[data-page="editor"]')).toHaveAttribute('data-layout', 'desktop')
    await expect(page.locator('[data-ribbon="full"]')).toBeVisible()
    await page.locator('[data-pane-toggle="ai"]').click()
    await expect(page.locator('aside [data-testid="ai-pane"]')).toBeVisible()
    await expect(page.locator('[data-titlebar="desktop"]')).toBeVisible()
  })

  test('tablet 1024x768: simplified toolbar, panes as sheets', async ({ page }) => {
    await page.setViewportSize({ width: 1024, height: 768 })
    await createDoc(page, 'docs', 'docs-offer')
    await expect(page.locator('[data-page="editor"]')).toHaveAttribute('data-layout', 'tablet')
    await expect(page.locator('[data-ribbon="simplified"]')).toBeVisible()
    await expect(page.locator('[data-ribbon="full"]')).toHaveCount(0)
    await expect(page.locator('[role=tablist][aria-label="Menüband-Registerkarten"]')).toBeVisible()
    await page.locator('[data-ribbon="simplified"] [data-cmd="format.bold"]').click()
    await expect(page.locator('[data-ribbon="simplified"] [data-cmd="format.bold"]')).toHaveAttribute('aria-pressed', 'true')
    await page.getByRole('button', { name: 'Kommentare' }).click()
    await expect(page.locator('[data-pane-sheet] [data-pane="comments"]')).toBeVisible()
    await page.mouse.move(500, 500) // let the tooltip go, then Escape closes the sheet
    await page.keyboard.press('Escape')
    await expect(page.locator('[data-pane-sheet]')).toHaveCount(0)
    // Home keeps the sidebar at 1024.
    await openHome(page)
    await expect(page.getByRole('complementary', { name: 'Navigation' })).toBeVisible()
  })

  test('phone 390x844: view plus simple edit toolbar', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 })
    await createDoc(page, 'docs', 'docs-offer')
    await expect(page.locator('[data-page="editor"]')).toHaveAttribute('data-layout', 'phone')
    await expect(page.locator('[data-phone-toolbar]')).toBeVisible()
    await expect(page.locator('[role=tablist][aria-label="Menüband-Registerkarten"]')).toHaveCount(0)
    await page.locator('[data-phone-toolbar] [data-cmd="format.bold"]').click()
    await expect(page.locator('[data-phone-toolbar] [data-cmd="format.bold"]')).toHaveAttribute('aria-pressed', 'true')
    await page.getByRole('button', { name: 'Alle Werkzeuge' }).click()
    await expect(page.locator('[data-phone-tools] [data-ribbon="wrap"]')).toBeVisible()
    await page.keyboard.press('Escape')
    await page.locator('[data-phone-menu]').click()
    await page.getByRole('menuitem', { name: 'Versionsverlauf' }).click()
    await expect(page.locator('[data-pane-sheet] [data-pane="history"]')).toBeVisible()
    const box = await page.locator('[data-pane-sheet]').boundingBox()
    expect(box!.width).toBeGreaterThanOrEqual(389)
    await page.keyboard.press('Escape')
    // No horizontal page overflow on the shell.
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390)
    await openHome(page)
    await expect(page.getByRole('button', { name: 'Navigation öffnen' })).toBeVisible()
    await page.getByRole('button', { name: 'Navigation öffnen' }).click()
    await page.getByRole('link', { name: 'Mit Stern' }).click()
    await expect(page).toHaveURL(/\/starred$/)
  })
})

test('Flutter bridge: ready/title events and host commands', async ({ page }) => {
  await page.addInitScript(() => {
    const sent: unknown[] = []
    ;(window as unknown as { __sent: unknown[] }).__sent = sent
    ;(window as unknown as { flutter_inappwebview: unknown }).flutter_inappwebview = {
      callHandler: async (name: string, msg: unknown) => {
        sent.push({ name, msg })
      },
    }
  })
  const docId = await createDoc(page, 'slides', 'slides-roadmap')
  const sent = () => page.evaluate(() => (window as unknown as { __sent: { name: string; msg: { name: string; data: Record<string, unknown> } }[] }).__sent)
  await expect.poll(async () => (await sent()).map((s) => s.msg.name)).toEqual(expect.arrayContaining(['ready', 'title', 'route']))
  expect((await sent()).find((s) => s.msg.name === 'title')!.msg.data).toMatchObject({ docId, title: 'Roadmap', app: 'slides' })
  expect((await sent())[0].name).toBe('chukOffice')

  const res = await page.evaluate(() => (window as unknown as { chukOffice: { receive: (m: unknown) => Promise<unknown> } }).chukOffice.receive({ v: 1, type: 'command', id: 'a1', name: 'setTheme', data: { theme: 'sepia' } }))
  expect(res).toMatchObject({ ok: true, id: 'a1' })
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'sepia')

  // The host opens a document with its keys (here: the keys of a fresh sheet, taken from a view link).
  await createDoc(page, 'sheets')
  const link = await shareLink(page, { role: 'viewer' })
  const q = new URLSearchParams(link.split('#')[1])
  const hostId = new URL(link).pathname.split('/').pop()!
  await page.goto('/')
  await page.evaluate(
    ([id, k, v]) =>
      (window as unknown as { chukOffice: { receive: (m: unknown) => Promise<unknown> } }).chukOffice.receive(
        JSON.stringify({ v: 1, type: 'command', id: 'a2', name: 'openDocument', data: { docId: id, app: 'sheets', title: 'Vom Handy', keys: { docKey: k, verifyKey: v } } }),
      ),
    [hostId, q.get('k'), q.get('v')] as const,
  )
  await expect(page).toHaveURL(new RegExp(`/d/${hostId}$`))
  await expect(page.locator('[data-page="editor"][data-app="sheets"]')).toBeVisible()
  await expect(page.locator('button[data-doc-title]')).toContainText('Vom Handy')

  await page.locator('[data-share-button]').click()
  await expect.poll(async () => (await sent()).some((s) => s.msg.name === 'shareRequested')).toBe(true)
  await page.evaluate(() => (window as unknown as { chukOffice: { receive: (m: unknown) => Promise<unknown> } }).chukOffice.receive({ v: 1, type: 'command', name: 'setUser', data: { id: 'u7', name: 'Lena Vogt', color: '#9f1239' } }))
  await page.goto('/settings')
  await expect(page.getByRole('textbox', { name: 'Anzeigename' })).toHaveValue('Lena Vogt')
})
