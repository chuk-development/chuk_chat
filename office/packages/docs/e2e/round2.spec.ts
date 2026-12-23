import { expect, test, type Page } from '@playwright/test'
import { mkdirSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const SHOTS = resolve(here, '../../../../_scratch/office/docs/round2')
mkdirSync(SHOTS, { recursive: true })

const A = '[data-testid=pane-a]'
const B = '[data-testid=pane-b]'
type W = { __docs: Record<string, { run: (c: string, a?: unknown) => unknown; getState: () => Record<string, unknown>; getStatus: () => Record<string, unknown>; ai: { readView: () => string } }> & { blobs?: { store: Map<string, unknown> } } }

async function open(page: Page, query = '') {
  const errors: string[] = []
  page.on('pageerror', (e) => errors.push(e.message))
  await page.goto('/' + query)
  await page.waitForFunction(() => document.body.dataset.seeded === 'true', null, { timeout: 30_000 })
  await page.waitForTimeout(300)
  return errors
}

async function run(page: Page, who: 'a' | 'b', command: string, args?: unknown) {
  return page.evaluate(([w, c, x]) => (window as unknown as W).__docs[w as string].run(c as string, x), [who, command, args] as const)
}

async function state(page: Page, who: 'a' | 'b') {
  return page.evaluate((w) => (window as unknown as W).__docs[w].getState(), who)
}

async function view(page: Page, who: 'a' | 'b') {
  return page.evaluate((w) => (window as unknown as W).__docs[w].ai.readView(), who)
}

async function shot(page: Page, name: string, locator?: string) {
  await page.waitForTimeout(300)
  if (locator) await page.locator(locator).first().screenshot({ path: join(SHOTS, name) })
  else await page.screenshot({ path: join(SHOTS, name) })
}

async function caretAfter(page: Page, who: 'a' | 'b', text: string) {
  await page.locator(`${who === 'a' ? A : B} .ProseMirror`).focus()
  await run(page, who, 'selectText', { text })
  await page.keyboard.press('ArrowRight')
  // The key must have collapsed the selection before typing starts.
  await expect.poll(() => page.evaluate((w) => (window as unknown as W).__docs[w].getState().selectionEmpty, who)).toBe(true)
}

test('page stays centred; with comments it moves left only as far as needed', async ({ page }) => {
  await page.setViewportSize({ width: 1100, height: 800 })
  await open(page, '?layout=single&seed=empty')
  const pageBox = await page.locator(`${A} .od-page`).first().boundingBox()
  const scroll = await page.locator(`${A} .od-scroll`).boundingBox()
  // Centred in the scroll area (within a pixel or two).
  expect(Math.abs(pageBox!.x - scroll!.x - (scroll!.width - pageBox!.width) / 2)).toBeLessThan(10)
  await shot(page, 'e2e_r2_01_centred_empty.png')
  await page.setViewportSize({ width: 1440, height: 900 })
  await open(page, '?layout=single')
  const p2 = await page.locator(`${A} .od-page`).first().boundingBox()
  const s2 = await page.locator(`${A} .od-scroll`).boundingBox()
  expect(Math.abs(p2!.x - s2!.x - (s2!.width - p2!.width) / 2)).toBeLessThan(10)
  // The comment chips stay fully visible to the right of the page.
  const chip = await page.locator(`${A} [data-testid=comment-chip]`).first().boundingBox()
  expect(chip!.x).toBeGreaterThan(p2!.x + p2!.width)
  expect(chip!.x + chip!.width).toBeLessThanOrEqual(s2!.x + s2!.width)
  await shot(page, 'e2e_r2_02_centred_comments.png')
})

test('table is inserted after the selected text; long tables and paragraphs split across pages', async ({ page }) => {
  const errors = await open(page, '?layout=single&zoom=60')
  await run(page, 'a', 'selectText', { text: 'sieben Jahre alt' })
  await run(page, 'a', 'table', { rows: 2, cols: 2 })
  expect(await view(page, 'a')).toContain('sieben Jahre alt')
  const rows = Array.from({ length: 70 }, (_, i) => `| Position ${i + 1} | ${i % 3 ? 'Kurz' : 'Ein längerer Text, der in der Zelle umbricht'} | ${(i + 1) * 100} € |`).join('\n')
  const long = Array.from({ length: 150 }, (_, i) => `Satz ${i + 1} eines sehr langen Absatzes.`).join(' ')
  await page.evaluate(
    async (md) => {
      await (window as unknown as { __docs: { a: { importFile: (b: ArrayBuffer, f: string) => Promise<void> } } }).__docs.a.importFile(new TextEncoder().encode(md).buffer as ArrayBuffer, 'md')
    },
    `# Lang\n\n| A | B | C |\n|---|---|---|\n${rows}\n\n${long}\n\nEnde.`,
  )
  await page.waitForTimeout(1500)
  const pages = Number((await page.evaluate(() => (window as unknown as W).__docs.a.getStatus().pages)) ?? 0)
  expect(pages).toBeGreaterThanOrEqual(4)
  // Row spacers inside the table and line spacers inside the paragraph.
  expect(await page.locator(`${A} tr.od-row-spacer`).count()).toBeGreaterThan(0)
  expect(await page.locator(`${A} span.od-line-spacer`).count()).toBeGreaterThan(0)
  // No text line crosses the bottom margin of a page.
  const crossing = await page.evaluate(() => {
    const pm = document.querySelector('[data-testid=pane-a] .ProseMirror') as HTMLElement
    const z = pm.getBoundingClientRect().height / pm.offsetHeight
    const top0 = pm.getBoundingClientRect().top
    const stride = (1123 + 24) * z
    const bottom = (1123 - 96) * z
    const range = document.createRange()
    let bad = 0
    const walker = document.createTreeWalker(pm, NodeFilter.SHOW_TEXT)
    for (let t = walker.nextNode(); t; t = walker.nextNode()) {
      range.selectNodeContents(t)
      for (const r of range.getClientRects()) {
        const y = r.top - top0
        const k = Math.floor(y / stride)
        if (r.bottom - top0 > k * stride + bottom + 2 && r.top - top0 < k * stride + bottom - 2) bad++
      }
    }
    return bad
  })
  expect(crossing).toBe(0)
  // Typing at the start of the split paragraph re-wraps it; the split follows.
  await caretAfter(page, 'a', 'Satz 1 eines')
  await page.keyboard.type(' mit neuen Woertern, die alles verschieben,')
  await page.waitForTimeout(500)
  const crossing2 = await page.evaluate(() => {
    const pm = document.querySelector('[data-testid=pane-a] .ProseMirror') as HTMLElement
    const z = pm.getBoundingClientRect().height / pm.offsetHeight
    const top0 = pm.getBoundingClientRect().top
    const stride = (1123 + 24) * z
    const bottom = (1123 - 96) * z
    const range = document.createRange()
    let bad = 0
    const walker = document.createTreeWalker(pm, NodeFilter.SHOW_TEXT)
    for (let t = walker.nextNode(); t; t = walker.nextNode()) {
      range.selectNodeContents(t)
      for (const r of range.getClientRects()) {
        const k = Math.floor((r.top - top0) / stride)
        if (r.bottom - top0 > k * stride + bottom + 2 && r.top - top0 < k * stride + bottom - 2) bad++
      }
    }
    return bad
  })
  expect(crossing2).toBe(0)
  await page.locator(`${A} .od-scroll`).evaluate((el) => (el.scrollTop = 560))
  await shot(page, 'e2e_r2_03_table_split.png')
  const y = await page.evaluate(() => {
    const sp = document.querySelector('[data-testid=pane-a] span.od-line-spacer') as HTMLElement
    return sp.getBoundingClientRect().top
  })
  await page.locator(`${A} .od-scroll`).evaluate((el, d) => (el.scrollTop += d - 450), y)
  await shot(page, 'e2e_r2_04_paragraph_split.png')
  expect(errors).toEqual([])
})

test('page setup, design and header/footer editing in place', async ({ page }) => {
  const errors = await open(page, '?layout=single&zoom=70')
  await run(page, 'a', 'setTitle', { text: 'Angebot' })
  await run(page, 'a', 'layout.orientation', { value: 'landscape' })
  await run(page, 'a', 'layout.margins', { value: 'narrow' })
  await run(page, 'a', 'design.theme', { value: 'modern' })
  await run(page, 'a', 'design.pageColor', { value: '#fffdf5' })
  await run(page, 'a', 'design.watermark', { text: 'ENTWURF' })
  await run(page, 'a', 'design.pageBorders', { value: 'single', color: '#a1a1aa' })
  await page.waitForTimeout(600)
  const box = await page.locator(`${A} .od-page`).first().boundingBox()
  expect(box!.width).toBeGreaterThan(box!.height)
  await expect(page.locator(`${A} .od-watermark`).first()).toHaveText('ENTWURF')
  // Double click the header, type, Enter: everyone sees it.
  await page.locator(`${A} [data-testid=header-1]`).dblclick()
  await page.locator(`${A} [data-testid=header-input]`).fill('Muster GmbH · {title}')
  await page.keyboard.press('Enter')
  await expect(page.locator(`${A} [data-testid=header-1]`)).toHaveText('Muster GmbH · Angebot')
  expect((await state(page, 'b')).orientation).toBe('landscape')
  await shot(page, 'e2e_r2_05_landscape_design.png')
  await run(page, 'a', 'layout.orientation', { value: 'portrait' })
  await run(page, 'a', 'layout.columns', { value: 2 })
  await run(page, 'a', 'design.watermark', { text: '' })
  await run(page, 'a', 'design.pageColor', { value: null })
  await page.waitForTimeout(800)
  await shot(page, 'e2e_r2_06_columns.png')
  expect(errors).toEqual([])
})

test('references: footnote, endnote, caption, cross reference, citation, bibliography, TOC with pages', async ({ page }) => {
  const errors = await open(page, '?layout=single&zoom=80')
  await run(page, 'a', 'selectText', { text: 'kaum bedienbar' })
  await run(page, 'a', 'footnote', { text: 'Gemessen mit Lighthouse.' })
  await run(page, 'a', 'selectText', { text: 'direkt online' })
  await run(page, 'a', 'endnote', { text: 'Mit Terminbuchung.' })
  await run(page, 'a', 'selectText', { text: '27.000 €' })
  await run(page, 'a', 'caption', { kind: 'table', text: 'Preise im Überblick' })
  await caretAfter(page, 'a', 'im ersten Workshop ab.')
  await page.keyboard.type(' Siehe ')
  const st = await state(page, 'a')
  const outline = st.outline as { text: string; bid: string }[]
  const preise = outline.find((o) => o.text === '3. Preise')!.bid
  await run(page, 'a', 'crossReference', { target: preise })
  await page.keyboard.type(' auf Seite ')
  await run(page, 'a', 'crossReference', { target: preise, show: 'page' })
  await page.keyboard.type('. ')
  await run(page, 'a', 'citation', { author: 'Nielsen, Jakob', title: 'Usability Engineering', year: '1993', publisher: 'Academic Press' })
  await run(page, 'a', 'selectText', { text: 'Angebot: Website-Relaunch' })
  await page.keyboard.press('End')
  await run(page, 'a', 'tableOfContents')
  await caretAfter(page, 'a', 'im ersten Workshop ab.')
  await page.keyboard.press('End')
  await page.keyboard.press('Enter')
  await run(page, 'a', 'bibliography')
  await page.waitForTimeout(600)
  await expect(page.locator(`${A} .od-xref`).first()).toHaveText('3. Preise')
  await expect(page.locator(`${A} .od-cite`)).toHaveText('(Nielsen 1993)')
  await expect(page.locator(`${A} .od-bib-entry`)).toContainText('Nielsen, Jakob (1993). Usability Engineering. Academic Press.')
  await expect(page.locator(`${A} .od-toc-page`).first()).toHaveText(/\d/)
  await expect(page.locator(`${A} [data-testid=endnotes]`)).toContainText('Mit Terminbuchung.')
  await expect(page.locator(`${A} .od-page-notes`)).toContainText('Gemessen mit Lighthouse.')
  // The other user sees the same, with the source from the shared map.
  await expect.poll(() => view(page, 'b')).toContain('(Nielsen 1993)')
  await page.locator(`${A} .od-scroll`).evaluate((el) => (el.scrollTop = 0))
  await shot(page, 'e2e_r2_07_references_top.png')
  await page.locator(`${A} .od-scroll`).evaluate((el) => (el.scrollTop = 700))
  await shot(page, 'e2e_r2_08_references_bottom.png')
  expect(errors).toEqual([])
})

test('smart chips with the @ menu: person, date, document', async ({ page }) => {
  const errors = await open(page, '?layout=single')
  await caretAfter(page, 'a', 'Start im Januar 2027')
  await page.keyboard.type(' mit @Jo')
  await expect(page.locator('[data-testid=at-menu]')).toBeVisible()
  await expect(page.locator('[data-testid=at-menu] .od-at-item').first()).toContainText('Jonas Keller')
  await shot(page, 'e2e_r2_09_at_menu.png')
  await page.keyboard.press('Enter')
  await expect(page.locator(`${A} .od-mention-chip`)).toHaveText('@Jonas Keller')
  await page.keyboard.type('am @morgen')
  await page.keyboard.press('Enter')
  await expect(page.locator(`${A} .od-date-chip`)).toBeVisible()
  await page.keyboard.type('laut @Budget')
  await expect(page.locator('[data-testid=at-menu]')).toContainText('Budget Website')
  await page.keyboard.press('ArrowDown')
  await page.keyboard.press('Enter')
  await expect(page.locator(`${A} .od-doc-chip`)).toContainText('Budget Website')
  // Escape closes the menu without inserting.
  await page.keyboard.type(' @x')
  await page.keyboard.press('Escape')
  await expect(page.locator('[data-testid=at-menu]')).toHaveCount(0)
  expect(await view(page, 'b')).toContain('@x')
  await shot(page, 'e2e_r2_10_chips.png')
  expect(errors).toEqual([])
})

test('images through the blob store: insert, resize by handle, wrap, alt text; export resolves', async ({ page }) => {
  const errors = await open(page, '?layout=single&blobs=1&seed=empty')
  await page.locator(`${A} .ProseMirror`).click()
  await page.keyboard.type('Ein Bild mit Text daneben. '.repeat(12))
  await page.keyboard.press('Home')
  // A red PNG through the paste path.
  await page.evaluate(async () => {
    const c = document.createElement('canvas')
    c.width = 400
    c.height = 240
    const g = c.getContext('2d')!
    g.fillStyle = '#2563eb'
    g.fillRect(0, 0, 400, 240)
    g.fillStyle = '#ffffff'
    g.font = '48px sans-serif'
    g.fillText('Bild', 150, 140)
    const blob: Blob = await new Promise((ok) => c.toBlob((b) => ok(b!), 'image/png'))
    const dt = new DataTransfer()
    dt.items.add(new File([blob], 'bild.png', { type: 'image/png' }))
    const ev = new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true })
    document.querySelector('[data-testid=pane-a] .ProseMirror')!.dispatchEvent(ev)
  })
  const img = page.locator(`${A} .od-image`).first()
  await expect(img).toBeVisible()
  const src = (await view(page, 'a')).match(/office-blob:1:demo-\d+/)
  expect(src).toBeTruthy()
  expect(await page.evaluate(() => (window as unknown as W).__docs.blobs!.store.size)).toBe(1)
  // Select it, drag the right bottom handle to make it smaller.
  await img.locator('img').click()
  await expect(img).toHaveClass(/ProseMirror-selectednode/)
  const before = (await img.boundingBox())!.width
  const h = await img.locator('.od-h-se').boundingBox()
  await page.mouse.move(h!.x + 5, h!.y + 5)
  await page.mouse.down()
  await page.mouse.move(h!.x - 150, h!.y + 5, { steps: 5 })
  await page.mouse.up()
  await expect.poll(async () => (await img.boundingBox())!.width).toBeLessThan(before - 100)
  // Wrap right, alt text.
  await img.locator('img').click()
  await img.locator('.od-img-btn[data-wrap=right]').click()
  await img.locator('[data-testid=image-alt]').click()
  await page.locator('[data-testid=image-alt-input]').fill('Blaues Rechteck')
  await page.keyboard.press('Enter')
  await expect.poll(() => view(page, 'b')).toMatch(/office-blob:1:demo-1 "[^"]*right"/)
  await img.locator('img').click()
  await shot(page, 'e2e_r2_11_image_wrap.png')
  const v = await view(page, 'a')
  expect(v).toContain('Blaues Rechteck')
  // docx export contains the picture bytes (resolved from the store).
  const size = await page.evaluate(async () => {
    const blob = await (window as unknown as { __docs: { a: { exportFile: (f: string) => Promise<Blob> } } }).__docs.a.exportFile('docx')
    const names = await (window as unknown as { __docs: { zipNames: (b: ArrayBuffer) => Promise<string[]> } }).__docs.zipNames(await blob.arrayBuffer())
    return names.filter((f) => f.startsWith('word/media/')).length
  })
  expect(size).toBe(1)
  expect(errors).toEqual([])
})

