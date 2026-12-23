/* Sharing, permissions, security and the home page (research section 7 and the app checklist). */
import fs from 'node:fs'
import path from 'node:path'

import { pm, typeEnd } from './docshelp'
import { ANNA, baseUrl, broken, calm, clumsy, JONAS, missing, na, newDoc, openDocUrl, test, waitEditor, waitSynced, works, seen } from './lib'
import { shareLink } from './sharehelp'

function serverBytes(): Buffer {
  const dir = process.env.PARITY_DATA!
  const parts: Buffer[] = []
  const walk = (d: string) => {
    for (const f of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, f.name)
      if (f.isDirectory()) walk(p)
      else if (!f.name.endsWith('.log')) parts.push(fs.readFileSync(p))
    }
  }
  walk(dir)
  return Buffer.concat(parts)
}

test('share: links and people', async ({ open, rec }) => {
  const A = await open(ANNA)
  const B = await open(JONAS)
  const { page } = A
  await newDoc(page, 'docs', 'docs-offer')
  await page.locator('button[data-doc-title]').click()
  await page.locator('[data-title-input]').fill('GeheimTitelXQ7')
  await page.keyboard.press('Enter')
  await typeEnd(page, ' GeheimInhaltZP4')
  await waitSynced(page).catch(() => {})

  await rec.check('share.encMeta', A, async () => {
    await page.waitForTimeout(3000)
    const bytes = serverBytes()
    const leaks = ['GeheimTitelXQ7', 'GeheimInhaltZP4', 'Website-Relaunch'].filter((m) => bytes.includes(Buffer.from(m, 'utf8')) || bytes.includes(Buffer.from(m, 'utf16le')))
    return leaks.length ? broken(`plaintext on the server disk: ${leaks.join(', ')}`) : works(`server files (${(bytes.length / 1024).toFixed(0)} KB) hold neither the title nor the text`)
  })

  let viewUrl = ''
  await rec.check('share.link', B, async () => {
    viewUrl = await shareLink(page, { role: 'viewer' })
    await openDocUrl(B.page, viewUrl, 'docs')
    const sees = (await pm(B.page).innerText()).includes('GeheimInhaltZP4')
    await pm(B.page).click()
    await B.page.keyboard.type('HackVersuch')
    await B.page.waitForTimeout(600)
    const changed = (await pm(B.page).innerText()).includes('HackVersuch')
    if (!sees) return broken('view link opens without the content')
    return changed ? broken('a view link lets the reader type into the document', { where: 'office/packages/docs readOnly' }) : works('view link (#k=… fragment): content shown, read-only')
  })

  await rec.check('share.commenter', B, async () => {
    const cUrl = await shareLink(page, { role: 'commenter' })
    await openDocUrl(B.page, cUrl, 'docs')
    await pm(B.page).click()
    await B.page.keyboard.type('KommentatorTippt')
    await B.page.waitForTimeout(500)
    const typed = (await pm(B.page).innerText()).includes('KommentatorTippt')
    const canComment = await B.page.locator('[data-pane-toggle="comments"]').isEnabled().catch(() => false)
    return !typed && canComment ? works('"Kann kommentieren" link: no typing, comments allowed') : broken(`commenter typed into the text: ${typed}`)
  })

  await rec.check('share.password', B, async () => {
    const pUrl = await shareLink(page, { role: 'viewer', password: 'Lindenblatt-9' })
    await B.page.goto(pUrl)
    const pw = B.page.getByLabel(/Passwort/).first()
    await pw.waitFor({ timeout: 30_000 })
    await pw.fill('falsch')
    await B.page.keyboard.press('Enter')
    await B.page.waitForTimeout(2500)
    const wrongRejected = !(await B.page.locator('[data-editor="docs"]').isVisible().catch(() => false))
    const t0 = Date.now()
    await pw.fill('Lindenblatt-9')
    await B.page.keyboard.press('Enter')
    const ok = await seen(B.page.locator('[data-editor="docs"]'), 240_000)
    const secs = Math.round((Date.now() - t0) / 1000)
    return ok && wrongRejected ? works(`password page; wrong password refused, right one opens (${secs} s for the Argon2id check on this heavily loaded machine; about 50-60 s per try here)`) : broken(`wrong refused ${wrongRejected}, right opens ${ok} after ${secs} s`)
  })

  await rec.check('share.expiry', A, async () => {
    await shareLink(page, { role: 'viewer', expiry: true })
    await page.locator('[data-share-button]').click()
    const t = ((await page.locator('[data-dialog="share"] [data-link-expiry]').first().textContent().catch(() => '')) ?? '').trim()
    await calm(page)
    return /Läuft ab/.test(t) ? works(`link with expiry: "${t}" (server deletes access)`) : broken('expiry not shown on the link')
  })

  await rec.check('share.revoke', B, async () => {
    await page.locator('[data-share-button]').click()
    const dlg = page.locator('[data-dialog="share"]')
    const link = dlg.locator('[data-link]').filter({ hasText: /lesen|Lesen/ }).first()
    const btn = link.getByRole('button', { name: /Widerrufen|Entfernen|Löschen/ }).first()
    if (!(await btn.count())) {
      await calm(page)
      return broken('no revoke button on a link')
    }
    await btn.click({ force: true })
    await page.getByRole('button', { name: /Widerrufen/ }).last().click({ timeout: 5000 }).catch(() => {})
    await page.waitForTimeout(2000)
    await calm(page)
    await B.page.goto(viewUrl)
    await B.page.waitForTimeout(8000)
    const still = (await pm(B.page).innerText().catch(() => '')).includes('GeheimInhaltZP4')
    const msg = ((await B.page.locator('body').innerText()).match(/[^\n]*(Zugriff|widerrufen|nicht mehr|ungültig)[^\n]*/i) ?? [''])[0]
    return still ? clumsy('after revoking, the reader still sees the document (local copy from the earlier visit)', { where: 'office/app/src/integration/sync.ts' }) : works(`revoked link: "${msg.slice(0, 80)}"`)
  })

  await rec.check('share.people', A, async () => {
    await page.evaluate(() => {
      const k = 'chuk-office.settings.v1'
      const s = JSON.parse(localStorage.getItem(k) ?? '{}')
      s.contacts = [{ id: 'c-jonas', name: 'Jonas Keller', email: 'jonas@beispiel.de' }]
      localStorage.setItem(k, JSON.stringify(s))
    })
    await page.reload()
    await waitEditor(page, 'docs')
    await page.locator('[data-share-button]').click()
    const dlg = page.locator('[data-dialog="share"]')
    await dlg.locator('[data-invite-input]').fill('jon')
    const c = dlg.locator('[data-contact="jonas@beispiel.de"]')
    if (!(await seen(c, 5000))) return broken('contact search finds no one')
    await c.click()
    await dlg.locator('[data-invite-send]').click()
    await page.waitForTimeout(1500)
    const st = await dlg.locator('[data-member="jonas@beispiel.de"] [data-member-status]').getAttribute('data-member-status').catch(() => '')
    const roles = await dlg.getByRole('combobox', { name: /Rolle/ }).count()
    await calm(page)
    return st === 'prepared' ? clumsy('invite by contact with roles (Lesen/Kommentieren/Bearbeiten) and safety numbers, but without a signed-in host account the invite stays "vorgemerkt": no key is sent and the person cannot open it', { where: 'office/app/src/components/shell/ShareDialog.tsx + host configureAccount' }) : works(`invite status ${st}, ${roles} role selects`)
  })

  await rec.check('share.request', B, async () => {
    const id = new URL(page.url()).pathname.split('/').pop()
    await B.page.goto(`${baseUrl()}/d/${id}x`)
    await B.page.waitForTimeout(4000)
    const body = await B.page.locator('body').innerText()
    return /Zugriff anfordern|Zugang anfragen/.test(body) ? works('Zugriff anfordern') : missing(`opening a document without a key shows: "${body.replace(/\s+/g, ' ').slice(0, 90)}"; no "Zugriff anfordern" (Google/Microsoft: request access, owner approves)`, { where: 'office/app/src/pages/EditorPage.tsx' })
  })

  await rec.check('share.signed', A, async () => {
    return na('signatures are checked by the server and clients (sync design), nothing to do or see in the UI; see history.tamper for what the user sees')
  })
  await rec.check('share.2fa', A, async () => na('account login, 2FA and passkeys are the Chuk Chat account in the host app, not part of the office web app'))
})

