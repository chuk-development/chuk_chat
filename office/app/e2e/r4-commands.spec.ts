/*
 * Round 4: the ribbon commands that were "Folgt" now reach the packages.
 * Each test clicks the real ribbon button (and the dialog it opens) and
 * checks the effect in the document. Two-person tests for the comments of
 * Sheets and Slides through the package comment model (api.comments).
 * Screenshots: _scratch/office/wiring/e2e/.
 */
import fs from 'node:fs'
import path from 'node:path'

import { expect, test, type Page } from '@playwright/test'

import { ANNA, createDoc, JONAS, pkgState, raw, readView, settle, shareLink, waitEditor, type App, SLOW } from './helpers'
import { person } from './r3'

const OUT = path.resolve(import.meta.dirname, '../../../_scratch/office/wiring/e2e')
fs.mkdirSync(OUT, { recursive: true })
const shot = async (page: Page, name: string) => {
  await settle(page, 300)
  await page.screenshot({ path: path.join(OUT, `${name}.png`) })
}

/** Click a ribbon button of a tab (optionally the one with this label). */
async function ribbon(page: Page, tab: string, cmd: string, label?: string) {
  await page.getByRole('tab', { name: tab, exact: true }).click()
  const all = page.locator(`[data-ribbon="full"] button[data-cmd="${cmd}"]`)
  const b = label ? all.filter({ hasText: label }).first() : all.first()
  await expect(b).not.toHaveAttribute('aria-disabled', 'true')
  await b.click()
}

/** Pick an option of the shell's choice dialog. */
async function choose(page: Page, value: string) {
  await page.locator(`[data-dialog="ask"] [data-choice="${value}"]`).click()
  await expect(page.locator('[data-dialog="ask"]')).toHaveCount(0)
}

/** Fill the shell's text dialog and confirm. */
async function answer(page: Page, text: string) {
  const dlg = page.locator('[data-dialog="ask"]')
  await dlg.locator('input').first().fill(text)
  await dlg.locator('button[type="submit"]').click()
  await expect(dlg).toHaveCount(0)
}

const st = <T = Record<string, unknown>>(page: Page) => pkgState<T>(page)
const shellState = (page: Page) => page.evaluate(() => (window as unknown as { __chukOffice: { api: { getState(): Record<string, unknown> } } }).__chukOffice.api.getState())

