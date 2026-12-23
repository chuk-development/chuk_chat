/*
 * Collaboration, comments and version history (research section 4). Two
 * people in two browser contexts against the real server.
 */
import type { Page } from '@playwright/test'

import { pm, selectText, typeEnd } from './docshelp'
import { ANNA, broken, calm, clumsy, expect, JONAS, missing, newDoc, openDocUrl, pkgState, ribbon, test, waitSynced, works, seen } from './lib'
import { shareLink } from './sharehelp'
import { go, put, val, waitGrid } from './sheetshelp'

const docText = (p: Page) => pm(p).innerText()
async function poll(fn: () => Promise<boolean>, ms = 30_000) {
  const until = Date.now() + ms
  while (Date.now() < until) {
    if (await fn().catch(() => false)) return true
    await new Promise((r) => setTimeout(r, 500))
  }
  return false
}

test('collab: docs, two people', async ({ open, rec }) => {
  const A = await open(ANNA)
  const B = await open(JONAS)
  await newDoc(A.page, 'docs', 'docs-offer')
  const url = await shareLink(A.page, { role: 'editor' })
  await openDocUrl(B.page, url, 'docs')

  await rec.check('collab.coedit', A, async () => {
    await typeEnd(A.page, ' AnnaSchreibt')
    const bSees = await poll(async () => (await docText(B.page)).includes('AnnaSchreibt'))
    await typeEnd(B.page, ' JonasSchreibt')
    const aSees = await poll(async () => (await docText(A.page)).includes('JonasSchreibt'))
    return bSees && aSees ? works('typing shows on the other side within seconds, both ways') : broken(`B sees A: ${bSees}, A sees B: ${aSees}`)
  })

  await rec.check('collab.cursors', B, async () => {
    await typeEnd(A.page, ' x')
    const ok = await poll(async () => (await B.page.locator('.collaboration-carets__label, .collaboration-cursor__label, [data-peer]').filter({ hasText: 'Anna' }).count()) > 0, 20_000)
    return ok ? works("Jonas sees Anna's caret with her name label") : broken('no named caret of the other person')
  })

  await rec.check('collab.selections', B, async () => {
    await selectText(A.page, 'Ausgangslage')
    const ok = await poll(async () => (await B.page.locator('.collaboration-carets__selection, .collaboration-cursor__selection, [class*="selection"][style*="background"]').count()) > 0, 20_000)
    return ok ? works("Anna's selection is highlighted in her colour for Jonas") : broken('selection of the other person not shown')
  })

  await rec.check('collab.avatars', A, async () => {
    const btn = A.page.getByRole('button', { name: `${JONAS.name} folgen` })
    const ok = await seen(btn, 20_000)
    return ok ? works('title bar shows the avatar of Jonas') : broken('no presence avatar')
  })

  await rec.check('collab.jump', A, async () => {
    await typeEnd(B.page, ' Ende')
    await A.page.getByRole('button', { name: `${JONAS.name} folgen` }).click()
    await A.page.waitForTimeout(800)
    const st = await A.page.evaluate(() => (window as unknown as { __chukOffice: { api: { getState(): Record<string, unknown> } } }).__chukOffice.api.getState().following)
    return st != null ? works('click on the avatar follows Jonas (view jumps to his caret)') : clumsy('avatar click did not start following')
  })

  await rec.check('collab.status', A, async () => {
    const states: string[] = []
    const s0 = await A.page.locator('[data-save-state]').first().getAttribute('data-save-state')
    states.push(String(s0))
    await A.context.setOffline(true)
    await A.page.waitForTimeout(1500)
    await typeEnd(A.page, ' OfflineAnna')
    await A.page.waitForTimeout(1500)
    const s1 = await A.page.locator('[data-save-state]').first().getAttribute('data-save-state')
    const t1 = ((await A.page.locator('[data-save-state]').first().textContent()) ?? '').trim()
    states.push(`${s1} "${t1}"`)
    ;(globalThis as { __offState?: string }).__offState = states.join(' -> ')
    return /offline|pending|local/i.test(String(s1) + t1) ? works(`save state: ${states.join(' -> ')}`) : broken(`offline not shown: ${states.join(' -> ')}`)
  })

  await rec.check('collab.offlineMerge', A, async () => {
    await typeEnd(B.page, ' JonasWaehrendOffline')
    await B.page.waitForTimeout(1000)
    await A.context.setOffline(false)
    const ok = await poll(async () => (await docText(A.page)).includes('JonasWaehrendOffline') && (await docText(B.page)).includes('OfflineAnna'), 45_000)
    await waitSynced(A.page, 30_000).catch(() => {})
    const s = await A.page.locator('[data-save-state]').first().getAttribute('data-save-state')
    return ok ? works(`offline edit merged with the other person's edit after reconnect; state ${s}`) : broken('edits made while offline did not merge within 45 s', { repro: 'Anna offline, both type, Anna online again' })
  })

  await rec.check('collab.undoPerUser', A, async () => {
    await typeEnd(A.page, ' UndoAnna')
    await A.page.waitForTimeout(600)
    await typeEnd(B.page, ' BleibtJonas')
    await poll(async () => (await docText(A.page)).includes('BleibtJonas'))
    await A.page.keyboard.press('Control+z')
    await A.page.waitForTimeout(800)
    const t = await docText(A.page)
    const ok = !t.includes('UndoAnna') && t.includes('BleibtJonas')
    return ok ? works("Strg+Z undoes only Anna's own typing; Jonas's text stays") : broken(`after Anna's undo: UndoAnna ${t.includes('UndoAnna')}, BleibtJonas ${t.includes('BleibtJonas')}`)
  })

  /* comments */
  await rec.check('comments.anchor', A, async () => {
    await selectText(A.page, 'Leistungen')
    await ribbon(A.page, 'Überprüfen', 'insert.comment')
    const pane = A.page.locator('[data-pane="comments"]')
    const box = pane.locator('[data-new-comment] textarea')
    await box.waitFor({ state: 'visible', timeout: 10_000 })
    await box.pressSequentially('Bitte pruefen @Jo')
    const mention = await pane.locator('[data-mention-list]').textContent({ timeout: 5000 }).catch(() => '')
    ;(globalThis as { __mention?: string }).__mention = mention ?? ''
    await A.page.keyboard.press('Enter')
    await box.pressSequentially('danke')
    await pane.getByRole('button', { name: 'Kommentieren' }).click()
    const thread = pane.locator('[data-thread]', { hasText: 'Bitte pruefen' })
    await thread.waitFor({ timeout: 15_000 })
    const anchored = (await pm(A.page).locator('[data-comment-id], .od-comment, [class*="comment"]').count()) > 0
    const bSees = await poll(async () => {
      await B.page.locator('[data-pane-toggle="comments"]').click().catch(() => {})
      return (await B.page.locator('[data-pane="comments"] [data-thread]', { hasText: 'Bitte pruefen' }).count()) > 0
    }, 30_000)
    return anchored && bSees ? works('Überprüfen > Neuer Kommentar on a selection: thread in the pane, text highlighted, Jonas sees it') : broken(`anchored ${anchored}, other person sees it ${bSees}`)
  })

  await rec.check('comments.mentions', A, async () => {
    const m = (globalThis as { __mention?: string }).__mention ?? ''
    const chip = await A.page.locator('[data-pane="comments"] [data-thread] [data-mention]').count()
    return m.includes('Jonas') && chip ? works('"@Jo" suggests Jonas Keller; mention chip in the thread') : broken(`mention list "${m}", chip ${chip}`)
  })

  await rec.check('comments.thread', B, async () => {
    const pane = B.page.locator('[data-pane="comments"]')
    const thread = pane.locator('[data-thread]', { hasText: 'Bitte pruefen' }).first()
    // "Antworten …" is a collapsed box; a click opens the real text field
    await thread.getByText(/^Antworten/).first().click({ timeout: 10_000 }).catch(() => {})
    await thread.getByPlaceholder(/Antworten/).first().click({ timeout: 5000 }).catch(() => {})
    const reply = thread.locator('textarea:visible, input:visible').first()
    await reply.fill('Erledige ich')
    await reply.press('Enter').catch(() => {})
    await thread.getByRole('button', { name: /^Antworten$|Senden/ }).click({ timeout: 3000 }).catch(() => {})
    const aSees = await poll(async () => (await A.page.locator('[data-pane="comments"] [data-thread]', { hasText: 'Erledige ich' }).count()) > 0)
    // edit / delete own reply through its menu
    const menuBtn = thread.getByRole('button', { name: /Aktionen|Mehr|Optionen/ }).last()
    let items = ''
    if (await menuBtn.count()) {
      await menuBtn.click({ timeout: 5000 }).catch(() => {})
      items = ((await B.page.locator('[role=menu]:visible').textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
      await calm(B.page)
    }
    const editDel = /Bearbeiten/.test(items) && /Löschen/.test(items)
    if (!aSees) return broken('reply did not reach the other person')
    return editDel ? works(`reply syncs; menu: ${items}`) : clumsy(`reply works; comment menu has "${items}" (edit and delete expected)`)
  })

  await rec.check('comments.resolve', A, async () => {
    const pane = A.page.locator('[data-pane="comments"]')
    const thread = pane.locator('[data-thread]', { hasText: 'Bitte pruefen' }).first()
    await thread.getByRole('button', { name: /Erledigt|Auflösen|Als erledigt/ }).first().click()
    await A.page.waitForTimeout(600)
    await pane.locator('[data-filter="resolved"]').click().catch(() => {})
    const inResolved = await pane.locator('[data-thread]', { hasText: 'Bitte pruefen' }).count()
    const reopen = pane.locator('[data-thread]', { hasText: 'Bitte pruefen' }).getByRole('button', { name: /Wieder öffnen|Erneut öffnen/ }).first()
    const canReopen = (await reopen.count()) > 0
    if (canReopen) await reopen.click()
    await pane.locator('[data-filter="open"]').click().catch(() => {})
    return inResolved && canReopen ? works('Erledigt + filter Erledigt + Wieder öffnen') : broken(`resolved listed ${inResolved}, reopen ${canReopen}`)
  })

  await rec.check('comments.list', A, async () => {
    const pane = A.page.locator('[data-pane="comments"]')
    const n = await pane.locator('[data-thread]').count()
    const margin = await A.page.locator('[data-editor="docs"] .od-card').count()
    if (!n) return broken('pane empty')
    return margin ? clumsy(`comments pane lists ${n} thread(s), and the same thread is drawn a second time as a card in the page margin, each with its own reply box (Word shows one: margin balloons or the pane)`, { where: 'office/app/src/components/shell/panes/CommentsPane.tsx + office/packages/docs Cards.tsx' }) : works(`comments pane lists ${n} thread(s)`)
  })

  await rec.check('comments.filters', A, async () => {
    const f = await A.page.locator('[data-pane="comments"] [data-filter]').allTextContents()
    return f.length >= 3 ? works(`filters: ${f.join(', ')}`) : missing('no filters')
  })

  await rec.check('comments.assign', A, async () => {
    const pane = A.page.locator('[data-pane="comments"]')
    await pane.locator('[data-new-comment] textarea').first().click().catch(() => {})
    const t = ((await pane.textContent()) ?? '') + ((await A.page.locator('[data-new-comment]').textContent().catch(() => '')) ?? '')
    return /Zuweisen|zuweisen|Aufgabe/i.test(t) ? works('assign') : missing('no "Zuweisen an" for a mentioned person (Google: "Zuweisen an …" checkbox; Word: @mention + Aufgabe zuweisen)', { where: 'office/app/src/components/shell/panes/CommentsPane.tsx' })
  })

  await rec.check('comments.notify', B, async () => {
    const bell = B.page.locator('[data-bell]')
    const n = Number((await bell.getAttribute('data-unread-count').catch(() => '0')) ?? 0)
    if (n) {
      await bell.click()
      await B.page.waitForTimeout(400)
    }
    return n ? clumsy(`bell shows ${n} in-app notification(s) (mention); no e-mail or push: it reaches the person only when the app is open`, { where: 'office/app/src/stores/notifications.ts (needs a content-free push from the server)' }) : broken('no notification for the mention')
  })
})

test('collab: sheets and slides presence', async ({ open, rec }) => {
  const A = await open(ANNA)
  const B = await open(JONAS)
  await newDoc(A.page, 'sheets', 'sheets-budget')
  const url = await shareLink(A.page, { role: 'editor' })
  await openDocUrl(B.page, url, 'sheets')
  await waitGrid(B.page)

  await rec.check('collab.sheetCell', B, async () => {
    await go(A.page, 'C5')
    const ok = await poll(async () =>
      B.page.evaluate(() => {
        const aw = (window as unknown as { __chukOffice: { awareness: { getStates(): Map<number, { user?: { name: string }; sheets?: { active?: unknown } }> } } }).__chukOffice.awareness
        return [...aw.getStates().values()].some((s) => s.user?.name === 'Anna Berg' && !!s.sheets?.active)
      }),
    )
    await put(A.page, 'G2', '4711')
    const vis = await poll(async () => (await val(B.page, 'G2')) === '4711')
    const tabMark = await B.page.locator('[data-sheet-tab] [data-user], [data-sheet-tab] [style*="border"]').count()
    if (!ok || !vis) return broken(`awareness of Anna's cell ${ok}, value reached Jonas ${vis}`)
    return works(`Jonas sees Anna's active cell frame (see screenshot) and her value${tabMark ? ', marker on her sheet tab' : ''}`)
  })

  await rec.check('collab.sheetUndo', B, async () => {
    await put(A.page, 'H2', 'vonAnna')
    await put(B.page, 'H3', 'vonJonas')
    await poll(async () => (await val(A.page, 'H3')) === 'vonJonas')
    await A.page.keyboard.press('Control+z')
    await A.page.waitForTimeout(800)
    const h2 = await val(A.page, 'H2')
    const h3 = await val(A.page, 'H3')
    return !h2 && h3 === 'vonJonas' ? works('Sheets: Strg+Z of Anna leaves Jonas\'s cell') : broken(`after Anna's undo H2="${h2}" H3="${h3}"`)
  })

  await newDoc(A.page, 'slides', 'slides-roadmap')
  const url2 = await shareLink(A.page, { role: 'editor' })
  await openDocUrl(B.page, url2, 'slides')
  await rec.check('collab.slideAvatars', B, async () => {
    await A.page.locator('[data-slide-item]').nth(2).click()
    const ok = await poll(async () => (await B.page.locator('[data-slide-item] [data-peer-avatar], [data-peer-avatar]').count()) > 0, 30_000)
    return ok ? works("Jonas sees Anna's avatar on the slide thumbnail she is on") : broken('no avatar on the thumbnail of the other person\'s slide')
  })
})

test('history: versions', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'docs', 'docs-offer')
  await typeEnd(page, ' Erste Aenderung')
  await waitSynced(page).catch(() => {})
  await page.locator('[data-pane-toggle="history"]').click()
  const hist = page.locator('[data-pane="history"]')

  await rec.check('history.auto', s, async () => {
    await hist.waitFor({ timeout: 15_000 })
    await page.waitForTimeout(1500)
    const n = await hist.locator('[data-version]').count()
    return n >= 2 ? works(`history pane lists ${n} entries incl. "Aktuelle Version" and the automatic first version`) : broken(`only ${n} entries`)
  })

  await rec.check('history.name', s, async () => {
    await hist.getByRole('button', { name: 'Aktuelle Version speichern' }).click()
    await hist.getByRole('textbox', { name: 'Name der neuen Version' }).fill('Entwurf A')
    await hist.getByRole('button', { name: 'Speichern', exact: true }).click()
    const ok = await seen(hist.locator('[data-version]', { hasText: 'Entwurf A' }), 30_000)
    return ok ? works('"Aktuelle Version speichern" with a name (Google: "Aktuelle Version benennen")') : broken('named version did not appear')
  })

  await rec.check('history.namedFilter', s, async () => {
    await hist.locator('[data-named-only]').click()
    const named = await hist.locator('[data-version][data-named]').count()
    const others = await hist.locator('[data-version]:not([data-named]):not([data-version="live"])').count()
    await hist.locator('[data-named-only]').click()
    return named >= 1 && others === 0 ? works('"Nur benannte" filter') : broken(`named ${named}, others ${others}`)
  })

  await rec.check('history.preview', s, async () => {
    await typeEnd(page, ' Zweite Aenderung')
    await waitSynced(page).catch(() => {})
    await hist.locator('[data-compare-mode]').click()
    await hist.locator('[data-version]', { hasText: 'Entwurf A' }).getByRole('checkbox').click()
    await hist.locator('[data-version="live"]').getByRole('checkbox').click()
    await hist.locator('[data-compare-start]').click()
    const cmp = await seen(page.locator('[data-compare]'), 30_000)
    const ins = await page.locator('[data-diff="ins"]').count()
    const single = 'compare of two picked versions'
    return cmp && ins ? clumsy(`${single} shows insertions/deletions (${ins} inserted); a click on one version does not preview it with author colours like Google ("Änderungen anzeigen")`, { where: 'office/app/src/components/shell/panes/HistoryPane.tsx' }) : broken(`compare view ${cmp}, insertions ${ins}`)
  })

  await rec.check('history.restore', s, async () => {
    await page.locator('[data-compare-banner]').getByRole('button', { name: 'Ältere wiederherstellen' }).click()
    const ok = await seen(page.getByText('Version wiederhergestellt').first(), 30_000)
    await page.waitForTimeout(800)
    const t = await pm(page).innerText()
    const n = await hist.locator('[data-version]').count()
    return ok && !t.includes('Zweite Aenderung') ? works(`restore = new state on top; history keeps all ${n} entries`) : broken(`restored ${ok}, text still has the later change ${t.includes('Zweite Aenderung')}`)
  })

  await rec.check('history.copy', s, async () => {
    await hist.locator('[data-version]', { hasText: 'Entwurf A' }).getByRole('button', { name: /Aktionen/ }).click()
    await page.getByRole('menuitem', { name: 'Kopie daraus erstellen' }).click()
    const ok = await seen(page.getByText(/erstellt/).first(), 30_000)
    await calm(page)
    return ok ? works('version menu > Kopie daraus erstellen') : broken('no copy made')
  })

  await rec.check('history.tamper', s, async () => {
    const t = ((await hist.textContent()) ?? '') + ((await page.locator('[data-pane="info"]').textContent().catch(() => '')) ?? '')
    await page.locator('[data-pane-toggle="info"], [aria-label="Dokumentinfo"]').first().click().catch(() => {})
    await page.waitForTimeout(500)
    const info = ((await page.locator('aside, [data-pane]').last().textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    const shown = /signiert|unverändert|geprüft|vollständig|Integrität|Signatur/i.test(t + info)
    return shown ? works(`signed history shown to the user: ${(t + info).match(/[^.]*(signiert|Signatur|geprüft|Integrität)[^.]*/i)?.[0]?.slice(0, 100)}`) : clumsy('updates are signed (sync design), but the UI never says that the history is complete and unchanged (the selling point of research §11.2)', { where: 'office/app/src/components/shell/panes/HistoryPane.tsx' })
  })
})

void expect
void pkgState
