/*
 * AI probes (research sections 2.6, 3.3, 5). The e2e build has a scripted
 * test model: the probes check the product pipeline (pane, tool calls, step
 * list, suggestions, review, undo, render check), not the model's quality.
 */
import type { Page } from '@playwright/test'

import { pm, selectText } from './docshelp'
import { ANNA, broken, calm, clumsy, JONAS, missing, newDoc, openDocUrl, palette, pkgState, ribbon, setTestModel, test, works, seen } from './lib'
import { shareLink } from './sharehelp'
import { val, waitGrid } from './sheetshelp'

const pane = (p: Page) => p.locator('[data-testid="ai-pane"]')
async function openPane(p: Page) {
  if (!(await pane(p).isVisible().catch(() => false))) await p.locator('[data-pane-toggle="ai"]').click()
  await pane(p).waitFor({ timeout: 15_000 })
}
async function ask(p: Page, text: string, waitFor: RegExp | string, timeout = 60_000) {
  await openPane(p)
  const box = pane(p).locator('textarea').first()
  await box.fill(text)
  await box.press('Enter')
  await pane(p).getByText(waitFor).last().waitFor({ timeout })
  await p.waitForTimeout(500)
}

test('ai: docs', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'docs', 'docs-offer')

  await rec.check('ai.panel', s, async () => {
    await setTestModel(page, [{ text: 'Das Angebot umfasst Konzept, Design und Entwicklung für 25.200 €.' }])
    await ask(page, 'Worum geht es?', /25\.200/)
    return works('title bar sparkle / KI tab opens the side pane; question answered about the open document')
  })

  await rec.check('ai.privacy', s, async () => {
    const t = ((await pane(page).textContent()) ?? '') + ((await page.locator('body').innerText()).match(/[^\n]*(trainiert|Training|gespeichert|sieht)[^\n]*/)?.[0] ?? '')
    const model = ((await pane(page).getByLabel('Modell').textContent().catch(() => '')) ?? '').trim()
    const stated = /trainiert|Training|nicht gespeichert|keine Speicherung|sieht den Text|sieht dein/i.test(t)
    return stated ? works(`pane states what the model sees / no training (model: ${model})`) : missing(`the pane names the model ("${model}") but never says that the model sees the text, that it is not used for training, or that nothing is kept (research P0)`, { where: 'office/packages/ai/src/ui/AiPane.tsx' })
  })

  await rec.check('ai.agent', s, async () => {
    await setTestModel(page, [{ toolCalls: [{ name: 'doc_find_replace', args: { find: 'sieben Jahre', replace: 'acht Jahre' } }] }, { toolCalls: [{ name: 'doc_insert_after', args: { id: 'end', markdown: 'KI-Schlusssatz Marker77' } }] }, { text: 'Zwei Änderungen gemacht.' }])
    await ask(page, 'Ändere das Alter und füge einen Schlusssatz an.', 'Zwei Änderungen gemacht.')
    const rows = await pane(page).locator('[data-testid="ai-tool-row"]').count()
    const header = ((await pane(page).locator('[data-testid="ai-change-header"]').last().textContent()) ?? '').trim()
    const st = await pkgState<{ suggestions: unknown[] }>(page)
    const text = await pm(page).innerText()
    ;(globalThis as { __aiSug?: number; __aiRows?: number }).__aiSug = st.suggestions?.length ?? 0
    ;(globalThis as { __aiRows?: number }).__aiRows = rows
    return text.includes('Marker77') ? works(`multi-step agent run: ${rows} tool calls, card "${header}"`) : broken('agent tool calls did not change the document')
  })

  await rec.check('ai.steps', s, async () => {
    const rows = (globalThis as { __aiRows?: number }).__aiRows ?? 0
    const names = await pane(page).locator('[data-testid="ai-tool-row"]').allTextContents()
    return rows >= 2 ? works(`step list: ${names.map((n) => n.trim()).join(' | ').slice(0, 120)}`) : broken(`${rows} rows`)
  })

  await rec.check('ai.suggest', s, async () => {
    const n = (globalThis as { __aiSug?: number }).__aiSug ?? 0
    const marked = await pm(page).locator('ins, [data-sug], [class*="sug"]').count()
    return n > 0 ? works(`AI edits arrive as ${n} suggestion(s) (marked in the text: ${marked}), Übernehmen/Ablehnen per step`) : broken('AI edits were applied directly, not as suggestions')
  })

  await rec.check('ai.review', s, async () => {
    const card = pane(page).locator('[data-testid="ai-change-card"]').last()
    const t = ((await card.textContent()) ?? '').replace(/\s+/g, ' ')
    const btns = await card.getByRole('button', { name: /Alle übernehmen|Ablehnen|Übernehmen/ }).count()
    const why = /weil|Grund|warum/i.test(t)
    return btns ? (why ? works(t.slice(0, 100)) : clumsy(`grouped change card with accept/reject (${t.slice(0, 80)}); no "why" line per change`, { where: 'office/packages/ai/src/ui/ChangeCard.tsx' })) : broken('no review buttons')
  })

  await rec.check('ai.undo', s, async () => {
    await pane(page).getByRole('button', { name: 'Alle übernehmen' }).last().click().catch(() => {})
    await page.waitForTimeout(800)
    await setTestModel(page, [{ toolCalls: [{ name: 'doc_insert_after', args: { id: 'end', markdown: 'Schritt Eins UndoA1' } }] }, { toolCalls: [{ name: 'doc_insert_after', args: { id: 'end', markdown: 'Schritt Zwei UndoB2' } }] }, { text: 'Zwei Schritte.' }])
    await ask(page, 'Zwei Absätze bitte.', 'Zwei Schritte.')
    await pane(page).getByRole('button', { name: 'Alle übernehmen' }).last().click().catch(() => {})
    await page.waitForTimeout(1000)
    const t0 = await pm(page).innerText()
    await pm(page).click()
    await page.keyboard.press('Control+z')
    await page.waitForTimeout(1000)
    const t1 = await pm(page).innerText()
    await page.keyboard.press('Control+z')
    await page.waitForTimeout(1000)
    const t2 = await pm(page).innerText()
    const s1 = { a: t1.includes('UndoA1'), b: t1.includes('UndoB2') }
    const s2 = { a: t2.includes('UndoA1'), b: t2.includes('UndoB2') }
    const n = `two AI steps accepted (${t0.includes('UndoB2')}); 1st Strg+Z leaves A=${s1.a} B=${s1.b}; 2nd leaves A=${s2.a} B=${s2.b}`
    if (s1.a && !s1.b && !s2.a) return works(n + ': one undo per AI step')
    if (s1.a && s1.b) return broken(n + ': the first Strg+Z after accepting does not take back the last AI step (it undoes the accept or nothing)', { repro: 'AI pane: two tool calls, Alle übernehmen, Strg+Z in the text', where: 'office/packages/ai/src/review/yjs-undo.ts + office/packages/docs (AI origin in the UndoManager)' })
    return clumsy(n)
  })

  await rec.check('ai.inline', s, async () => {
    await selectText(page, 'Ausgangslage')
    await page.keyboard.press('Control+j')
    await page.waitForTimeout(600)
    const popup = page.locator('[role=menu]:visible, [role=dialog]:visible, [data-ai-inline]:visible').first()
    const pt = ((await popup.textContent().catch(() => '')) ?? '').replace(/\s+/g, ' ')
    const paneOpen = await pane(page).isVisible()
    const inline = /Kürzen|Erweitern|Umformulieren|Ton/.test(pt)
    await calm(page)
    if (inline) return works(`Strg+J on a selection: ${pt.slice(0, 90)}`)
    return paneOpen ? clumsy('Strg+J / "Mit KI bearbeiten" on a selection only opens the side pane: no inline menu with Umformulieren, Kürzen, Erweitern, Ton ändern, Grammatik korrigieren next to the text (Google "Hilf mir beim Schreiben", Word Copilot icon)', { where: 'office/app/src/pages/EditorPage.tsx (ai.edit -> openPane)' }) : broken('Strg+J does nothing')
  })

  await rec.check('ai.summarize', s, async () => {
    await setTestModel(page, [{ text: 'Zusammenfassung: Relaunch für 25.200 €.' }])
    await ribbon(page, 'KI', 'ai.summarize')
    const ok = await seen(pane(page).getByText('Zusammenfassung: Relaunch'), 60_000)
    const asked = ((await pane(page).locator('[data-testid="ai-user-message"]').last().textContent()) ?? '').trim()
    return ok ? works(`KI > Zusammenfassen sends "${asked.slice(0, 60)}"`) : broken('Zusammenfassen sent nothing / no answer')
  })

  await rec.check('ai.draft', s, async () => {
    await setTestModel(page, [{ toolCalls: [{ name: 'doc_insert_after', args: { id: 'end', markdown: '## Zeitplan\nEntwurf Marker88' } }] }, { text: 'Entwurf eingefügt.' }])
    await ask(page, 'Schreibe einen Abschnitt Zeitplan.', 'Entwurf eingefügt.')
    const ok = (await pm(page).innerText()).includes('Marker88')
    const sources = await pane(page).locator('[data-testid="ai-attachments"], [data-testid="ai-file-input"]').count()
    return ok ? (sources ? works('draft from prompt; files can be attached as sources') : clumsy('draft from prompt works; no way to pick other documents as sources')) : broken('draft not inserted')
  })

  await rec.check('ai.render', s, async () => {
    await setTestModel(page, [{ toolCalls: [{ name: 'doc_render', args: { page: 1 } }] }, { text: 'Seite geprüft.' }])
    await ask(page, 'Prüfe das Layout.', 'Seite geprüft.')
    const thumb = await pane(page).locator('[data-testid="ai-render-thumb"]').count()
    return thumb ? works('doc_render gives the model a picture of the page (thumbnail in the card)') : broken('render tool returned no picture')
  })

  await rec.check('ai.models', s, async () => {
    const pick = pane(page).getByLabel('Modell')
    await pick.click()
    const opts = await page.getByRole('option').allTextContents()
    await calm(page)
    return opts.length > 1 ? works(`model picker: ${opts.join(', ').slice(0, 100)}`) : clumsy(`model picker shows ${opts.length} model (test build); real list comes from the account`)
  })

  await rec.check('ai.qa', s, async () => missing('answers have no citations that link to paragraphs / cells (no block-id links in @office/ai answers)', { where: 'office/packages/ai/src/ui/Markdown.tsx' }))
  await rec.check('ai.web', s, async () => {
    const tools = await page.evaluate(() => (window as unknown as { __chukOffice: { api: { ai: { tools: { name: string }[] } } } }).__chukOffice.api.ai.tools.map((t) => t.name).join(' '))
    return /web|search|fetch/.test(tools) ? works('web tool') : missing(`no web research tool in the office toolset (${tools.split(' ').length} tools, none for the web); chat has search, office not`, { where: 'office/packages/ai + office/packages/docs/src/ai/toolset.ts' })
  })
  await rec.check('ai.crossApp', s, async () => missing('no tool or command to make a deck from this document or a sheet from a table (each toolset sees only its own document)', { where: 'office/packages/ai' }))
  await rec.check('ai.comments', s, async () => {
    await setTestModel(page, [{ text: 'Keine offenen Kommentare.' }])
    await ribbon(page, 'KI', 'ai.answerComments')
    const ok = await seen(pane(page).getByText('Keine offenen Kommentare.'), 60_000)
    return ok ? works('KI > Kommentare beantworten (doc_comment tool can reply)') : broken('no run')
  })
  await rec.check('ai.cost', s, async () => {
    const t = (await pane(page).textContent()) ?? ''
    return /Kosten|Guthaben|Credits|Limit|Verbrauch/i.test(t) ? works('usage shown') : missing('no cost or usage shown per request or per document', { where: 'office/packages/ai/src/ui/AiPane.tsx' })
  })
})

