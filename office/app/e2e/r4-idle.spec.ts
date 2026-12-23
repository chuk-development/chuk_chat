/*
 * Idle shell: with two people connected and nobody typing, the shell must
 * not re-render (dev-only counters, src/lib/renderCount.ts) and the title
 * search results must stay the same DOM nodes (a render loop detached them:
 * "element was detached from the DOM" in r3-commands).
 */
import { expect, test, type Page } from '@playwright/test'

import { ANNA, JONAS, createDoc, newUser, raw, shareLink, waitEditor, waitSynced, type App, SLOW } from './helpers'

const renders = (page: Page) => page.evaluate(() => ({ ...(window as unknown as { __chukOfficeRenders?: Record<string, number> }).__chukOfficeRenders }))
const reset = (page: Page) => page.evaluate(() => void ((window as unknown as { __chukOfficeRenders?: Record<string, number> }).__chukOfficeRenders = {}))

for (const app of ['docs', 'sheets', 'slides'] as App[]) {
  test(`${app}: idle shell does not re-render with two people connected`, async ({ browser }) => {
    test.setTimeout(180_000 * SLOW)
    const A = await newUser(browser, ANNA)
    const B = await newUser(browser, JONAS)
    await createDoc(A.page, app, app === 'docs' ? 'docs-offer' : app === 'sheets' ? 'sheets-budget' : 'slides-pitch')
    const url = await shareLink(A.page, { role: 'editor' })
    await B.page.goto(url)
    await waitEditor(B.page, app)
    await waitSynced(B.page)
    // Both see each other.
    await expect(A.page.locator(`[data-presence="${JONAS.name}"]`).first()).toBeAttached({ timeout: 20_000 })
    // Both have a caret / selection in the document (remote carets in the awareness).
    if (app === 'docs') {
      await raw(A.page, 'selectText', { text: 'Ausgangslage' })
      await raw(B.page, 'selectText', { text: 'Leistungen' })
    }
    // Let the first sync, presence and template formulas settle.
    await A.page.waitForTimeout(4000)
    expect((await renders(A.page)).EditorShell ?? 0, 'counter is on in e2e builds').toBeGreaterThan(0)

    // Title search open with results: the rows must not be replaced while idle.
    await A.page.locator('[data-doc-search]').fill('fett')
    await expect(A.page.locator('[data-title-results] [data-palette-cmd]').first()).toBeVisible()
    await A.page.evaluate(() => {
      const list = document.querySelector('[data-title-results]')!
      const w = window as unknown as { __removed: number }
      w.__removed = 0
      new MutationObserver((ms) => ms.forEach((m) => (w.__removed += m.removedNodes.length))).observe(list, { childList: true, subtree: true })
    })
    await reset(A.page)
    await reset(B.page)
    await A.page.waitForTimeout(6000)
    const a = await renders(A.page)
    const b = await renders(B.page)
    const removed = await A.page.evaluate(() => (window as unknown as { __removed: number }).__removed)
    console.log(`[${app}] idle renders A`, JSON.stringify(a), 'B', JSON.stringify(b), 'removed', removed)
    expect(removed, 'title search rows replaced while idle').toBe(0)
    for (const name of ['EditorShell', 'TitleBar', 'Ribbon', 'StatusBar', 'CommandResults']) {
      expect(a[name] ?? 0, `A ${name}`).toBe(0)
      expect(b[name] ?? 0, `B ${name}`).toBe(0)
    }
    // The row is still clickable after the idle time (not detached).
    const row = A.page.locator('[data-title-results] [data-palette-cmd="format.bold"]')
    if (app !== 'slides' || (await row.count())) await row.first().click({ timeout: 5000 })
    await A.context.close()
    await B.context.close()
  })
}

test('title search: a second search right after a pick stays open (no stale blur timer)', async ({ browser }) => {
  const A = await newUser(browser, ANNA)
  const page = A.page
  await createDoc(page, 'docs', 'docs-offer')
  await raw(page, 'selectText', { text: 'Ausgangslage' })
  for (let i = 0; i < 3; i++) {
    await page.locator('[data-doc-search]').fill('fett')
    await expect(page.locator('[data-title-results] [data-palette-cmd="format.bold"]')).toBeVisible()
    await page.keyboard.press('ArrowDown')
    await page.keyboard.press('Enter')
    // At once (well inside the 120 ms the blur waits): the new results must stay.
    await page.locator('[data-doc-search]').fill('italic')
    await page.waitForTimeout(400)
    await expect(page.locator('[data-title-results] [data-palette-cmd="format.italic"]')).toBeVisible()
    await page.locator('[data-title-results] [data-palette-cmd="format.italic"]').click({ timeout: 5000 })
  }
  await A.context.close()
})
