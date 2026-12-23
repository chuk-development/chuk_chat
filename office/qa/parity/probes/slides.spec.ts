/* Slides probes (research section 3). */
import type { Page } from '@playwright/test'

import { askOptions } from './docshelp'
import { broken, calm, clumsy, FIXTURES, missing, newDoc, palette, pkgState, ribbon, ribbonControl, test, visibleDialog, works } from './lib'

type S = Record<string, unknown>
const stage = (page: Page) => page.locator('[data-testid="stage-slide"]').first()
const els = (page: Page) => stage(page).locator('[data-el-id]')
const thumbs = (page: Page) => page.locator('[data-slide-item]')

async function paletteHit(page: Page, q: string, re: RegExp) {
  const inp = await palette(page, q)
  const hit = page.locator('[role=option][data-palette-cmd]').filter({ hasText: re }).first()
  const n = await hit.count()
  const dis = n ? (await hit.getAttribute('aria-disabled')) === 'true' : false
  await inp.press('Escape')
  await calm(page)
  return n > 0 && !dis
}

/** Click an element centre on the stage (selects it). */
async function clickEl(page: Page, i: number, mods: string[] = []) {
  const b = (await els(page).nth(i).boundingBox())!
  for (const m of mods) await page.keyboard.down(m)
  await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2)
  for (const m of mods) await page.keyboard.up(m)
  await page.waitForTimeout(200)
  return b
}

