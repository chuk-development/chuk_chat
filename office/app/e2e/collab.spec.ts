/*
 * End to end, per editor, against a real server (global-setup.ts):
 * two people (two browser contexts), share link, live editing with cursors,
 * comments across people, versions, offline and back, view link, password
 * link, import/export, an AI run with the scripted model, theme switch,
 * reload persistence, and no plaintext on the server's disk.
 */
import fs from 'node:fs'
import path from 'node:path'

import { expect, test, type Page } from '@playwright/test'

import { ANNA, createDoc, expectNoPlaintext, FIXTURES, JONAS, LENA, newUser, pkgState, raw, readView, setTestModel, shareLink, shot, waitEditor, SLOW, waitSynced, type App } from './helpers'

interface Ops {
  /** Add text through the real UI (keyboard where the editor allows it). */
  type(page: Page, text: string): Promise<void>
  /** Content as text, for comparing two people. */
  content(page: Page): Promise<string>
  /** Something the other person must see as their cursor/selection. */
  seesPeer(page: Page, name: string): Promise<void>
  /** Prepare a selection to comment on. */
  selectForComment(page: Page, text: string): Promise<void>
  /** AI turn that changes the document. */
  aiTurn(marker: string): unknown
  fixture: string
  exportFormat: string
  exportMagic: string
}

const docsOps: Ops = {
  async type(page, text) {
    const pm = page.locator('.ProseMirror').first()
    await pm.click()
    await page.keyboard.press('Control+End')
    await page.keyboard.press('Enter')
    await page.keyboard.type(text, { delay: 5 })
  },
  content: (page) => readView(page).then((v) => v.replace(/\[[a-z0-9]+\] /g, '')),
  async seesPeer(page, name) {
    await expect(page.locator('.collaboration-carets__label', { hasText: name })).toBeVisible()
  },
  async selectForComment(page, text) {
    await raw(page, 'selectText', { text })
  },
  aiTurn: (marker) => ({ toolCalls: [{ name: 'doc_insert_after', args: { id: 'end', markdown: `KI-Absatz ${marker}` } }] }),
  fixture: path.join(FIXTURES.docx, 'pydocx_full.docx'),
  exportFormat: 'docx',
  exportMagic: 'PK',
}

let sheetRow = 20
const sheetsOps: Ops = {
  async type(page, text) {
    // Select a free cell, type like a user, Enter commits.
    await raw(page, 'select', { range: `A${sheetRow++}` })
    await raw(page, 'focus')
    await page.waitForTimeout(50)
    await page.keyboard.type(text, { delay: 5 })
    await page.keyboard.press('Enter')
  },
  content: (page) => page.evaluate(() => (window as unknown as { __chukOffice: { api: { ai: { readView(o: unknown): string } } } }).__chukOffice.api.ai.readView({ range: 'A1:H60' })),
  async seesPeer(page, name) {
    await expect
      .poll(() =>
        page.evaluate((n) => {
          const aw = (window as unknown as { __chukOffice: { awareness: { getStates(): Map<number, { user?: { name: string }; sheets?: { active?: unknown } }> } } }).__chukOffice.awareness
          return [...aw.getStates().values()].some((s) => s.user?.name === n && !!s.sheets?.active)
        }, name),
      )
      .toBe(true)
  },
  async selectForComment(page) {
    await raw(page, 'select', { range: 'B2' })
  },
  aiTurn: (marker) => ({ toolCalls: [{ name: 'sheet_set_cells', args: { range: 'H1', values: [[`KI ${marker}`]] } }] }),
  fixture: path.join(FIXTURES.xlsx, 'budget_openpyxl.xlsx'),
  exportFormat: 'xlsx',
  exportMagic: 'PK',
}

let slideBox = 0
const slidesOps: Ops = {
  async type(page, text) {
    // One text box per entry, stacked so they do not overlap.
    const k = slideBox++
    await raw(page, 'insert.text', { text, x: 40 + (k % 2) * 460, y: 20 + Math.floor(k / 2) * 52 })
  },
  content: (page) => readView(page).then((v) => v.replace(/\b[a-z0-9]{4,} (text|shape|table|image|chart|icon) /g, '$1 ').replace(/x=\d+ y=\d+ w=\d+ h=\d+/g, '')),
  async seesPeer(page, name) {
    await expect(page.locator('.os-peer-label', { hasText: name }).first()).toBeVisible()
  },
  async selectForComment() {},
  aiTurn: (marker) => ({ toolCalls: [{ name: 'slide_add_element', args: { slide: 1, type: 'text', text: `KI ${marker}`, x: 80, y: 420, w: 600, h: 60 } }] }),
  fixture: path.join(FIXTURES.pptx, 'basic.pptx'),
  exportFormat: 'pptx',
  exportMagic: 'PK',
}