test.describe('docs: former "Folgt" commands', () => {
  test('page setup, design, references, review', async ({ browser }) => {
    test.setTimeout(240_000 * SLOW)
    const A = await person(browser, ANNA)
    const page = A.page
    await createDoc(page, 'docs', 'docs-offer')

    // 1 Layout > Ausrichtung: portrait <-> landscape, pressed when landscape.
    await ribbon(page, 'Layout', 'layout.orientation')
    await expect.poll(async () => (await st<{ orientation: string }>(page)).orientation).toBe('landscape')
    await expect(page.locator('[data-ribbon="full"] [data-cmd="layout.orientation"]')).toHaveAttribute('aria-pressed', 'true')
    await shot(page, 'docs-01-querformat')
    await ribbon(page, 'Layout', 'layout.orientation')
    await expect.poll(async () => (await st<{ orientation: string }>(page)).orientation).toBe('portrait')

    // 2 Seitenränder
    await ribbon(page, 'Layout', 'layout.margins')
    await choose(page, 'wide')
    await expect.poll(async () => (await st<{ margins: string }>(page)).margins).toBe('wide')

    // 3 Spalten
    await ribbon(page, 'Layout', 'layout.columns')
    await choose(page, '2')
    await expect.poll(async () => (await st<{ columns: number }>(page)).columns).toBe(2)
    await shot(page, 'docs-02-zwei-spalten')
    await ribbon(page, 'Layout', 'layout.columns')
    await choose(page, '1')

    // 4 Format
    await ribbon(page, 'Layout', 'layout.size')
    await choose(page, 'A5')
    await expect.poll(async () => (await st<{ pageSize: string }>(page)).pageSize).toBe('A5')
    await ribbon(page, 'Layout', 'layout.size')
    await choose(page, 'A4')

    // 5 Zeilennummern (toggle, pressed)
    await ribbon(page, 'Layout', 'layout.lineNumbers')
    await expect.poll(async () => (await st<{ lineNumbers: boolean }>(page)).lineNumbers).toBe(true)
    await expect(page.locator('[data-ribbon="full"] [data-cmd="layout.lineNumbers"]')).toHaveAttribute('aria-pressed', 'true')

    // 6 Entwurf > Wasserzeichen
    await ribbon(page, 'Entwurf', 'design.watermark')
    await choose(page, 'ENTWURF')
    await expect.poll(async () => (await st<{ watermark: { text: string } | null }>(page)).watermark?.text).toBe('ENTWURF')
    await expect(page.getByText('ENTWURF').first()).toBeVisible()
    await shot(page, 'docs-03-wasserzeichen')

    // 7 Seitenfarbe
    await ribbon(page, 'Entwurf', 'design.pageColor')
    await choose(page, '#eff6ff')
    await expect.poll(async () => (await st<{ pageColor: string }>(page)).pageColor).toBe('#eff6ff')

    // 8 Designs
    await ribbon(page, 'Entwurf', 'design.theme')
    await choose(page, 'modern')
    await expect.poll(async () => (await st<{ designTheme: string }>(page)).designTheme).toBe('modern')

    // 9 Seitenränder (Rahmen)
    await ribbon(page, 'Entwurf', 'design.pageBorders')
    await choose(page, 'double')
    await expect.poll(async () => (await st<{ pageBorder: { style: string } | null }>(page)).pageBorder?.style).toBe('double')
    await shot(page, 'docs-04-design')

    // 10 Einfügen > Deckblatt
    await raw(page, 'selectText', { text: 'Ausgangslage' })
    await ribbon(page, 'Einfügen', 'insert.coverPage')
    await expect.poll(() => readView(page)).toContain('Untertitel')

    // 11 Start > Liste mit mehreren Ebenen
    await raw(page, 'selectText', { text: 'Konzept, Seitenstruktur' })
    await ribbon(page, 'Start', 'paragraph.multilevelList')
    await expect.poll(async () => (await st<{ multilevelList: boolean }>(page)).multilevelList).toBe(true)

    // 12 Referenzen > Zitat einfügen (new source in the form dialog)
    await raw(page, 'selectText', { text: 'Ausgangslage' })
    await ribbon(page, 'Referenzen', 'references.citation')
    const form = page.locator('[data-dialog="ask"]')
    await form.locator('[data-field="author"]').fill('Berg')
    await form.locator('[data-field="title"]').fill('Webdesign heute')
    await form.locator('[data-field="year"]').fill('2026')
    await form.locator('button[type="submit"]').click()
    await expect.poll(async () => ((await st<{ sources: unknown[] }>(page)).sources ?? []).length).toBe(1)

    // 13 Endnote
    await ribbon(page, 'Referenzen', 'references.endnote')
    await answer(page, 'Quelle der Zahlen: Kalkulation 2026')
    await expect.poll(() => readView(page)).toContain('Kalkulation 2026')

    // 14 Ansicht > Navigationsbereich, Lineal
    await ribbon(page, 'Ansicht', 'view.navigation')
    await expect.poll(async () => (await st<{ navigation: boolean }>(page)).navigation).toBe(true)
    await expect(page.locator('[data-ribbon="full"] [data-cmd="view.navigation"]')).toHaveAttribute('aria-pressed', 'true')
    await shot(page, 'docs-05-navigation')
    const ruler = (await st<{ ruler: boolean }>(page)).ruler
    await ribbon(page, 'Ansicht', 'view.ruler')
    await expect.poll(async () => (await st<{ ruler: boolean }>(page)).ruler).toBe(!ruler)

    // 15 Überprüfen > Bearbeitung einschränken
    await ribbon(page, 'Überprüfen', 'review.protect')
    await choose(page, 'comment')
    await expect.poll(async () => (await st<{ restrict: string }>(page)).restrict).toBe('comment')
    await ribbon(page, 'Überprüfen', 'review.protect')
    await choose(page, 'none')

    // 16 Format übertragen (toggle state)
    await raw(page, 'selectText', { text: 'Ausgangslage' })
    await ribbon(page, 'Start', 'format.painter')
    await expect.poll(async () => (await shellState(page)).formatPainter).toBe(true)
    await page.keyboard.press('Escape')
    await A.context.close()
  })
})

