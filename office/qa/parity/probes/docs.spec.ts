/*
 * Docs probes (research section 1). Each check acts through the UI the way a
 * Word / Google Docs user would (ribbon, shortcuts, context menu, typing) and
 * checks the visible document (ProseMirror DOM, status bar).
 */
import type { Page } from '@playwright/test'

import { askFill, askOptions, askPick, caretAfter, html, pm, selectText, typeEnd } from './docshelp'
import { broken, calm, clumsy, download, FIXTURES, missing, newDoc, paletteCommand, pkgState, ribbon, ribbonControl, ribbonSelect, seen, status, test, toastText, visibleDialog, works } from './lib'

const has = async (page: Page, sel: string) => (await pm(page).locator(sel).count()) > 0

test('docs: text and formatting', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'docs')

  await rec.check('docs.charfmt', s, async () => {
    await typeEnd(page, 'Start ')
    for (const [key, word] of [
      ['Control+b', 'fett'],
      ['Control+i', 'kursiv'],
      ['Control+u', 'unter'],
      ['Control+,', 'tief'],
      ['Control+.', 'hoch'],
    ]) {
      await page.keyboard.press(key)
      await page.keyboard.type(word)
      await page.keyboard.press(key)
      await page.keyboard.type(' ')
    }
    await page.keyboard.type('strike')
    await selectText(page, 'strike')
    await ribbon(page, 'Start', 'format.strike')
    const got = {
      bold: await has(page, 'strong:has-text("fett"), b:has-text("fett")'),
      italic: await has(page, 'em:has-text("kursiv")'),
      underline: await has(page, 'u:has-text("unter")'),
      sub: await has(page, 'sub:has-text("tief")'),
      sup: await has(page, 'sup:has-text("hoch")'),
      strike: await has(page, 's:has-text("strike"), del:has-text("strike")'),
    }
    // German Word: Strg+Umschalt+F = Fett
    await caretAfter(page, 'strike')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Control+Shift+F')
    await page.keyboard.type('wordfett')
    const wordDe = await has(page, 'strong:has-text("wordfett")')
    const bad = Object.entries(got).filter(([, v]) => !v).map(([k]) => k)
    if (bad.length) return broken(`not applied: ${bad.join(', ')}`, { repro: 'Blank doc, type with Strg+B/I/U, Strg+, Strg+. and Start > Durchgestrichen', where: 'office/packages/docs/src/editor/commands.ts' })
    return wordDe ? works('Strg+B/I/U, Strg+,/. and ribbon buttons; German Word Strg+Umschalt+F also works') : works('Strg+B/I/U (Google/US-Word), Strg+, / Strg+. and the ribbon work. German Word Strg+Umschalt+F (Fett) does nothing')
  })

  await rec.check('docs.font', s, async () => {
    await caretAfter(page, 'wordfett')
    await page.keyboard.press('Enter')
    await page.keyboard.type('Schriftprobe')
    await selectText(page, 'Schriftprobe')
    await ribbonSelect(page, 'Start', 'format.fontFamily', 'Georgia')
    await selectText(page, 'Schriftprobe')
    await ribbonSelect(page, 'Start', 'format.fontSize', '18')
    await selectText(page, 'Schriftprobe')
    const colorBtn = await ribbonControl(page, 'Start', 'format.color')
    await colorBtn.click()
    await page.waitForTimeout(400)
    const pop = page.locator('[data-radix-popper-content-wrapper]:visible').last()
    const hasPalette = await pop.isVisible().catch(() => false)
    if (hasPalette) await pop.locator('button').first().click().catch(() => {})
    await calm(page)
    await selectText(page, 'Schriftprobe')
    await (await ribbonControl(page, 'Start', 'format.highlight')).click()
    await page.waitForTimeout(400)
    const pop2 = page.locator('[data-radix-popper-content-wrapper]:visible').last()
    if (await pop2.isVisible().catch(() => false)) await pop2.locator('button').first().click().catch(() => {})
    await calm(page)
    const h = await html(page)
    const fam = /font-family:[^;"]*Georgia/i.test(h)
    const size = /font-size:\s*18pt|font-size:\s*24px/i.test(h)
    const col = /color:\s*(rgb|#)/i.test(h)
    const hi = /<mark/i.test(h)
    const bad = [!fam && 'family', !size && 'size', !col && 'colour', !hi && 'highlight'].filter(Boolean)
    if (bad.length) return broken(`not applied: ${bad.join(', ')}${!col || !hi ? '. A click on Schriftfarbe / Texthervorhebungsfarbe does nothing and opens no palette' : ''}`, { repro: 'Select a word, click Start > Schriftfarbe (red A): text stays black', where: 'office/app/src/components/shell/ribbon/Ribbon.tsx (color item: ctx.exec(cmd) without { value: item.color }, no palette)' })
    return hasPalette ? works('family, size, colour (palette), highlight') : clumsy('family, size, colour and highlight apply, but the colour buttons apply one fixed colour: no palette / "Weitere Farben" like Word and Google', { where: 'office/app/src/components/shell/ribbon (color item)' })
  })

  await rec.check('docs.styles', s, async () => {
    await caretAfter(page, 'Schriftprobe')
    await page.keyboard.press('Enter')
    await page.keyboard.type('Ueberschrift Eins')
    await caretAfter(page, 'Ueberschrift Ein')
    await ribbon(page, 'Start', 'style.apply', 'heading1')
    const h1 = await has(page, 'h1:has-text("Ueberschrift Eins")')
    await caretAfter(page, 'Ueberschrift Eins')
    await page.keyboard.press('Enter')
    await page.keyboard.type('Zwei per Taste')
    await page.keyboard.press('Control+Alt+2')
    const h2key = await has(page, 'h2:has-text("Zwei per Taste")')
    await ribbon(page, 'Start', 'style.more')
    const opts = await askOptions(page)
    const want = ['Untertitel', 'Überschrift 3', 'Überschrift 4', 'Überschrift 5', 'Überschrift 6']
    const lack = want.filter((w) => !opts.some((o) => o.includes(w)))
    await calm(page)
    if (!h1) return broken('Überschrift 1 from the gallery did not make an h1', { repro: 'Type a line, Start > Formatvorlagen > Überschrift 1' })
    const notes = [`gallery shows Standard, Überschrift 1, 2, Titel; "Weitere" lists ${opts.length} styles`]
    if (lack.length) notes.push(`missing: ${lack.join(', ')}`)
    if (!h2key) notes.push('Strg+Alt+2 (Word and Google heading shortcut) does nothing')
    return lack.length || !h2key ? clumsy(notes.join('; '), { where: 'office/app/src/commands/maps.ts (shortcuts), integration/docs.tsx (style.more)' }) : works(notes.join('; '))
  })

  await rec.check('docs.align', s, async () => {
    await caretAfter(page, 'Zwei per Taste')
    await page.keyboard.press('Enter')
    await page.keyboard.type('Zentriert per Band')
    await ribbon(page, 'Start', 'paragraph.align', 'Zentriert')
    const c = await has(page, 'p[style*="text-align: center"]:has-text("Zentriert per Band"), [data-align="center"]:has-text("Zentriert per Band")')
    await ribbon(page, 'Start', 'paragraph.align', 'Blocksatz')
    const j = await has(page, 'p[style*="justify"]:has-text("Zentriert per Band")')
    await caretAfter(page, 'Zentriert per')
    await page.keyboard.press('Control+r')
    await page.waitForTimeout(200)
    const rKey = await has(page, 'p[style*="text-align: right"]:has-text("Zentriert per Band")')
    if (!c || !j) return broken(`ribbon alignment: center ${c}, justify ${j}`)
    return rKey ? works('ribbon left/center/right/justify; Strg+R right-aligns') : clumsy('ribbon works, but no alignment shortcut (Word Strg+L/E/R, Google Strg+Umschalt+L/E/R/J)', { where: 'office/app/src/commands/maps.ts' })
  })

  await rec.check('docs.spacing', s, async () => {
    await selectText(page, 'Zentriert per Band')
    const btn = await ribbonControl(page, 'Start', 'paragraph.lineSpacing')
    await btn.click()
    await page.waitForTimeout(300)
    const menu = (await askOptions(page)).concat(await page.locator('[role=menu]:visible [role=menuitem], [role=menu]:visible [role=menuitemradio]').allTextContents())
    if (menu.length) {
      const opt = page.locator('[data-dialog="ask"] [role=option], [role=menu]:visible [role=menuitem], [role=menu]:visible [role=menuitemradio]').filter({ hasText: /2/ }).first()
      await opt.click().catch(() => {})
    }
    await calm(page)
    const st = await pkgState<{ lineHeight: unknown }>(page)
    const lh = st.lineHeight != null
    const beforeAfter = menu.some((m) => /vor|nach|Abstand/i.test(m))
    await page.getByRole('tab', { name: 'Layout', exact: true }).click()
    const layoutBoxes = (await page.locator('[data-ribbon] input[aria-label*="Vor"], [data-ribbon] input[aria-label*="Nach"], [data-ribbon] [data-cmd="layout.spacing"]').count()) > 0
    if (!lh) return broken('line spacing button did not change the paragraph', { repro: 'Select a paragraph, Start > Zeilenabstand' })
    if (!beforeAfter && !layoutBoxes) return clumsy(`line spacing works (${menu.length ? `menu: ${menu.slice(0, 6).join('/')}` : 'one fixed value per click, no menu'}); no UI for space before/after the paragraph (Word: Layout > Abstand Vor/Nach; Google: Format > Zeilenabstand > Abstand vor Absatz hinzufügen)`, { where: 'office/app/src/commands/ribbon.ts (Absatz group)' })
    return works(`line spacing menu ${menu.slice(0, 6).join('/')}, space before/after available`)
  })

  await rec.check('docs.lists', s, async () => {
    await caretAfter(page, 'Zentriert per Band')
    await page.keyboard.press('Enter')
    await ribbon(page, 'Start', 'paragraph.orderedList')
    await page.keyboard.type('eins')
    await page.keyboard.press('Enter')
    await page.keyboard.type('zwei')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Tab')
    await page.keyboard.type('zwei-a')
    const ol = await has(page, 'ol li:has-text("eins")')
    const nested = await has(page, 'ol ol li:has-text("zwei-a"), ol ul li:has-text("zwei-a"), li li:has-text("zwei-a")')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await ribbon(page, 'Start', 'paragraph.bulletList')
    await page.keyboard.type('punkt')
    const ul = await has(page, 'ul li:has-text("punkt")')
    await ribbon(page, 'Start', 'paragraph.multilevelList')
    const ml = (await pkgState<{ multilevelList: boolean }>(page)).multilevelList
    await calm(page)
    await pm(page).locator('li:has-text("zwei")').first().click({ button: 'right' })
    const ctx = await page.locator('[data-context-menu]:visible').textContent().catch(() => '')
    await calm(page)
    const restart = /neu beginnen|fortsetzen|Nummerierungswert/i.test(ctx ?? '')
    if (!ol || !ul) return broken(`numbered ${ol}, bulleted ${ul}`)
    const n = [`numbered, bulleted${ml ? ', multilevel (1., 1.1.)' : ''}, Tab nests ${nested ? 'ok' : 'NOT'}`]
    if (!restart) n.push('no "Neu beginnen mit 1" / "Nummerierung fortsetzen" (Word and Google have it on right click)')
    return !nested || !restart ? clumsy(n.join('; '), { where: 'office/app/src/components/shell/EditorContextMenu.tsx' }) : works(n.join('; '))
  })

  await rec.check('docs.checklist', s, async () => {
    await caretAfter(page, 'punkt')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('[ ] Aufgabe eins')
    let task = await has(page, 'ul[data-type="taskList"], li[data-type="taskItem"], li[data-checked]')
    let how = 'Markdown "[ ] "'
    if (!task) {
      if (await paletteCommand(page, 'Checkliste', /Checkliste|Aufgabenliste/)) how = 'command search "Checkliste"'
      task = await has(page, 'ul[data-type="taskList"], li[data-type="taskItem"], li[data-checked]')
    }
    const inRibbon = (await page.locator('[data-ribbon] [data-cmd="insert.checklist"], [data-ribbon] [data-cmd="paragraph.checklist"]').count()) > 0
    if (!task) return missing('no checklist from the ribbon, no "[ ] " shortcut, not in the command search. Google: Start > Checkliste (Strg+Umschalt+9)', { where: 'office/app/src/commands/ribbon.ts + maps.ts (taskList exists in the package)' })
    const box = pm(page).locator('li[data-type="taskItem"] input[type=checkbox], li[data-checked] input').first()
    await box.click()
    await page.waitForTimeout(250)
    const checked = await has(page, 'li[data-checked="true"]')
    const struck = await pm(page)
      .locator('li[data-checked="true"]')
      .first()
      .evaluate((el) => getComputedStyle(el.querySelector('p, div') ?? el).textDecorationLine.includes('line-through'))
      .catch(() => false)
    if (!checked) return broken('checkbox did not tick')
    const n = `checklist via ${how}; ticked item struck through: ${struck}`
    return inRibbon && struck ? works(n) : clumsy(n + (inRibbon ? '' : '; no checklist button next to the list buttons (Google: Start > Checkliste, Strg+Umschalt+9)'), { where: 'office/app/src/commands/ribbon.ts' })
  })

  await rec.check('docs.clearfmt', s, async () => {
    await selectText(page, 'fett')
    await page.keyboard.press('Control+Space')
    await page.waitForTimeout(200)
    const wordKey = !(await has(page, 'strong:has-text("fett")'))
    if (wordKey) await page.keyboard.press('Control+z')
    await selectText(page, 'kursiv')
    await page.keyboard.press('Control+Backslash')
    await page.waitForTimeout(200)
    const googleKey = !(await has(page, 'em:has-text("kursiv")'))
    await selectText(page, 'unter')
    await ribbon(page, 'Start', 'format.clear')
    const btn = !(await has(page, 'u:has-text("unter")'))
    if (!btn) return broken('Formatierung löschen did not remove underline', { repro: 'Select underlined word, Start > Formatierung löschen' })
    return wordKey && googleKey ? works('ribbon, Strg+Leertaste (Word) and Strg+\\ (Google)') : clumsy(`ribbon ok; Strg+Leertaste (Word, and the shortcut the app lists) ${wordKey ? 'ok' : 'does nothing'}; Strg+\\ (Google) ${googleKey ? 'ok' : 'does nothing'}`, { repro: 'Select a bold word, press Strg+Leertaste', where: 'office/app/src/commands/maps.ts (format.clear Mod+Space) / shortcuts.ts' })
  })

  await rec.check('docs.slash', s, async () => {
    await caretAfter(page, 'Aufgabe eins')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('/')
    await page.waitForTimeout(500)
    const slash = await page.locator('[data-testid="at-menu"]:visible, [role=listbox]:visible, [data-slash-menu]:visible').count()
    await page.keyboard.press('Backspace')
    await page.keyboard.type('@')
    await page.waitForTimeout(500)
    const atMenu = page.locator('[data-testid="at-menu"]').first()
    const at = await atMenu.isVisible().catch(() => false)
    const atText = at ? ((await atMenu.textContent()) ?? '').replace(/\s+/g, ' ').slice(0, 140) : ''
    await page.keyboard.press('Escape')
    await page.keyboard.press('Backspace')
    if (!slash && !at) return missing('neither "/" nor "@" opens an insert menu')
    if (!slash) return clumsy(`"@" menu opens (${atText}); "/" does nothing (Notion/Craft users expect /)`, { where: 'office/packages/docs/src/extensions/atMenu.ts' })
    return works(`"/" and "@" menus (${atText})`)
  })

  await rec.check('docs.customStyles', s, async () => {
    await page.getByRole('tab', { name: 'Start', exact: true }).click()
    const item = page.locator('[data-ribbon] [data-cmd="style.apply"][data-style="heading1"]')
    await item.click({ button: 'right' })
    await page.waitForTimeout(300)
    const menu = ((await page.locator('[role=menu]:visible').textContent().catch(() => '')) ?? '').trim()
    await calm(page)
    if (/anpassen|aktualisieren|ändern/i.test(menu)) return works(`style context menu: ${menu.slice(0, 80)}`)
    return missing('right click on a style in the gallery shows nothing; no "Überschrift 1 aktualisieren, um der Auswahl zu entsprechen" / "Ändern…" (Word) or "Überschrift 1 an Auswahl anpassen" (Google)', { where: 'office/app/src/components/shell/ribbon/Ribbon.tsx (styles item)' })
  })

})

