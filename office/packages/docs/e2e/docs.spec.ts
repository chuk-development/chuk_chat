import { expect, test, type Page } from '@playwright/test'
import { execFileSync } from 'node:child_process'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const SHOTS = resolve(here, '../../../../_scratch/office/docs')
const FIX = resolve(here, '../test/fixtures')
mkdirSync(SHOTS, { recursive: true })

const A = '[data-testid=pane-a]'
const B = '[data-testid=pane-b]'

async function open(page: Page, query = '') {
  const errors: string[] = []
  page.on('pageerror', (e) => errors.push(e.message))
  await page.goto('/' + query)
  await page.waitForFunction(() => document.body.dataset.seeded === 'true', null, { timeout: 30_000 })
  await page.waitForTimeout(300)
  return errors
}

async function run(page: Page, who: 'a' | 'b', command: string, args?: unknown) {
  await page.evaluate(([w, c, x]) => (window as unknown as { __docs: Record<string, { run: (c: string, a?: unknown) => void }> }).__docs[w as string].run(c as string, x), [who, command, args] as const)
}

/** Document text from the Y doc (DOM text would include remote caret labels). */
async function text(page: Page, who: 'a' | 'b') {
  return page.evaluate((w) => (window as unknown as { __docs: Record<string, { ai: { readView: () => string } }> }).__docs[w].ai.readView(), who)
}

async function shot(page: Page, name: string) {
  await page.waitForTimeout(250)
  await page.screenshot({ path: join(SHOTS, name) })
}

async function caretAfter(page: Page, who: 'a' | 'b', text: string) {
  await page.locator(`${who === 'a' ? A : B} .ProseMirror`).focus()
  await run(page, who, 'selectText', { text })
  await page.keyboard.press('ArrowRight')
  // The key must have collapsed the selection before typing starts.
  await expect.poll(() => page.evaluate((w) => (window as unknown as { __docs: Record<string, { getState: () => { selectionEmpty: boolean } }> }).__docs[w].getState().selectionEmpty, who)).toBe(true)
}

test('typing in A appears in B, with the remote cursor and name', async ({ page }) => {
  const errors = await open(page)
  await caretAfter(page, 'a', 'im ersten Workshop ab.')
  await page.keyboard.type(' Neu von Anna.')
  await expect.poll(() => text(page, 'b')).toContain('Workshop ab. Neu von Anna.')
  // Jonas sees Anna's caret with her name; Anna sees Jonas' selection.
  await expect(page.locator(`${B} .collaboration-carets__label`)).toHaveText('Anna Berg')
  await run(page, 'b', 'selectText', { text: 'Ausgangslage' })
  await page.locator(`${B} .ProseMirror`).focus()
  await run(page, 'b', 'selectText', { text: 'Ausgangslage' })
  await expect(page.locator(`${A} .collaboration-carets__label`)).toHaveText('Jonas Keller')
  await expect(page.locator(`${A} .ProseMirror-yjs-selection`).first()).toBeVisible()
  await shot(page, 'e2e_1_typing_cursors.png')
  expect(errors).toEqual([])
})

test('comments: create, reply with mention, resolve', async ({ page }) => {
  await open(page)
  await run(page, 'a', 'selectText', { text: 'sieben Jahre alt' })
  await page.locator(`${A} .ProseMirror`).focus()
  await run(page, 'a', 'selectText', { text: 'sieben Jahre alt' })
  await page.locator(`${A} [data-testid=add-comment]`).click()
  await page.locator(`${A} [data-testid=draft-input]`).fill('Stimmt das Alter?')
  await shot(page, 'e2e_2a_comment_draft.png')
  await page.locator(`${A} [data-testid=draft-submit]`).click()
  // Jonas sees the comment as a chip next to the text.
  const chipB = page.locator(`${B} [data-testid=comment-chip]`, { hasText: 'Stimmt das Alter?' })
  await expect(chipB).toBeVisible()
  await chipB.click()
  const cardB = page.locator(`${B} [data-testid=comment-card]`)
  await expect(cardB).toContainText('Anna Berg')
  await page.locator(`${B} [data-testid=reply-input]`).fill('Ja, laut Impressum. @An')
  await expect(page.locator(`${B} .od-mention-item`, { hasText: 'Anna Berg' })).toBeVisible()
  await page.locator(`${B} .od-mention-item`, { hasText: 'Anna Berg' }).click()
  await expect(page.locator(`${B} [data-testid=reply-input]`)).toHaveValue('Ja, laut Impressum. @Anna Berg ')
  await page.locator(`${B} [data-testid=reply-submit]`).click()
  await expect(cardB.locator('[data-testid=comment-reply]')).toContainText('Jonas Keller')
  await expect(cardB.locator('.od-mention')).toHaveText('@Anna Berg')
  await shot(page, 'e2e_2b_comment_reply.png')
  // Anna resolves; the comment disappears on both sides.
  // Anna created it, so her card may still be open; otherwise open it from the chip.
  const chipA = page.locator(`${A} [data-testid=comment-chip]`, { hasText: 'Stimmt das Alter?' })
  if (await chipA.count()) await chipA.click()
  await expect(page.locator(`${A} [data-testid=comment-card]`)).toContainText('laut Impressum')
  await page.locator(`${A} [data-testid=resolve-comment]`).click()
  await expect(page.locator(`${A} [data-testid=comment-chip]`, { hasText: 'Stimmt das Alter?' })).toHaveCount(0)
  await expect(page.locator(`${B} [data-testid=comment-chip]`, { hasText: 'Stimmt das Alter?' })).toHaveCount(0)
  await expect(page.locator(`${B} [data-testid=comment-card]`)).toHaveCount(0)
  await shot(page, 'e2e_2c_comment_resolved.png')
})