test.describe('sheets: former "Folgt" commands', () => {
  test('pivot, conditional format, view, page setup, table, protect', async ({ browser }) => {
    test.setTimeout(240_000 * SLOW)
    const A = await person(browser, ANNA)
    const page = A.page
    await createDoc(page, 'sheets', 'sheets-budget')
    await page.waitForTimeout(800)

    // 1 PivotTable: dialog, one field as rows, one as values -> a new sheet.
    const sheets0 = ((await st<{ sheets: unknown[] }>(page)).sheets ?? []).length
    await raw(page, 'select', { range: 'A1:C4' })
    await ribbon(page, 'Einfügen', 'insert.pivot')
    const pivot = page.locator('[role="dialog"][data-dialog="PivotTable erstellen"]')
    await expect(pivot).toBeVisible()
    const selects = pivot.locator('[data-pivot-fields] select[aria-label^="Bereich für"]')
    await selects.nth(0).selectOption('row')
    await selects.nth(1).selectOption('value')
    await shot(page, 'sheets-01-pivot-dialog')
    await pivot.locator('[data-pivot-ok]').click()
    await expect.poll(async () => ((await st<{ sheets: unknown[] }>(page)).sheets ?? []).length).toBe(sheets0 + 1)
    await expect.poll(async () => (await st<{ pivot: string | null }>(page)).pivot).toBeTruthy()
    await shot(page, 'sheets-02-pivot')
    await raw(page, 'setActiveSheet', { sid: ((await st<{ sheets: { id: string }[] }>(page)).sheets[0]).id })

    // 2 Bedingte Formatierung: manager dialog, add a data bar rule.
    await raw(page, 'select', { range: 'B2:B4' })
    await ribbon(page, 'Start', 'style.conditional')
    const cf = page.locator('[role="dialog"][data-dialog="Bedingte Formatierung verwalten"]')
    await expect(cf).toBeVisible()
    await cf.locator('select[aria-label="Regeltyp"]').selectOption('bar')
    await cf.locator('[data-cf-add]').click()
    await expect(cf.locator('[data-cf-list] > div').first()).toContainText(/Datenbalken|Balken/)
    await shot(page, 'sheets-03-bedingte-formatierung')
    await cf.getByRole('button', { name: 'Schließen' }).last().click()
    await expect(cf).toHaveCount(0)

    // 3 Formeln anzeigen (toggle)
    await ribbon(page, 'Formeln', 'formula.showFormulas')
    await expect.poll(async () => (await st<{ showFormulas: boolean }>(page)).showFormulas).toBe(true)
    await expect(page.locator('[data-ribbon="full"] [data-cmd="formula.showFormulas"]')).toHaveAttribute('aria-pressed', 'true')
    await ribbon(page, 'Formeln', 'formula.showFormulas')

    // 4-6 Ansicht: Gitternetzlinien, Überschriften, Bearbeitungsleiste
    await ribbon(page, 'Ansicht', 'view.gridlines')
    await expect.poll(async () => (await st<{ gridlines: boolean }>(page)).gridlines).toBe(false)
    await ribbon(page, 'Ansicht', 'view.headings')
    await expect.poll(async () => (await st<{ headings: boolean }>(page)).headings).toBe(false)
    await ribbon(page, 'Ansicht', 'view.formulaBar')
    await expect.poll(async () => (await st<{ formulaBar: boolean }>(page)).formulaBar).toBe(false)
    await shot(page, 'sheets-04-ansicht')
    for (const c of ['view.gridlines', 'view.headings', 'view.formulaBar']) await ribbon(page, 'Ansicht', c)

    // 7 Seitenlayout: Querformat, Gitternetz drucken
    await ribbon(page, 'Seitenlayout', 'page.orientation')
    await expect.poll(async () => (await st<{ orientation: string }>(page)).orientation).toBe('landscape')
    await ribbon(page, 'Seitenlayout', 'page.gridlines')
    await expect.poll(async () => (await st<{ printGridlines: boolean }>(page)).printGridlines).toBe(true)

    // 8 Ansicht > Seitenlayout (page view of the package)
    await page.getByRole('tab', { name: 'Ansicht', exact: true }).click()
    await page.locator('[data-ribbon="full"] button[data-cmd="view.mode"]').filter({ hasText: 'Seiten' }).click()
    await expect.poll(async () => (await st<{ viewMode: string }>(page)).viewMode).toBe('page')
    await shot(page, 'sheets-05-seitenlayout')
    await page.locator('[data-ribbon="full"] button[data-cmd="view.mode"]').filter({ hasText: 'Normal' }).click()

    // 9 Als Tabelle formatieren: header, bands and a filter
    await raw(page, 'select', { range: 'A1:C4' })
    await ribbon(page, 'Einfügen', 'style.asTable')
    await expect.poll(async () => (await st<{ filterOn: boolean }>(page)).filterOn).toBe(true)

    // 10 Zoom (status bar +, the package zooms)
    await page.locator('[data-statusbar] button[aria-label="Vergrößern"]').click()
    await expect.poll(async () => (await st<{ zoom: number }>(page)).zoom).toBe(110)

    // 11 Gruppieren: an outline group of the selected rows (Y.Doc type groups:<sheet>)
    await raw(page, 'select', { range: 'A3:A5' })
    await ribbon(page, 'Daten', 'data.group')
    await expect
      .poll(() =>
        page.evaluate(() => {
          const d = (window as unknown as { __chukOffice: { doc: { share: Map<string, { size?: number; length?: number }> } } }).__chukOffice.doc
          return [...d.share.entries()].filter(([k]) => k.startsWith('groups:')).reduce((n, [, v]) => n + (v.size ?? v.length ?? 0), 0)
        }),
      )
      .toBeGreaterThan(0)
    await shot(page, 'sheets-06-gruppe')

    // 12 Blatt schützen (toggle state)
    await ribbon(page, 'Überprüfen', 'review.protectSheet')
    const prot = page.locator('[role="dialog"][data-dialog="Bereiche und Blätter schützen"]')
    await expect(prot).toBeVisible()
    await shot(page, 'sheets-07-schutz-dialog')
    await prot.locator('[data-protect-ok]').click()
    await expect.poll(async () => (await st<{ sheetProtected: boolean }>(page)).sheetProtected).toBe(true)
    await A.context.close()
  })
})