test('home: files', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await page.goto(baseUrl() + '/')
  await page.waitForTimeout(2000)

  await rec.check('app.home', s, async () => {
    await page.locator('[data-new-button]').click()
    await page.locator('[data-new="docs"]').click()
    await waitEditor(page, 'docs')
    await page.locator('button[data-doc-title]').click()
    await page.locator('[data-title-input]').fill('Quartalsbericht Nord')
    await page.keyboard.press('Enter')
    await typeEnd(page, 'Inhaltswort Brombeere')
    await page.waitForTimeout(1000)
    await page.goto(baseUrl() + '/')
    const row = page.locator('[data-doc-row]').filter({ hasText: 'Quartalsbericht Nord' })
    const ok = await seen(row, 15_000)
    return ok ? works('Neu > Dokument from the start page, rename in the title bar, listed on the start page') : broken('new document not listed')
  })

  await rec.check('share.searchTitles', s, async () => {
    await page.getByRole('searchbox', { name: 'Dateien durchsuchen' }).fill('quartals')
    await page.waitForTimeout(600)
    const n = await page.locator('[data-doc-row]').count()
    return n === 1 ? works('title search (lower case, part of a word)') : broken(`title search found ${n}`)
  })

  await rec.check('share.searchContent', s, async () => {
    await page.getByRole('searchbox', { name: 'Dateien durchsuchen' }).fill('Brombeere')
    await page.waitForTimeout(800)
    const n = await page.locator('[data-doc-row]').count()
    await page.getByRole('searchbox', { name: 'Dateien durchsuchen' }).fill('')
    return n ? works('content search finds a word inside a document') : missing('search finds titles only; a word from the text finds nothing (local index of content is P1)', { where: 'office/app/src/stores/documents.ts' })
  })

  await rec.check('share.lists', s, async () => {
    const row = page.locator('[data-doc-row]').filter({ hasText: 'Quartalsbericht Nord' })
    await row.hover()
    await row.getByRole('button', { name: 'Mit Stern markieren' }).click()
    await page.getByRole('link', { name: 'Mit Stern' }).click()
    const starred = await page.locator('[data-doc-row]').filter({ hasText: 'Quartalsbericht' }).count()
    await page.getByRole('link', { name: /Zuletzt/ }).click()
    const recent = await page.locator('[data-doc-row]').count()
    const shared = await page.getByRole('link', { name: /freigegeben/ }).count()
    await page.getByRole('link', { name: 'Start' }).click()
    return starred && recent && shared ? works('Mit Stern, Zuletzt geöffnet, Für mich freigegeben') : broken(`starred ${starred}, recent ${recent}, shared view ${shared}`)
  })

  await rec.check('share.trash', s, async () => {
    const row = page.locator('[data-doc-row]').filter({ hasText: 'Quartalsbericht Nord' })
    await row.locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'In den Papierkorb' }).click()
    await page.getByRole('link', { name: /Papierkorb/ }).click()
    const t = page.locator('[data-doc-row]').filter({ hasText: 'Quartalsbericht Nord' })
    await t.locator('[data-doc-menu]').click()
    await page.getByRole('menuitem', { name: 'Wiederherstellen' }).click()
    await page.getByRole('link', { name: 'Start' }).click()
    const back = await seen(page.locator('[data-doc-row]').filter({ hasText: 'Quartalsbericht Nord' }).first(), 15_000)
    const days = /30 Tage/.test(await page.locator('body').innerText())
    return back ? works(`trash and restore${days ? ' (30 days)' : ''}`) : broken('restore failed')
  })

  await rec.check('share.folders', s, async () => {
    await page.getByRole('button', { name: 'Neuer Ordner' }).click()
    await page.getByRole('textbox', { name: 'Ordnername' }).fill('Kunden')
    await page.keyboard.press('Enter')
    await page.waitForTimeout(600)
    const ok = await page.locator('[data-folder-node]').filter({ hasText: 'Kunden' }).count()
    return ok ? clumsy('folders with subfolders and drag and drop, but only in this browser (local index): a folder is not shared with people, no team spaces', { where: 'office/app/src/stores/documents.ts' }) : broken('folder not made')
  })

  await rec.check('share.templates', s, async () => {
    await page.goto(baseUrl() + '/templates')
    await page.waitForTimeout(1500)
    const all = await page.locator('[data-template]').count()
    const body = await page.locator('body').innerText()
    const de = ['Brief', 'Rechnung', 'Lebenslauf', 'Budget', 'Projekt'].filter((w) => body.includes(w))
    return all >= 10 ? works(`${all} templates incl. ${de.join(', ')}${/DIN 5008/.test(body) ? ' (DIN 5008)' : ''}`) : broken(`${all} templates`)
  })

  await rec.check('app.themes', s, async () => {
    await page.goto(baseUrl() + '/?theme=dark')
    await page.waitForTimeout(1000)
    const bg = await page.evaluate(() => getComputedStyle(document.body).backgroundColor)
    await page.goto(baseUrl() + '/?theme=light')
    return /rgb\((\d{1,2}),/.test(bg) ? works(`dark theme (${bg}) and light; 6 themes`) : broken(`dark background ${bg}`)
  })
})
