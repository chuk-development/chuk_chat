/*
 * Every theme on every new screen (desktop 1440x900 and phone 390x844):
 * screenshots to _scratch/office/app/round3/themes/ and a WCAG check of the
 * shell's text (AA everywhere, AAA for "Hoher Kontrast"). The findings go
 * to _scratch/office/app/round3/contrast.json.
 */
import fs from 'node:fs'
import path from 'node:path'

import { expect, test, type Page } from '@playwright/test'

import { ANNA, createDoc, JONAS, raw, shareLink, waitEditor, SLOW } from './helpers'
import { contrastIssues, person, R3, shot3, type ContrastIssue } from './r3'

const THEMES = ['light', 'dark', 'graphit', 'nachtblau', 'sepia', 'kontrast'] as const

async function setTheme(page: Page, theme: string) {
  await page.evaluate((t) => {
    const k = 'chuk-office.settings.v1'
    const s = JSON.parse(localStorage.getItem(k) ?? '{}')
    localStorage.setItem(k, JSON.stringify({ ...s, theme: t }))
  }, theme)
}

test('all themes, all new screens, contrast', async ({ browser }) => {
  test.setTimeout(900_000 * SLOW)
  const results: Record<string, { lowest: number; checked: number; issues: ContrastIssue[] }> = {}

  // State: a document with a comment that mentions Anna (bell), a version, a link, a member.
  const B = await person(browser, JONAS)
  const A = await person(browser, ANNA, { contacts: [{ id: 'c-lena', name: 'Lena Vogt', email: 'lena@beispiel.de' }] })
  const docId = await createDoc(A.page, 'docs', 'docs-offer')
  await createDoc(A.page, 'sheets', 'sheets-budget')
  await createDoc(A.page, 'slides', 'slides-pitch')
  await A.page.goto(`/d/${docId}`)
  await waitEditor(A.page, 'docs')
  const url = await shareLink(A.page, { role: 'editor' })
  await B.page.goto(url)
  await waitEditor(B.page, 'docs')
  await raw(B.page, 'selectText', { text: 'Ausgangslage' })
  await B.page.getByRole('tab', { name: 'Überprüfen' }).click()
  await B.page.locator('[data-ribbon="full"] [data-cmd="insert.comment"]').first().click()
  await B.page.locator('[data-new-comment] textarea').fill(`@${ANNA.name} Zahlen prüfen, bitte`)
  await B.page.getByRole('button', { name: 'Kommentieren' }).click()
  await expect(A.page.locator('[data-bell]')).toHaveAttribute('data-unread-count', '1', { timeout: 30_000 })
  await A.page.locator('[data-pane-toggle="history"]').click()
  await A.page.locator('[data-pane="history"]').getByRole('button', { name: 'Aktuelle Version speichern' }).click()
  await A.page.getByRole('textbox', { name: 'Name der neuen Version' }).fill('Entwurf')
  await A.page.locator('[data-pane="history"]').getByRole('button', { name: 'Speichern', exact: true }).click()
  await expect(A.page.locator('[data-version]', { hasText: 'Entwurf' })).toBeVisible({ timeout: 30_000 })
  await raw(A.page, 'selectText', { text: 'Preise' })
  await raw(A.page, 'insertText', { text: 'Kosten' })
  await A.page.locator('[data-share-button]').click()
  await A.page.locator('[data-invite-input]').fill('lena')
  await A.page.keyboard.press('Enter')
  await A.page.locator('[data-invite-send]').click()
  await A.page.keyboard.press('Escape')
  await B.context.close()

  const page = A.page
  const check = async (theme: string, name: string) => {
    const r = await contrastIssues(page, theme === 'kontrast' ? 7 : 4.5)
    results[`${theme}/${name}`] = r
    fs.writeFileSync(path.join(R3, 'contrast.json'), JSON.stringify(results, null, 1))
  }
  const openDoc = async () => {
    for (let i = 0; i < 2; i++) {
      await page.goto(`/d/${docId}`)
      try {
        await waitEditor(page, 'docs')
        return
      } catch (e) {
        if (i === 1) throw e
      }
    }
  }
  const screen = async (theme: string, size: 'desktop' | 'phone', name: string) => {
    await shot3(page, `${size}-${name}-${theme}`, 'themes')
    await check(theme, `${size}-${name}`)
  }

  for (const size of ['desktop', 'phone'] as const) {
    await page.setViewportSize(size === 'desktop' ? { width: 1440, height: 900 } : { width: 390, height: 844 })
    for (const theme of THEMES) {
      await setTheme(page, theme)
      await page.goto('/')
      await expect(page.locator('[data-doc-row], [data-doc-card]').first()).toBeVisible()
      await screen(theme, size, '01-start')
      await page.locator('[data-bell]').click()
      await screen(theme, size, '02-glocke')
      await page.keyboard.press('Escape')
      await page.goto('/templates')
      await screen(theme, size, '03-vorlagen')
      await page.goto(`/d/${docId}?pane=comments`)
      await waitEditor(page, 'docs')
      await expect(page.locator('[data-pane="comments"] [data-thread]').first()).toBeVisible()
      await screen(theme, size, '04-kommentare')
      await page.goto(`/d/${docId}?pane=history`)
      await waitEditor(page, 'docs')
      await expect(page.locator('[data-pane="history"] [data-version]', { hasText: 'Entwurf' })).toBeVisible({ timeout: 30_000 })
      await screen(theme, size, '05-verlauf')
      await page.locator('[data-pane="history"] [data-version]', { hasText: 'Entwurf' }).getByRole('button', { name: /Aktionen/ }).click()
      await page.getByRole('menuitem', { name: 'Mit aktueller Version vergleichen' }).click()
      await expect(page.locator('[data-compare-docs]')).toBeVisible({ timeout: 30_000 })
      if (size === 'phone') await page.keyboard.press('Escape')
      await screen(theme, size, '06-vergleich')
      await openDoc()
      await page.locator(size === 'phone' ? '[data-phone-menu]' : '[data-share-button]').click()
      if (size === 'phone') await page.getByRole('menuitem', { name: 'Befehle suchen …' }).click()
      else {
        const dlg = page.locator('[data-dialog="share"]')
        await expect(dlg).toBeVisible()
        await dlg.locator('[data-safety-toggle]').first().click()
        await screen(theme, size, '07-teilen')
        await page.keyboard.press('Escape')
        await page.keyboard.press('Alt+q')
      }
      await page.locator('[data-palette-input]').fill('format')
      await screen(theme, size, '08-befehle')
      await page.keyboard.press('Escape')
      if (size === 'phone') {
        await page.getByRole('button', { name: 'Teilen' }).click()
        await expect(page.locator('[data-dialog="share"]')).toBeVisible()
        await screen(theme, size, '07-teilen')
        await page.keyboard.press('Escape')
      }
      await page.goto('/settings#contacts')
      await screen(theme, size, '09-einstellungen')
    }
  }

  fs.writeFileSync(path.join(R3, 'contrast.json'), JSON.stringify(results, null, 1))
  const failing = Object.entries(results).filter(([, r]) => r.issues.length)
  if (failing.length) console.log(JSON.stringify(failing.map(([k, r]) => [k, r.issues.slice(0, 6)]), null, 1))
  expect(failing.map(([k, r]) => `${k}: ${r.issues.length}`)).toEqual([])
  await A.context.close()
})