test('suggestions: Jonas suggests, Anna accepts one and rejects another', async ({ page }) => {
  await open(page)
  await page.locator(`${B} [data-testid=suggest-toggle]`).click()
  await caretAfter(page, 'b', 'Start im Januar 2027')
  await page.keyboard.type(' (geplant)')
  await run(page, 'b', 'selectText', { text: 'Launch Ende März 2027' })
  await page.keyboard.press('Backspace')
  const insB = page.locator(`${B} ins.od-ins`, { hasText: '(geplant)' })
  await expect(insB).toBeVisible()
  await expect(page.locator(`${A} ins.od-ins`, { hasText: '(geplant)' })).toBeVisible()
  await expect(page.locator(`${A} del.od-del`, { hasText: 'Launch Ende März 2027' })).toBeVisible()
  await shot(page, 'e2e_3a_suggestions.png')
  // Accept the insertion.
  await page.locator(`${A} [data-testid=suggestion-chip]`, { hasText: '(geplant)' }).click()
  await expect(page.locator(`${A} [data-testid=suggestion-card]`)).toContainText('Eingefügt')
  await page.locator(`${A} [data-testid=accept-suggestion]`).click()
  await expect(page.locator(`${B} ins.od-ins`, { hasText: '(geplant)' })).toHaveCount(0)
  await expect.poll(() => text(page, 'b')).toContain('Start im Januar 2027 (geplant)')
  // Reject the deletion: the text stays.
  await page.locator(`${A} [data-testid=suggestion-chip]`, { hasText: 'Launch Ende' }).click()
  await page.locator(`${A} [data-testid=reject-suggestion]`).click()
  await expect(page.locator(`${A} del.od-del`, { hasText: 'Launch Ende' })).toHaveCount(0)
  await expect.poll(() => text(page, 'b')).toContain('Launch Ende März 2027')
  await shot(page, 'e2e_3b_suggestions_decided.png')
  // The AI suggestion from the seed: accept all.
  await page.locator(`${A} [data-testid=accept-all]`).click()
  await expect(page.locator(`${B} .od-ins, ${B} .od-del`)).toHaveCount(0)
  await expect.poll(() => text(page, 'b')).toContain('Wir rechnen pauschal ab')
})

test('tables: insert, add row and column, merge; synced', async ({ page }) => {
  await open(page, '?seed=empty')
  await page.locator(`${A} .ProseMirror`).click()
  await page.keyboard.type('Tabelle:')
  await page.keyboard.press('Enter')
  await page.locator(`${A} [data-testid=insert-table]`).click()
  await page.keyboard.type('Kopf')
  await page.locator(`${A} [data-testid=add-row]`).click()
  await page.locator(`${A} [data-testid=add-col]`).click()
  const tb = page.locator(`${B} .ProseMirror table`)
  await expect(tb.locator('tr')).toHaveCount(4)
  await expect(tb.locator('tr').first().locator('th')).toHaveCount(4)
  await expect(tb.locator('th').first()).toContainText('Kopf')
  await run(page, 'a', 'deleteColumn')
  await run(page, 'a', 'deleteRow')
  await expect(tb.locator('tr')).toHaveCount(3)
  // The cursor was in the header row, so that row is gone; make the new first row the header.
  await expect(tb.locator('tr').first().locator('td')).toHaveCount(3)
  await run(page, 'a', 'toggleHeaderRow')
  await expect(tb.locator('tr').first().locator('th')).toHaveCount(3)
  await page.locator(`${A} .ProseMirror td`).first().click()
  await page.keyboard.type('Zelle')
  await expect(tb.locator('td').first()).toContainText('Zelle')
  await shot(page, 'e2e_4_table.png')
})

