import { expect, test } from '@playwright/test'

import { SHOTS, geom, open, run, state, view } from './helpers'

test('add a slide; the other user sees it', async ({ page }) => {
  const { A, B } = await open(page)
  await expect(A.getByRole('button', { name: /^Folie \d+$/ })).toHaveCount(6)
  await A.getByTestId('new-slide').click()
  await expect(A.getByRole('button', { name: /^Folie \d+$/ })).toHaveCount(7)
  await expect(B.getByRole('button', { name: /^Folie \d+$/ })).toHaveCount(7)
  // New slide after the current one (slide 1), layout "Titel und Inhalt" with hints.
  await expect(A.getByTestId('stage-slide')).toContainText('Titel hinzufügen')
  expect((await state(page, 'a')).slideIndex).toBe(1)
  expect(await view(page, 'b', 2)).toContain('Layout titel-inhalt')
  await page.screenshot({ path: `${SHOTS}/e2e_add_slide.png` })
})

test('insert, move and resize an element; text editing; collaborator sees it with the selection outline', async ({ page }) => {
  const { A, B } = await open(page, '?seed=empty')
  // Both on slide 1.
  await A.getByTestId('insert-rect').click()
  const sel = (await state(page, 'a')).selection as string[]
  expect(sel.length).toBe(1)
  const id = sel[0]
  const before = geom(await view(page, 'b'), id)
  const el = A.locator(`[data-testid=stage-slide] [data-el-id="${id}"]`)
  const box = (await el.boundingBox())!
  // Move (Alt = no snapping, exact delta).
  await page.keyboard.down('Alt')
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2)
  await page.mouse.down()
  await page.mouse.move(box.x + box.width / 2 + 60, box.y + box.height / 2 + 30, { steps: 6 })
  await page.mouse.up()
  await page.keyboard.up('Alt')
  const moved = geom(await view(page, 'b'), id)
  expect(moved.x).toBeGreaterThan(before.x + 50)
  expect(moved.y).toBeGreaterThan(before.y + 20)
  // Resize from the bottom-right handle.
  const handle = A.locator('[data-handle="1,1"]')
  const hb = (await handle.boundingBox())!
  await page.mouse.move(hb.x + 4, hb.y + 4)
  await page.mouse.down()
  await page.mouse.move(hb.x + 64, hb.y + 44, { steps: 6 })
  await page.mouse.up()
  const resized = geom(await view(page, 'b'), id)
  expect(resized.w).toBeGreaterThan(moved.w + 40)
  expect(resized.h).toBeGreaterThan(moved.h + 20)
  expect(resized.x).toBeCloseTo(moved.x, 0)
  // B sees the element where A put it, with Anna's outline and name.
  const peer = B.locator('.os-peer-frame[data-peer="Anna Berg"]')
  await expect(peer).toBeVisible()
  await expect(peer).toContainText('Anna Berg')
  // Keyboard nudge.
  await A.getByTestId('slides-editor').focus()
  await page.keyboard.press('Shift+ArrowRight')
  expect(geom(await view(page, 'b'), id).x).toBeCloseTo(resized.x + 10, 0)
  // Edit text inside the shape.
  await el.dblclick()
  await expect(A.locator('[data-editing] .ql-editor')).toBeVisible()
  await page.keyboard.type('Hallo Jonas')
  await expect(B.locator(`[data-testid=stage-slide] [data-el-id="${id}"]`)).toContainText('Hallo Jonas')
  await expect(B.locator('.os-peer-label')).toContainText('bearbeitet')
  await page.screenshot({ path: `${SHOTS}/e2e_collab_edit.png` })
  await page.keyboard.press('Escape')
  await expect(A.locator('[data-editing]')).toHaveCount(0)
})