test.describe('slides: former "Folgt" commands', () => {
  test('transitions, animations, footer, size, sections, design ideas, table merge', async ({ browser }) => {
    test.setTimeout(240_000 * SLOW)
    const A = await person(browser, ANNA)
    const page = A.page
    await createDoc(page, 'slides', 'slides-pitch')

    // 1 Übergang Zoom (was "Folgt")
    await ribbon(page, 'Übergänge', 'transition.set', 'Zoom')
    await expect.poll(async () => (await st<{ transition: string }>(page)).transition).toBe('zoom')
    await shot(page, 'slides-01-uebergang')

    // 2 Dauer
    await ribbon(page, 'Übergänge', 'transition.duration')
    await answer(page, '1,5')
    await expect.poll(async () => (await st<{ transitionDuration: number }>(page)).transitionDuration).toBe(1.5)

    // 3 Bei Mausklick (toggle)
    await ribbon(page, 'Übergänge', 'transition.onClick')
    await expect.poll(async () => (await st<{ advanceOnClick: boolean }>(page)).advanceOnClick).toBe(false)

    // 4 Animation "Einfliegen" on the title
    await raw(page, 'edit.selectAll')
    const first = ((await st<{ selection: string[] }>(page)).selection ?? [])[0]
    await raw(page, 'edit.select', { ids: [first] })
    await ribbon(page, 'Animationen', 'animation.set', 'Einfliegen')
    await expect.poll(async () => (await st<{ animation: string }>(page)).animation).toBe('flyIn')

    // 5 Start: nach vorheriger
    await ribbon(page, 'Animationen', 'animation.start')
    await choose(page, 'afterPrevious')
    await expect.poll(async () => (await st<{ animationStart: string }>(page)).animationStart).toBe('afterPrevious')

    // 6 Animationsbereich
    await ribbon(page, 'Animationen', 'animation.pane')
    await expect.poll(async () => (await st<{ animationPane: boolean }>(page)).animationPane).toBe(true)
    await shot(page, 'slides-02-animationsbereich')
    await ribbon(page, 'Animationen', 'animation.pane')

    // 7 Kopf- und Fußzeile: the package dialog, slide number on
    await ribbon(page, 'Einfügen', 'insert.footer')
    const footer = page.locator('[role="dialog"].os-dialog')
    await expect(footer).toBeVisible()
    await shot(page, 'slides-03-fusszeile-dialog')
    if (!(await footer.locator('[data-testid="footer-number"]').isChecked())) await footer.locator('[data-testid="footer-number"]').check()
    await footer.locator('[data-testid="dialog-ok"]').click()
    await expect.poll(async () => ((await st<{ footer: { number?: boolean } | null }>(page)).footer ?? {}).number).toBe(true)

    // 8 Foliengröße: the package dialog, custom size
    await ribbon(page, 'Entwurf', 'design.slideSize')
    const size = page.locator('[role="dialog"].os-dialog')
    await expect(size).toBeVisible()
    await shot(page, 'slides-04-foliengroesse-dialog')
    await size.locator('[data-testid="dialog-ok"]').click()
    await expect(size).toHaveCount(0)

    // 9 Abschnitt
    await ribbon(page, 'Start', 'slide.section')
    await page.locator('[data-testid="name-input"]').fill('Einleitung')
    await page.locator('[data-testid="dialog-ok"]').click()
    await expect.poll(async () => ((await st<{ sections: { name: string }[] }>(page)).sections ?? []).map((s) => s.name)).toContain('Einleitung')

    // 10 Gitternetzlinien und Lineal
    await ribbon(page, 'Ansicht', 'view.gridlines')
    await expect.poll(async () => (await st<{ gridlines: boolean }>(page)).gridlines).toBe(true)
    await ribbon(page, 'Ansicht', 'view.ruler')
    await expect.poll(async () => (await st<{ ruler: boolean }>(page)).ruler).toBe(true)
    await shot(page, 'slides-05-gitter-lineal')
    await ribbon(page, 'Ansicht', 'view.gridlines')
    await ribbon(page, 'Ansicht', 'view.ruler')

    // 11 Design ideas of the package (Designer): apply the first idea.
    const before = await readView(page)
    await raw(page, 'design.ideas', { open: true })
    await expect(page.locator('[data-testid="design-ideas"] .os-idea').first()).toBeVisible()
    await shot(page, 'slides-06-designideen')
    await page.locator('[data-testid="design-ideas"] .os-idea').first().click()
    await expect.poll(() => readView(page)).not.toBe(before)
    await raw(page, 'design.ideas', { open: false })

    // 12 Tabelle: insert from the ribbon, select two cells, merge in the context bar.
    await ribbon(page, 'Einfügen', 'insert.table')
    await raw(page, 'table.selectCells', { r0: 0, c0: 0, r1: 0, c1: 1 })
    await page.locator('[data-testid="tbl-merge"]').click()
    await expect.poll(() => readView(page)).toContain('merges=')
    await shot(page, 'slides-07-tabelle-verbunden')

    // 13 Varianten (package theme dialog)
    await ribbon(page, 'Entwurf', 'design.variant')
    await expect(page.locator('[data-testid="theme-variants"]')).toBeVisible()
    await page.keyboard.press('Escape')
    await A.context.close()
  })
})

