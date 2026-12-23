import { expect, test, type Page } from '@playwright/test'

import { commandLog, lastCall, openEditor, shellCommands } from './helpers'

const TABS = {
  docs: ['Start', 'Einfügen', 'Entwurf', 'Layout', 'Referenzen', 'Überprüfen', 'Ansicht', 'KI'],
  sheets: ['Start', 'Einfügen', 'Seitenlayout', 'Formeln', 'Daten', 'Überprüfen', 'Ansicht', 'KI'],
  slides: ['Start', 'Einfügen', 'Entwurf', 'Übergänge', 'Animationen', 'Bildschirmpräsentation', 'Überprüfen', 'Ansicht', 'KI'],
} as const

/** Click every button on the visible ribbon; editor commands must reach the adapter. */
async function clickAll(page: Page, app: string, shell: Set<string>) {
  const ribbon = page.locator('[data-ribbon="full"]')
  const buttons = ribbon.locator('button[data-cmd]:not([role=combobox])')
  const n = await buttons.count()
  expect(n).toBeGreaterThan(2)
  let checked = 0
  for (let i = 0; i < n; i++) {
    const b = buttons.nth(i)
    const cmd = (await b.getAttribute('data-cmd'))!
    if (shell.has(cmd) || cmd === 'edit.find' || (await b.isDisabled())) continue
    const before = (await commandLog(page)).length
    await b.click()
    await page.keyboard.press('Escape')
    const log = await commandLog(page)
    expect(log.length, `${app}: ${cmd} should reach EditorApi.run`).toBe(before + 1)
    expect(log.at(-1)!.command).toBe(cmd)
    expect(log.at(-1)!.app).toBe(app)
    checked++
  }
  return checked
}

for (const app of ['docs', 'sheets', 'slides'] as const) {
  test(`${app}: every ribbon tab renders and its buttons call the editor adapter`, async ({ page }) => {
    await openEditor(page, `/new/${app}`)
    await page.getByRole('button', { name: 'Schließen' }).first().click() // close the AI pane: more room, no overlap
    const shell = new Set<string>(await shellCommands(page))
    let total = 0
    for (const tab of TABS[app]) {
      await page.locator(`[role=tab][data-tab="${tab}"]`).click()
      await expect(page.locator('[data-ribbon="full"]')).toHaveAttribute('aria-label', `Menüband ${tab}`)
      await expect(page.locator('[data-ribbon="full"] [role=group]').first()).toBeVisible()
      if (tab === 'KI') {
        await expect(page.locator('[data-pane="ai"]')).toBeVisible()
        continue
      }
      total += await clickAll(page, app, shell)
    }
    expect(total).toBeGreaterThan(40)
  })
}

test('toolbar state follows getState (bold, alignment, styles, selects)', async ({ page }) => {
  await openEditor(page, '/new/docs')
  const bold = page.locator('[data-ribbon="full"] [data-cmd="format.bold"]')
  await expect(bold).toHaveAttribute('aria-pressed', 'false')
  await bold.click()
  await expect(bold).toHaveAttribute('aria-pressed', 'true')
  const center = page.locator('[data-ribbon="full"] [data-cmd="paragraph.align"][aria-label="Zentriert"]')
  await center.click()
  await expect(center).toHaveAttribute('aria-pressed', 'true')
  await expect(page.locator('[data-ribbon="full"] [data-cmd="paragraph.align"][aria-label="Linksbündig"]')).toHaveAttribute('aria-pressed', 'false')
  await page.locator('[data-style="heading1"]').click()
  await expect(page.locator('[data-style="heading1"]')).toHaveAttribute('aria-checked', 'true')
  expect(await lastCall(page)).toMatchObject({ command: 'style.apply', args: { value: 'heading1' } })
  await page.getByRole('combobox', { name: 'Schriftart' }).click()
  await page.getByRole('option', { name: 'Georgia' }).click()
  expect(await lastCall(page)).toMatchObject({ command: 'format.fontFamily', args: { value: 'Georgia' } })
  await expect(page.getByRole('combobox', { name: 'Schriftart' })).toContainText('Georgia')
  await page.getByRole('combobox', { name: 'Schriftgrad' }).click()
  await page.getByRole('option', { name: '14', exact: true }).click()
  expect(await lastCall(page)).toMatchObject({ command: 'format.fontSize', args: { value: 14 } })
  await page.locator('[data-cmd="format.fontGrow"]').click()
  await expect(page.getByRole('combobox', { name: 'Schriftgrad' })).toContainText('15')
})