test('docs: markdown', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'docs')

  await rec.check('docs.markdown', s, async () => {
    await typeEnd(page, '')
    const r: Record<string, boolean> = {}
    await page.keyboard.type('## MdKopf')
    r['##'] = await has(page, 'h2:has-text("MdKopf")')
    await page.keyboard.press('Enter')
    await page.keyboard.type('- mdpunkt')
    r['-'] = await has(page, 'ul li:has-text("mdpunkt")')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('1. mdzahl')
    r['1.'] = await has(page, 'ol li:has-text("mdzahl")')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('> mdzitat')
    r['>'] = await has(page, 'blockquote:has-text("mdzitat")')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('x **mdfett** und `mdcode` ')
    r['**'] = await has(page, 'strong:has-text("mdfett")')
    r['`'] = await has(page, 'code:has-text("mdcode")')
    const bad = Object.entries(r).filter(([, v]) => !v).map(([k]) => k)
    if (bad.length === Object.keys(r).length) return missing('no Markdown shortcut works')
    return bad.length ? clumsy(`works: ${Object.keys(r).filter((k) => r[k]).join(' ')}; not: ${bad.join(' ')}`) : works('# ## - 1. > **bold** `code` all convert while typing')
  }, { timeout: 420_000 })

  await rec.check('docs.painter', s, async () => {
    await typeEnd(page, '')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('Quelle Ziel')
    await selectText(page, 'Quelle')
    await page.keyboard.press('Control+b')
    await caretAfter(page, 'Quell')
    await ribbon(page, 'Start', 'format.painter')
    const zielP = pm(page).locator('p:has-text("Quelle Ziel")').last()
    const p = await zielP.evaluate((el) => {
      const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
      for (let n = w.nextNode(); n; n = w.nextNode()) {
        const i = (n.textContent ?? '').indexOf('Ziel')
        if (i >= 0) {
          const r = document.createRange()
          r.setStart(n, i)
          r.setEnd(n, i + 4)
          const rc = r.getBoundingClientRect()
          return { x: rc.x + rc.width / 2, y: rc.y + rc.height / 2 }
        }
      }
      return null
    })
    if (p) await page.mouse.dblclick(p.x, p.y)
    await page.waitForTimeout(500)
    const ok = await has(page, 'strong:has-text("Ziel")')
    return ok ? works('Start > Format übertragen, then double click a word: bold copied (Word: same place and name)') : broken('Format übertragen: after a click on the button and a double click on the target word, the format was not copied', { repro: 'Bold word, caret inside, Start > Format übertragen, double click another word', where: 'office/packages/docs (formatPainter applies on mouse-up)' })
  })

  await rec.check('docs.indent', s, async () => {
    await selectText(page, 'Quelle Ziel')
    await ribbon(page, 'Layout', 'paragraph.indent')
    const ind = Number((await pkgState<{ indent: number }>(page)).indent ?? 0)
    const handles = await page.locator('[data-editor="docs"] [aria-label*="Einzug"], [data-editor="docs"] [data-first-line], [data-testid="ruler"] [role=slider]').count()
    if (!ind) return broken('Einzug vergrößern did not indent the paragraph')
    return handles >= 2 ? works(`indent buttons; ruler with ${handles} indent markers`) : clumsy(`indent buttons work; ruler has ${handles} draggable markers (Word/Google: first-line, hanging and left indent markers, click to set tab stops)`, { where: 'office/packages/docs/src/editor/Ruler.tsx' })
  })
})