const OPS: Record<App, Ops> = { docs: docsOps, sheets: sheetsOps, slides: slidesOps }

async function converge(a: Page, b: Page, ops: Ops, mustContain: string[]) {
  await expect.poll(async () => {
    const [x, y] = await Promise.all([ops.content(a), ops.content(b)])
    return x === y && mustContain.every((m) => x.includes(m))
  }, { timeout: 30_000 }).toBe(true)
}

for (const app of ['docs', 'sheets', 'slides'] as App[]) {
  test(`${app}: zwei Personen, Link, gleichzeitig, Kommentare, Versionen, offline, Rechte, Import/Export, KI`, async ({ browser }) => {
    test.setTimeout(420_000 * SLOW)
    const ops = OPS[app]
    const M = (s: string) => `${s}${app.toUpperCase()}${Math.random().toString(36).slice(2, 7)}`
    const markers: string[] = []
    const mark = (s: string) => {
      const m = M(s)
      markers.push(m)
      return m
    }
    const n = (s: string) => `${app}-${s}`

    const A = await newUser(browser, ANNA)
    const B = await newUser(browser, JONAS)

    /* 1. Anna creates and writes. */
    const docId = await createDoc(A.page, app)
    const first = mark('Erstzeile')
    await ops.type(A.page, first)
    await expect.poll(() => ops.content(A.page)).toContain(first)
    await waitSynced(A.page)
    await shot(A.page, n('01-erstellt'))

    /* 2. Edit link, Jonas opens it. */
    const editUrl = await shareLink(A.page, { role: 'editor' })
    expect(editUrl).toMatch(/#k=[\w-]+&s=[\w-]+(&[\w.=-]+)*&a=(docs|sheets|slides)$/)
    await B.page.goto(editUrl)
    await waitEditor(B.page, app)
    await expect(B.page).not.toHaveURL(/#/) // keys leave the address bar
    await expect.poll(() => ops.content(B.page)).toContain(first)
    await shot(B.page, n('02-jonas-per-link'))

    /* 3. Both edit at the same time; cursors with names; changes converge. */
    const fromA = mark('VonAnna')
    const fromB = mark('VonJonas')
    await Promise.all([ops.type(A.page, fromA), ops.type(B.page, fromB)])
    await converge(A.page, B.page, ops, [first, fromA, fromB])
    if (app === 'slides') {
      // Selections are per slide element: each selects one box.
      await raw(A.page, 'edit.selectAll')
      await raw(B.page, 'edit.selectAll')
    }
    await ops.seesPeer(A.page, JONAS.name)
    await ops.seesPeer(B.page, ANNA.name)
    // Presence avatars in the title bar, follow mode.
    await expect(A.page.getByRole('button', { name: `${JONAS.name} folgen` })).toBeVisible()
    await A.page.getByRole('button', { name: `${JONAS.name} folgen` }).click()
    await expect(A.page.locator('[data-following]')).toContainText(JONAS.name)
    await shot(A.page, n('03-cursor-und-folgen'))
    await A.page.getByRole('button', { name: `${JONAS.name} nicht mehr folgen` }).click()

    /* 4. Comment thread across people. */
    const cText = mark('Kommentar')
    await ops.selectForComment(A.page, first)
    await A.page.getByRole('tab', { name: 'Überprüfen' }).click()
    await A.page.locator('[data-ribbon="full"] [data-cmd="insert.comment"]').first().click()
    const pane = A.page.locator('[data-pane="comments"]')
    await expect(pane.locator('[data-new-comment]')).toBeVisible()
    await pane.locator('[data-new-comment] textarea').fill(cText)
    await pane.getByRole('button', { name: 'Kommentieren' }).click()
    await expect(pane.locator('[data-thread]', { hasText: cText })).toBeVisible()
    await B.page.locator('[data-pane-toggle="comments"]').click()
    const bThread = B.page.locator('[data-pane="comments"] [data-thread]', { hasText: cText })
    await expect(bThread).toBeVisible()
    await bThread.getByRole('button', { name: 'Antworten …' }).click()
    const reply = mark('Antwort')
    await bThread.locator('textarea').fill(reply)
    await bThread.getByRole('button', { name: 'Antworten', exact: true }).click()
    await expect(pane.locator('[data-thread]', { hasText: reply })).toBeVisible()
    await bThread.getByRole('button', { name: 'Als erledigt markieren' }).click()
    await expect(pane.locator('[data-thread]', { hasText: cText })).toBeHidden()
    await pane.getByRole('radio', { name: /Erledigt/ }).click()
    await expect(pane.locator('[data-thread]', { hasText: cText })).toBeVisible()
    await shot(A.page, n('04-kommentare'))

    /* 5. Version: create, change, restore (both see it). */
    await A.page.locator('[data-pane-toggle="history"]').click()
    const hist = A.page.locator('[data-pane="history"]')
    await hist.getByRole('button', { name: 'Aktuelle Version speichern' }).click()
    await hist.getByRole('textbox', { name: 'Name der neuen Version' }).fill('Stand 1')
    await hist.getByRole('button', { name: 'Speichern', exact: true }).click()
    await expect(hist.locator('[data-version]', { hasText: 'Stand 1' })).toBeVisible()
    const later = mark('NachVersion')
    await ops.type(A.page, later)
    await expect.poll(() => ops.content(B.page)).toContain(later)
    await hist.locator('[data-version]', { hasText: 'Stand 1' }).locator('button').first().click()
    await hist.locator('[data-restore]').click()
    await expect(A.page.getByText('Version wiederhergestellt').first()).toBeVisible()
    await expect.poll(() => ops.content(A.page)).not.toContain(later)
    await expect.poll(() => ops.content(B.page)).not.toContain(later)
    await expect(hist.locator('[data-version]', { hasText: 'Wiederhergestellt' })).toBeVisible()
    await shot(A.page, n('05-version-wiederhergestellt'))

    /* 6. Jonas goes offline, edits, comes back; both converge. */
    await B.context.setOffline(true)
    await expect(B.page.locator('[data-save-state="offline"]').first()).toBeAttached({ timeout: 20_000 })
    const offB = mark('OfflineJonas')
    const onA = mark('OnlineAnna')
    await ops.type(B.page, offB)
    await ops.type(A.page, onA)
    await shot(B.page, n('06-jonas-offline'))
    await B.context.setOffline(false)
    await converge(A.page, B.page, ops, [offB, onA])
    await waitSynced(B.page, 30_000)

    /* 7. View link: read only in the UI, the server takes no change. */
    const viewUrl = await shareLink(A.page, { role: 'viewer' })
    expect(viewUrl).toMatch(/#k=[\w-]+&v=[\w-]+(&[\w.=-]+)*&a=(docs|sheets|slides)$/)
    const C = await newUser(browser, LENA)
    await C.page.goto(viewUrl)
    await waitEditor(C.page, app)
    await expect(C.page.locator('[data-readonly-banner]')).toBeVisible()
    await expect.poll(() => ops.content(C.page)).toContain(onA)
    const before = await ops.content(A.page)
    if (app === 'docs') {
      await C.page.locator('.ProseMirror').first().click()
      await C.page.keyboard.type('Lesezugriff tippt')
      await expect(C.page.locator('.ProseMirror').first()).toHaveAttribute('contenteditable', 'false')
    }
    // Even a forged local change never reaches the others (no sign key: not sent; the server would refuse it).
    await C.page.evaluate(() => {
      const w = window as unknown as { __chukOffice: { doc: { getMap(n: string): { set(k: string, v: string): void } } } }
      w.__chukOffice.doc.getMap('forged').set('x', 'Gefälscht')
    })
    const forged = await C.page.evaluate(async () => {
      const w = window as unknown as { __chukOffice: { opened: { readOnly: boolean; pending(): number } } }
      await new Promise((r) => setTimeout(r, 1500))
      return { readOnly: w.__chukOffice.opened.readOnly, pending: w.__chukOffice.opened.pending() }
    })
    expect(forged.readOnly).toBe(true)
    // And the server refuses a write without the sign key: a hand-made UPDATE frame
    // on the view client's socket (provider internals; protocol 2) gets "bad_signature".
    const refused = await C.page.evaluate(async () => {
      const o = (window as unknown as { __chukOffice: { opened: { onError(cb: (e: { code: string }) => void): () => void; raw: { provider: Record<string, unknown> } } } }).__chukOffice.opened
      const p = o.raw.provider as unknown as { chain?: { seq: number; hash: Uint8Array }; send(m: unknown): boolean }
      const codes: string[] = []
      const off = o.onError((e) => codes.push(e.code))
      const rnd = (n: number) => crypto.getRandomValues(new Uint8Array(n))
      const sent = p.chain ? p.send({ t: 'update', req: 990001, baseSeq: p.chain.seq, baseHash: p.chain.hash, ct: rnd(80), sig: rnd(64) }) : false
      await new Promise((r) => setTimeout(r, 1500))
      off()
      return { sent, codes }
    })
    expect(refused.sent).toBe(true)
    expect(refused.codes).toContain('bad_signature')
    await A.page.waitForTimeout(1500)
    expect(await A.page.evaluate(() => (window as unknown as { __chukOffice: { doc: { getMap(n: string): { get(k: string): unknown } } } }).__chukOffice.doc.getMap('forged').get('x') ?? null)).toBeNull()
    expect(await ops.content(A.page)).toBe(before)
    await shot(C.page, n('07-lese-link'))
    await C.context.close()

    /* 8. Password link: wrong, then right. */
    const pwUrl = await shareLink(A.page, { role: 'editor', password: 'Sonnenblume-42' })
    expect(pwUrl).toMatch(/#p=1/)
    expect(pwUrl).not.toMatch(/k=/)
    const D = await newUser(browser, LENA)
    await D.page.goto(pwUrl)
    await expect(D.page.locator('[data-page="password"]')).toBeVisible()
    await D.page.getByLabel('Passwort').fill('falsch-falsch')
    await D.page.getByRole('button', { name: 'Öffnen' }).click()
    await expect(D.page.locator('[data-password-error]')).toContainText('Falsches Passwort')
    await shot(D.page, n('08-passwort-falsch'))
    await D.page.getByLabel('Passwort').fill('Sonnenblume-42')
    await D.page.getByRole('button', { name: 'Öffnen' }).click()
    await waitEditor(D.page, app)
    await expect.poll(() => ops.content(D.page)).toContain(onA)
    await shot(D.page, n('08-passwort-richtig'))
    await D.context.close()

    /* 9. AI run (scripted model): a change Jonas sees, one undo removes it. */
    const aiMark = mark('KiAenderung')
    await setTestModel(A.page, [ops.aiTurn(aiMark), { text: 'Fertig, eine Änderung.' }])
    await A.page.locator('[data-pane-toggle="ai"]').click()
    const ai = A.page.locator('[data-testid="ai-pane"]')
    await expect(ai).toBeVisible()
    await ai.locator('textarea').fill('Füge einen Absatz hinzu.')
    await ai.locator('textarea').press('Enter')
    await expect(ai.getByText('Fertig, eine Änderung.')).toBeVisible({ timeout: 30_000 })
    await expect.poll(() => ops.content(B.page)).toContain(aiMark)
    await shot(A.page, n('09-ki-aenderung'))
    await shot(B.page, n('09-ki-bei-jonas'))
    await expect(A.page.getByRole('button', { name: 'Rückgängig' }).first()).toBeEnabled()
    await A.page.getByRole('button', { name: 'Rückgängig' }).first().click()
    await expect.poll(() => ops.content(A.page)).not.toContain(aiMark)
    await expect.poll(() => ops.content(B.page)).not.toContain(aiMark)

    /* 10. Export through Datei > Exportieren. */
    await A.page.getByRole('tab', { name: 'Datei' }).click()
    await A.page.getByRole('button', { name: 'Exportieren' }).first().click()
    const [download] = await Promise.all([A.page.waitForEvent('download'), A.page.locator(`[data-export="${ops.exportFormat}"]`).first().click()])
    const file = await download.path()
    const bytes = fs.readFileSync(file!)
    expect(bytes.length).toBeGreaterThan(500)
    expect(bytes.subarray(0, 2).toString()).toBe(ops.exportMagic)
    await A.page.keyboard.press('Escape')

    /* 11. Import a fixture on the home page, export it again. */
    await A.page.goto('/')
    await A.page.locator('[data-import-input]').setInputFiles(ops.fixture)
    await waitEditor(A.page, app)
    await expect(A.page.getByText(`${path.basename(ops.fixture)} importiert`)).toBeVisible({ timeout: 30_000 })
    await expect.poll(async () => (await ops.content(A.page)).length).toBeGreaterThan(60)
    await shot(A.page, n('11-import'))
    const again = await A.page.evaluate(async (f) => {
      const b: Blob = await (window as unknown as { __chukOffice: { api: { exportFile(f: string): Promise<Blob> } } }).__chukOffice.api.exportFile(f)
      return b.size
    }, ops.exportFormat)
    expect(again).toBeGreaterThan(500)

    /* 12. Theme switch. */
    await A.page.locator('[data-theme-menu]').click()
    await A.page.locator('[data-theme-option="dark"]').click()
    await expect(A.page.locator('html')).toHaveAttribute('data-theme', 'dark')
    await shot(A.page, n('12-dunkel'))
    await A.page.locator('[data-theme-menu]').click()
    await A.page.locator('[data-theme-option="light"]').click()

    /* 13. Reload persistence: changes made without the server are still there after a reload. */
    await A.page.goto(`/d/${docId}`)
    await waitEditor(A.page, app)
    let wsBlocked = true
    await A.context.routeWebSocket(/\/v1\/ws/, (ws) => {
      if (wsBlocked) ws.close()
      else ws.connectToServer()
    })
    await A.page.reload()
    await waitEditor(A.page, app)
    const local = mark('NurLokal')
    await ops.type(A.page, local)
    await expect.poll(() => ops.content(A.page)).toContain(local)
    await A.page.waitForTimeout(600) // local store writes every 100 ms
    await A.page.reload()
    await waitEditor(A.page, app)
    await expect.poll(() => ops.content(A.page)).toContain(local)
    await shot(A.page, n('13-neu-geladen-offline'))
    wsBlocked = false
    await A.page.reload()
    await waitEditor(A.page, app)
    await expect.poll(() => ops.content(B.page), { timeout: 30_000 }).toContain(local)

    /* 14. Revoke all links (key rotation): old links stop working, Anna keeps editing. */
    await A.page.locator('[data-share-button]').click()
    const dlg = A.page.locator('[data-dialog="share"]')
    await dlg.getByRole('button', { name: 'Alle Links widerrufen' }).click()
    await dlg.getByRole('button', { name: 'Schlüssel erneuern' }).click()
    await expect(A.page.getByText('Alle Links widerrufen').first()).toBeVisible()
    await shot(A.page, n('14-links-widerrufen'))
    await A.page.keyboard.press('Escape')
    await waitEditor(A.page, app)
    await waitSynced(A.page, 30_000)
    const afterRotate = mark('NachWiderruf')
    await ops.type(A.page, afterRotate)
    await expect.poll(() => ops.content(A.page)).toContain(afterRotate)
    await waitSynced(A.page, 30_000)
    const E = await newUser(browser, LENA)
    await E.page.goto(editUrl)
    await expect(E.page.locator('[data-phase="unavailable"], [data-phase="waiting"]').first()).toBeVisible({ timeout: 30_000 })
    await expect(E.page.locator(`[data-editor="${app}"]`)).toHaveCount(0)
    await E.page.goto(pwUrl)
    await E.page.getByLabel('Passwort').fill('Sonnenblume-42')
    await E.page.getByRole('button', { name: 'Öffnen' }).click()
    await expect(E.page.locator('[data-password-error]')).toBeVisible()
    await shot(E.page, n('14-alter-link-geht-nicht'))
    await E.context.close()

    /* 15. The server's disk has none of the text. */
    await A.page.waitForTimeout(1000)
    expectNoPlaintext([...markers, ANNA.name, JONAS.name, 'Sonnenblume-42', 'Stand 1'])

    await A.context.close()
    await B.context.close()
    void pkgState
  })
}