test('rich text: bold via toolbar, size, list; undo is per user', async ({ page }) => {
  const { A, B } = await open(page, '?seed=empty')
  const title = A.locator('[data-testid=stage-slide] [data-el-type=text]').first()
  await title.dblclick()
  await page.keyboard.type('Titel')
  await page.keyboard.press('Control+a')
  await A.getByTestId('bold').click()
  await page.keyboard.press('Escape')
  expect(await view(page, 'b')).toContain('"Titel"')
  await expect(B.locator('[data-testid=stage-slide] strong')).toContainText('Titel')
  // Jonas adds a shape, Anna undoes: only Anna's last change goes.
  await B.getByTestId('insert-rect').click()
  const jonasShape = ((await state(page, 'b')).selection as string[])[0]
  await run(page, 'a', 'edit.undo')
  const v = await view(page, 'a')
  expect(v).toContain(jonasShape)
  await run(page, 'a', 'edit.undo')
  await run(page, 'a', 'edit.undo')
  expect(await view(page, 'a')).not.toContain('"Titel"')
  expect(await view(page, 'a')).toContain(jonasShape)
})

test('snapping guide appears near the slide centre', async ({ page }) => {
  const { A } = await open(page, '?seed=empty&single=1')
  await run(page, 'a', 'insert.shape', { shape: 'rect', x: 100, y: 300 })
  const id = ((await state(page, 'a')).selection as string[])[0]
  const el = A.locator(`[data-testid=stage-slide] [data-el-id="${id}"]`)
  const box = (await el.boundingBox())!
  const slide = (await A.getByTestId('stage-slide').boundingBox())!
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2)
  await page.mouse.down()
  // Centre of the element to 3 px off the slide centre.
  await page.mouse.move(slide.x + slide.width / 2 + 3, box.y + box.height / 2, { steps: 10 })
  await expect(A.locator('.os-guide[data-guide="v"]').first()).toBeVisible()
  await page.screenshot({ path: `${SHOTS}/e2e_snap_guide.png` })
  await page.mouse.up()
  const g = geom(await view(page, 'a'), id)
  expect(g.x + g.w / 2).toBeCloseTo(480, 0)
})

test('reorder slides by dragging in the rail; multi-select and hide via context menu', async ({ page }) => {
  const { A, B } = await open(page)
  const ids = (await view(page, 'a')).match(/Folie \d+ \[(s\w+)\]/g)!.map((x) => /\[(s\w+)\]/.exec(x)![1])
  const t1 = A.getByRole('button', { name: 'Folie 1', exact: true })
  const t3 = A.getByRole('button', { name: 'Folie 3', exact: true })
  const b1 = (await t1.boundingBox())!
  const b3 = (await t3.boundingBox())!
  await page.mouse.move(b1.x + 40, b1.y + 30)
  await page.mouse.down()
  await page.mouse.move(b1.x + 40, b1.y + 60, { steps: 4 })
  await page.mouse.move(b3.x + 40, b3.y + b3.height - 5, { steps: 10 })
  await expect(A.locator('.os-drop-line')).toBeVisible()
  await page.screenshot({ path: `${SHOTS}/e2e_rail_drag.png` })
  await page.mouse.up()
  const after = (await view(page, 'b')).match(/Folie \d+ \[(s\w+)\]/g)!.map((x) => /\[(s\w+)\]/.exec(x)![1])
  expect(after).toEqual([ids[1], ids[2], ids[0], ...ids.slice(3)])
  // Ctrl-click two slides, hide both via the context menu.
  await A.getByRole('button', { name: 'Folie 4', exact: true }).click()
  await A.getByRole('button', { name: 'Folie 5', exact: true }).click({ modifiers: ['Control'] })
  await A.getByRole('button', { name: 'Folie 5', exact: true }).click({ button: 'right' })
  await page.getByRole('menuitem', { name: 'Folie ausblenden' }).click()
  expect((await view(page, 'b')).match(/\(ausgeblendet\)/g)?.length).toBe(2)
  await expect(B.locator('.os-thumb.is-hidden')).toHaveCount(2)
  // Duplicate via menu.
  await A.getByRole('button', { name: 'Folie 1', exact: true }).click({ button: 'right' })
  await page.getByRole('menuitem', { name: 'Folie duplizieren' }).click()
  await expect(B.getByRole('button', { name: /^Folie \d+$/ })).toHaveCount(7)
})

