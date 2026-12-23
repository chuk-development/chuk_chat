/* Helpers for the Docs editor (TipTap/ProseMirror) and the shell's Ask dialogs. */
import type { Locator, Page } from '@playwright/test'

import { fail, missing } from './lib'

export const pm = (page: Page): Locator => page.locator('[data-editor="docs"] .ProseMirror').first()

/** Put the caret at the end of the document and type. */
export async function typeEnd(page: Page, text: string) {
  const ed = pm(page)
  await ed.click({ position: { x: 20, y: 10 } }).catch(() => ed.focus())
  // caret after the last text (Strg+Ende is wrong in a document that ends with a table, see docs.tables)
  await page.evaluate(() => {
    const root = document.querySelector('[data-editor="docs"] .ProseMirror') as HTMLElement
    root.focus()
    const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT)
    let last: Node | null = null
    for (let n = w.nextNode(); n; n = w.nextNode()) if ((n.textContent ?? '').trim()) last = n
    const s = document.getSelection()!
    const r = document.createRange()
    if (last) r.setStart(last, (last.textContent ?? '').length)
    else r.selectNodeContents(root)
    r.collapse(true)
    s.removeAllRanges()
    s.addRange(r)
  })
  await page.waitForTimeout(150)
  await page.keyboard.type(text)
}

/** Select a text in the editor like a mouse drag does (DOM selection; ProseMirror follows it). */
export async function selectText(page: Page, text: string, occurrence = 0): Promise<boolean> {
  const ok = await page.evaluate(
    ([t, occ]) => {
      const root = document.querySelector('[data-editor="docs"] .ProseMirror') as HTMLElement | null
      if (!root) return false
      root.focus()
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT)
      let n = 0
      for (let node = walker.nextNode(); node; node = walker.nextNode()) {
        let i = (node.textContent ?? '').indexOf(t as string)
        while (i >= 0) {
          if (n === occ) {
            const r = document.createRange()
            r.setStart(node, i)
            r.setEnd(node, i + (t as string).length)
            const s = document.getSelection()!
            s.removeAllRanges()
            s.addRange(r)
            return true
          }
          n++
          i = (node.textContent ?? '').indexOf(t as string, i + 1)
        }
      }
      return false
    },
    [text, occurrence] as const,
  )
  await page.waitForTimeout(150)
  return ok
}

/** Caret right after a text. */
export async function caretAfter(page: Page, text: string) {
  await selectText(page, text)
  await page.keyboard.press('ArrowRight')
}

/** The shell's choice dialog (askChoice): pick an option by label. */
export async function askPick(page: Page, label: string | RegExp): Promise<void> {
  const dlg = page.locator('[data-dialog="ask"]')
  await dlg.waitFor({ state: 'visible', timeout: 4000 }).catch(() => fail(missing('no dialog opened')))
  const opt = dlg.getByRole('option', { name: label }).first()
  if ((await opt.count()) === 0) {
    const all = (await dlg.getByRole('option').allTextContents()).join(', ')
    await page.keyboard.press('Escape')
    fail(missing(`dialog has no option ${label} (has: ${all.slice(0, 160)})`))
  }
  await opt.click()
  await page.waitForTimeout(250)
}

/** The shell's text dialog (askText): fill and submit. */
export async function askFill(page: Page, value: string) {
  const dlg = page.locator('[data-dialog="ask"]')
  await dlg.waitFor({ state: 'visible', timeout: 4000 }).catch(() => fail(missing('no input dialog opened')))
  await dlg.locator('input').first().fill(value)
  await dlg.locator('button[type=submit]').click()
  await page.waitForTimeout(300)
}

export async function askOptions(page: Page): Promise<string[]> {
  const dlg = page.locator('[data-dialog="ask"]')
  if (!(await dlg.waitFor({ state: 'visible', timeout: 4000 }).then(() => true).catch(() => false))) return []
  return (await dlg.getByRole('option').allTextContents()).map((s) => s.trim())
}

export async function html(page: Page): Promise<string> {
  return pm(page).innerHTML()
}