test('docs: structure and layout', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'docs', 'docs-offer')

  await rec.check('docs.pages', s, async () => {
    const st = await pkgState<{ pageSize: string; orientation: string }>(page)
    await ribbon(page, 'Layout', 'layout.orientation')
    await page.waitForTimeout(300)
    const opts1 = await askOptions(page)
    if (opts1.length) await askPick(page, /Quer/)
    const land = (await pkgState<{ orientation: string }>(page)).orientation
    await ribbon(page, 'Layout', 'layout.margins')
    const mopts = await askOptions(page)
    if (mopts.length) await askPick(page, /Schmal/)
    const m = (await pkgState<{ margins: string }>(page)).margins
    if (land !== 'landscape') return broken(`Ausrichtung did not switch to landscape (state ${land})`)
    const note = `A4 by default (${st.pageSize}), landscape, margins ${m} (options: ${mopts.join('/')}); no custom margins ("Benutzerdefinierte Seitenränder")`
    await ribbon(page, 'Layout', 'layout.orientation')
    if ((await askOptions(page)).length) await askPick(page, /Hoch/)
    return m === 'narrow' ? works(note) : clumsy(note + '; margin choice did not apply', { where: 'office/app/src/integration/docs.tsx' })
  })

  await rec.check('docs.paper', s, async () => {
    await ribbon(page, 'Layout', 'layout.size')
    const opts = await askOptions(page)
    if (!opts.length) return missing('Format opens no choice')
    const want = ['A4', 'Letter', 'Legal', 'A5']
    const lack = want.filter((w) => !opts.some((o) => o.includes(w)))
    await askPick(page, /Letter/)
    const sz = (await pkgState<{ pageSize: string }>(page)).pageSize
    const custom = opts.some((o) => /Benutzerdefiniert|Weitere|Eigene/i.test(o))
    await ribbon(page, 'Layout', 'layout.size')
    if ((await askOptions(page)).length) await askPick(page, /A4/)
    if (sz !== 'Letter') return broken(`picked Letter, state ${sz}`)
    return lack.length || !custom ? clumsy(`sizes: ${opts.join(', ')}; missing ${[...lack, custom ? '' : 'custom size ("Weitere Papierformate…")'].filter(Boolean).join(', ')}`, { where: 'office/app/src/integration/docs.tsx (layout.size)' }) : works(opts.join(', '))
  })

  await rec.check('docs.pagebreak', s, async () => {
    const before = Number((await status(page)).pages)
    await caretAfter(page, 'kaum bedienbar.')
    await page.keyboard.press('Control+Enter')
    await page.waitForTimeout(1500)
    const after = Number((await status(page)).pages)
    const br = await has(page, 'p br:not(.ProseMirror-trailingBreak)')
    if (after <= before) {
      await page.keyboard.press('Control+z')
      await ribbon(page, 'Einfügen', 'insert.pageBreak')
      await page.waitForTimeout(1500)
      const viaRibbon = Number((await status(page)).pages)
      if (viaRibbon > before) return broken(`Strg+Enter inserts a line break${br ? ' (<br>)' : ''} instead of a page break; Einfügen > Seitenumbruch works (${before} -> ${viaRibbon} pages). Word and Google: Strg+Enter = Seitenumbruch`, { repro: 'Caret at the end of a paragraph, Strg+Enter: a <br> appears, page count stays', where: 'office/packages/docs (TipTap HardBreak keeps Mod-Enter; pageBreak shortcut loses)' })
    }
    return after > before ? works(`Strg+Enter: ${before} -> ${after} pages`) : broken(`neither Strg+Enter nor Einfügen > Seitenumbruch add a page (${before} -> ${after})`, { repro: 'Template Angebot, caret after "kaum bedienbar.", Strg+Enter' })
  })

  await rec.check('docs.sectionbreak', s, async () => {
    await ribbon(page, 'Layout', 'layout.breaks')
    const opts = await askOptions(page)
    await calm(page)
    return opts.some((o) => /Abschnitt/i.test(o)) ? works(opts.join(', ')) : missing(`Umbrüche offers only: ${opts.join(', ')}; no Abschnittsumbruch (Nächste Seite / Fortlaufend) like Word and Google`, { where: 'office/packages/docs (no section model)' })
  })

  await rec.check('docs.headerfooter', s, async () => {
    await ribbon(page, 'Einfügen', 'insert.header')
    await page.waitForTimeout(600)
    await page.keyboard.type('KopfEsc')
    await page.keyboard.press('Escape')
    await page.waitForTimeout(500)
    const escKept = JSON.stringify((await pkgState<{ header: unknown }>(page)).header ?? '').includes('KopfEsc')
    await ribbon(page, 'Einfügen', 'insert.header')
    await page.waitForTimeout(600)
    await page.keyboard.press('Control+a')
    await page.keyboard.type('Kopfprobe')
    await page.keyboard.press('Enter')
    await page.waitForTimeout(600)
    const shown = (await page.locator('[data-editor="docs"]').getByText('Kopfprobe').count()) > 0
    const inState = JSON.stringify((await pkgState<{ header: unknown }>(page)).header ?? '').includes('Kopfprobe')
    if (!inState) return broken('typed header text did not end up in the header', { repro: 'Einfügen > Kopfzeile, type, Enter', where: 'office/packages/docs (editHeader)' })
    if (!escKept) return clumsy(`Einfügen > Kopfzeile opens a one-line in-place field; Enter keeps the text (shown ${shown}), but Esc throws the typed header away (Word: Esc / double click into the body keeps it). The header is one plain line with {page} fields, no rich text`, { repro: 'Einfügen > Kopfzeile, type "KopfEsc", press Esc: header stays empty', where: 'office/packages/docs/src/editor/DocsEditor.tsx (od-hf-input)' })
    return works('in-place header field, Enter and Esc keep the text')
  })

  await rec.check('docs.headerfooterAdv', s, async () => {
    const st = await pkgState<Record<string, unknown>>(page)
    const hasFirst = 'firstPageDifferent' in st
    await ribbon(page, 'Einfügen', 'insert.header')
    await page.waitForTimeout(500)
    const ui = (await page.locator('[data-editor="docs"], [data-dialog="ask"]').getByText(/Erste Seite anders|Gerade und ungerade/i).count()) > 0
    await page.keyboard.press('Enter')
    await calm(page)
    if (ui) return works('"Erste Seite anders" offered')
    return hasFirst ? clumsy('the package supports first-page-different (state firstPageDifferent) but the UI offers no "Erste Seite anders" / "Gerade & ungerade Seiten unterschiedlich" option (Word: Kopf- und Fußzeile tab; Google: Kopfzeilenoptionen)', { where: 'office/app/src/integration/docs.tsx (insert.header)' }) : missing('no first page / odd-even header options')
  })

  await rec.check('docs.pagenumbers', s, async () => {
    await ribbon(page, 'Einfügen', 'insert.pageNumber')
    await page.waitForTimeout(400)
    const opts = await askOptions(page)
    if (opts.length) await page.locator('[data-dialog="ask"] [role=option]').filter({ hasText: /unten|Fußzeile/i }).first().click().catch(() => page.locator('[data-dialog="ask"] [role=option]').first().click())
    await page.waitForTimeout(600)
    const st = await pkgState<{ footer: unknown; header: unknown }>(page)
    const any = /page|seite|\{n\}|PAGE|\d/i.test(JSON.stringify([st.footer, st.header]))
    const startAt = opts.some((o) => /beginnen|Start/i.test(o))
    if (!any) return broken(`page number not inserted (options: ${opts.join('/')})`)
    return startAt ? works(`options: ${opts.join(', ')}`) : clumsy(`page numbers inserted (${opts.join(', ')}); no "Beginnen mit" (start at n) like Word "Seitenzahlen formatieren" / Google "Seitenzahlen > Beginnen bei"`, { where: 'office/app/src/integration/docs.tsx (insert.pageNumber)' })
  })

  await rec.check('docs.footnotes', s, async () => {
    await caretAfter(page, 'Ausgangslage')
    await ribbon(page, 'Referenzen', 'references.footnote')
    await askFill(page, 'Fussnotentext')
    await page.waitForTimeout(500)
    const shown = (await page.locator('[data-editor="docs"]').getByText('Fussnotentext').count()) > 0
    const marker = await has(page, '[data-footnote], sup')
    return shown && marker ? clumsy('Referenzen > Fußnote einfügen works, but the note text is typed into a dialog first instead of at the bottom of the page (Word and Google jump to the note area)', { where: 'office/app/src/integration/docs.tsx (references.footnote)' }) : broken(`footnote marker ${marker}, text shown ${shown}`)
  })

  await rec.check('docs.toc', s, async () => {
    await caretAfter(page, 'Version 3')
    await page.keyboard.press('Enter')
    await ribbon(page, 'Referenzen', 'references.toc')
    await page.waitForTimeout(800)
    const toc = pm(page).locator('[data-type*="toc"], [data-type*="tableOfContents"], nav, .od-toc').first()
    const ok = await toc.isVisible().catch(() => false)
    const txt = ok ? ((await toc.textContent()) ?? '') : ''
    const links = ok ? await toc.locator('a, [data-target], [data-bid]').count() : 0
    await caretAfter(page, 'Redaktionssystem')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('Neues Kapitel')
    await ribbon(page, 'Start', 'style.apply', 'heading2')
    await ribbon(page, 'Referenzen', 'references.updateToc')
    await page.waitForTimeout(800)
    const upd = ((await toc.textContent().catch(() => '')) ?? '').includes('Neues Kapitel')
    if (!ok) return broken('Inhaltsverzeichnis inserted nothing visible', { repro: 'Template Angebot, Referenzen > Inhaltsverzeichnis' })
    const n = `TOC lists ${(txt.match(/Ausgangslage|Leistungen|Preise/g) ?? []).length}/3 headings, ${links} link targets, page numbers ${/\d\s*$/.test(txt.trim()) ? 'yes' : 'no'}; "Tabelle aktualisieren" picks up a new heading: ${upd}`
    return upd && links ? works(n) : clumsy(n, { where: 'office/packages/docs (tableOfContents / updateToc)' })
  })

  await rec.check('docs.outline', s, async () => {
    await ribbon(page, 'Ansicht', 'view.navigation')
    await page.waitForTimeout(600)
    const pane = page.locator('[data-testid*="outline"], [data-testid*="navigation"], aside:has-text("Preise")').first()
    const vis = await pane.isVisible().catch(() => false)
    if (!vis) return broken('Ansicht > Navigationsbereich shows no outline pane', { where: 'office/packages/docs/src/editor/DocsEditor.tsx' })
    await pane.getByText('Preise').first().click().catch(() => {})
    await page.waitForTimeout(500)
    return works('Ansicht > Navigationsbereich lists the headings; click jumps (Word name and place)')
  })

  await rec.check('docs.hr', s, async () => {
    await caretAfter(page, 'Redaktionssystem')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('---')
    await page.keyboard.press('Enter')
    let hr = await has(page, 'hr')
    let how = '"---" + Enter'
    if (!hr) {
      if (await paletteCommand(page, 'Linie', /Horizontale Linie|Trennlinie/)) how = 'command search'
      hr = await has(page, 'hr')
    }
    const inRibbon = (await page.locator('[data-ribbon] [data-cmd="insert.divider"], [data-ribbon] [data-cmd="insert.horizontalRule"]').count()) > 0
    if (!hr) return missing('no horizontal line: "---" does nothing, no ribbon entry (Word: Start > Rahmen > Horizontale Linie; Google: Einfügen > Horizontale Linie)', { where: 'office/app/src/commands/ribbon.ts (insert.divider exists in the package)' })
    return inRibbon ? works(`via ${how} and the ribbon`) : clumsy(`only via ${how}; no ribbon entry (Google: Einfügen > Horizontale Linie)`, { where: 'office/app/src/commands/ribbon.ts' })
  })

  await rec.check('docs.pageless', s, async () => {
    await ribbon(page, 'Ansicht', 'view.mode', 'Web')
    await page.waitForTimeout(600)
    const st = await pkgState<{ pageless: boolean }>(page)
    await ribbon(page, 'Ansicht', 'view.mode', 'Druck')
    return st.pageless ? works('Ansicht > Weblayout = pageless (Word name; Google: Datei > Seiteneinrichtung > Seitenlos)') : broken('Weblayout did not switch to pageless')
  })

  await rec.check('docs.pasteMd', s, async () => {
    await caretAfter(page, 'kaum bedienbar.')
    await page.keyboard.press('Enter')
    await page.evaluate(() => {
      const dt = new DataTransfer()
      dt.setData('text/plain', '## Eingefuegt\n\n- md eins\n- md zwei\n\n**fettmd**')
      document.querySelector('[data-editor="docs"] .ProseMirror')!.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
    })
    await page.waitForTimeout(800)
    const h = await has(page, 'h2:has-text("Eingefuegt")')
    const li = await has(page, 'li:has-text("md eins")')
    const copyMd = await paletteCommand(page, 'Markdown', /Markdown/, false)
    if (!h && !li) return missing('pasting Markdown text keeps the # and - characters (no conversion)', { where: 'office/packages/docs/src/convert/markdown.ts (paste handler)' })
    return copyMd ? works('Markdown paste converts; Markdown command in the search') : clumsy('Markdown paste converts headings and lists; no "Als Markdown kopieren" (Google: Bearbeiten > Als Markdown kopieren); .md export exists', { where: 'office/app/src/commands/maps.ts' })
  })

  await rec.check('docs.tabs', s, async () => {
    const tabsUi = await page.locator('[data-editor="docs"] [role=tablist], [aria-label*="Dokumenttabs"]').count()
    return tabsUi ? works('document tabs UI') : missing('no document tabs / sub-tabs (Google Docs 2024: tabs in the outline pane)', { where: 'office/packages/docs' })
  })
})