test('slides: editing', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'slides')
  await stage(page).waitFor({ state: 'visible', timeout: 60_000 })

  await rec.check('slides.size', s, async () => {
    await ribbon(page, 'Entwurf', 'design.slideSize')
    const dlg = await visibleDialog(page)
    const t = dlg ? ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ') : (await askOptions(page)).join(', ')
    const has43 = /4:3/.test(t)
    const custom = /Benutzerdefiniert|Breite|cm/i.test(t)
    if (dlg) {
      const opt = dlg.getByText(/4:3/).first()
      await opt.click().catch(() => {})
      await dlg.locator('[data-testid="dialog-ok"]').or(dlg.getByRole('button', { name: /OK|Übernehmen/ })).first().click().catch(() => {})
    }
    await page.waitForTimeout(500)
    await calm(page)
    const b = await stage(page).boundingBox()
    const ratio = b ? b.width / b.height : 0
    const n = `Entwurf > Foliengröße: ${t.slice(0, 100)}; stage ratio now ${ratio.toFixed(2)}`
    if (!has43) return broken(n)
    return Math.abs(ratio - 4 / 3) < 0.05 && custom ? works(n) : clumsy(n)
  })

  await rec.check('slides.layouts', s, async () => {
    await ribbon(page, 'Start', 'slide.layout')
    const opts = await askOptions(page)
    const menu = opts.length ? opts : ((await page.locator('[role=menu]:visible').allTextContents()) as string[])
    if (opts.length) await page.locator('[data-dialog="ask"] [role=option]').filter({ hasText: /Zwei/ }).first().click().catch(() => {})
    await page.waitForTimeout(400)
    await calm(page)
    const lay = (await pkgState<S>(page)).layout
    if (!menu.length) return broken('Layout opens no choice')
    return works(`layouts: ${menu.join(', ').slice(0, 140)}; now ${lay}`)
  })

  await rec.check('slides.sorter', s, async () => {
    const n0 = await thumbs(page).count()
    await stage(page).click({ position: { x: 5, y: 5 } })
    await page.keyboard.press('Control+m')
    await page.waitForTimeout(500)
    const n1 = await thumbs(page).count()
    await thumbs(page).last().click()
    await page.keyboard.press('Control+d')
    await page.waitForTimeout(500)
    const n2 = await thumbs(page).count()
    await thumbs(page).last().click({ button: 'right' })
    const menu = ((await page.locator('[role=menu]:visible, [data-context-menu]:visible').textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    const hide = page.locator('[role=menu]:visible [role=menuitem], [data-context-menu]:visible [role=menuitem]').filter({ hasText: /ausblenden/i }).first()
    let hidden = false
    if (await hide.count()) {
      await hide.click()
      await page.waitForTimeout(300)
      hidden = true
    }
    await calm(page)
    // drag reorder: last thumb to the top
    const a = (await thumbs(page).last().boundingBox())!
    const b = (await thumbs(page).first().boundingBox())!
    await page.mouse.move(a.x + a.width / 2, a.y + a.height / 2)
    await page.mouse.down()
    await page.mouse.move(b.x + b.width / 2, b.y + 4, { steps: 10 })
    await page.mouse.up()
    await page.waitForTimeout(500)
    const order = await page.evaluate(() => (window as unknown as { __chukOffice: { api: { ai: { readView(): string } } } }).__chukOffice.api.ai.readView().slice(0, 200))
    await thumbs(page).last().click()
    await page.keyboard.press('Delete')
    await page.waitForTimeout(400)
    const n3 = await thumbs(page).count()
    const n = `Strg+M ${n0}->${n1}, Strg+D ->${n2}, Entf ->${n3}, right-click menu: ${menu.slice(0, 90)}${hidden ? ' (hide done)' : ''}`
    if (n1 <= n0 || n2 <= n1 || n3 >= n2) return broken(n)
    return hidden ? works(n) : clumsy(n + '; no "Folie ausblenden" in the thumbnail menu', { where: 'office/packages/slides/src/editor/Rail.tsx' })
    void order
  })

  await rec.check('slides.themes', s, async () => {
    const c = await ribbonControl(page, 'Entwurf', 'design.theme')
    await c.click()
    await page.waitForTimeout(500)
    const opts = (await askOptions(page)).concat(await page.locator('[data-testid^="theme-"]').allTextContents())
    const pick = page.locator('[data-dialog="ask"] [role=option], [data-testid^="theme-"]').filter({ hasText: /Dunkel|Blau/ }).first()
    if (await pick.count()) await pick.click()
    await page.waitForTimeout(500)
    await calm(page)
    const th = (await pkgState<S>(page)).designTheme ?? (await pkgState<S>(page)).theme
    return opts.length > 1 ? works(`Entwurf > Designs: ${opts.join(', ').slice(0, 100)}; now ${th}`) : clumsy(`Designs button applies one theme without a gallery (${th}); PowerPoint shows a theme gallery on the Entwurf tab`, { where: 'office/app/src/commands/ribbon.ts (design.theme with fixed value)' })
  })

  await rec.check('slides.shapes', s, async () => {
    await thumbs(page).first().click()
    const n0 = await els(page).count()
    await ribbon(page, 'Start', 'draw.rect')
    const b = (await stage(page).boundingBox())!
    // PowerPoint: click or drag on the slide after choosing the shape
    if ((await els(page).count()) === n0) {
      await page.mouse.move(b.x + b.width * 0.6, b.y + b.height * 0.6)
      await page.mouse.down()
      await page.mouse.move(b.x + b.width * 0.75, b.y + b.height * 0.75, { steps: 4 })
      await page.mouse.up()
    }
    await ribbon(page, 'Start', 'draw.arrow')
    await page.waitForTimeout(300)
    if ((await els(page).count()) < n0 + 2) await page.mouse.click(b.x + b.width * 0.3, b.y + b.height * 0.8)
    await page.waitForTimeout(300)
    await calm(page)
    const n1 = await els(page).count()
    const connectors = await paletteHit(page, 'Verbinder', /Verbinder|Connector/)
    if (n1 < n0 + 2) return broken(`rectangle + arrow added ${n1 - n0} elements`)
    return connectors ? works('shapes, lines, arrows, connectors') : clumsy('rectangle, ellipse, triangle, arrow, line work; no connectors that stay attached (P1) and only 5 shapes (PowerPoint/Google: shape gallery)', { where: 'office/packages/slides' })
  })

  await rec.check('slides.arrange', s, async () => {
    const n = await els(page).count()
    if (n < 2) return broken('need two elements')
    await clickEl(page, n - 1)
    await clickEl(page, n - 2, ['Shift'])
    const sel = ((await pkgState<S>(page)).selection as unknown[] | undefined)?.length ?? 0
    await ribbon(page, 'Start', 'arrange.order')
    await page.waitForTimeout(300)
    const menu = ((await page.locator('[role=menu]:visible').textContent().catch(() => '')) ?? '') + (await askOptions(page)).join(' ')
    await calm(page)
    const want = { Ausrichten: /Links|Ausrichten|Zentriert|Oben/i, Verteilen: /Verteilen|verteilen/i, Gruppieren: /Gruppieren/i, Ebene: /Vordergrund|Hintergrund|vorne|hinten/i }
    const lack = Object.entries(want).filter(([, r]) => !r.test(menu)).map(([k]) => k)
    await stage(page).click({ position: { x: 5, y: 5 } })
    await page.keyboard.press('Control+a')
    await page.keyboard.press('Control+g')
    await page.waitForTimeout(400)
    const after = await els(page).count()
    const grouped = after !== n || /group/i.test(JSON.stringify(await pkgState<S>(page)).slice(0, 4000))
    const lock = /Sperren|sperren/.test(menu)
    const note = `multi-select ${sel}; Anordnen menu: ${menu.replace(/\s+/g, ' ').slice(0, 120)}; Strg+G grouped: ${grouped}; lock ${lock ? 'yes' : 'no'}`
    return lack.length || !lock ? clumsy(note + (lack.length ? `; missing ${lack.join(', ')}` : ''), { where: 'office/app/src/integration/slides.tsx (arrange.order)' }) : works(note)
  })

  await rec.check('slides.guides', s, async () => {
    await calm(page)
    const n = await els(page).count()
    const b = await clickEl(page, n - 1)
    const st = (await stage(page).boundingBox())!
    await page.mouse.move(b.x + b.width / 2, b.y + b.height / 2)
    await page.mouse.down()
    let seen = 0
    const steps = 12
    for (let i = 1; i <= steps; i++) {
      await page.mouse.move(b.x + b.width / 2 + ((st.x + st.width / 2 - (b.x + b.width / 2)) * i) / steps, b.y + b.height / 2 + ((st.y + st.height / 2 - (b.y + b.height / 2)) * i) / steps)
      seen = Math.max(seen, await page.locator('[data-guide]').count())
    }
    await page.screenshot({ path: '/dev/null' }).catch(() => {})
    await page.mouse.up()
    return seen ? works(`smart guides shown while dragging (${seen})`) : broken('no guide lines while dragging an element to the slide centre', { where: 'office/packages/slides/src/editor/Stage.tsx' })
  })

  await rec.check('slides.autofit', s, async () => {
    await calm(page)
    await thumbs(page).first().click()
    const tb = els(page).first()
    await tb.dblclick()
    await page.waitForTimeout(300)
    await page.keyboard.insertText('Sehr lange Titelzeile die nicht passt '.repeat(10))
    await page.keyboard.press('Escape')
    await page.waitForTimeout(800)
    const fit = await tb.evaluate((el) => {
      const r = el.getBoundingClientRect()
      const t = (el.querySelector('.ql-editor, [data-text-of], p') ?? el) as HTMLElement
      return { box: r.height, text: t.scrollHeight }
    })
    const ui = await page.getByText(/Autoanpassen|Text bei Überlauf|Überlauf verkleinern/).count()
    const n = `text ${fit.text}px in a ${Math.round(fit.box)}px box after typing 10 long lines`
    if (fit.text > fit.box * 1.15) return broken(n + ': overflows', { where: 'office/packages/slides (text.autofit)' })
    return ui ? works(n) : clumsy(n + '; fits, but no "Autoanpassen" option in the UI', { where: 'office/app (text.autofit has no control)' })
  })

  await rec.check('slides.images', s, async () => {
    const fc = page.waitForEvent('filechooser', { timeout: 8000 }).catch(() => null)
    await ribbon(page, 'Einfügen', 'insert.image')
    const chooser = await fc
    if (!chooser) return broken('Bilder opened no file picker')
    const n0 = await els(page).count()
    await chooser.setFiles(`${FIXTURES.pptx}/picture.png`)
    await page.waitForTimeout(1500)
    const n1 = await els(page).count()
    if (n1 <= n0) return broken('picture not added')
    await page.waitForTimeout(300)
    const bar = page.locator('[data-testid="ctxbar-image"]')
    const barText = ((await bar.textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    const crop = /Zuschneiden/.test(barText) || (await page.locator('[aria-label*="Zuschneiden"]').count()) > 0
    const replace = /Ersetzen|Bild ändern/.test(barText) || (await page.locator('[aria-label*="Bild ändern"], [aria-label*="Ersetzen"]').count()) > 0
    const n = `picture inserted; selected picture bar: ${barText.slice(0, 100)}; crop ${crop}, replace ${replace}`
    return crop && replace ? works(n) : clumsy(n, { where: 'office/packages/slides/src/editor/Panels.tsx' })
  })

  await rec.check('slides.tables', s, async () => {
    const n0 = await els(page).count()
    await ribbon(page, 'Einfügen', 'insert.table')
    await page.waitForTimeout(800)
    const n1 = await els(page).count()
    const tbl = page.locator('[data-testid="ctxbar-table"], [data-cell]').first()
    const vis = await tbl.isVisible().catch(() => false)
    return n1 > n0 && vis ? works('Einfügen > Tabelle, table with cell editing bar') : n1 > n0 ? clumsy('table inserted (fixed 3x3, no size picker)') : broken('no table')
  })

  await rec.check('slides.charts', s, async () => {
    const ok = await paletteHit(page, 'Diagramm', /Diagramm/)
    return ok ? clumsy('chart only through the command search; no Einfügen > Diagramm button (PowerPoint/Google: Einfügen > Diagramm)', { where: 'office/app/src/commands/ribbon.ts (Slides Einfügen)' }) : missing('no chart on slides from the UI (package has insert.chart + chart.edit)', { where: 'office/app/src/commands/ribbon.ts + maps.ts' })
  })

  await rec.check('slides.icons', s, async () => {
    await ribbon(page, 'Einfügen', 'insert.icon')
    const dlg = await visibleDialog(page)
    const n = dlg ? await dlg.locator('[data-icon], button').count() : (await askOptions(page)).length
    await calm(page)
    return n > 10 ? works(`Symbole: ${n} icons`) : broken('Symbole shows no icon set')
  })

  await rec.check('slides.notes', s, async () => {
    const notes = page.locator('[data-testid="notes"]')
    if (!(await notes.isVisible().catch(() => false))) await ribbon(page, 'Ansicht', 'view.notes')
    const ed = notes.locator('[contenteditable], textarea').first()
    await ed.click()
    await page.keyboard.type('Sprechernotiz eins')
    await page.waitForTimeout(400)
    const ok = ((await notes.textContent()) ?? '').includes('Sprechernotiz')
    return ok ? works('notes below the slide (PowerPoint place)') : broken('notes not editable')
  })

  await rec.check('slides.numbers', s, async () => {
    await ribbon(page, 'Einfügen', 'insert.slideNumber')
    await page.waitForTimeout(500)
    const dlg = await visibleDialog(page, 1500)
    if (dlg) {
      await dlg.locator('[data-testid="footer-number"]').click().catch(() => {})
      await dlg.locator('[data-testid="dialog-ok"]').click().catch(() => {})
    }
    await page.waitForTimeout(400)
    const ft = (await pkgState<S>(page)).footer
    await calm(page)
    return /number"?\s*:\s*true|"number":true/.test(JSON.stringify(ft)) ? works(`Foliennummer: ${JSON.stringify(ft).slice(0, 80)}`) : broken(`footer state ${JSON.stringify(ft).slice(0, 80)}`)
  })

  await rec.check('slides.masters', s, async () => {
    const ok = await paletteHit(page, 'Master', /Master/)
    const inRibbon = await page.locator('[data-ribbon] [aria-label*="Master"]').count()
    return inRibbon ? works('Folienmaster in the ribbon') : ok ? clumsy('Folienmaster only through the command search (PowerPoint: Ansicht > Folienmaster)', { where: 'office/app/src/commands/ribbon.ts (Slides Ansicht)' }) : missing('no master / layout editing from the UI; package has view.master', { where: 'office/app/src/commands/maps.ts' })
  })
})

test('slides: present, transitions, animations', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'slides', 'slides-roadmap')
  await stage(page).waitFor({ state: 'visible', timeout: 60_000 })

  await rec.check('slides.transitions', s, async () => {
    await thumbs(page).nth(1).click()
    await ribbon(page, 'Übergänge', 'transition.set', 'Verblassen')
    const t = (await pkgState<S>(page)).transition
    return t === 'fade' ? works('Übergänge > Verblassen (PowerPoint names; also Schieben, Zoom; Wischen/Aufdecken/Morphen only by command)') : broken(`transition state ${t}`)
  })

  await rec.check('slides.animations', s, async () => {
    await clickEl(page, 0)
    await ribbon(page, 'Animationen', 'animation.set', 'Einfliegen')
    const a = (await pkgState<S>(page)).animation
    await ribbon(page, 'Animationen', 'animation.pane')
    await page.waitForTimeout(400)
    const pane = await page.locator('[data-testid="anim-list"]').isVisible().catch(() => false)
    await calm(page)
    return a === 'flyIn' ? (pane ? works('Einfliegen + Animationsbereich') : clumsy('Einfliegen set, Animationsbereich did not open')) : broken(`animation state ${a}`)
  })

  await rec.check('slides.present', s, async () => {
    await thumbs(page).first().click()
    await page.keyboard.press('F5')
    await page.waitForTimeout(1200)
    const pres = page.locator('[data-testid="present"]')
    if (!(await pres.isVisible().catch(() => false))) return broken('F5 does not start the show', { where: 'office/app shortcuts / slides Present.tsx' })
    const before = await pres.locator('[data-testid="present-slide"]').getAttribute('data-index').catch(() => null)
    await page.keyboard.press('ArrowRight')
    await page.waitForTimeout(800)
    await page.keyboard.press('ArrowRight')
    await page.waitForTimeout(800)
    const after = await pres.locator('[data-testid="present-slide"], [data-slide]').first().getAttribute('data-index').catch(() => null)
    const shot = '/dev/null'
    void shot
    await page.keyboard.press('Escape')
    await page.waitForTimeout(500)
    const closed = !(await pres.isVisible().catch(() => false))
    return closed ? works(`F5 starts, arrows advance (${before} -> ${after}), Esc ends`) : broken('Esc does not end the show')
  })

  await rec.check('slides.presenter', s, async () => {
    await ribbon(page, 'Bildschirmpräsentation', 'show.presenterView')
    await page.waitForTimeout(1500)
    const p = page.locator('[data-testid="presenter"]')
    const vis = await p.isVisible().catch(() => false)
    const popup = page.context().pages().length > 1
    if (!vis && !popup) return broken('Referentenansicht shows nothing')
    const t = vis ? ((await p.textContent()) ?? '').replace(/\s+/g, ' ') : ''
    const parts = { Notizen: (await page.locator('[data-testid="presenter-notes"]').count()) > 0, Timer: (await page.locator('[data-testid="timer"]').count()) > 0, Nächste: /Nächste/.test(t) || (await page.locator('[data-testid="presenter-thumbs"]').count()) > 0 }
    const lack = Object.entries(parts).filter(([, v]) => !v).map(([k]) => k)
    await page.screenshot({ path: '/dev/null' }).catch(() => {})
    const n = `presenter view${popup ? ' (pop-up window)' : ''}: ${Object.keys(parts).filter((k) => !lack.includes(k)).join(', ')}`
    return lack.length ? clumsy(n + `; missing ${lack.join(', ')}`) : works(n)
  })
})

void broken