/* Comments of Sheets and Slides through the package model, two people. */
for (const app of ['sheets', 'slides'] as App[]) {
  test(`${app}: comments through the package model, two people`, async ({ browser }) => {
    test.setTimeout(240_000 * SLOW)
    const A = await person(browser, ANNA)
    const B = await person(browser, JONAS)
    await createDoc(A.page, app, app === 'sheets' ? 'sheets-budget' : 'slides-pitch')
    const url = await shareLink(A.page, { role: 'editor' })
    await B.page.goto(url)
    await waitEditor(B.page, app)
    if (app === 'sheets') await raw(A.page, 'select', { range: 'B3' })
    else {
      await raw(A.page, 'edit.selectAll')
      const first = ((await st<{ selection: string[] }>(A.page)).selection ?? [])[0]
      await raw(A.page, 'edit.select', { ids: [first] })
    }
    await A.page.getByRole('tab', { name: 'Überprüfen' }).click()
    await A.page.locator('[data-ribbon="full"] [data-cmd="insert.comment"]').first().click()
    const pane = A.page.locator('[data-pane="comments"]')
    await pane.locator('[data-new-comment] textarea').fill('Stimmt diese Zahl?')
    await pane.getByRole('button', { name: 'Kommentieren' }).click()
    await expect(pane.locator('[data-thread]', { hasText: 'Stimmt diese Zahl?' })).toBeVisible()

    // Stored in the package model (not the shell map), anchored to the cell / element.
    await expect.poll(async () => ((await st<{ comments: { text: string }[] }>(A.page)).comments ?? []).map((c) => c.text)).toContain('Stimmt diese Zahl?')
    const shellMap = await A.page.evaluate(() => (window as unknown as { __chukOffice: { doc: { getMap(n: string): { size: number } } } }).__chukOffice.doc.getMap('officeComments').size)
    expect(shellMap).toBe(0)
    if (app === 'sheets') await expect(pane.locator('[data-thread]').first()).toContainText('B3')

    // Jonas sees it live, in his pane and in the package; he answers.
    await expect.poll(async () => ((await st<{ comments: { text: string }[] }>(B.page)).comments ?? []).map((c) => c.text), { timeout: 30_000 }).toContain('Stimmt diese Zahl?')
    await B.page.locator('[data-pane-toggle="comments"]').click()
    const bThread = B.page.locator('[data-pane="comments"] [data-thread]', { hasText: 'Stimmt diese Zahl?' })
    await expect(bThread).toBeVisible()
    await bThread.getByRole('button', { name: 'Antworten …' }).click()
    await bThread.locator('textarea').fill('Ja, geprüft.')
    await bThread.getByRole('button', { name: 'Antworten', exact: true }).click()
    await expect(pane.locator('[data-thread]', { hasText: 'Stimmt diese Zahl?' })).toContainText('Ja, geprüft.', { timeout: 30_000 })
    await shot(A.page, `${app}-comments-two-people`)

    // Anna resolves: it is resolved for Jonas too.
    await pane.locator('[data-thread]', { hasText: 'Stimmt diese Zahl?' }).getByRole('button', { name: /Erledigt|Als erledigt/ }).first().click()
    await expect.poll(async () => ((await st<{ comments: { resolved: boolean }[] }>(B.page)).comments ?? [])[0]?.resolved, { timeout: 30_000 }).toBe(true)
    await A.context.close()
    await B.context.close()
  })

  test(`${app}: old shell threads move into the package model once (comments.migrate)`, async ({ browser }) => {
    const A = await person(browser, ANNA)
    const page = A.page
    const id = await createDoc(page, app, app === 'sheets' ? 'sheets-budget' : 'slides-pitch')
    // A thread the way the app stored it before the packages had comments.
    await page.evaluate((anchor) => {
      const w = window as unknown as { __chukOffice: { doc: { getMap(n: string): { set(k: string, v: unknown): void } } } }
      w.__chukOffice.doc.getMap('officeComments').set('old-1', { id: 'old-1', anchor, author: { id: 'u-anna', name: 'Anna Berg', color: '#0f766e' }, text: 'Alter Kommentar', createdAt: 1, resolved: false, replies: [] })
    }, app === 'sheets' ? 'Tabelle1!C4' : 'Folie 1')
    await page.goto(`/d/${id}`)
    await waitEditor(page, app)
    await expect.poll(async () => ((await st<{ comments: { text: string }[] }>(page)).comments ?? []).map((c) => c.text)).toContain('Alter Kommentar')
    await expect.poll(() => page.evaluate(() => (window as unknown as { __chukOffice: { doc: { getMap(n: string): { size: number } } } }).__chukOffice.doc.getMap('officeComments').size)).toBe(0)
    await A.context.close()
  })
}