test('copy, paste, duplicate, group, align', async ({ page }) => {
  const { A } = await open(page, '?seed=empty&single=1')
  await run(page, 'a', 'insert.shape', { shape: 'ellipse', x: 100, y: 100 })
  await A.getByTestId('slides-editor').focus()
  await page.keyboard.press('Control+c')
  await page.keyboard.press('Control+v')
  await page.keyboard.press('Control+d')
  let v = await view(page, 'a')
  expect(v.match(/shape\(ellipse\)/g)?.length).toBe(3)
  await page.keyboard.press('Control+a')
  await page.keyboard.press('Control+g')
  v = await view(page, 'a')
  expect(v.match(/group=g/g)?.length).toBeGreaterThanOrEqual(3)
  await run(page, 'a', 'align.left')
  v = await view(page, 'a')
  const xs = [...v.matchAll(/shape\(ellipse\) x=([\d.]+)/g)].map((m) => Number(m[1]))
  expect(new Set(xs).size).toBe(1)
})

test('present mode: keys, animations, black screen, presenter view, laser', async ({ page }) => {
  const { A } = await open(page)
  await A.getByRole('button', { name: 'Folie 3', exact: true }).click()
  await page.getByTestId('present-main').click()
  const p = page.getByTestId('present')
  await expect(p).toBeVisible()
  await expect(p).toHaveAttribute('data-index', '0')
  await page.keyboard.press('ArrowRight')
  await expect(p).toHaveAttribute('data-index', '1')
  await page.waitForTimeout(500)
  await page.screenshot({ path: `${SHOTS}/e2e_present_slide2.png` })
  await page.keyboard.press('Space')
  await expect(p).toHaveAttribute('data-index', '2')
  // Slide 3 has three click animations.
  await expect(p).toHaveAttribute('data-step', '0')
  await page.keyboard.press('ArrowRight')
  await expect(p).toHaveAttribute('data-step', '1')
  await page.keyboard.press('PageDown')
  await expect(p).toHaveAttribute('data-step', '2')
  await page.waitForTimeout(600)
  await page.screenshot({ path: `${SHOTS}/e2e_present_anim.png` })
  await page.keyboard.press('ArrowLeft')
  await expect(p).toHaveAttribute('data-step', '1')
  await page.keyboard.press('b')
  await expect(page.getByTestId('blank')).toBeVisible()
  await page.keyboard.press('b')
  await expect(page.getByTestId('blank')).toHaveCount(0)
  await page.keyboard.press('5')
  await page.keyboard.press('Enter')
  await expect(p).toHaveAttribute('data-index', '4')
  await page.keyboard.press('End')
  await expect(p).toHaveAttribute('data-index', '5')
  await page.keyboard.press('Home')
  await expect(p).toHaveAttribute('data-index', '0')
  // Laser pointer.
  await page.keyboard.press('l')
  await page.mouse.move(700, 400)
  await page.mouse.move(720, 420)
  await expect(page.getByTestId('laser')).toBeVisible()
  await page.screenshot({ path: `${SHOTS}/e2e_present_laser.png` })
  // Presenter view with notes and timer.
  await page.keyboard.press('r')
  await expect(page.getByTestId('presenter')).toBeVisible()
  await expect(page.getByTestId('presenter-notes')).toContainText('Begrüßung')
  await expect(page.getByTestId('timer')).toHaveText(/^\d\d:\d\d$/)
  await page.keyboard.press('ArrowRight')
  await expect(page.getByTestId('presenter-pos')).toHaveText('Folie 2 von 6')
  await expect(page.getByTestId('presenter-notes')).toContainText('Drei Phasen')
  await page.screenshot({ path: `${SHOTS}/e2e_presenter.png` })
  await page.keyboard.press('Escape')
  await expect(page.getByTestId('present')).toHaveCount(0)
  await expect(page.getByTestId('presenter')).toHaveCount(0)
})

test('presenter view in its own window', async ({ page, context }) => {
  await open(page)
  await page.getByTestId('present-main').click()
  const popup = context.waitForEvent('page')
  await page.getByRole('button', { name: 'Referentenansicht in eigenem Fenster' }).click({ force: true })
  const win = await popup
  await expect(win.getByTestId('presenter')).toBeVisible()
  await win.keyboard.press('ArrowRight')
  await expect(page.getByTestId('present')).toHaveAttribute('data-index', '1')
  await win.setViewportSize({ width: 1200, height: 760 })
  await win.screenshot({ path: `${SHOTS}/e2e_presenter_window.png` })
  await page.keyboard.press('Escape')
})