for (const fixture of ['pydocx_full.docx', 'lo_from_html.docx', 'lo_notes.docx', 'lo_notes.odt']) {
  test(`import ${fixture} shows its content`, async ({ page }) => {
    test.setTimeout(120_000)
    await open(page, '?seed=empty')
    await page.locator(`${A} [data-testid=import-a]`).setInputFiles(join(FIX, fixture))
    await page.waitForFunction(() => !!document.body.dataset.imported, null, { timeout: 90_000 })
    const expectText: Record<string, string[]> = {
      'pydocx_full.docx': ['Projektbericht 2027', '1. Einleitung', 'Konzept schreiben', 'Entwicklung', 'Ein Zitat aus dem Vertrag.', '4. Anhang'],
      'lo_from_html.docx': ['Handbuch', 'Erster Punkt', 'Unterpunkt', 'Alpha', 'Rechtsbündig.'],
      'lo_notes.docx': ['Notizen', 'Kommentierter Text', 'Neue Seite durch Umbruch.'],
      'lo_notes.odt': ['Notizen', 'Zweiter Teil', 'Neue Seite durch Umbruch.'],
    }
    for (const t of expectText[fixture]) {
      await expect(page.locator(`${A} .ProseMirror`)).toContainText(t)
      await expect(page.locator(`${B} .ProseMirror`)).toContainText(t)
    }
    if (fixture === 'pydocx_full.docx') {
      await expect(page.locator(`${B} .ProseMirror img:not(.ProseMirror-separator)`)).toHaveCount(1)
      await expect(page.locator(`${B} .ProseMirror table`)).toHaveCount(1)
      await expect(page.locator(`${B} [data-testid=comment-chip]`, { hasText: 'Bitte prüfen.' })).toBeVisible()
      await expect(page.locator(`${A} .od-page`)).toHaveCount(2)
    }
    if (fixture === 'lo_notes.docx') await expect(page.locator(`${B} [data-testid=comment-chip]`, { hasText: 'Ist das richtig?' })).toBeVisible()
    await shot(page, `e2e_5_import_${fixture.replace('.', '_')}.png`)
  })
}

test('export docx opens in LibreOffice without error', async ({ page }) => {
  test.setTimeout(180_000)
  await open(page)
  await page.locator(`${A} [data-testid=export-format-a]`).selectOption('docx')
  const [dl] = await Promise.all([page.waitForEvent('download'), page.locator(`${A} [data-testid=export-a]`).click()])
  const file = join(SHOTS, 'e2e_export.docx')
  await dl.saveAs(file)
  const profile = join(SHOTS, 'lo-profile')
  execFileSync('soffice', [`-env:UserInstallation=file://${profile}`, '--headless', '--norestore', '--convert-to', 'pdf', '--outdir', SHOTS, file], {
    env: { ...process.env, WAYLAND_DISPLAY: '' },
    stdio: 'pipe',
    timeout: 120_000,
  })
  const info = execFileSync('pdfinfo', [join(SHOTS, 'e2e_export.pdf')]).toString()
  expect(Number(/Pages:\s+(\d+)/.exec(info)![1])).toBeGreaterThanOrEqual(1)
  execFileSync('pdftoppm', ['-png', '-r', '70', '-f', '1', '-l', '1', join(SHOTS, 'e2e_export.pdf'), join(SHOTS, 'e2e_6_export_docx_in_libreoffice')])
  // Our own comment and the AI suggestion are in the file.
  const JSZip = (await import('jszip')).default
  const zip = await JSZip.loadAsync(readFileSync(file))
  expect(await zip.file('word/comments.xml')!.async('string')).toContain('Rabatt prüfen?')
  expect(await zip.file('word/document.xml')!.async('string')).toMatch(/<w:ins /)
})