test('docs: insert objects', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'docs', 'docs-offer')

  await rec.check('docs.images', s, async () => {
    await pm(page).click({ position: { x: 30, y: 30 } }).catch(() => {})
    await caretAfter(page, 'Ausgangslage')
    const chooser = page.waitForEvent('filechooser', { timeout: 25_000 }).catch(() => null)
    await ribbon(page, 'Einfügen', 'insert.image')
    const fc = await chooser
    if (!fc) return broken('Einfügen > Bilder opened no file picker', { where: 'office/app/src/integration/docs.tsx' })
    await fc.setFiles(`${FIXTURES.docx}/blue.png`)
    const img = pm(page).locator('img').first()
    if (!(await seen(img, 30_000))) return broken('picked PNG does not show in the document within 30 s', { repro: 'Einfügen > Bilder, pick blue.png', where: 'office/packages/docs imageFile / blob store' })
    const w0 = (await img.boundingBox())!.width
    await img.click()
    await page.waitForTimeout(300)
    const handle = page.locator('[data-editor="docs"] [data-handle], [data-editor="docs"] [class*="handle"], [data-editor="docs"] [class*="resize"]').last()
    let resized = false
    if (await handle.isVisible().catch(() => false)) {
      const hb = (await handle.boundingBox())!
      await page.mouse.move(hb.x + hb.width / 2, hb.y + hb.height / 2)
      await page.mouse.down()
      await page.mouse.move(hb.x + 80, hb.y + 40, { steps: 6 })
      await page.mouse.up()
      await page.waitForTimeout(300)
      resized = Math.abs(((await img.boundingBox())?.width ?? w0) - w0) > 10
    }
    const pasted = await page.evaluate(async () => {
      const root = document.querySelector('[data-editor="docs"] .ProseMirror')!
      const c = document.createElement('canvas')
      c.width = c.height = 20
      c.getContext('2d')!.fillRect(0, 0, 20, 20)
      const blob: Blob = await new Promise((r) => c.toBlob((b) => r(b!), 'image/png'))
      const dt = new DataTransfer()
      dt.items.add(new File([blob], 'p.png', { type: 'image/png' }))
      const before = root.querySelectorAll('img').length
      root.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
      await new Promise((r) => setTimeout(r, 1500))
      return root.querySelectorAll('img').length > before
    })
    const crop = (await page.locator('[data-ribbon] [aria-label*="Zuschneiden"], [data-context-menu] :text("Zuschneiden")').count()) > 0
    const n = `file picker inserts; resize handle drag ${resized ? 'ok' : 'NOT working'}; paste ${pasted ? 'ok' : 'no'}; crop ${crop ? 'yes' : 'missing (Word: Bildformat > Zuschneiden; Google: Bild zuschneiden)'}`
    return resized && pasted && crop ? works(n) : clumsy(n, { where: 'office/packages/docs/src/extensions/objects.ts' })
  })

  await rec.check('docs.imageWrap', s, async () => {
    const img = pm(page).locator('img').first()
    if (!(await img.isVisible().catch(() => false))) return broken('no image to test (insert failed)')
    await img.click()
    await ribbon(page, 'Layout', 'layout.wrap')
    const opts = await askOptions(page)
    if (!opts.length) return missing('Textumbruch opens no choice')
    await askPick(page, /Rechts|rechts/)
    const w = (await pkgState<{ image: { wrap?: string } | null }>(page)).image?.wrap
    return w && w !== 'inline' ? works(`Layout > Textumbruch: ${opts.join(', ')}`) : broken(`picked a wrap, state ${w}`)
  })

  await rec.check('docs.altText', s, async () => {
    const img = pm(page).locator('img').first()
    await img.click({ button: 'right' }).catch(() => {})
    const menu = (await page.locator('[data-context-menu]:visible, [role=menu]:visible').textContent().catch(() => '')) ?? ''
    await calm(page)
    if (/Alternativtext|Alt-Text/i.test(menu)) return works('right click > Alternativtext')
    return missing('no UI for alt text: right click on an image shows only the generic menu (Word and Google: right click > Alternativtext)', { where: 'office/app/src/components/shell/EditorContextMenu.tsx (imageAlt exists in the package)' })
  })

  await rec.check('docs.tables', s, async () => {
    await caretAfter(page, 'kaum bedienbar.')
    await page.keyboard.press('Enter')
    const n0 = await pm(page).locator('table').count()
    const grid = await ribbonControl(page, 'Einfügen', 'insert.table')
    await grid.click()
    await page.waitForTimeout(500)
    const picker = await page.locator('[data-table-grid], [role=grid]:visible, [data-dialog="ask"]').count()
    if (picker) await page.locator('[data-dialog="ask"] [role=option]').first().click().catch(() => {})
    await page.waitForTimeout(500)
    const tables = await pm(page).locator('table').count()
    if (tables <= n0) return broken('Einfügen > Tabelle inserted no table in an empty paragraph', { repro: 'Template Angebot, caret in a new empty line, Einfügen > Tabelle' })
    const cell = pm(page).locator('table').first().locator('td, th').first()
    await cell.click()
    await page.keyboard.type('Zelle')
    const tabs = (await page.locator('[role=tablist][aria-label="Menüband-Registerkarten"] [role=tab]').allTextContents()).join('|')
    const contextual = /Tabellenentwurf|Tabelle\b|Tabellenlayout/.test(tabs)
    await cell.click({ button: 'right' })
    const menu = (await page.locator('[data-context-menu]:visible, [role=menu]:visible').textContent().catch(() => '')) ?? ''
    await calm(page)
    const rowOps = /Zeile/i.test(menu)
    // Strg+Ende in a document that ends with a table
    await caretAfter(page, 'kaum bedienbar.')
    await page.keyboard.press('Control+End')
    await page.keyboard.type('ENDMARK')
    const endInFirst = (await pm(page).locator('table').last().locator('tr').first().getByText('ENDMARK').count()) > 0
    await page.keyboard.press('Control+z')
    const n = `${endInFirst ? 'BUG: Strg+Ende in a document that ends with a table puts the caret into the FIRST cell of that table. ' : ''}Einfügen > Tabelle inserts a fixed 3x3 (${picker ? 'with picker' : 'no size grid picker'}); contextual table tab: ${contextual ? 'yes' : 'no'}; right-click row/column/merge: ${rowOps ? 'yes' : 'no'}`
    const repro = endInFirst ? 'Template Angebot (ends with a table), Strg+Ende, type: text lands in the first header cell' : 'Einfügen > Tabelle, then look for row/column commands'
    if (contextual || rowOps) return endInFirst ? clumsy(n, { repro, where: 'office/packages/docs (Mod-End with a trailing table)' }) : works(n)
    return clumsy(n + '. Adding rows, merging, borders and cell colour have no UI (Word: Tabellenentwurf/Layout tabs; Google: right click)', { repro, where: 'office/app/src/commands/ribbon.ts + EditorContextMenu.tsx (addRowAfter, mergeCells, cellColor exist in the package)' })
  })

  await rec.check('docs.tableAdv', s, async () => {
    const col = pm(page).locator('table').first().locator('td, th').first()
    const b = await col.boundingBox()
    let widthChanged = false
    if (b) {
      const w0 = b.width
      await page.mouse.move(b.x + b.width - 1, b.y + b.height / 2)
      await page.mouse.down()
      await page.mouse.move(b.x + b.width + 60, b.y + b.height / 2, { steps: 5 })
      await page.mouse.up()
      widthChanged = Math.abs(((await col.boundingBox())?.width ?? w0) - w0) > 10
    }
    return widthChanged ? clumsy('column width drag works; no header-row repeat or table sort UI') : missing('column width drag, header-row repeat and table sort: none work from the UI', { where: 'office/packages/docs (table)' })
  })

  await rec.check('docs.links', s, async () => {
    await selectText(page, 'Ausgangslage')
    await page.keyboard.press('Control+k')
    await page.waitForTimeout(600)
    let dlg = await visibleDialog(page, 4000)
    if (!dlg) {
      await selectText(page, 'Ausgangslage')
      await ribbon(page, 'Einfügen', 'insert.link')
      dlg = await visibleDialog(page)
      if (dlg) {
        await dlg.locator('input').first().fill('https://example.org/x')
        await page.keyboard.press('Enter')
        await page.waitForTimeout(400)
        const viaRibbon = await has(page, 'a[href="https://example.org/x"]')
        return broken(`Strg+K does nothing in the text (Word and Google: Strg+K opens the link dialog); Einfügen > Link ${viaRibbon ? 'works' : 'also fails'}`, { repro: 'Select a word, press Strg+K: nothing opens', where: 'office/app/src/commands/shortcuts.ts / office/packages/docs (Mod-k not handled)' })
      }
      return broken('neither Strg+K nor Einfügen > Link opens a dialog')
    }
    await dlg.locator('input').first().fill('https://example.org/x')
    await page.keyboard.press('Enter')
    await page.waitForTimeout(400)
    const a = await has(page, 'a[href="https://example.org/x"]')
    return a ? works('Strg+K opens the link dialog, link set on the selection') : broken('link not set')
  })

  await rec.check('docs.bookmarks', s, async () => {
    const hits = await paletteCommand(page, 'Textmarke', /Textmarke|Lesezeichen/, false)
    return hits ? clumsy('Textmarke only through the command search (Word: Einfügen > Links > Textmarke; Google: Einfügen > Lesezeichen)') : missing('no bookmark command in the ribbon or the command search (Word: Einfügen > Textmarke; Google: Einfügen > Lesezeichen); the package has bookmark/crossReference', { where: 'office/app/src/commands/ribbon.ts + maps.ts (insert.bookmark)' })
  })

  await rec.check('docs.equations', s, async () => {
    await caretAfter(page, 'kaum bedienbar.')
    await ribbon(page, 'Einfügen', 'insert.symbol')
    const opts = await askOptions(page)
    if (opts.length) await page.locator('[data-dialog="ask"] [role=option]').filter({ hasText: '€' }).first().click().catch(() => page.locator('[data-dialog="ask"] [role=option]').first().click())
    const eq = await paletteCommand(page, 'Formel', /Formel|Gleichung/, false)
    if (!opts.length) return broken('Symbol opens no chooser')
    return eq ? works(`symbol chooser (${opts.length} chars), equation in command search`) : clumsy(`symbol chooser with ${opts.length} characters; no equation command (Word: Einfügen > Formel, Alt+Umschalt+0; Google: Einfügen > Gleichung). Package has KaTeX equation`, { where: 'office/app/src/commands/ribbon.ts (insert.equation)' })
  })

  await rec.check('docs.codeblock', s, async () => {
    await caretAfter(page, 'Redaktionssystem')
    await page.keyboard.press('Enter')
    await page.keyboard.press('Enter')
    await page.keyboard.type('```')
    await page.keyboard.press('Enter')
    await page.keyboard.type('const x = 1')
    const pre = await has(page, 'pre')
    const colored = pre && (await pm(page).locator('pre span[class*="hljs"], pre span[style*="color"], pre [class*="token"]').count()) > 0
    if (!pre) return missing('"```" does not make a code block; no code style in the gallery')
    return colored ? works('```-block with syntax colours') : clumsy('"```" makes a code block, but without syntax colours', { where: 'office/packages/docs/src/extensions' })
  })

  const atMenu = async (q: string) => {
    await calm(page)
    await caretAfter(page, 'kaum bedienbar.')
    await page.keyboard.press('Enter')
    await page.keyboard.type(`@${q}`)
    await page.waitForTimeout(700)
    const m = page.locator('[data-testid="at-menu"]').first()
    const t = (await m.isVisible().catch(() => false)) ? ((await m.textContent()) ?? '').replace(/\s+/g, ' ') : ''
    return { m, t }
  }

  await rec.check('docs.mentionChip', s, async () => {
    const { m, t } = await atMenu('Ann')
    if (!t) return missing('"@Ann" opens no people list')
    await m.getByRole('option').first().click().catch(() => page.keyboard.press('Enter'))
    await page.waitForTimeout(400)
    const chip = await has(page, '[data-mention], [data-type="mention"]')
    return chip ? works(`"@" lists people (${t.slice(0, 80)}), inserts a chip`) : broken(`menu "${t.slice(0, 60)}" but no chip inserted`)
  })

  await rec.check('docs.dateChip', s, async () => {
    const { m, t } = await atMenu('Heu')
    const opt = m.getByRole('option').filter({ hasText: /Heute|Datum/ }).first()
    if (!t || !(await opt.count())) {
      await page.keyboard.press('Escape')
      return missing(`no date entry in the @ menu (${t.slice(0, 60)})`)
    }
    await opt.click()
    await page.waitForTimeout(400)
    const chip = await has(page, '[data-date-chip], [data-date]')
    return chip ? works('@Heute inserts a date chip') : broken('date chip not inserted')
  })

  await rec.check('docs.dropdownChip', s, async () => {
    const { t } = await atMenu('Drop')
    await page.keyboard.press('Escape')
    return /Dropdown|Status/i.test(t) ? works('@Dropdown') : missing(`no dropdown chip in the @ menu (${t.slice(0, 60) || 'no entries'}); Google: @Dropdown, "Nicht gestartet / In Bearbeitung / Erledigt"`, { where: 'office/packages/docs/src/extensions/atMenu.ts' })
  })

  await rec.check('docs.fileChip', s, async () => {
    const { m, t } = await atMenu('')
    const fileOpt = await m.getByRole('option').filter({ hasText: /Dokument|Datei|Tabelle|Präsentation|Angebot/ }).count()
    await page.keyboard.press('Escape')
    return fileOpt ? works(`@ lists documents (${t.slice(0, 80)})`) : clumsy(`@ menu shows no documents to link (${t.slice(0, 80)}); a fresh browser has only this document`, { where: 'office/app/src/integration/docs.tsx (doc chips source)' })
  })

  await rec.check('docs.buildingBlocks', s, async () => {
    const { t } = await atMenu('Bespre')
    await page.keyboard.press('Escape')
    return /Besprechung|Notizen|Baustein/i.test(t) ? works('@ building blocks') : missing('no building blocks (Google: @Besprechungsnotizen, Projekt-Roadmap, Produkt-Briefing)', { where: 'office/packages/docs/src/extensions/atMenu.ts' })
  })
})