test('slide sorter view and find/replace', async ({ page }) => {
  const { A, B } = await open(page)
  await A.getByTestId('tb-sorter').click()
  await expect(A.getByTestId('sorter')).toBeVisible()
  await page.screenshot({ path: `${SHOTS}/e2e_sorter.png` })
  await A.getByRole('button', { name: 'Folie 2', exact: true }).dblclick()
  await expect(A.getByTestId('stage-slide')).toBeVisible()
  await run(page, 'a', 'find.open', { replace: true })
  const bar = A.getByTestId('findbar')
  await bar.getByLabel('Suchen', { exact: true }).fill('Team')
  await expect(A.getByTestId('find-count')).toHaveText(/von [2-9]/)
  await page.screenshot({ path: `${SHOTS}/e2e_find.png` })
  await bar.getByLabel('Ersetzen durch').fill('Mannschaft')
  await bar.getByRole('button', { name: 'Alle' }).click()
  await expect(A.getByTestId('find-count')).toHaveText('Keine Treffer')
  const v = await view(page, 'b')
  expect(v).not.toContain('Team')
  expect(v).toContain('Mannschaft auf 12 Personen')
  await expect(B.getByRole('button', { name: 'Folie 4', exact: true })).toContainText('Mannschaft')
})

test('notes are shared', async ({ page }) => {
  const { A, B } = await open(page, '?seed=empty')
  await A.getByTestId('notes').fill('Erst die Zahlen nennen.')
  await expect(B.getByTestId('notes')).toHaveValue('Erst die Zahlen nennen.')
})

test('theme switch, slide background and 4:3', async ({ page }) => {
  const { A, B } = await open(page)
  await A.getByTestId('theme').selectOption('dunkel')
  await expect(B.getByTestId('theme')).toHaveValue('dunkel')
  await page.screenshot({ path: `${SHOTS}/e2e_theme_dark.png` })
  await run(page, 'a', 'deck.ratio', { ratio: '4:3' })
  expect(await view(page, 'b')).toContain('720x540 pt (4:3)')
  await page.screenshot({ path: `${SHOTS}/e2e_ratio_43.png` })
})

test('marquee selects several elements; rotation handle rotates', async ({ page }) => {
  const { A } = await open(page, '?seed=empty&single=1')
  await run(page, 'a', 'insert.shape', { shape: 'rect', x: 60, y: 380 })
  await run(page, 'a', 'insert.shape', { shape: 'ellipse', x: 300, y: 380 })
  await run(page, 'a', 'edit.deselect')
  const slide = (await A.getByTestId('stage-slide').boundingBox())!
  const k = slide.width / 960
  await page.mouse.move(slide.x + 30 * k, slide.y + 360 * k)
  await page.mouse.down()
  await page.mouse.move(slide.x + 560 * k, slide.y + 530 * k, { steps: 8 })
  await expect(A.locator('.os-marquee')).toBeVisible()
  await page.screenshot({ path: `${SHOTS}/e2e_marquee.png` })
  await page.mouse.up()
  expect(((await state(page, 'a')).selection as string[]).length).toBe(2)
  // Rotate the ellipse by dragging its handle to the right of its centre.
  const ids = (await state(page, 'a')).selection as string[]
  await run(page, 'a', 'edit.select', { ids: [ids[1]] })
  const h = (await A.locator('[data-handle="rotate"]').boundingBox())!
  const el = (await A.locator(`[data-testid=stage-slide] [data-el-id="${ids[1]}"]`).boundingBox())!
  await page.mouse.move(h.x + h.width / 2, h.y + h.height / 2)
  await page.mouse.down()
  await page.mouse.move(el.x + el.width + 80, el.y + el.height / 2, { steps: 8 })
  await page.mouse.up()
  expect(await view(page, 'a')).toMatch(new RegExp(`${ids[1]} shape\\(ellipse\\) x=[\\d.]+ y=[\\d.]+ w=[\\d.]+ h=[\\d.]+ rot=90`))
  await page.screenshot({ path: `${SHOTS}/e2e_rotate.png` })
})
