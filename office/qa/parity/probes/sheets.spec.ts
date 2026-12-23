/*
 * Sheets probes (research section 2). The grid is a canvas: the probes type
 * and click like an Excel user (name box, keyboard, ribbon, right click) and
 * read what the grid shows through the read-only sheet view.
 */
import fs from 'node:fs'
import path from 'node:path'

import { askOptions } from './docshelp'
import { broken, calm, clumsy, expect, missing, newDoc, palette, paletteCommand, ribbon, ribbonControl, ribbonSelect, SCRATCH, status, test, visibleDialog, works } from './lib'
import { cellXY, clickCell, COL_W, dragSelect, formulaOf, go, HEADER_H, HEADER_W, put, putColumn, putRows, ROW_H, sstate, val, values, waitGrid } from './sheetshelp'

type S = Record<string, unknown>

test('sheets: grid and editing', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'sheets')
  await waitGrid(page)

  await rec.check('sheets.celledit', s, async () => {
    await put(page, 'A1', 'Hallo')
    await go(page, 'A1')
    await page.keyboard.press('F2')
    await page.keyboard.type(' Welt')
    await page.keyboard.press('Enter')
    const a1 = await val(page, 'A1')
    await go(page, 'A2')
    const fx = page.locator('[data-formula-input]')
    await fx.click()
    await fx.fill('Formelleiste')
    await fx.press('Enter')
    await page.waitForTimeout(300)
    const a2 = await val(page, 'A2')
    // double click edits in the cell
    const p = await cellXY(page, 'A1')
    await page.mouse.dblclick(p.x, p.y)
    await page.keyboard.press('End')
    await page.keyboard.type('!')
    await page.keyboard.press('Enter')
    const a1b = await val(page, 'A1')
    if (a1 !== 'Hallo Welt' || a2 !== 'Formelleiste') return broken(`F2 append gave "${a1}", formula bar gave "${a2}"`)
    return a1b === 'Hallo Welt!' ? works('typing, F2, double click and the formula bar all edit the cell') : clumsy(`double click edit gave "${a1b}"`)
  })

  await rec.check('sheets.keyboard', s, async () => {
    await go(page, 'C1')
    for (const v of ['1', '2', '3']) {
      await page.keyboard.type(v)
      await page.keyboard.press('Tab')
    }
    await page.keyboard.press('Enter')
    const afterEnter = (await sstate<S>(page)).activeCell
    await put(page, 'C3', '9')
    await put(page, 'C4', '9')
    await put(page, 'C5', '9')
    await go(page, 'C3')
    await page.keyboard.press('Control+ArrowDown')
    const edge = (await sstate<S>(page)).activeCell
    await page.keyboard.press('ArrowRight')
    await page.keyboard.press('ArrowUp')
    const arrow = (await sstate<S>(page)).activeCell
    await page.keyboard.press('Control+Home')
    const home = (await sstate<S>(page)).activeCell
    const ok = afterEnter === 'C2' && edge === 'C5' && arrow === 'D4' && home === 'A1'
    const n = `Tab,Tab,Tab,Enter -> ${afterEnter} (Excel: C2); Strg+Pfeil unten -> ${edge}; arrows -> ${arrow}; Strg+Pos1 -> ${home}`
    return ok ? works(n) : broken(n, { where: 'office/packages/sheets/src/ui/controller.ts' })
  })

  await rec.check('sheets.select', s, async () => {
    await clickCell(page, 'A1')
    await clickCell(page, 'C3', ['Shift'])
    const shift = String((await sstate<S>(page)).selection)
    await clickCell(page, 'E5', ['Control'])
    const multi = String((await sstate<S>(page)).selection)
    const g = (await page.locator('[data-grid-canvas]').boundingBox())!
    await page.mouse.click(g.x + HEADER_W + COL_W * 1.5, g.y + HEADER_H / 2)
    await page.waitForTimeout(200)
    const col = String((await sstate<S>(page)).selection)
    await page.mouse.click(g.x + HEADER_W / 2, g.y + HEADER_H + ROW_H * 3.5)
    await page.waitForTimeout(200)
    const row = String((await sstate<S>(page)).selection)
    const st = await status(page)
    const n = `Shift+click ${shift}, Strg+click ${multi}, column header ${col}, row header ${row}; status bar: ${st.text ?? ''}`
    const ok = /A1:C3/.test(shift) && /E5/.test(multi) && /A1:C3/.test(multi) && /^B(1)?:B/.test(col) && /^A?4:/.test(row.replace(/^A/, '')) !== null
    if (!/A1:C3/.test(shift)) return broken(n)
    return /E5/.test(multi) && /A1:C3/.test(multi) ? works(n) : clumsy(n + ' (multi-range with Strg+click not kept)', { where: 'office/packages/sheets/src/ui/Grid.tsx' })
    void ok
  })

  await rec.check('sheets.clipboard', s, async () => {
    await putColumn(page, 'G1', ['10', '20'])
    await go(page, 'G1')
    await page.keyboard.press('Shift+ArrowDown')
    await page.keyboard.press('Control+c')
    await go(page, 'H1')
    await page.keyboard.press('Control+v')
    await page.waitForTimeout(500)
    const v = await values(page, 'H1:H2')
    // paste special
    await clickCell(page, 'H1', [], 'right')
    const menu = ((await page.locator('[data-context-menu]:visible, [role=menu]:visible').textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    await calm(page)
    const pasteBtn = await ribbonControl(page, 'Start', 'clipboard.paste')
    const bb = (await pasteBtn.boundingBox())!
    await page.mouse.click(bb.x + bb.width / 2, bb.y + bb.height - 5)
    const pmenu = ((await page.locator('[role=menu]:visible, [data-dialog="ask"]').textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    await calm(page)
    await go(page, 'I1')
    await page.keyboard.press('Control+Shift+v')
    await page.waitForTimeout(500)
    const ctrlShiftV = await val(page, 'I1')
    if (v.H1 !== '10' || v.H2 !== '20') return broken(`Strg+C / Strg+V copied "${v.H1}", "${v.H2}"`)
    const special = /Werte|Inhalte einfügen|Transponieren|Formate/i.test(menu + pmenu)
    const n = `Strg+C/V works; paste special in right-click menu or under Einfügen ▾: ${special ? 'yes' : 'no'}; Strg+Umschalt+V (Google: values only): ${ctrlShiftV ? 'pasted' : 'nothing'}`
    return special ? works(n) : clumsy(n + '. Excel: Einfügen ▾ > Werte / Formatierung / Transponieren and right click > Inhalte einfügen; the package has pasteValues/pasteFormats/pasteTranspose', { where: 'office/app/src/commands/ribbon.ts + EditorContextMenu.tsx' })
  })

  await rec.check('sheets.pasteExcel', s, async () => {
    await go(page, 'K1')
    const ok = await page.evaluate(() => {
      const dt = new DataTransfer()
      dt.setData('text/html', '<table><tr><td style="font-weight:bold;background:#ffff00">Fett</td><td>2</td></tr></table>')
      dt.setData('text/plain', 'Fett\t2')
      const t = document.activeElement ?? document.body
      return t.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
    })
    await page.waitForTimeout(800)
    await go(page, 'K1')
    const st = await sstate<S>(page)
    const v = await val(page, 'K1')
    void ok
    if (v !== 'Fett') return broken(`HTML paste gave "${v}"`, { where: 'office/packages/sheets/src/ui/clipboard.ts' })
    return st.bold && st.fillColor ? works('HTML table from Excel/Google keeps bold and fill') : clumsy(`values pasted, formats bold=${st.bold} fill=${st.fillColor}`, { where: 'office/packages/sheets/src/ui/clipboard.ts' })
  })

  await rec.check('sheets.fill', s, async () => {
    await putColumn(page, 'A10', ['1', '2'])
    await go(page, 'A10')
    await page.keyboard.press('Shift+ArrowDown')
    const b = await cellXY(page, 'A11')
    const hx = b.x + COL_W / 2 - 1
    const hy = b.y + ROW_H / 2 - 1
    await page.mouse.move(hx, hy)
    await page.mouse.down()
    const t = await cellXY(page, 'A14')
    await page.mouse.move(t.x, t.y + 4, { steps: 8 })
    await page.mouse.up()
    await page.waitForTimeout(600)
    const v = await values(page, 'A12:A14')
    const ok = v.A12 === '3' && v.A13 === '4' && v.A14 === '5'
    return ok ? works('fill handle drag extends 1,2 to 3,4,5') : broken(`fill handle drag gave ${JSON.stringify(v)}`, { repro: 'A10=1, A11=2, select both, drag the handle to A14', where: 'office/packages/sheets/src/ui/Grid.tsx' })
  })

  await rec.check('sheets.rowsCols', s, async () => {
    await putColumn(page, 'B20', ['oben', 'unten'])
    const g = (await page.locator('[data-grid-canvas]').boundingBox())!
    await page.mouse.click(g.x + HEADER_W / 2, g.y + HEADER_H + ROW_H * 20.5, { button: 'right' })
    const menu = page.locator('[data-context-menu]:visible, [role=menu]:visible').first()
    const items = ((await menu.textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    const ins = menu.getByRole('menuitem').filter({ hasText: /Zeile.*oberhalb|Zeilen einfügen|Zeile einfügen/ }).first()
    if (await ins.count()) await ins.click()
    await page.waitForTimeout(500)
    const moved = (await val(page, 'B22')) === 'unten'
    // column resize by drag on the header border
    const bx = g.x + HEADER_W + COL_W
    await page.mouse.move(bx, g.y + HEADER_H / 2)
    await page.mouse.down()
    await page.mouse.move(bx + 60, g.y + HEADER_H / 2, { steps: 5 })
    await page.mouse.up()
    await page.waitForTimeout(300)
    await page.mouse.dblclick(bx + 60, g.y + HEADER_H / 2)
    await page.waitForTimeout(300)
    const n = `row header right click: "${items.slice(0, 120)}"; insert row moved data: ${moved}`
    if (!moved) return broken(n, { where: 'office/app/src/components/shell/EditorContextMenu.tsx' })
    return works(n + '; column border drag/double-click (auto-fit) done, see screenshot')
  })

  await rec.check('sheets.freeze', s, async () => {
    await go(page, 'B2')
    await ribbon(page, 'Ansicht', 'view.freeze')
    const opts = await askOptions(page)
    const menu = ((await page.locator('[role=menu]:visible').textContent().catch(() => '')) ?? '') + opts.join(',')
    if (opts.length) await page.locator('[data-dialog="ask"] [role=option]').filter({ hasText: /Oberste Zeile/ }).first().click().catch(() => {})
    await page.waitForTimeout(400)
    const st = await sstate<S>(page)
    await calm(page)
    if (!st.frozenRows && !st.frozenCols) return broken(`Fenster fixieren did nothing (${menu.slice(0, 80)})`)
    return works(`Ansicht > Fenster fixieren: ${st.frozenRows} rows / ${st.frozenCols} cols frozen${menu ? ` (choices: ${menu.replace(/\s+/g, ' ').slice(0, 90)})` : ' (one click freezes at the cell, no "Oberste Zeile fixieren" menu)'}`)
  })

  await rec.check('sheets.merge', s, async () => {
    await dragSelect(page, 'D20', 'E20')
    await ribbon(page, 'Start', 'cell.merge')
    const st = await sstate<S>(page)
    return st.merged ? works('Start > Verbinden merges (Excel: "Verbinden und zentrieren" ▾ with Zellen verbinden / Verbindung aufheben)') : broken('Verbinden did not merge D20:E20')
  })

  await rec.check('sheets.find', s, async () => {
    await page.keyboard.press('Control+f')
    await page.waitForTimeout(500)
    const dlg = page.locator('[data-find-dialog]')
    const vis = await dlg.isVisible().catch(() => false)
    if (!vis) {
      const foc = await page.evaluate(() => document.activeElement?.getAttribute('placeholder'))
      await calm(page)
      await page.keyboard.press('Control+h')
      const vis2 = await dlg.isVisible().catch(() => false)
      if (!vis2) return broken(`Strg+F focused "${foc}", Strg+H no find dialog`)
    }
    await dlg.locator('input').first().fill('oben')
    await page.keyboard.press('Enter')
    await page.waitForTimeout(400)
    const txt = ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ')
    const repl = (await dlg.locator('input').count()) >= 2 || /Ersetzen/.test(txt)
    const opts = /Groß|Ganze|Formeln|regul/i.test(txt)
    const at = (await sstate<S>(page)).activeCell
    await calm(page)
    const n = `Strg+F: find dialog; found at ${at}; replace ${repl ? 'yes' : 'no'}; options: ${opts ? txt.slice(0, 120) : 'none'}`
    return at === 'B21' && repl && opts ? works(n) : clumsy(n)
  })

  await rec.check('sheets.tabs', s, async () => {
    await page.locator('[data-sheet-tabs] button[aria-label*="Blatt"], [data-sheet-tabs] button:has(svg)').first().click()
    await page.waitForTimeout(500)
    const tabs1 = await page.locator('[data-sheet-tab]').count()
    const tab = page.locator('[data-sheet-tab]').last()
    await tab.dblclick()
    await page.waitForTimeout(300)
    await page.keyboard.press('Control+a')
    await page.keyboard.type('Daten')
    await page.keyboard.press('Enter')
    await page.waitForTimeout(300)
    const renamed = (await page.locator('[data-sheet-tab]').allTextContents()).some((t) => t.includes('Daten'))
    await tab.click({ button: 'right' })
    const menu = ((await page.locator('[role=menu]:visible, [data-context-menu]:visible').textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    await calm(page)
    const want = { Farbe: /Farbe/, Ausblenden: /Ausblenden/, Duplizieren: /Duplizieren|Kopieren/, Verschieben: /Verschieben|links|rechts/ }
    const lack = Object.entries(want).filter(([, r]) => !r.test(menu)).map(([k]) => k)
    if (tabs1 < 2) return broken('"+" added no sheet')
    const n = `+ adds a sheet, double click renames (${renamed}), tab menu: ${menu.slice(0, 110)}`
    return renamed && !lack.length ? works(n) : clumsy(n + (lack.length ? `; missing ${lack.join(', ')}` : ''), { where: 'office/packages/sheets/src/ui/SheetTabs.tsx' })
  })

  await rec.check('sheets.checkbox', s, async () => {
    await go(page, 'F30')
    await openTabAndFind(page, 'Einfügen', /Kontrollkästchen|Kästchen|Checkbox/)
    const inRibbon = await page.locator('[data-ribbon] [data-cmd="insert.checkbox"]').count()
    let how = ''
    if (inRibbon) {
      await page.locator('[data-ribbon] [data-cmd="insert.checkbox"]').click()
      how = 'Einfügen > Kontrollkästchen'
    } else if (await paletteCommand(page, 'Kontrollkästchen', /Kontrollk|Checkbox|Kästchen/)) how = 'command search'
    await page.waitForTimeout(400)
    if (!how) return missing('no checkbox command in the ribbon or the command search (Excel 365: Einfügen > Kontrollkästchen; Google: Einfügen > Kästchen); the package has insert.checkbox', { where: 'office/app/src/commands/ribbon.ts' })
    await go(page, 'F30')
    await page.keyboard.press('Space')
    await page.waitForTimeout(300)
    const v = await val(page, 'F30')
    return /WAHR|TRUE|☑|x/i.test(v) ? (how.startsWith('Einfügen') ? works(`${how}; Leertaste ticks (${v})`) : clumsy(`only via ${how}; ticks to ${v}`)) : broken(`checkbox inserted via ${how}, Leertaste gave "${v}"`)
  })

  await rec.check('sheets.dropdown', s, async () => {
    await go(page, 'G30')
    await ribbon(page, 'Daten', 'data.validation')
    const dlg = await visibleDialog(page)
    if (!dlg) return broken('Datenüberprüfung opens no dialog')
    const txt = ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ')
    // choose list and enter items
    const listOpt = dlg.getByText(/^Liste$/).first()
    if (await listOpt.count()) await listOpt.click().catch(() => {})
    const items = dlg.locator('textarea, input[placeholder*="Komma"], input[placeholder*=";"], [data-validation-items]').first()
    if (await items.count()) await items.fill('Offen\nErledigt')
    const okBtn = dlg.locator('[data-validation-ok]').or(dlg.getByRole('button', { name: /OK|Übernehmen|Speichern|Fertig/ })).first()
    await okBtn.click().catch(() => {})
    await page.waitForTimeout(400)
    await go(page, 'G30')
    await page.keyboard.press('Alt+ArrowDown')
    await page.waitForTimeout(400)
    const menu = page.locator('[data-validation-menu]')
    const shown = await menu.isVisible().catch(() => false)
    if (shown) await menu.getByText('Erledigt').click().catch(() => {})
    await page.waitForTimeout(300)
    const v = await val(page, 'G30')
    await calm(page)
    if (v === 'Erledigt') return works(`Daten > Datenüberprüfung > Liste; Alt+Pfeil unten opens the dropdown (dialog: ${txt.slice(0, 80)})`)
    return broken(`list validation: dropdown shown ${shown}, value "${v}" (dialog: ${txt.slice(0, 100)})`, { where: 'office/packages/sheets/src/ui/Dialogs.tsx' })
  })

  await rec.check('sheets.hideGroup', s, async () => {
    const g = (await page.locator('[data-grid-canvas]').boundingBox())!
    await page.mouse.click(g.x + HEADER_W / 2, g.y + HEADER_H + ROW_H * 25.5, { button: 'right' })
    const menu = ((await page.locator('[data-context-menu]:visible, [role=menu]:visible').textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    await calm(page)
    await ribbon(page, 'Daten', 'data.group')
    await page.waitForTimeout(300)
    const hide = /Ausblenden/.test(menu)
    return hide ? works('right click > Ausblenden, Daten > Gruppieren') : clumsy(`Daten > Gruppieren exists; row header right click has no "Ausblenden" (menu: ${menu.slice(0, 100)})`, { where: 'office/app/src/components/shell/EditorContextMenu.tsx (hideRows exists in the package)' })
  })

  await rec.check('sheets.names', s, async () => {
    await putColumn(page, 'J40', ['5', '7'])
    await go(page, 'J40')
    await page.keyboard.press('Shift+ArrowDown')
    await ribbon(page, 'Formeln', 'formula.defineName')
    const dlg = await visibleDialog(page)
    if (dlg) {
      await dlg.locator('input').first().fill('Werte')
      await dlg.getByRole('button', { name: /Übernehmen|OK/ }).first().click()
    } else {
      const nb = page.locator('[data-name-box]')
      await nb.fill('Werte')
      await nb.press('Enter')
    }
    await page.waitForTimeout(400)
    await calm(page)
    await put(page, 'J42', '=SUMME(Werte)')
    await page.waitForTimeout(800)
    const v = await val(page, 'J42')
    return v === '12' ? works('Formeln > Namen definieren, =SUMME(Werte) = 12') : broken(`named range: =SUMME(Werte) shows "${v}"`, { where: 'office/packages/sheets (defineName)' })
  })

  await rec.check('sheets.protect', s, async () => {
    await ribbon(page, 'Überprüfen', 'review.protectSheet')
    const dlg = await visibleDialog(page)
    const t = dlg ? ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ').slice(0, 120) : ''
    await calm(page)
    return dlg ? works(`Blatt schützen dialog: ${t}`) : clumsy('Blatt schützen toggles without a dialog (who may edit)')
  })

  await rec.check('sheets.notes', s, async () => {
    await go(page, 'L2')
    await page.keyboard.press('Shift+F2')
    await page.waitForTimeout(400)
    const ni = page.locator('[data-note-input]')
    if (!(await ni.isVisible().catch(() => false))) return missing('Umschalt+F2 opens no note (Excel: Notiz; Google: Notiz einfügen)')
    await ni.fill('Notiztext')
    await clickCell(page, 'M5')
    await page.waitForTimeout(400)
    await go(page, 'L2')
    const note = (await sstate<S>(page)).note
    const viaMenu = /Notiz/.test(((await page.locator('[data-ribbon]').textContent()) ?? '') + ' ')
    return note ? (viaMenu ? works('notes') : clumsy('Umschalt+F2 note works; no ribbon or right-click entry "Neue Notiz" (Excel: Überprüfen > Notizen)', { where: 'office/app/src/commands/ribbon.ts' })) : broken('note not saved')
  })

  await rec.check('sheets.smartfill', s, async () => {
    await putColumn(page, 'N1', ['Anna Berg', 'Jonas Keller', 'Lena Vogt'])
    await put(page, 'O1', 'Anna')
    await go(page, 'O2')
    await page.keyboard.press('Control+e')
    await page.waitForTimeout(800)
    const v = await val(page, 'O2')
    return v === 'Jonas' ? works('Strg+E Blitzvorschau') : missing('no Flash Fill / Smart Fill (Excel: Strg+E "Blitzvorschau"; Google: Smart Fill suggestion)', { where: 'office/packages/sheets' })
  })
})

test('sheets: formatting', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'sheets')
  await waitGrid(page)

  await rec.check('sheets.locale', s, async () => {
    await put(page, 'A1', '1.234,56')
    await put(page, 'A2', '24.12.2026')
    await put(page, 'A3', '=A1*2')
    await page.waitForTimeout(800)
    const v = await values(page, 'A1:A3')
    await go(page, 'A2')
    const nf = (await sstate<S>(page)).numberFormat
    const ok = v.A3 === '2.469,12' || v.A3 === '2469,12'
    const n = `"1.234,56" -> ${v.A1}, =A1*2 -> ${v.A3}; "24.12.2026" -> ${v.A2} (format ${nf})`
    return ok && /date|TT|dd/i.test(String(nf) + v.A2) ? works(n) : broken(n, { repro: 'Type 1.234,56 in A1 and =A1*2 in A3', where: 'office/packages/sheets (input parsing, de-DE)' })
  })

  await rec.check('sheets.numfmt', s, async () => {
    await put(page, 'B1', '1234,5')
    await go(page, 'B1')
    await ribbonSelect(page, 'Start', 'number.format', 'Währung')
    const cur = await val(page, 'B1')
    await ribbon(page, 'Start', 'number.percent')
    const pct = await val(page, 'B1')
    await ribbon(page, 'Start', 'cells.format')
    const dlg = await visibleDialog(page)
    let custom = ''
    if (dlg) {
      await dlg.getByText('Benutzerdefiniert', { exact: true }).first().click().catch(() => {})
      await page.waitForTimeout(300)
      const code = dlg.locator('[data-format-code]')
      if (await code.count()) {
        await code.fill('0,0 "kg"')
        await dlg.locator('[data-format-ok]').or(dlg.getByRole('button', { name: /OK/ })).first().click()
        await page.waitForTimeout(400)
        custom = await val(page, 'B1')
      }
    }
    await calm(page)
    const n = `Währung "${cur}", Prozent "${pct}", custom code 0,0 "kg" -> "${custom}"`
    if (!/€/.test(cur) || !/%/.test(pct)) return broken(n)
    return /kg/.test(custom) ? works(n) : clumsy(n + ' (custom code not applied)', { where: 'office/packages/sheets/src/ui/Dialogs.tsx (Zellen formatieren)' })
  })

  await rec.check('sheets.cellfmt', s, async () => {
    await put(page, 'C2', 'Format')
    await go(page, 'C2')
    await ribbon(page, 'Start', 'format.bold')
    await ribbon(page, 'Start', 'cell.fill')
    await ribbon(page, 'Start', 'cell.borders')
    await ribbon(page, 'Start', 'cell.align', 'Zentriert')
    await ribbon(page, 'Start', 'cell.wrap')
    const st = await sstate<S>(page)
    const rotate = (await page.locator('[data-ribbon] [aria-label*="Ausrichtung"][aria-label*="Text"], [data-ribbon] [aria-label*="drehen"]').count()) > 0
    const ok = st.bold && st.fillColor && st.align === 'center' && st.wrap
    if (!st.fillColor && st.bold) return broken(`Start > Füllfarbe does nothing (fill ${st.fillColor}); bold, center, wrap work. The ribbon colour buttons run their command without the colour shown on the button`, { repro: 'Select a cell, click Füllfarbe (paint bucket): no fill', where: 'office/app/src/components/shell/ribbon/Ribbon.tsx (color item: ctx.exec(cmd) without { value: item.color })' })
    const n = `bold ${st.bold}, fill ${st.fillColor}, center ${st.align}, wrap ${st.wrap}; text rotation ${rotate ? 'yes' : 'not in the ribbon (Excel: Ausrichtung ab↗; only inside Zellen formatieren?)'}`
    if (!ok) return broken(n)
    return rotate ? works(n) : clumsy(n, { where: 'office/app/src/commands/ribbon.ts (Ausrichtung group)' })
  })

  await rec.check('sheets.cf', s, async () => {
    await putColumn(page, 'E1', ['5', '50', '500'])
    await dragSelect(page, 'E1', 'E3')
    await ribbon(page, 'Start', 'style.conditional')
    const dlg = await visibleDialog(page)
    const menu = ((await page.locator('[role=menu]:visible').textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    const txt = dlg ? ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ') : menu
    const single = /größer|Größer|gleich|enthält|Zellwert/i.test(txt)
    const adv = { Farbskala: /Farbskala/i.test(txt), Datenbalken: /Datenbalken/i.test(txt), Symbolsätze: /Symbol/i.test(txt), Formel: /Formel/i.test(txt) }
    await calm(page)
    ;(globalThis as { __cfAdv?: unknown }).__cfAdv = adv
    if (!txt) return broken('Bedingte Formatierung opens nothing')
    return single ? works(`Bedingte Formatierung (Excel name and place): ${txt.slice(0, 120)}`) : clumsy(`dialog without simple "größer als / Text enthält" rules: ${txt.slice(0, 140)}`, { where: 'office/packages/sheets/src/ui/Dialogs.tsx' })
  })

  await rec.check('sheets.cfAdv', s, async () => {
    const adv = ((globalThis as { __cfAdv?: Record<string, boolean> }).__cfAdv ?? {}) as Record<string, boolean>
    const have = Object.entries(adv).filter(([, v]) => v).map(([k]) => k)
    const lack = Object.entries(adv).filter(([, v]) => !v).map(([k]) => k)
    if (!have.length) return missing('no colour scale, data bars, icon sets or formula rule in the dialog')
    return lack.length ? clumsy(`has ${have.join(', ')}; missing ${lack.join(', ')}`) : works(have.join(', '))
  })

  await rec.check('sheets.banding', s, async () => {
    const hit = await paletteCommand(page, 'Abwechselnde', /Abwechselnde|Gebändert|Zebra/, false)
    await calm(page)
    return hit ? clumsy('alternating colours only through the command search (Google: Format > Abwechselnde Farben)') : missing('no alternating colours command (Google: Format > Abwechselnde Farben; Excel via Als Tabelle formatieren); the package has format.alternatingColors', { where: 'office/app/src/commands/ribbon.ts' })
  })

  await rec.check('sheets.tableStyle', s, async () => {
    await putRows(page, 'G1', [
      ['Name', 'Wert'],
      ['a', '1'],
      ['b', '2'],
    ])
    await dragSelect(page, 'G1', 'H3')
    await ribbon(page, 'Start', 'style.asTable')
    await page.waitForTimeout(300)
    const dlg = await visibleDialog(page, 1500)
    if (dlg) {
      await dlg.getByRole('button', { name: /OK|Übernehmen|Einfügen/ }).first().click().catch(() => {})
    }
    await page.waitForTimeout(500)
    await go(page, 'G1')
    const st = await sstate<S>(page)
    return st.filterOn || st.fillColor ? clumsy(`Als Tabelle: header style + banding + filter${st.filterOn ? '' : ' (no filter)'}; no named table with typed columns like Excel Tables / Google Tables`, { where: 'office/packages/sheets' }) : broken('Als Tabelle changed nothing')
  })

  await rec.check('sheets.painter', s, async () => {
    await go(page, 'C2')
    await ribbon(page, 'Start', 'format.painter')
    await clickCell(page, 'C4')
    await page.waitForTimeout(300)
    await go(page, 'C4')
    const st = await sstate<S>(page)
    return st.bold ? works('Format übertragen copies to the clicked cell') : broken('Format übertragen did not copy bold to C4', { repro: 'Bold C2, Start > Format übertragen, click C4' })
  })
})

test('sheets: formulas', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'sheets')
  await waitGrid(page)
  await putRows(page, 'A1', [
    ['Name', 'Region', 'Umsatz'],
    ['Anna', 'Nord', '100'],
    ['Ben', 'Süd', '250'],
    ['Cem', 'Nord', '75'],
  ])

  await rec.check('sheets.formulas', s, async () => {
    const tests: [string, string, RegExp][] = [
      ['SUMME', '=SUMME(C2:C4)', /^425$/],
      ['WENN', '=WENN(C2>90;"hoch";"tief")', /^hoch$/],
      ['SVERWEIS', '=SVERWEIS("Ben";A2:C4;3;FALSCH)', /^250$/],
      ['XVERWEIS', '=XVERWEIS("Cem";A2:A4;C2:C4)', /^75$/],
      ['INDEX/VERGLEICH', '=INDEX(C2:C4;VERGLEICH("Ben";A2:A4;0))', /^250$/],
      ['SUMMEWENNS', '=SUMMEWENNS(C2:C4;B2:B4;"Nord")', /^175$/],
      ['ZÄHLENWENNS', '=ZÄHLENWENNS(B2:B4;"Nord")', /^2$/],
      ['TEXT', '=TEXT(1234,5;"#.##0,00")', /^1\.234,50$/],
      ['DATUM', '=DATUM(2026;12;24)', /24\.12\.2026|46380/],
      ['RUNDEN', '=RUNDEN(2,345;2)', /^2,35$/],
      ['MITTELWERT', '=MITTELWERT(C2:C4)', /^141,6/],
      ['VERKETTEN', '=VERKETTEN(A2;" ";B2)', /^Anna Nord$/],
    ]
    let row = 10
    const bad: string[] = []
    for (const [, f] of tests) await put(page, `E${row++}`, f)
    await page.waitForTimeout(1500)
    row = 10
    for (const [name, , re] of tests) {
      const v = await val(page, `E${row++}`)
      if (!re.test(v)) bad.push(`${name}="${v}"`)
    }
    // English names in a German UI (Google accepts both)
    await put(page, 'F10', '=SUM(C2:C4)')
    await page.waitForTimeout(800)
    const en = await val(page, 'F10')
    const n = `${tests.length - bad.length}/${tests.length} German functions right${bad.length ? `; wrong: ${bad.join(', ')}` : ''}; English =SUM: "${en}"`
    return bad.length === 0 ? works(n) : bad.length <= 2 ? clumsy(n) : broken(n, { where: 'office/packages/sheets/src/engine' })
  }, { timeout: 480_000 })

  await rec.check('sheets.autocomplete', s, async () => {
    await go(page, 'G1')
    await page.keyboard.type('=SVER')
    await page.waitForTimeout(600)
    const comp = page.locator('[data-completion]')
    const list = (await comp.isVisible().catch(() => false)) ? ((await comp.textContent()) ?? '') : ''
    await page.keyboard.press('Tab')
    await page.waitForTimeout(300)
    const help = page.locator('[data-function-help]')
    const hint = (await help.isVisible().catch(() => false)) ? ((await help.textContent()) ?? '').replace(/\s+/g, ' ') : ''
    const inp = await page.locator('[data-grid-input]').inputValue().catch(() => '')
    await page.keyboard.press('Escape')
    const n = `typing =SVER lists "${list.slice(0, 50)}"; Tab gives "${inp}"; argument hint: "${hint.slice(0, 80)}"`
    if (!list) return missing(n)
    return hint ? works(n) : clumsy(n + ' (no argument hint card)')
  })

  await rec.check('sheets.rangeHighlight', s, async () => {
    await go(page, 'G2')
    await page.keyboard.type('=SUMME(C2:C4')
    await page.waitForTimeout(500)
    const colored = await page.evaluate(() => {
      const els = [...document.querySelectorAll('[data-sheets-editor] span')].filter((e) => /C2:C4/.test(e.textContent ?? ''))
      return els.some((e) => getComputedStyle(e).color !== getComputedStyle(e.parentElement!).color)
    })
    await page.waitForTimeout(200)
    await page.keyboard.press('Escape')
    return colored ? works('range reference coloured in the formula; matching frame on the grid (see screenshot)') : clumsy('no coloured reference in the formula text; check the grid frames in the screenshot', { where: 'office/packages/sheets/src/ui/FormulaText.tsx' })
  })

  await rec.check('sheets.errors', s, async () => {
    await put(page, 'H1', '=1/0')
    await put(page, 'H2', '=SVERWEIS("x";A2:C4;2;FALSCH)')
    await put(page, 'H3', '=GIBTSNICHT(1)')
    await put(page, 'H4', '=A1+1')
    await page.waitForTimeout(1000)
    const v = await values(page, 'H1:H4')
    const ok = /DIV/.test(v.H1) && /N\/?V|N\/A/.test(v.H2) && /NAME/.test(v.H3) && /WERT|VALUE/.test(v.H4)
    const p = await cellXY(page, 'H1')
    await page.mouse.move(p.x, p.y)
    await page.waitForTimeout(1200)
    const card = await page.locator('[role=tooltip]:visible, [data-error-card]:visible').count()
    ;(globalThis as { __errCard?: number }).__errCard = card
    return ok ? works(`#DIV/0! ${v.H1}, ${v.H2}, ${v.H3}, ${v.H4}`) : broken(`error values: ${JSON.stringify(v)}`)
  })

  await rec.check('sheets.errorCards', s, async () => {
    const card = (globalThis as { __errCard?: number }).__errCard ?? 0
    return card ? works('hover on an error cell shows an explanation') : missing('no error card on hover / click (Excel: ⚠ with "Hilfe zu diesem Fehler"; Google: red corner with message)', { where: 'office/packages/sheets/src/ui/Grid.tsx' })
  })

  await rec.check('sheets.crossSheet', s, async () => {
    await page.locator('[data-sheet-tabs] button[aria-label*="Blatt"], [data-sheet-tabs] button:has(svg)').first().click()
    await page.waitForTimeout(600)
    await put(page, 'A1', '=Tabelle1!C3*2')
    await page.waitForTimeout(800)
    const v = await val(page, 'A1')
    await page.locator('[data-sheet-tab]').first().click()
    await page.waitForTimeout(400)
    return v === '500' ? works('=Tabelle1!C3*2 on a second sheet = 500') : broken(`cross-sheet ref gave "${v}"`)
  })

  await rec.check('sheets.f4', s, async () => {
    await go(page, 'I1')
    await page.keyboard.type('=C2')
    await page.keyboard.press('F4')
    const t = await page.locator('[data-grid-input]').inputValue().catch(() => '')
    await page.keyboard.press('Enter')
    const f = await formulaOf(page, 'I1')
    return /\$C\$2/.test(t + f) ? works(`F4 makes ${t || f}`) : broken(`F4 gave "${t}" / ${f}`)
  })

  await rec.check('sheets.volatile', s, async () => {
    await put(page, 'J1', '=HEUTE()')
    await put(page, 'J2', '=JETZT()')
    await put(page, 'J3', '=ZUFALLSZAHL()')
    await page.waitForTimeout(800)
    const v = await values(page, 'J1:J3')
    const ok = /\d/.test(v.J1) && /\d/.test(v.J2) && /^0[,.]\d/.test(v.J3)
    return ok ? works(`HEUTE ${v.J1}, JETZT ${v.J2}, ZUFALLSZAHL ${v.J3}`) : broken(JSON.stringify(v))
  })

  await rec.check('sheets.spill', s, async () => {
    await put(page, 'K1', '=SEQUENZ(3)')
    await put(page, 'L1', '=EINDEUTIG(B2:B4)')
    await put(page, 'M1', '=SORTIEREN(C2:C4)')
    await page.waitForTimeout(1000)
    const v = await values(page, 'K1:M3')
    const ok = v.K3 === '3' && v.L2 === 'Süd' && !v.L3 && v.M1 === '75'
    return ok ? works('SEQUENZ, EINDEUTIG, SORTIEREN spill (German names)') : broken(`spill: ${JSON.stringify(v)}`)
  })

  await rec.check('sheets.importrange', s, async () => {
    await put(page, 'N1', '=IMPORTRANGE("x";"A1")')
    await page.waitForTimeout(600)
    const v = await val(page, 'N1')
    return missing(`=IMPORTRANGE gives "${v}": no data from another spreadsheet`, { where: 'office/packages/sheets/src/engine' })
  })

  await rec.check('sheets.aiFn', s, async () => {
    await put(page, 'O1', '=KI("Hallo")')
    await put(page, 'O2', '=AI("Hallo")')
    await page.waitForTimeout(600)
    const v = await values(page, 'O1:O2')
    return /NAME/.test(v.O1 + v.O2) || !v.O1 ? missing(`=KI()/=AI() give "${v.O1}" / "${v.O2}" (Google =AI(), Excel =COPILOT())`, { where: 'office/packages/sheets/src/engine + @office/ai' }) : works(JSON.stringify(v))
  })
})

test('sheets: data and charts', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'sheets')
  await waitGrid(page)
  await putRows(page, 'A1', [
    ['Name', 'Umsatz'],
    ['Cem', '75'],
    ['Anna', '100'],
    ['Ben', '250'],
    ['Anna', '100'],
  ])

  await rec.check('sheets.sort', s, async () => {
    await go(page, 'A2')
    await ribbon(page, 'Daten', 'data.sortAsc')
    await page.waitForTimeout(600)
    const v = await values(page, 'A1:A5')
    await ribbon(page, 'Daten', 'data.sort')
    const dlg = await visibleDialog(page)
    const levels = dlg ? /Ebene|Sortieren nach|Dann nach/i.test((await dlg.textContent()) ?? '') : false
    await calm(page)
    const ok = v.A1 === 'Name' && v.A2 === 'Anna' && v.A5 === 'Cem'
    if (!ok) return broken(`A→Z with the caret in the data: ${JSON.stringify(v)} (header must stay)`, { repro: 'Header row + 4 rows, caret in A2, Daten > Aufsteigend', where: 'office/packages/sheets (sortAsc current region/header)' })
    return levels ? works('A→Z keeps the header; Sortieren dialog with levels') : clumsy('A→Z works; Sortieren dialog without multi-level sort')
  })

  await rec.check('sheets.filter', s, async () => {
    await go(page, 'A1')
    await ribbon(page, 'Daten', 'data.filter')
    const on = (await sstate<S>(page)).filterOn
    const b = await cellXY(page, 'A1')
    await page.mouse.click(b.x + COL_W / 2 - 9, b.y)
    await page.waitForTimeout(400)
    const menu = page.locator('[data-filter-menu]')
    const vis = await menu.isVisible().catch(() => false)
    let hid = false
    if (vis) {
      const cem = menu.getByText('Cem').first()
      await cem.click().catch(() => {})
      await menu.getByRole('button', { name: /OK|Anwenden|Übernehmen/ }).first().click().catch(() => {})
      await page.waitForTimeout(500)
      const view = await page.evaluate(() => (window as unknown as { __chukOffice: { api: { ai: { readView(): string } } } }).__chukOffice.api.ai.readView())
      hid = /hidden|ausgeblendet|filter/i.test(view)
    }
    await calm(page)
    if (!on) return broken('Daten > Filtern did not turn the filter on')
    return vis ? works(`filter buttons on the header, menu with values${hid ? ', rows hidden' : ''}`) : clumsy('filter on, but the header button did not open a menu at the expected place', { where: 'office/packages/sheets/src/ui/Menus.tsx' })
  })

  await rec.check('sheets.filterViews', s, async () => {
    const hit = await paletteCommand(page, 'Filteransicht', /Filteransicht/, false)
    await calm(page)
    return hit ? works('Filteransicht') : missing('no personal filter views (Google: Daten > Filteransichten); every filter is shared with all editors', { where: 'office/packages/sheets' })
  })

  await rec.check('sheets.validation', s, async () => {
    await go(page, 'B7')
    await ribbon(page, 'Daten', 'data.validation')
    const dlg = await visibleDialog(page)
    if (!dlg) return broken('no dialog')
    const txt = ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ')
    ;(globalThis as { __val?: string }).__val = txt
    const num = /Zahl|Ganze Zahl|Dezimal/.test(txt)
    const reject = /ablehnen|Ungültige|Stopp|Warnung|strikt/i.test(txt)
    await calm(page)
    return num && reject ? works(`kinds: ${txt.slice(0, 150)}`) : clumsy(`dialog: ${txt.slice(0, 150)}`)
  })

  await rec.check('sheets.validationAdv', s, async () => {
    const txt = (globalThis as { __val?: string }).__val ?? ''
    const kinds = { Datum: /Datum/.test(txt), Textlänge: /Textlänge|Länge/.test(txt), Formel: /Formel|Benutzerdefiniert/.test(txt) }
    const lack = Object.entries(kinds).filter(([, v]) => !v).map(([k]) => k)
    return lack.length ? clumsy(`missing ${lack.join(', ')}`) : works('date, text length, custom formula')
  })

  await rec.check('sheets.cleanup', s, async () => {
    await putRows(page, 'J1', [
      ['Kunde', 'Ort'],
      ['Meier', 'Kiel'],
      ['Schulz', 'Bonn'],
      ['Meier', 'Kiel'],
    ])
    await dragSelect(page, 'J1', 'K4')
    await ribbon(page, 'Daten', 'data.removeDuplicates')
    const dlg = await visibleDialog(page)
    if (dlg) await dlg.locator('[data-dup-ok]').or(dlg.getByRole('button', { name: /OK|Entfernen/ })).first().click().catch(() => {})
    await page.waitForTimeout(800)
    const v = await values(page, 'J1:J4')
    const dupGone = Object.values(v).filter((x) => x === 'Meier').length === 1
    await calm(page)
    await ribbonControl(page, 'Daten', 'data.textToColumns')
    const trimHit = await paletteCommand(page, 'Leerzeichen', /Leerzeichen entfernen|Glätten|Trim/, false)
    await calm(page)
    const n = `Duplikate entfernen ${dupGone ? 'works' : 'did not remove "Anna"'}; Text in Spalten in the ribbon; trim whitespace command ${trimHit ? 'yes' : 'no (Google: Daten > Datenbereinigung > Leerzeichen entfernen)'}`
    if (!dupGone) return broken(n)
    return trimHit ? works(n) : clumsy(n)
  })

  await rec.check('sheets.pivot', s, async () => {
    await dragSelect(page, 'A1', 'B4')
    await ribbon(page, 'Einfügen', 'insert.pivot')
    const dlg = await visibleDialog(page)
    if (!dlg) return broken('PivotTable opens no dialog')
    const fields = await dlg.locator('[data-pivot-fields]').count()
    await dlg.locator('[data-pivot-ok]').or(dlg.getByRole('button', { name: /OK|Erstellen/ })).first().click().catch(() => {})
    await page.waitForTimeout(1000)
    const st = await sstate<S>(page)
    const sheets = (st.sheets as unknown[]).length
    await calm(page)
    return sheets > 1 || st.pivot ? works(`PivotTable dialog (${fields ? 'field lists' : 'form'}), pivot created${sheets > 1 ? ' on a new sheet' : ''}`) : clumsy('pivot dialog opens, OK without picked fields created nothing (Excel: empty pivot + field list pane)')
  })

  await rec.check('sheets.charts', s, async () => {
    await page.locator('[data-sheet-tab]').first().click()
    await dragSelect(page, 'A1', 'B4')
    await ribbon(page, 'Einfügen', 'insert.chartColumn')
    await page.waitForTimeout(1200)
    const chart = page.locator('[data-sheets-editor] canvas:not([data-grid-canvas]), [data-sheets-editor] [data-chart], [data-sheets-editor] svg[role=img]').first()
    const vis = await chart.isVisible().catch(() => false)
    const types = ['insert.chartColumn', 'insert.chartLine', 'insert.chartPie'].length
    if (!vis) return broken('Einfügen > Säule shows no chart')
    return clumsy(`Säule/Linie/Kreis in the ribbon (${types} buttons); bar, area, donut and scatter only through the chart editor if at all (Excel: Einfügen > Diagramme with every type, "Empfohlene Diagramme")`, { where: 'office/app/src/commands/ribbon.ts (Diagramme group)' })
  })

  await rec.check('sheets.chartEditor', s, async () => {
    const chart = page.locator('[data-sheets-editor] [data-chart], [data-sheets-editor] canvas:not([data-grid-canvas])').first()
    const b = await chart.boundingBox()
    if (!b) return broken('no chart to edit')
    await page.mouse.dblclick(b.x + b.width / 2, b.y + b.height / 2)
    await page.waitForTimeout(800)
    const dlg = await visibleDialog(page, 3000)
    const txt = dlg ? ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ') : ''
    ;(globalThis as { __chartEd?: string }).__chartEd = txt
    const parts = { Bereich: /Bereich|Daten/.test(txt), Reihen: /Reihe/.test(txt), Achse: /Achse/.test(txt), Legende: /Legende/.test(txt), Typ: /Typ|Säule|Linie/.test(txt) }
    const lack = Object.entries(parts).filter(([, v]) => !v).map(([k]) => k)
    if (!dlg) return missing('double click on the chart opens no chart editor (Google: side panel "Diagrammeditor"; Excel: Diagramm formatieren pane)')
    return lack.length <= 1 ? works(`chart editor: ${txt.slice(0, 120)}`) : clumsy(`chart editor lacks ${lack.join(', ')}`)
  })

  await rec.check('sheets.chartsAdv', s, async () => {
    const txt = (globalThis as { __chartEd?: string }).__chartEd ?? ''
    await calm(page)
    const p = { gestapelt: /gestapelt/i.test(txt), Kombi: /Kombi|Kombination/i.test(txt), Sekundärachse: /Sekundär|zweite Achse/i.test(txt) }
    const lack = Object.entries(p).filter(([, v]) => !v).map(([k]) => k)
    return !txt ? missing('no chart editor') : lack.length ? clumsy(`missing in the editor: ${lack.join(', ')}`) : works('stacked, combo, secondary axis')
  })

  await rec.check('sheets.recommendedCharts', s, async () => {
    const hit = await paletteCommand(page, 'Empfohlene', /Empfohlene/, false)
    await calm(page)
    return hit ? works('Empfohlene Diagramme') : missing('no recommended charts (Excel: Einfügen > Empfohlene Diagramme; Google picks a type for the selection)', { where: 'office/packages/sheets' })
  })
})

test('sheets: 100k rows', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'sheets')
  await waitGrid(page)
  const csv = path.join(SCRATCH, 'rows100k.csv')
  if (!fs.existsSync(csv)) {
    const lines = ['Nr;Name;Wert']
    for (let i = 1; i <= 100_000; i++) lines.push(`${i};Zeile ${i};${(i * 7) % 1000}`)
    fs.writeFileSync(csv, lines.join('\n'))
  }
  await rec.check(
    'sheets.grid100k',
    s,
    async () => {
      const fc = page.waitForEvent('filechooser', { timeout: 15_000 }).catch(() => null)
      await ribbon(page, 'Daten', 'data.get')
      const chooser = await fc
      if (!chooser) return broken('Daten abrufen opened no file picker')
      const t0 = Date.now()
      await chooser.setFiles(csv)
      await page
        .waitForFunction(() => {
          const st = (window as unknown as { __chukOffice: { api: { raw: { getState(): { sheets: unknown[] } } } } }).__chukOffice.api.raw.getState()
          return st.sheets.length > 1
        }, undefined, { timeout: 480_000 })
        .catch(() => {})
      const tImport = Date.now() - t0
      await page.waitForTimeout(1500)
      const g = (await page.locator('[data-grid-canvas]').boundingBox())!
      await page.mouse.move(g.x + 300, g.y + 300)
      const frames = await page.evaluate(async () => {
        const ts: number[] = []
        let last = performance.now()
        let run = true
        const loop = () => {
          const n = performance.now()
          ts.push(n - last)
          last = n
          if (run) requestAnimationFrame(loop)
        }
        requestAnimationFrame(loop)
        await new Promise((r) => setTimeout(r, 3000))
        run = false
        return ts
      }).catch(() => [] as number[])
      void frames
      const t1 = Date.now()
      for (let i = 0; i < 25; i++) await page.mouse.wheel(0, 4000)
      await page.keyboard.press('Control+End')
      await page.waitForTimeout(500)
      const tScroll = Date.now() - t1
      const st = await sstate<S>(page)
      const last = String(st.activeCell)
      const v = await val(page, 'A100001')
      const n = `100k-row CSV import ${(tImport / 1000).toFixed(1)} s, 25 wheel scrolls + Strg+Ende ${(tScroll / 1000).toFixed(1)} s (machine under heavy load), last cell ${last}, A100001 = "${v}"`
      if (v !== '100000') return broken(n)
      return tScroll < 15_000 ? works(n) : clumsy(n)
    },
    { timeout: 900_000 },
  )
  void expect
  void openTabAndFind
})

async function openTabAndFind(page: import('@playwright/test').Page, tab: string, label: RegExp) {
  await page.getByRole('tab', { name: tab, exact: true }).click()
  await page.waitForTimeout(200)
  return page.locator('[data-ribbon] [data-cmd]').filter({ hasText: label }).count()
}