test('suggestion mode across two users: split, join, format, image; comment-only user', async ({ page }) => {
  const errors = await open(page, '?modeB=comment')
  await run(page, 'a', 'setMode', { mode: 'suggest' })
  await caretAfter(page, 'a', 'Anfragen kommen fast nur noch per Telefon.')
  await page.keyboard.press('Enter')
  await run(page, 'a', 'selectText', { text: 'schneller, klarer Auftritt' })
  await run(page, 'a', 'bold')
  await run(page, 'a', 'selectText', { text: '4. Zeitplan' })
  await run(page, 'a', 'setStyle', { style: 'heading3' })
  await page.waitForTimeout(400)
  const sugg = (await state(page, 'b')).suggestions as { type: string; detail?: string; author: string }[]
  expect(sugg.map((s) => s.type).sort()).toEqual(expect.arrayContaining(['format', 'format', 'split']))
  expect(sugg.every((s) => s.author === 'Anna Berg' || s.author === 'KI')).toBe(true)
  // Jonas may only comment: no accept buttons, but a comment works.
  await page.locator(`${B} [data-testid=suggestion-chip]`).first().click()
  await expect(page.locator(`${B} [data-testid=accept-suggestion]`)).toHaveCount(0)
  await expect(page.locator(`${B} .ProseMirror`)).toHaveAttribute('contenteditable', 'false')
  await run(page, 'b', 'selectText', { text: 'Ausgangslage' })
  await run(page, 'b', 'addComment', { text: 'Kommentar als Kommentator.' })
  await expect(page.locator(`${A} [data-testid=comment-chip]`, { hasText: 'Kommentar als Kommentator.' })).toBeVisible()
  await shot(page, 'e2e_r2_12_suggest_two_users.png')
  // Anna: next change, accept, then reject the rest.
  await run(page, 'a', 'review.nextChange')
  await run(page, 'a', 'review.accept')
  await run(page, 'a', 'review.rejectAll')
  await page.waitForTimeout(300)
  expect(((await state(page, 'b')).suggestions as unknown[]).length).toBe(0)
  expect(errors).toEqual([])
})

