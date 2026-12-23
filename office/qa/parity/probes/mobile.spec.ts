/*
 * Mobile and offline (research section 8), plus key probes again at
 * 390x844 (phone) and 1024x768 (tablet) with touch emulation.
 */
import type { Page } from '@playwright/test'

import { pm, selectText, typeEnd } from './docshelp'
import { ANNA, baseUrl, broken, calm, clumsy, DESKTOP, missing, na, newDoc, PHONE, pkgState, status, TABLET, test, vpName, waitEditor, works, type Viewport, seen } from './lib'
import { go, val, waitGrid } from './sheetshelp'

const phoneBtn = (p: Page, cmd: string) => p.locator(`[data-phone-toolbar] [data-cmd="${cmd}"]`).first()

for (const vp of [PHONE, TABLET] as Viewport[]) {
  const phone = vp.width < 700
  test(`mobile ${vpName(vp)}: docs`, async ({ open, rec }) => {
    const s = await open(ANNA, vp)
    const { page } = s
    await newDoc(page, 'docs', 'docs-offer')

    await rec.check(phone ? 'mobile.pageless' : 'mobile.tablet', s, async () => {
      const w = await pm(page).evaluate((el) => el.getBoundingClientRect().width)
      const sw = await page.evaluate(() => document.documentElement.scrollWidth)
      const ribbonTabs = await page.locator('[role=tablist][aria-label="Menüband-Registerkarten"]').isVisible().catch(() => false)
      const simplified = await page.locator('[data-ribbon]:not([data-ribbon="full"])').first().isVisible().catch(() => false)
      if (phone) return w <= vp.width && sw <= vp.width + 2 ? works(`text reflows to ${Math.round(w)} px, no sideways scroll`) : broken(`text ${Math.round(w)} px, page scrollWidth ${sw} > ${vp.width}`)
      return ribbonTabs ? works(`tablet: ribbon tabs + ${simplified ? 'one-row simplified ribbon' : 'full ribbon'}`) : broken('no ribbon on tablet')
    })

    await rec.check('docs.charfmt', s, async () => {
      await selectText(page, 'Ausgangslage')
      if (phone) {
        const b = phoneBtn(page, 'format.bold')
        if (!(await b.isVisible().catch(() => false))) return broken('no Fett in the phone toolbar')
        await b.tap()
      } else {
        const b = page.locator('[data-ribbon] [data-cmd="format.bold"]').first()
        if (!(await b.isVisible().catch(() => false))) return broken('no Fett in the tablet ribbon')
        await b.tap()
      }
      await page.waitForTimeout(400)
      const ok = (await pm(page).locator('strong:has-text("Ausgangslage")').count()) > 0
      return ok ? works(`tap on Fett in the ${phone ? 'bottom toolbar' : 'ribbon'} bolds the selection`) : broken('tap on Fett did not bold the selection')
    })

    await rec.check(phone ? 'mobile.docs' : 'docs.lists', s, async () => {
      if (phone) {
        const items = await page.locator('[data-phone-toolbar] [data-cmd]').evaluateAll((e) => e.map((x) => x.getAttribute('data-cmd')))
        const more = page.locator('[data-phone-toolbar] button').filter({ hasText: /Alle|Werkzeuge/ }).or(page.getByRole('button', { name: 'Alle Werkzeuge' })).first()
        let tools = 0
        if (await more.isVisible().catch(() => false)) {
          await more.tap()
          await page.waitForTimeout(500)
          tools = await page.locator('[data-phone-tools] [data-cmd]').count()
        }
        const kb = await page.evaluate(() => {
          const vv = window.visualViewport
          return !!vv
        })
        void kb
        await page.screenshot({ path: '/dev/null' }).catch(() => {})
        const n = `bottom toolbar: ${items.join(', ')}; "Alle Werkzeuge" sheet with ${tools} commands`
        return items.length >= 5 && tools > 10 ? works(n + ' (toolbar is fixed at the bottom; above-keyboard placement cannot be checked in a browser)') : clumsy(n)
      }
      await typeEnd(page, '')
      await page.keyboard.press('Enter')
      await page.locator('[data-ribbon] [data-cmd="paragraph.bulletList"]').first().tap().catch(() => {})
      await page.keyboard.type('Tabletpunkt')
      const ok = (await pm(page).locator('ul li:has-text("Tabletpunkt")').count()) > 0
      return ok ? works('bullet list from the tablet ribbon') : broken('bullet button not reachable / not working on tablet')
    })

    await rec.check('comments.anchor', s, async () => {
      await calm(page)
      await selectText(page, 'Leistungen')
      if (phone) await phoneBtn(page, 'insert.comment').tap()
      else await page.locator('[data-pane-toggle="comments"]').tap()
      await page.waitForTimeout(600)
      const box = page.locator('[data-pane="comments"] [data-new-comment] textarea, [data-new-comment] textarea').first()
      if (!(await box.isVisible().catch(() => false))) {
        if (!phone) {
          await page.locator('[data-pane="comments"]').getByRole('button', { name: /Neuer Kommentar|Kommentar/ }).first().tap().catch(() => {})
        }
      }
      if (!(await box.isVisible().catch(() => false))) return broken('no comment box after tapping Kommentar')
      await box.fill('Mobiler Kommentar')
      await page.locator('[data-pane="comments"]').getByRole('button', { name: 'Kommentieren' }).tap()
      const ok = await seen(page.locator('[data-thread]', { hasText: 'Mobiler Kommentar' }), 15_000)
      return ok ? works(`comment from the ${phone ? 'bottom toolbar, pane as bottom sheet' : 'pane (sheet from the right)'}`) : broken('comment not added')
    })

    await rec.check('ai.panel', s, async () => {
      await calm(page)
      if (await page.locator('[data-pane-toggle="ai"]').first().isVisible().catch(() => false)) await page.locator('[data-pane-toggle="ai"]').first().tap()
      else {
        await page.locator('[data-phone-menu]').tap()
        await page.waitForTimeout(500)
        await page.getByText('KI-Assistent', { exact: true }).first().tap()
      }
      await page.waitForTimeout(800)
      const p = page.locator('[data-testid="ai-pane"]')
      const vis = await p.isVisible().catch(() => false)
      const box = vis ? await p.boundingBox() : null
      return vis && box && box.width <= vp.width ? works(`AI pane fits (${Math.round(box.width)} px)`) : broken('AI pane not reachable or wider than the screen')
    })
  })

  test(`mobile ${vpName(vp)}: sheets and slides`, async ({ open, rec }) => {
    const s = await open(ANNA, vp)
    const { page } = s
    await newDoc(page, 'sheets', 'sheets-budget')
    await waitGrid(page)

    await rec.check(phone ? 'mobile.sheets' : 'sheets.celledit', s, async () => {
      const g = (await page.locator('[data-grid-canvas]').boundingBox())!
      const x = g.x + 44 + 100 * 1.5
      const y = g.y + 24 + 24 * 10.5
      await page.touchscreen.tap(x, y)
      await page.waitForTimeout(300)
      const sel = String((await pkgState<Record<string, unknown>>(page)).activeCell)
      const im1 = await page.locator('[data-grid-input]').getAttribute('inputmode').catch(() => null)
      await page.waitForTimeout(800)
      await page.touchscreen.tap(x, y)
      await page.waitForTimeout(60)
      await page.touchscreen.tap(x, y)
      await page.waitForTimeout(300)
      if (!(await pkgState<Record<string, unknown>>(page)).editing) {
        await page.touchscreen.tap(x, y)
        await page.waitForTimeout(60)
        await page.touchscreen.tap(x, y)
      }
      await page.waitForTimeout(700)
      const editing = (await pkgState<Record<string, unknown>>(page)).editing
      const im2 = await page.locator('[data-grid-input]').getAttribute('inputmode').catch(() => null)
      await page.keyboard.type('321')
      await page.keyboard.press('Enter')
      await page.waitForTimeout(500)
      const v = await val(page, sel)
      const fx = await page.locator('[data-formula-bar]').isVisible().catch(() => false)
      const n = `tap selects ${sel} (inputmode ${im1}), double tap edits (${editing}, inputmode ${im2}), typed value "${v}", formula bar ${fx ? 'shown' : 'hidden'}`
      if (v !== '321') return broken(n)
      return im2 === 'decimal' || im2 === 'numeric' ? works(n) : clumsy(n + '; no number keypad while editing (Google Sheets app shows a number pad toggle)', { where: 'office/packages/sheets/src/ui/Touch.tsx' })
    })

    await newDoc(page, 'slides', 'slides-roadmap')
    await rec.check(phone ? 'mobile.slides' : 'slides.present', s, async () => {
      const st = page.locator('[data-testid="stage-slide"]').first()
      await st.waitFor({ timeout: 60_000 })
      const b = (await st.boundingBox())!
      const fits = b.width <= vp.width
      const present = page.locator('[data-phone-toolbar] [data-cmd^="show."], [data-ribbon] [data-cmd="show.fromStart"], [aria-label*="Präsentieren"], [aria-label*="Von Anfang an"]').first()
      let started = false
      if (await present.isVisible().catch(() => false)) {
        await present.tap()
        await page.waitForTimeout(1500)
        started = await page.locator('[data-testid="present"]').isVisible().catch(() => false)
      } else {
        await page.keyboard.press('F5')
        await page.waitForTimeout(1500)
        started = await page.locator('[data-testid="present"]').isVisible().catch(() => false)
        if (started) {
          await page.keyboard.press('Escape')
          return clumsy(`slide ${Math.round(b.width)} px wide (fits ${fits}); present only by F5: no visible "Präsentieren" button on ${phone ? 'the phone' : 'the tablet'}`, { where: 'office/app/src/commands/ribbon.ts (PHONE_TOOLBAR slides)' })
        }
      }
      if (!started) return broken('cannot start a presentation')
      await page.touchscreen.tap(vp.width * 0.8, vp.height / 2)
      await page.waitForTimeout(800)
      await page.keyboard.press('Escape')
      return fits ? works(`slide fits (${Math.round(b.width)} px), present button, tap advances`) : broken('slide wider than the screen')
    })
  })
}

