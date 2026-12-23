/*
 * Share dialog (round 3): invite by contact (search, chips, role), members
 * with roles, safety numbers, link expiry (client-side revoke of a password
 * link), revoke one key link (rotation, the other links made again), and the
 * same flow against a test backend for the sync functions that are coming.
 */
import { expect, test } from '@playwright/test'

import { ANNA, createDoc, JONAS, LENA, waitEditor, SLOW } from './helpers'
import { indexDoc, person, shot3 } from './r3'

const CONTACTS = [
  { id: 'c-jonas', name: 'Jonas Keller', email: 'jonas@beispiel.de' },
  { id: 'c-lena', name: 'Lena Vogt', email: 'lena@beispiel.de' },
]

test('invite, roles, safety number, expiry, revoke one link', async ({ browser }) => {
  test.setTimeout(300_000 * SLOW)
  const A = await person(browser, ANNA, { contacts: CONTACTS })
  const docId = await createDoc(A.page, 'docs', 'docs-letter')
  const dlg = A.page.locator('[data-dialog="share"]')

  /* Invite through the contact search (no server function yet: noted down). */
  await A.page.locator('[data-share-button]').click()
  await dlg.locator('[data-invite-input]').fill('jon')
  await expect(dlg.locator('[data-contact="jonas@beispiel.de"]')).toBeVisible()
  await shot3(A.page, 'share-01-suche')
  await A.page.keyboard.press('Enter')
  await expect(dlg.locator('[data-picked="c-jonas"]')).toBeVisible()
  // A typed e-mail that is no contact yet can be invited too.
  await dlg.locator('[data-invite-input]').fill('tim@beispiel.de')
  await expect(dlg.locator('[data-contact="tim@beispiel.de"]')).toBeVisible()
  await A.page.keyboard.press('Enter')
  await dlg.getByRole('combobox', { name: 'Rolle für die Einladung' }).click()
  await A.page.getByRole('option', { name: 'Kann lesen' }).click()
  await dlg.locator('[data-invite-send]').click()
  await expect(A.page.getByText('2 vorgemerkt')).toBeVisible()
  const jonas = dlg.locator('[data-member="jonas@beispiel.de"]')
  await expect(jonas.locator('[data-member-status="prepared"]')).toBeVisible()
  await expect(jonas.getByRole('combobox', { name: 'Rolle von Jonas Keller' })).toContainText('Kann lesen')

  /* Role change and safety number. */
  await jonas.getByRole('combobox', { name: 'Rolle von Jonas Keller' }).click()
  await A.page.getByRole('option', { name: 'Kann bearbeiten' }).click()
  await expect(jonas.getByRole('combobox', { name: 'Rolle von Jonas Keller' })).toContainText('Kann bearbeiten')
  await jonas.locator('[data-safety-toggle]').click()
  const groups = await jonas.locator('[data-safety-number] span').allTextContents()
  expect(groups).toHaveLength(12)
  for (const g of groups) expect(g).toMatch(/^\d{5}$/)
  await jonas.locator('[data-verify]').click()
  await expect(jonas.getByLabel('Überprüft').first()).toBeVisible()
  await shot3(A.page, 'share-02-personen-sicherheitsnummer')
  // Remove Tim again.
  await dlg.locator('[data-member="tim@beispiel.de"]').getByRole('combobox').click()
  await A.page.getByRole('option', { name: 'Zugriff entfernen' }).click()
  await expect(dlg.locator('[data-member="tim@beispiel.de"]')).toHaveCount(0)

  /* Password link with an expiry date (a link record on the server). */
  await dlg.getByRole('switch', { name: 'Passwort verlangen' }).click()
  await dlg.getByLabel('Passwort', { exact: true }).fill('Lindenblatt-9')
  await dlg.getByRole('switch', { name: 'Ablaufdatum' }).click()
  await expect(dlg.getByText('Der Server löscht den Zugang an diesem Tag.')).toBeVisible()
  await dlg.getByRole('button', { name: 'In 30 Tagen' }).click()
  await shot3(A.page, 'share-03-link-mit-ablauf')
  await dlg.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(dlg.locator('[data-link]')).toHaveCount(1, { timeout: 30_000 })
  await expect(dlg.locator('[data-link-expiry]')).toContainText('Läuft ab am')
  const pwUrl = (await indexDoc(A.page, docId)).links[0].url
  expect(pwUrl).toMatch(/#p=1/)

  /* A comment link and an edit link (records too). */
  await dlg.getByRole('button', { name: 'Neuer Link' }).click()
  await dlg.getByRole('combobox', { name: 'Rolle für Link' }).click()
  await A.page.getByRole('option', { name: 'Kann kommentieren' }).click()
  await dlg.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(dlg.locator('[data-link]')).toHaveCount(2, { timeout: 30_000 })
  const commentUrl = (await indexDoc(A.page, docId)).links[1].url
  await dlg.getByRole('button', { name: 'Neuer Link' }).click()
  await dlg.getByRole('combobox', { name: 'Rolle für Link' }).click()
  await A.page.getByRole('option', { name: 'Kann bearbeiten' }).click()
  await dlg.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(dlg.locator('[data-link]')).toHaveCount(3, { timeout: 30_000 })
  const editUrl = (await indexDoc(A.page, docId)).links[2].url
  await shot3(A.page, 'share-04-drei-links')
  await dlg.getByRole('button', { name: 'Fertig' }).click()

  /* An expired password link is revoked by the owner's client on the next open (also when the server would not). */
  await A.page.evaluate((id) => {
    const w = window as unknown as { __chukOffice: { index: { patchDoc(id: string, p: (d: { links: { passwordProtected: boolean; expiresAt: number | null }[] }) => unknown): Promise<void> } } }
    return w.__chukOffice.index.patchDoc(id, (d) => ({ links: d.links.map((l) => (l.passwordProtected ? { ...l, expiresAt: Date.now() - 60_000 } : l)) }))
  }, docId)
  await A.page.locator('[data-share-button]').click()
  await expect(A.page.getByText('1 abgelaufene Links widerrufen')).toBeVisible({ timeout: 30_000 })
  await expect(dlg.locator('[data-link]')).toHaveCount(2)
  const D = await person(browser, LENA)
  await D.page.goto(pwUrl)
  await D.page.getByLabel('Passwort').fill('Lindenblatt-9')
  await D.page.getByRole('button', { name: 'Öffnen' }).click()
  await expect(D.page.locator('[data-password-error]')).toBeVisible()

  /* Revoke the comment link alone: the edit link keeps working, nothing else changes. */
  const before = await indexDoc(A.page, docId)
  await dlg.locator('[data-link]').first().locator('[data-link-revoke]').click()
  await expect(A.page.getByText('Link widerrufen').first()).toBeVisible({ timeout: 30_000 })
  await expect(dlg.locator('[data-link]')).toHaveCount(1)
  const after = await indexDoc(A.page, docId)
  expect(after.keys.docKey).toBe(before.keys.docKey)
  expect(after.links[0].url).toBe(editUrl)
  await shot3(A.page, 'share-05-einzeln-widerrufen')
  await A.page.keyboard.press('Escape')

  const B = await person(browser, JONAS)
  await B.page.goto(commentUrl)
  await expect(B.page.locator('[data-phase="unavailable"], [data-phase="waiting"], [data-page="not-found"]').first()).toBeVisible({ timeout: 30_000 })
  await expect(B.page.locator('[data-editor="docs"]')).toHaveCount(0)
  const C = await person(browser, LENA)
  await C.page.goto(editUrl)
  await waitEditor(C.page, 'docs')
  await expect(C.page.locator('.ProseMirror').first()).toContainText('Ihre Anfrage', { timeout: 30_000 })
  for (const x of [A, B, C, D]) await x.context.close()
})

test('the sync functions, when present, carry invites, roles and expiry (test backend)', async ({ browser }) => {
  test.setTimeout(180_000 * SLOW)
  const A = await person(browser, ANNA, { contacts: CONTACTS })
  await createDoc(A.page, 'sheets')
  await A.page.evaluate(() => {
    const calls: unknown[] = []
    ;(window as unknown as { __calls: unknown[] }).__calls = calls
    ;(window as unknown as { __chukOfficeSharing: unknown }).__chukOfficeSharing = {
      inviteMember: async (o: { contact: { id: string }; role: string }) => (calls.push(['invite', o.contact.id, o.role]), { memberId: `m-${o.contact.id}`, publicKey: 'pk-' + o.contact.id }),
      setMemberRole: async (o: { memberId: string; role: string }) => void calls.push(['role', o.memberId, o.role]),
      removeMember: async (o: { memberId: string }) => (calls.push(['remove', o.memberId]), {}),
      setLinkExpiry: async (o: { expiresAt: number | null }) => void calls.push(['expiry', typeof o.expiresAt]),
      commenterLinks: true,
    }
  })
  const dlg = A.page.locator('[data-dialog="share"]')
  await A.page.locator('[data-share-button]').click()
  await dlg.locator('[data-invite-input]').fill('lena')
  await A.page.keyboard.press('Enter')
  await dlg.locator('[data-invite-send]').click()
  await expect(A.page.getByText('1 eingeladen')).toBeVisible()
  const lena = dlg.locator('[data-member="lena@beispiel.de"]')
  await expect(lena.locator('[data-member-status="invited"]')).toBeVisible()
  await lena.getByRole('combobox').click()
  // The commenter role is offered when the server can do it.
  await A.page.getByRole('option', { name: 'Kann kommentieren' }).click()
  await lena.locator('[data-safety-toggle]').click()
  await expect(lena.locator('[data-safety]')).toContainText('Vergleicht diese Nummer')
  await dlg.getByRole('switch', { name: 'Passwort verlangen' }).click()
  await dlg.getByLabel('Passwort', { exact: true }).fill('Kirschbaum-12')
  await dlg.getByRole('switch', { name: 'Ablaufdatum' }).click()
  await expect(dlg.getByText('Der Server löscht den Zugang an diesem Tag.')).toBeVisible()
  await dlg.getByRole('button', { name: 'Link erstellen' }).click()
  await expect(A.page.getByText('Link erstellt und kopiert')).toBeVisible({ timeout: 30_000 })
  await shot3(A.page, 'share-06-mit-server-funktionen')
  // Invite and role go to the backend; the link itself is a protocol 3 record (sync adapter).
  const calls = await A.page.evaluate(() => (window as unknown as { __calls: unknown[] }).__calls)
  expect(calls).toEqual([
    ['invite', 'c-lena', 'editor'],
    ['role', 'm-c-lena', 'commenter'],
  ])
  await A.context.close()
})