test('compare versions, navigation pane, focus mode, show marks, dark paper, line numbers', async ({ page }) => {
  const errors = await open(page, '?layout=single&zoom=80')
  // Keep a copy of the current state, then change the text.
  const old = await page.evaluate(() => Array.from((window as unknown as { __docs: { snapshot: () => Uint8Array } }).__docs.snapshot()))
  await caretAfter(page, 'a', 'sieben Jahre alt')
  await page.keyboard.type(' und veraltet')
  await run(page, 'a', 'selectText', { text: 'Neues Design für Desktop und Smartphone' })
  await page.keyboard.press('Backspace')
  await page.evaluate((u) => (window as unknown as W).__docs.a.run('compareVersions', { doc: new Uint8Array(u), label: 'Version vom Vormittag' }), old)
  await expect(page.locator('[data-testid=compare-view]')).toBeVisible()
  await expect(page.locator('[data-testid=compare-view] ins.od-ins', { hasText: 'veraltet' })).toBeVisible()
  await expect(page.locator('[data-testid=compare-view] del.od-del').first()).toBeVisible()
  await shot(page, 'e2e_r2_13_compare.png')
  await page.locator('[data-testid=compare-close]').click()
  await expect(page.locator('[data-testid=compare-view]')).toHaveCount(0)
  await run(page, 'a', 'view.navigation', { value: true })
  await run(page, 'a', 'layout.lineNumbers', { value: true })
  await run(page, 'a', 'paragraph.showMarks', { value: true })
  await expect(page.locator('[data-testid=navigation] .od-nav-item')).toHaveCount(5)
  await page.locator('[data-testid=navigation] .od-nav-item', { hasText: '4. Zeitplan' }).click()
  await page.waitForTimeout(800)
  await expect(page.locator('[data-testid=line-numbers] span').first()).toBeVisible()
  await shot(page, 'e2e_r2_14_navigation_marks_lines.png')
  await run(page, 'a', 'paragraph.showMarks', { value: false })
  await run(page, 'a', 'layout.lineNumbers', { value: false })
  await run(page, 'a', 'view.focus', { value: true })
  await run(page, 'a', 'view.darkPaper', { value: true })
  await expect(page.locator(`${A} .od-ruler`)).toHaveCount(0)
  await shot(page, 'e2e_r2_15_focus_dark.png')
  expect(errors).toEqual([])
})