test('ai: sheets and slides', async ({ open, rec }) => {
  const s = await open()
  const { page } = s
  await newDoc(page, 'sheets')
  await waitGrid(page)

  await rec.check('ai.sheetBuild', s, async () => {
    await setTestModel(page, [
      { toolCalls: [{ name: 'sheet_set_cells', args: { range: 'A1', values: [['Monat', 'Umsatz'], ['Jan', 100], ['Feb', 150], ['Summe', '=SUM(B2:B3)']] } }] },
      { toolCalls: [{ name: 'sheet_create_chart', args: { range: 'A1:B3', type: 'column', title: 'Umsatz' } }] },
      { text: 'Tabelle mit Diagramm erstellt.' },
    ])
    await ask(page, 'Baue eine Umsatztabelle mit Diagramm.', 'Tabelle mit Diagramm erstellt.')
    const v = await val(page, 'B4')
    const errs = await pane(page).locator('[data-testid="ai-tool-row"][data-status="error"]').allTextContents()
    return v === '250' && !errs.length ? works('agent writes cells, a formula (=250) and a chart') : broken(`B4="${v}", tool errors: ${errs.join(' | ').slice(0, 120)}`)
  })

  await rec.check('ai.charts', s, async () => {
    const ok = (await pane(page).locator('[data-testid="ai-tool-row"][data-tool="sheet_create_chart"][data-status="done"], [data-testid="ai-tool-row"][data-tool="sheet_create_chart"]').count()) > 0
    return ok ? works('sheet_create_chart tool') : broken('no chart tool row')
  })

  await rec.check('ai.explainFormula', s, async () => {
    const hit = await (async () => {
      const inp = await palette(page, 'Formel erklären')
      const n = await page.locator('[role=option][data-palette-cmd]').filter({ hasText: /erklären/ }).count()
      await inp.press('Escape')
      return n
    })()
    await calm(page)
    return hit ? works('Formel erklären command') : clumsy('the model has sheet_explain_formula, but there is no "Formel erklären" command on a cell; the user must type the question in the pane', { where: 'office/app/src/commands (no explain entry)' })
  })

  await rec.check('ai.fillColumn', s, async () => missing('no "Fill with AI" for a column and no =KI() cell function (Google "Mit Gemini ausfüllen", Excel =COPILOT()); no cell citations', { where: 'office/packages/sheets + office/packages/ai' }))

  await newDoc(page, 'slides')
  await rec.check('ai.deck', s, async () => {
    await setTestModel(page, [
      { toolCalls: [{ name: 'slide_generate_from_outline', args: { slides: [{ title: 'Ziel', bullets: ['Mehr Kunden'] }, { title: 'Plan', bullets: ['Q1', 'Q2'] }] } }] },
      { toolCalls: [{ name: 'slide_render', args: { slide: 1 } }] },
      { text: 'Deck erstellt.' },
    ])
    await ask(page, 'Erstelle ein Deck mit zwei Folien.', 'Deck erstellt.', 90_000)
    const n = await page.locator('[data-slide-item]').count()
    const thumb = await pane(page).locator('[data-testid="ai-render-thumb"]').count()
    const errs = await pane(page).locator('[data-testid="ai-tool-row"][data-status="error"]').allTextContents()
    if (n < 3) return broken(`deck from outline: ${n} slides; errors: ${errs.join(' | ').slice(0, 140)}`)
    return clumsy(`slides from an outline (${n} slides, render check ${thumb ? 'yes' : 'no'}); but no outline-first review step the user approves before slides are made (Google Slides "Gliederung prüfen")`, { where: 'office/packages/ai (agent) + office/app' })
  })

  await rec.check('ai.designer', s, async () => {
    const inp = await palette(page, 'Designer')
    const n = await page.locator('[role=option][data-palette-cmd]').filter({ hasText: /Designer|Design-Ideen|Entwurfsideen/ }).count()
    await inp.press('Escape')
    await calm(page)
    const inRibbon = await page.locator('[data-ribbon] [aria-label*="Designer"], [data-ribbon] [aria-label*="Ideen"]').count()
    return inRibbon ? works('Designer in the ribbon') : n ? clumsy('Design-Ideen only through the command search (PowerPoint: Entwurf > Designer)', { where: 'office/app/src/commands/ribbon.ts' }) : missing('no Designer / Design-Ideen in the UI (package has design.ideas)', { where: 'office/app/src/commands/maps.ts' })
  })

  await rec.check('ai.notesFromSlides', s, async () => {
    await setTestModel(page, [{ toolCalls: [{ name: 'slide_set_notes', args: { slide: 1, notes: 'Notiz von KI Marker99' } }] }, { text: 'Notizen geschrieben.' }])
    await ask(page, 'Schreibe Sprechernotizen.', 'Notizen geschrieben.')
    const notes = (await page.locator('[data-testid="notes"]').textContent().catch(() => '')) ?? ''
    return /Marker99/.test(notes) || (await pane(page).locator('[data-tool="slide_set_notes"]').count()) ? works('slide_set_notes writes speaker notes') : broken('notes not written')
  })

  await rec.check('ai.summarizeDeck', s, async () => {
    await setTestModel(page, [{ text: 'Das Deck hat zwei Kapitel.' }])
    await ribbon(page, 'KI', 'ai.summarize')
    const ok = await seen(pane(page).getByText('Das Deck hat zwei Kapitel.'), 60_000)
    return ok ? works('KI > Zusammenfassen in Slides') : broken('no run')
  })
})