test('PDF export (Typst) is valid and has the right page count', async ({ page }) => {
  test.setTimeout(180_000)
  await open(page, '?seed=empty')
  const md = '# Seite eins\n\nText.\n\n<!-- pagebreak -->\n\n# Seite zwei\n\nMehr Text.\n\n<!-- pagebreak -->\n\n# Seite drei\n\nEnde.'
  await page.evaluate(async (m) => {
    const d = (window as unknown as { __docs: { a: { importFile: (b: ArrayBuffer, f: string) => Promise<void> } } }).__docs
    await d.a.importFile(new TextEncoder().encode(m).buffer as ArrayBuffer, 'md')
  }, md)
  await expect(page.locator(`${A} .od-page`)).toHaveCount(3)
  await expect(page.locator(`${A} [data-testid=status]`)).toContainText('von 3')
  await page.locator(`${A} [data-testid=export-format-a]`).selectOption('pdf')
  const [dl] = await Promise.all([page.waitForEvent('download', { timeout: 120_000 }), page.locator(`${A} [data-testid=export-a]`).click()])
  const file = join(SHOTS, 'e2e_export.pdf.pdf')
  await dl.saveAs(file)
  const bytes = readFileSync(file)
  expect(bytes.subarray(0, 5).toString()).toBe('%PDF-')
  const info = execFileSync('pdfinfo', [file]).toString()
  expect(Number(/Pages:\s+(\d+)/.exec(info)![1])).toBe(3)
  execFileSync('pdftoppm', ['-png', '-r', '50', '-f', '1', '-l', '1', file, join(SHOTS, 'e2e_7_pdf_typst')])
  await shot(page, 'e2e_7_three_pages.png')
})

test('undo only undoes own changes', async ({ page }) => {
  await open(page, '?seed=empty')
  await page.locator(`${A} .ProseMirror`).click()
  await page.keyboard.type('Anna schreibt.')
  await page.waitForTimeout(700)
  await page.locator(`${B} .ProseMirror`).click()
  await page.keyboard.press('Control+End')
  await page.keyboard.type(' Jonas schreibt.')
  await expect.poll(() => text(page, 'a')).toContain('Anna schreibt. Jonas schreibt.')
  await page.locator(`${A} [data-testid=undo]`).click()
  await expect.poll(() => text(page, 'a')).not.toContain('Anna schreibt.')
  await expect.poll(() => text(page, 'a')).toContain('Jonas schreibt.')
  await expect.poll(() => text(page, 'b')).toContain('Jonas schreibt.')
  await shot(page, 'e2e_8_undo_own.png')
})

test('AI tool doc_render returns a PNG of a page', async ({ page }) => {
  await open(page, '?layout=single')
  const r = await page.evaluate(async () => {
    const d = (window as unknown as { __docs: { a: { ai: { execute: (n: string, a: unknown) => Promise<{ ok: boolean; image?: string; result: string }> } } } }).__docs
    return d.a.ai.execute('doc_render', { page: 1 })
  })
  expect(r.ok).toBe(true)
  expect(r.image).toMatch(/^data:image\/png;base64,/)
  writeFileSync(join(SHOTS, 'e2e_9_doc_render_page1.png'), Buffer.from(r.image!.split(',')[1], 'base64'))
  const check = await page.evaluate(async () => {
    const d = (window as unknown as { __docs: { a: { ai: { execute: (n: string, a: unknown) => Promise<{ ok: boolean; result: string }> } } } }).__docs
    return d.a.ai.execute('doc_check', {})
  })
  expect(check.result).toContain('offene Vorschläge')
})

test('views: single page like the mockup, zoom, pageless, header/footer, page breaks', async ({ page }) => {
  await open(page, '?layout=single')
  await shot(page, 'e2e_10a_single_100.png')
  await run(page, 'a', 'setHeader', { text: 'Muster GmbH · Angebot' })
  await run(page, 'a', 'zoom', { value: 50 })
  await expect(page.locator(`${A} .od-page-header`).first()).toHaveText('Muster GmbH · Angebot')
  await shot(page, 'e2e_10b_zoom50.png')
  await run(page, 'a', 'zoom', { value: 200 })
  await shot(page, 'e2e_10c_zoom200.png')
  await run(page, 'a', 'zoom', { value: 70 })
  // Fill the document so it flows onto a second page.
  await run(page, 'a', 'selectText', { text: 'im ersten Workshop ab.' })
  await page.evaluate(async () => {
    const d = (window as unknown as { __docs: { a: { ai: { execute: (n: string, a: unknown) => Promise<unknown> } } } }).__docs
    await d.a.ai.execute('doc_insert_after', { id: 'end', markdown: Array.from({ length: 12 }, (_, i) => `Absatz ${i + 1}: Die Website wird in drei Schritten erneuert, jeder Schritt endet mit einer Abnahme durch das Team.`).join('\n\n') })
  })
  await expect(page.locator(`${A} .od-page`)).toHaveCount(2)
  await page.locator(`${A} .od-scroll`).evaluate((el) => (el.scrollTop = 560))
  await shot(page, 'e2e_10d_page_flow.png')
  await run(page, 'a', 'setPageless', { value: true })
  await expect(page.locator(`${A} .od-page`)).toHaveCount(0)
  await shot(page, 'e2e_10e_pageless.png')
})

