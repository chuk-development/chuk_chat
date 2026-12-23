/*
 * Comments pane for all three apps (round 3): @mention with suggestions,
 * filters (open, mine, mentions, resolved, all), jump to the anchor, and
 * the bell: the mentioned person gets a notification that opens the thread.
 */
import { expect, test } from '@playwright/test'

import { ANNA, createDoc, JONAS, raw, shareLink, waitEditor, type App, SLOW } from './helpers'
import { person, shot3 } from './r3'

const SELECT: Record<App, (p: import('@playwright/test').Page) => Promise<void>> = {
  docs: (p) => raw(p, 'selectText', { text: 'Ausgangslage' }),
  sheets: (p) => raw(p, 'select', { range: 'B3' }),
  slides: async () => {},
}
const TEMPLATE: Record<App, string> = { docs: 'docs-offer', sheets: 'sheets-budget', slides: 'slides-pitch' }

for (const app of ['docs', 'sheets', 'slides'] as App[]) {
  test(`${app}: mention, filters, jump, bell`, async ({ browser }) => {
    test.setTimeout(240_000 * SLOW)
    const A = await person(browser, ANNA)
    const B = await person(browser, JONAS)
    const docId = await createDoc(A.page, app, TEMPLATE[app])
    const url = await shareLink(A.page, { role: 'editor' })
    await B.page.goto(url)
    await waitEditor(B.page, app)
    await expect(A.page.getByRole('button', { name: `${JONAS.name} folgen` })).toBeVisible({ timeout: 30_000 })

    /* Anna comments and mentions Jonas through the suggestion list. */
    await SELECT[app](A.page)
    await A.page.getByRole('tab', { name: 'Überprüfen' }).click()
    await A.page.locator('[data-ribbon="full"] [data-cmd="insert.comment"]').first().click()
    const pane = A.page.locator('[data-pane="comments"]')
    const box = pane.locator('[data-new-comment] textarea')
    await box.pressSequentially('Bitte prüfen @Jo', { delay: 10 })
    await expect(pane.locator('[data-mention-list]')).toContainText(JONAS.name)
    await shot3(A.page, `comments-${app}-01-erwaehnen`)
    await A.page.keyboard.press('Enter')
    await expect(box).toHaveValue(`Bitte prüfen @${JONAS.name} `)
    await box.pressSequentially('danke', { delay: 5 })
    await pane.getByRole('button', { name: 'Kommentieren' }).click()
    const thread = pane.locator('[data-thread]', { hasText: 'Bitte prüfen' })
    await expect(thread).toBeVisible()
    await expect(thread.locator('[data-mention]')).toHaveText(`@${JONAS.name}`)

    /* Jonas gets a notification and opens the thread from the bell (the other one: the shared document). */
    await expect(B.page.locator('[data-bell]')).toHaveAttribute('data-unread-count', '2', { timeout: 30_000 })
    await B.page.locator('[data-bell]').click()
    const item = B.page.locator('[data-bell-panel] [data-notification="mention"]')
    await expect(item).toContainText('hat dich erwähnt')
    await shot3(B.page, `comments-${app}-02-glocke`)
    await item.click()
    const bPane = B.page.locator('[data-pane="comments"]')
    await expect(bPane.locator('[data-thread][aria-current="true"]')).toContainText('Bitte prüfen')
    await expect(B.page.locator('[data-bell]')).toHaveAttribute('data-unread-count', '1')

    /* Filters: mentions for Jonas, mine for Anna; Jonas answers, Anna gets a reply notification. */
    await bPane.locator('[data-filter="mentions"]').click()
    await expect(bPane.locator('[data-thread]')).toHaveCount(1)
    await bPane.locator('[data-filter="mine"]').click()
    await expect(bPane.locator('[data-comments-empty]')).toBeVisible()
    await bPane.locator('[data-filter="open"]').click()
    const bThread = bPane.locator('[data-thread]', { hasText: 'Bitte prüfen' })
    await bThread.getByRole('button', { name: 'Antworten …' }).click()
    await bThread.locator('textarea').fill('Erledigt, siehe oben')
    await bThread.getByRole('button', { name: 'Antworten', exact: true }).click()
    await expect(A.page.locator('[data-bell]')).toHaveAttribute('data-unread-count', '1', { timeout: 30_000 })
    await pane.locator('[data-filter="mine"]').click()
    await expect(pane.locator('[data-thread]')).toHaveCount(1)
    await pane.locator('[data-filter="mentions"]').click()
    await expect(pane.locator('[data-comments-empty]')).toBeVisible()
    await pane.locator('[data-filter="open"]').click()
    await shot3(A.page, `comments-${app}-03-antwort`)

    /* Jump to the anchor: the editor shows the commented place. */
    await pane.locator('[data-thread]').first().locator('[data-jump]').click()
    await expect(pane.locator('[data-thread][aria-current="true"]')).toHaveCount(1)
    if (app === 'sheets') await expect.poll(() => A.page.evaluate(() => (window as unknown as { __chukOffice: { api: { getState(): { selection: string } } } }).__chukOffice.api.getState().selection)).toContain('B3')

    /* Resolve: it leaves "open" and shows under "resolved". */
    await pane.locator('[data-thread]').first().getByRole('button', { name: 'Als erledigt markieren' }).click()
    await expect(pane.locator('[data-thread]')).toHaveCount(0)
    await pane.locator('[data-filter="resolved"]').click()
    await expect(pane.locator('[data-thread]')).toHaveCount(1)
    void docId
    await A.context.close()
    await B.context.close()
  })
}

test('a document shared with me shows up in the bell', async ({ browser }) => {
  const A = await person(browser, ANNA)
  await createDoc(A.page, 'docs')
  const url = await shareLink(A.page, { role: 'viewer' })
  const B = await person(browser, JONAS)
  await B.page.goto(url)
  await waitEditor(B.page, 'docs')
  await B.page.goto('/')
  await expect(B.page.locator('[data-bell]')).toHaveAttribute('data-unread-count', '1')
  await B.page.locator('[data-bell]').click()
  await expect(B.page.locator('[data-notification="share"]')).toContainText('hat mit dir geteilt')
  await shot3(B.page, 'bell-geteilt')
  await A.context.close()
  await B.context.close()
})