test('offline and host', async ({ open, rec }) => {
  const s = await open(ANNA, DESKTOP)
  const { page, context } = s
  const id = await newDoc(page, 'docs', 'docs-offer')

  await rec.check('mobile.offline', s, async () => {
    await context.setOffline(true)
    await typeEnd(page, ' OfflineText1')
    await page.waitForTimeout(1000)
    let reloaded = false
    try {
      await page.reload({ timeout: 20_000 })
      await waitEditor(page, 'docs')
      reloaded = (await pm(page).innerText()).includes('OfflineText1')
    } catch {
      reloaded = false
    }
    await context.setOffline(false)
    if (!reloaded) {
      await page.goto(`${baseUrl()}/d/${id}`)
      await waitEditor(page, 'docs')
      const kept = (await pm(page).innerText()).includes('OfflineText1')
      return kept ? clumsy('editing offline works and is kept, but a reload (or opening the app) while offline fails: the web app has no offline app shell / service worker (Google Docs offline mode loads offline)', { repro: 'Open a doc, go offline, type, reload', where: 'office/app (no service worker)' }) : broken('offline edit lost after reload')
    }
    return works('offline: edit, reload offline, text still there')
  }, { timeout: 240_000 })

  await rec.check('mobile.availableOffline', s, async () => {
    await page.goto(baseUrl() + '/')
    await page.waitForTimeout(2000)
    const marks = await page.locator('[data-doc-row] [data-offline]').evaluateAll((e) => e.map((x) => x.getAttribute('data-offline')))
    return marks.length ? clumsy(`start page marks each document (${[...new Set(marks)].join(', ')}); every opened document stays offline, but no "Offline verfügbar machen" switch per file or for all files`) : missing('no offline mark')
  })

  await rec.check('mobile.shareSheet', s, async () => {
    const fs = await import('node:fs')
    const path = await import('node:path')
    const { FIXTURES } = await import('./lib')
    const b64 = fs.readFileSync(path.join(FIXTURES.docx, 'lo_notes.docx')).toString('base64')
    const r = await page.evaluate(async (data) => {
      const w = window as unknown as { chukOffice?: { receive(m: unknown): unknown } }
      if (!w.chukOffice) return 'no bridge'
      const answers: unknown[] = []
      window.addEventListener('message', (e) => answers.push(e.data))
      w.chukOffice.receive({ v: 1, type: 'command', id: 'x1', name: 'importFile', data: { transferId: 't1', name: 'notiz.docx', index: 0, count: 1, data } })
      await new Promise((res) => setTimeout(res, 6000))
      return location.pathname
    }, b64)
    return /\/d\//.test(String(r)) ? works('bridge command importFile (from the host share sheet) opens the file as a new document') : broken(`importFile over the bridge: ${r}`)
  })

  await rec.check('mobile.push', s, async () => missing('no push for mentions or shares; notifications appear only in the open app (bell)', { where: 'office/server + host app' }))
  await rec.check('mobile.offlineMobile', s, async () => na('the phone app is the Flutter WebView with a local store: not testable in a browser; the 390x844 web probes use the same IndexedDB path as mobile.offline'))
  await rec.check('mobile.desktopApp', s, async () => na('desktop app = Chuk Chat Flutter app hosting the same bundle; not testable here'))
  void status
})