test('images: paste and drop become data URLs in the shared doc; too large is refused', async ({ page }) => {
  await open(page, '?seed=empty')
  const png = readFileSync(join(FIX, 'blue.png')).toString('base64')
  await page.locator(`${A} .ProseMirror`).click()
  await page.keyboard.type('Bild per Einfügen:')
  await page.evaluate((b64) => {
    const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))
    const dt = new DataTransfer()
    dt.items.add(new File([bytes], 'blau.png', { type: 'image/png' }))
    const el = document.querySelector('[data-testid=pane-a] .ProseMirror')!
    el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
  }, png)
  await expect(page.locator(`${B} .ProseMirror img:not(.ProseMirror-separator)`)).toHaveCount(1)
  await expect(page.locator(`${B} .ProseMirror img:not(.ProseMirror-separator)`)).toHaveAttribute('src', /^data:image\/png;base64,/)
  // Drop onto the editor.
  await page.evaluate((b64) => {
    const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))
    const dt = new DataTransfer()
    dt.items.add(new File([bytes], 'blau2.png', { type: 'image/png' }))
    const el = document.querySelector('[data-testid=pane-a] .ProseMirror') as HTMLElement
    const r = el.getBoundingClientRect()
    el.dispatchEvent(new DragEvent('drop', { dataTransfer: dt, clientX: r.left + 100, clientY: r.top + 80, bubbles: true, cancelable: true }))
  }, png)
  await expect(page.locator(`${B} .ProseMirror img:not(.ProseMirror-separator)`)).toHaveCount(2)
  // 6 MB: refused with a message, nothing inserted.
  await page.evaluate(() => {
    const dt = new DataTransfer()
    dt.items.add(new File([new Uint8Array(6 * 1024 * 1024)], 'riesig.png', { type: 'image/png' }))
    document.querySelector('[data-testid=pane-a] .ProseMirror')!.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
  })
  await page.waitForTimeout(300)
  await expect(page.locator(`${B} .ProseMirror img:not(.ProseMirror-separator)`)).toHaveCount(2)
  const err = await page.evaluate(() => (window as unknown as { __docs: { a: { getState: () => { error: string } } } }).__docs.a.getState().error)
  expect(err).toMatch(/größer als 5 MB/)
  await shot(page, 'e2e_11_images.png')
})

test('footnotes at the page bottom, table of contents, find and replace', async ({ page }) => {
  await open(page, '?layout=single')
  await run(page, 'a', 'zoom', { value: 70 })
  await caretAfter(page, 'a', 'sieben Jahre alt')
  await run(page, 'a', 'footnote', { text: 'Laut Impressum, Stand Dezember 2026.' })
  await caretAfter(page, 'a', 'Kontaktformular')
  await run(page, 'a', 'footnote', { text: 'Mit Spamschutz ohne Captcha.' })
  await run(page, 'a', 'selectText', { text: 'Für Muster GmbH' })
  await page.keyboard.press('End')
  await page.keyboard.press('Enter')
  await run(page, 'a', 'tableOfContents')
  await expect(page.locator(`${A} .od-toc .od-toc-entry`)).toHaveCount(5)
  await expect(page.locator(`${A} .od-page-notes`)).toContainText('Laut Impressum')
  await expect(page.locator(`${A} .od-page-notes > div`)).toHaveCount(2)
  await page.locator(`${A} .tb-find input`).fill('Website')
  await expect(page.locator(`${A} .od-find`)).toHaveCount(2)
  await shot(page, 'e2e_12_footnotes_toc_find.png')
  await run(page, 'a', 'replaceAll', { replacement: 'Webseite' })
  await expect(page.locator(`${A} .ProseMirror`)).not.toContainText('Website')
})