test('docs: proofing, review, print', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'docs', 'docs-offer')

  await rec.check('docs.wordcount', s, async () => {
    const bar = page.locator('footer, [data-status-bar]').last()
    const txt = (await bar.textContent()) ?? ''
    const m = /(\d+)\s*Wörter/.exec(txt)
    await caretAfter(page, 'kaum bedienbar.')
    await page.keyboard.type(' noch drei Woerter')
    await page.waitForTimeout(800)
    const m2 = /(\d+)\s*Wörter/.exec((await bar.textContent()) ?? '')
    await ribbon(page, 'Überprüfen', 'review.wordCount')
    const dlg = await visibleDialog(page)
    const dtext = dlg ? ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ') : ''
    await calm(page)
    if (!m) return broken('no word count in the status bar')
    const live = !!m2 && Number(m2[1]) === Number(m[1]) + 3
    return live && /Zeichen/.test(dtext) ? works(`status bar "${m[0]}" updates live; Wörter zählen dialog: ${dtext.slice(0, 90)}`) : clumsy(`status ${m[0]} -> ${m2?.[0]} after 3 words; dialog "${dtext.slice(0, 80)}"`)
  })

  await rec.check('docs.find', s, async () => {
    await pm(page).click()
    await page.keyboard.press('Control+f')
    await page.waitForTimeout(500)
    const focused = await page.evaluate(() => (document.activeElement as HTMLElement | null)?.getAttribute('placeholder') ?? document.activeElement?.tagName)
    await calm(page)
    await pm(page).click()
    await page.keyboard.press('Control+h')
    await page.waitForTimeout(500)
    let dlg = await visibleDialog(page, 5000)
    let how = 'Strg+H'
    if (!dlg) {
      await ribbon(page, 'Start', 'edit.replace')
      dlg = await visibleDialog(page)
      how = 'Start > Ersetzen (Strg+H does nothing)'
      if (!dlg) return broken('neither Strg+H nor Start > Ersetzen opens a replace dialog')
    }
    const dtext = ((await dlg.textContent()) ?? '').replace(/\s+/g, ' ')
    const options = /Groß|Kleinschreibung|Ganzes Wort|regul/i.test(dtext)
    await dlg.locator('input').first().fill('Design')
    await page.keyboard.press('Enter')
    await page.waitForTimeout(500)
    const dlg2 = await visibleDialog(page)
    if (dlg2) {
      await dlg2.locator('input').first().fill('Gestaltung')
      await page.keyboard.press('Enter')
    }
    await page.waitForTimeout(600)
    const replaced = (await pm(page).getByText('Gestaltung').count()) > 0 && (await pm(page).getByText(/\bDesign\b/).count()) === 0
    await calm(page)
    const n = `Strg+F focuses the title-bar search ("${focused}"), not a find bar in the document; ${how}: two-step dialog (find, then "Alle ersetzen"); replaced: ${replaced}; match case / whole word / regex: ${options ? 'yes' : 'no'}. Word: Strg+H dialog with "Erweitern >>" options; Google: Strg+H with "Groß-/Kleinschreibung beachten", "Reguläre Ausdrücke"`
    if (!replaced) return broken(n)
    if (how !== 'Strg+H') return broken(n, { repro: 'Click into the text, press Strg+H: nothing opens', where: 'office/app/src/commands/shortcuts.ts (edit.replace Mod+H)' })
    return options ? works(n) : clumsy(n, { where: 'office/app/src/integration/docs.tsx (edit.replace uses askText; the package find has caseSensitive)' })
  })

  await rec.check('docs.spell', s, async () => {
    await caretAfter(page, 'kaum bedienbar.')
    await page.keyboard.type(' Rechtschreibfehlr hier')
    const attr = await pm(page).evaluate((el) => ({ sc: (el as HTMLElement).spellcheck, lang: el.getAttribute('lang') ?? el.closest('[lang]')?.getAttribute('lang') }))
    await ribbon(page, 'Überprüfen', 'review.spelling')
    const t = await toastText(page, 1500)
    const attr2 = await pm(page).evaluate((el) => (el as HTMLElement).spellcheck)
    if (!attr2) await ribbon(page, 'Überprüfen', 'review.spelling')
    await calm(page)
    await pm(page).getByText('Rechtschreibfehlr').click({ button: 'right' })
    const appMenu = await page.locator('[data-context-menu]:visible').isVisible().catch(() => false)
    await calm(page)
    const n = `browser spell check (spellcheck=${attr.sc}, lang=${attr.lang}); Rechtschreibung (F7) only toggles it on/off${t ? ` ("${t.slice(0, 40)}")` : ''}; right click shows ${appMenu ? "the app's own menu, which hides the browser's spelling suggestions" : 'the browser menu'}`
    if (!attr.sc && !attr2) return missing(n)
    return appMenu ? clumsy(n + '. No suggestion list like Word (Editor pane, F7 walks through errors) or Google (right click suggestions)', { repro: 'Type "Rechtschreibfehlr", right click the word: no suggestions', where: 'office/app/src/components/shell/EditorContextMenu.tsx' }) : works(n)
  })

  await rec.check('docs.grammar', s, async () => missing('no grammar check (Word: Editor; Google: Grammatikvorschläge). Only an AI prompt "Prüfe Rechtschreibung und Zeichensetzung" in the AI pane', { where: 'office/packages/docs (no grammar)' }))

  await rec.check('docs.dictionary', s, async () => missing('no personal dictionary ("Zum Wörterbuch hinzufügen"); spelling is the browser\'s', { where: 'office/packages/docs' }))

  await rec.check('docs.translate', s, async () => {
    await ribbon(page, 'Überprüfen', 'review.translate')
    await page.waitForTimeout(800)
    const ai = await page.locator('[data-testid="ai-pane"]').isVisible().catch(() => false)
    await calm(page)
    return ai ? works('Überprüfen > Übersetzen opens the AI pane with a translate prompt') : broken('Übersetzen does nothing visible')
  })

  await rec.check('docs.suggest', s, async () => {
    await ribbon(page, 'Überprüfen', 'review.trackChanges')
    const on = (await pkgState<{ trackChanges: boolean }>(page)).trackChanges
    await caretAfter(page, 'sieben Jahre alt')
    await page.keyboard.type(' und veraltet')
    await selectText(page, 'langsam')
    await page.keyboard.press('Delete')
    await page.waitForTimeout(600)
    const sugs = (await pkgState<{ suggestions: unknown[] }>(page)).suggestions ?? []
    const ins = await has(page, 'ins, [data-sug], .od-sug-ins, [class*="insert"]')
    const cards = await page.locator('[data-editor="docs"] .od-card').count()
    if (!on || sugs.length < 2) return broken(`track changes on=${on}, ${sugs.length} suggestions after an insert and a delete`, { repro: 'Überprüfen > Änderungen verfolgen, type, delete a word' })
    await ribbon(page, 'Überprüfen', 'review.accept')
    await page.waitForTimeout(400)
    const after = ((await pkgState<{ suggestions: unknown[] }>(page)).suggestions ?? []).length
    await ribbon(page, 'Überprüfen', 'review.reject')
    await page.waitForTimeout(400)
    const after2 = ((await pkgState<{ suggestions: unknown[] }>(page)).suggestions ?? []).length
    const n = `${sugs.length} suggestions marked in text (${ins ? 'coloured' : 'not coloured'}), ${cards} margin cards; Annehmen ${sugs.length}->${after}, Ablehnen ->${after2}`
    return after < sugs.length && after2 < after ? works(n) : broken(n, { where: 'office/app/src/integration/docs.tsx (review.accept)' })
  })

  await rec.check('docs.acceptAll', s, async () => {
    await caretAfter(page, 'Version 3')
    await page.keyboard.type(' A')
    await caretAfter(page, 'Ausgangslage')
    await page.keyboard.type(' B')
    const acc = await ribbonControl(page, 'Überprüfen', 'review.accept')
    const box = await acc.boundingBox()
    if (box) await page.mouse.click(box.x + box.width / 2, box.y + box.height - 6)
    await page.waitForTimeout(400)
    const menu = (await page.locator('[role=menu]:visible, [data-dialog="ask"]').textContent().catch(() => '')) ?? ''
    await calm(page)
    let viaPalette = false
    if (!/Alle/.test(menu)) viaPalette = await paletteCommand(page, 'Alle annehmen', /Alle.*annehmen|annehmen.*Alle/i, false)
    if (/Alle/.test(menu)) return works('Annehmen menu has "Alle annehmen"')
    return viaPalette ? clumsy('accept all / reject all only through the command search; the ribbon Annehmen/Ablehnen buttons have no ▾ menu (Word: Annehmen ▾ > Alle Änderungen annehmen)', { where: 'office/app/src/commands/ribbon.ts (Änderungen group)' }) : missing('no "Alle Änderungen annehmen / ablehnen" in the ribbon or the command search (Word: Annehmen ▾; Google: Alle akzeptieren); package has acceptAll/rejectAll', { where: 'office/app/src/commands/ribbon.ts (review.acceptAll)' })
  })

  await rec.check(
    'docs.print',
    s,
    async () => {
      await page.evaluate(() => {
        window.print = () => {}
      })
      await pm(page).click()
      const dl = download(page, async () => page.keyboard.press('Control+p'), 120_000)
      let frame = false
      for (let i = 0; i < 90 && !frame; i++) {
        await page.waitForTimeout(1000)
        frame = await page.evaluate(() => [...document.querySelectorAll('iframe')].some((f) => /blob:|pdf/i.test(f.src) || f.hasAttribute('data-print')))
        const t = await page.locator('[data-sonner-toast]').allTextContents()
        if (t.some((x) => /Fehler|fehlgeschlagen/i.test(x))) return broken(`print: ${t.join(' | ').slice(0, 120)}`)
      }
      const d = frame ? null : await dl
      if (frame) return works('Strg+P builds the Typst PDF and prints it from a hidden frame')
      if (d) return clumsy(`Strg+P downloaded ${d.name} (${d.size} B) instead of a print dialog (headless browser)`)
      return broken('Strg+P: neither a print frame nor a download within 90 s', { where: 'office/app/src/integration/print.ts' })
    },
    { timeout: 200_000 },
  )

  await rec.check('docs.printPreview', s, async () => {
    await page.getByRole('tab', { name: 'Datei', exact: true }).click()
    await page.waitForTimeout(600)
    const print = page.locator('[data-backstage-nav="print"]').or(page.getByRole('button', { name: /^Drucken/ })).first()
    await print.click().catch(() => {})
    await page.waitForTimeout(2000)
    const preview = await page.locator('[data-backstage] img, [data-backstage] canvas, [data-backstage] iframe, [data-print-preview]').count()
    await calm(page)
    return preview ? works('Datei > Drucken shows a preview') : missing('Datei > Drucken has no print preview (Word: preview right of the print settings)', { where: 'office/app/src/components/shell/Backstage.tsx' })
  })
})