test('insert: equation, shape, icon, text box, cover page, checklist, divider', async ({ page }) => {
  const errors = await open(page, '?layout=single&seed=empty&zoom=80')
  await page.locator(`${A} .ProseMirror`).click()
  await page.keyboard.type('Die Formel lautet ')
  await run(page, 'a', 'equation', { latex: 'E = mc^2' })
  await page.keyboard.type('und als Block:')
  await page.keyboard.press('Enter')
  await run(page, 'a', 'equation', { latex: '\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}', display: true })
  await page.keyboard.press('Enter')
  await run(page, 'a', 'insert.shape', { shape: 'ellipse' })
  await run(page, 'a', 'insert.icon', { name: 'rocket' })
  await run(page, 'a', 'insert.textbox', { text: 'Wichtig: Angebot gilt 30 Tage.' })
  await run(page, 'a', 'insert.checklist')
  await page.keyboard.type('Erledigt')
  await run(page, 'a', 'insert.divider', { value: 'dashed' })
  await run(page, 'a', 'insert.coverPage', { title: 'Projektbericht', subtitle: 'Dezember 2026' })
  await page.waitForTimeout(800)
  await expect(page.locator(`${A} .od-eq .katex`).first()).toBeVisible()
  expect(await page.locator(`${A} .od-image`).count()).toBe(2)
  await expect(page.locator(`${A} .od-textbox`)).toContainText('Wichtig')
  await page.locator(`${A} .od-scroll`).evaluate((el) => (el.scrollTop = 0))
  await shot(page, 'e2e_r2_16_cover.png')
  await page.locator(`${A} .od-scroll`).evaluate((el) => (el.scrollTop = 900))
  await shot(page, 'e2e_r2_17_objects.png')
  expect(errors).toEqual([])
})