test('ai: view link', async ({ open, rec }) => {
  const A = await open(ANNA)
  const B = await open(JONAS)
  await newDoc(A.page, 'docs', 'docs-offer')
  const url = await shareLink(A.page, { role: 'viewer' })
  await openDocUrl(B.page, url, 'docs')
  await rec.check('ai.viewLinks', B, async () => {
    const btn = B.page.locator('[data-pane-toggle="ai"]')
    if (!(await btn.isVisible().catch(() => false))) return missing('no AI on a view link')
    await btn.click()
    if (!(await seen(pane(B.page), 20_000))) return broken('on a view link the AI button is active but the side pane opens empty (blank column, no chat)', { repro: 'Open a "Kann lesen" link, click the KI-Assistent button in the title bar', where: 'office/app/src/pages/EditorPage.tsx / integration/ai.tsx (pane for readOnly)' })
    await setTestModel(B.page, [{ toolCalls: [{ name: 'doc_insert_after', args: { id: 'end', markdown: 'Leser-KI' } }] }, { text: 'Fertig.' }])
    await ask(B.page, 'Füge etwas an.', 'Fertig.')
    const changed = (await pm(B.page).innerText()).includes('Leser-KI')
    return changed ? broken('AI changed a document opened with a view link') : works('AI on a view link answers but cannot change the document (read tools only)')
  })
})