test('keyboard: shortcuts, ribbon arrow keys, collapse, context menu, backstage', async ({ page }) => {
  await openEditor(page, '/new/docs')
  await page.locator('[data-editor-root]').click({ position: { x: 20, y: 300 } })
  await page.keyboard.press('Control+b')
  expect(await lastCall(page)).toMatchObject({ command: 'format.bold' })
  await page.keyboard.press('Control+i')
  expect(await lastCall(page)).toMatchObject({ command: 'format.italic' })
  await page.keyboard.press('Control+u')
  expect(await lastCall(page)).toMatchObject({ command: 'format.underline' })
  await page.keyboard.press('Control+z')
  expect(await lastCall(page)).toMatchObject({ command: 'edit.undo' })
  await page.keyboard.press('Control+y')
  expect(await lastCall(page)).toMatchObject({ command: 'edit.redo' })
  await page.keyboard.press('Control+k')
  expect(await lastCall(page)).toMatchObject({ command: 'insert.link' })
  await page.keyboard.press('Control+s')
  await expect(page.getByText('Alles gespeichert')).toBeVisible()
  await page.keyboard.press('Control+f')
  await expect(page.locator('[data-doc-search]')).toBeFocused()
  await page.keyboard.type('Preise')
  await page.keyboard.press('Control+b') // typing in the search box: no format command
  expect(await lastCall(page)).toMatchObject({ command: 'insert.link' })
  await page.keyboard.press('Enter')
  expect(await lastCall(page)).toMatchObject({ command: 'edit.find', args: { query: 'Preise' } })

  // Ribbon: one tab stop, arrow keys move.
  const first = page.locator('[data-ribbon="full"] [data-ribbon-item]').first()
  await first.focus()
  await page.keyboard.press('ArrowRight')
  const focusedCmd = await page.evaluate(() => document.activeElement?.getAttribute('data-cmd'))
  expect(focusedCmd).toBe('clipboard.cut')
  await page.keyboard.press('Enter')
  expect(await lastCall(page)).toMatchObject({ command: 'clipboard.cut' })

  // Tabs: arrow keys switch tabs.
  await page.locator('[role=tab][data-tab="Start"]').focus()
  await page.keyboard.press('ArrowRight')
  await expect(page.locator('[data-ribbon="full"]')).toHaveAttribute('aria-label', 'Menüband Einfügen')

  // Collapse and expand.
  await page.getByRole('button', { name: 'Menüband reduzieren' }).click()
  await expect(page.locator('[data-ribbon="full"]')).toHaveCount(0)
  await page.getByRole('button', { name: 'Menüband anzeigen' }).click()
  await expect(page.locator('[data-ribbon="full"]')).toBeVisible()

  // Context menu.
  await page.locator('[data-editor-root]').click({ button: 'right', position: { x: 200, y: 300 } })
  await expect(page.locator('[data-context-menu]')).toBeVisible()
  await page.locator('[data-context-menu] [data-cmd="clipboard.copy"]').click()
  expect(await lastCall(page)).toMatchObject({ command: 'clipboard.copy' })
  await page.locator('[data-editor-root]').click({ button: 'right', position: { x: 200, y: 300 } })
  await page.locator('[data-context-menu] [data-cmd="insert.comment"]').click()
  await expect(page.locator('[data-new-comment]')).toBeVisible()

  // Backstage: Datei tab, export markdown, Escape closes.
  await page.locator('[role=tab][data-tab="Datei"]').click()
  await expect(page.locator('[data-backstage="info"]')).toBeVisible()
  await page.locator('[data-backstage-nav="export"]').click()
  const download = page.waitForEvent('download')
  await page.locator('[data-export="md"]').click()
  expect((await download).suggestedFilename()).toBe('Unbenanntes Dokument.md')
  await page.locator('[data-export="docx"]').click()
  await expect(page.getByText('Export als DOCX folgt')).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(page.locator('[data-backstage]')).toHaveCount(0)
})

test('comments pane: add, reply, resolve, filter', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot')
  await page.getByRole('button', { name: 'Kommentare' }).click()
  const pane = page.locator('[data-pane="comments"]')
  await expect(pane.locator('[data-thread]')).toHaveCount(2)
  await pane.getByRole('radio', { name: /Erledigt/ }).click()
  await expect(pane.locator('[data-thread]')).toHaveCount(1)
  await pane.getByRole('radio', { name: /Alle/ }).click()
  await expect(pane.locator('[data-thread]')).toHaveCount(3)
  await pane.getByRole('radio', { name: /Offen/ }).click()
  await pane.getByRole('button', { name: 'Neuer Kommentar' }).click()
  await pane.getByRole('textbox', { name: 'Kommentar schreiben …' }).fill('Bitte Zahlen prüfen')
  await pane.getByRole('button', { name: 'Kommentieren' }).click()
  await expect(pane.locator('[data-thread]')).toHaveCount(3)
  const t = pane.locator('[data-thread]').filter({ hasText: 'Bitte Zahlen prüfen' })
  await t.getByRole('button', { name: 'Antworten …' }).click()
  await t.getByRole('textbox', { name: 'Antworten …' }).fill('Mache ich')
  await t.getByRole('button', { name: 'Antworten', exact: true }).click()
  await expect(t).toContainText('Mache ich')
  await t.getByRole('button', { name: 'Als erledigt markieren' }).click()
  await expect(pane.locator('[data-thread]')).toHaveCount(2)
})

test('presence: avatars from awareness, follow on click', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot')
  await expect(page.locator('[data-presence]')).toHaveCount(3)
  await page.locator('[data-presence="Anna Berg"]').click()
  await expect(page.locator('[data-following]')).toContainText('Du folgst Anna Berg')
  const call = await lastCall(page)
  expect(call?.command).toBe('view.followUser')
  expect(typeof (call!.args as { value: number }).value).toBe('number')
  await page.getByRole('button', { name: 'Folgen beenden' }).click()
  await expect(page.locator('[data-following]')).toHaveCount(0)
  expect(await lastCall(page)).toMatchObject({ command: 'view.followUser', args: { value: null } })
})

test('status bar: zoom and views go through the adapter', async ({ page }) => {
  await openEditor(page, '/d/demo-angebot')
  await page.locator('[data-statusbar]').getByRole('button', { name: 'Vergrößern' }).click()
  expect(await lastCall(page)).toMatchObject({ command: 'view.zoom', args: { value: 110 } })
  await expect(page.locator('[data-statusbar]')).toContainText('110 %')
  await page.locator('[data-statusbar]').getByRole('radio', { name: 'Lesemodus' }).click()
  expect(await lastCall(page)).toMatchObject({ command: 'view.mode', args: { value: 'read' } })
  await expect(page.locator('[data-statusbar]')).toContainText('Seite 1 von 3')
  await expect(page.locator('[data-statusbar]')).toContainText('412 Wörter')
})
