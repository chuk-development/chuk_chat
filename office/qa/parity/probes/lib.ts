/*
 * Probe framework. A probe file opens one or more documents and runs
 * checks; each check gives a verdict for one feature of the catalog
 * (catalog.ts) and leaves a screenshot. Results go to
 * _scratch/office/qa/parity/results/*.json (one file per test, rewritten after
 * every check); reporter.ts turns them into PARITY.md.
 */
import fs from 'node:fs'
import path from 'node:path'

import { test as base, expect, type Browser, type BrowserContext, type Locator, type Page } from '@playwright/test'

export { expect }

export const ROOT = path.resolve(import.meta.dirname, '../../../..')
export const SCRATCH = path.join(ROOT, '_scratch/office/qa/parity')
export const SHOTS = path.join(SCRATCH, 'shots')
export const RESULTS = path.join(SCRATCH, 'results')
export const DOWNLOADS = path.join(SCRATCH, 'downloads')
export const FIXTURES = {
  docx: path.join(ROOT, 'office/packages/docs/test/fixtures'),
  xlsx: path.join(ROOT, 'office/packages/sheets/test/fixtures'),
  pptx: path.join(ROOT, 'office/packages/slides/fixtures'),
}
for (const d of [SHOTS, RESULTS, DOWNLOADS]) fs.mkdirSync(d, { recursive: true })

export type Status = 'works' | 'clumsy' | 'broken' | 'missing' | 'n/a'
export interface Verdict {
  status: Status
  note: string
  repro?: string
  where?: string
}
export interface Result extends Verdict {
  id: string
  vp: string
  shot?: string
  ms: number
}

export const works = (note = ''): Verdict => ({ status: 'works', note })
export const clumsy = (note: string, o: { repro?: string; where?: string } = {}): Verdict => ({ status: 'clumsy', note, ...o })
export const broken = (note: string, o: { repro?: string; where?: string } = {}): Verdict => ({ status: 'broken', note, ...o })
export const missing = (note: string, o: { repro?: string; where?: string } = {}): Verdict => ({ status: 'missing', note, ...o })
export const na = (note: string): Verdict => ({ status: 'n/a', note })

/** A verdict thrown from deep inside a helper (e.g. a ribbon button marked "Folgt"). */
export class VerdictError extends Error {
  constructor(public verdict: Verdict) {
    super(verdict.note)
  }
}
export const fail = (v: Verdict): never => {
  throw new VerdictError(v)
}

/* ---------- people, contexts (max 4 at once across all workers) ---------- */

export interface Person {
  id: string
  name: string
  color: string
}
export const ANNA: Person = { id: 'u-anna', name: 'Anna Berg', color: '#0f766e' }
export const JONAS: Person = { id: 'u-jonas', name: 'Jonas Keller', color: '#9f1239' }

const SLOTS = path.join(SCRATCH, 'slots')
fs.mkdirSync(SLOTS, { recursive: true })
const MAX_CONTEXTS = 4

function alive(pid: number) {
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

/** All-or-nothing grab of n context slots (lock files); waits until they are free. */
async function acquire(n: number): Promise<string[]> {
  for (;;) {
    const got: string[] = []
    for (let i = 0; i < MAX_CONTEXTS && got.length < n; i++) {
      const f = path.join(SLOTS, `slot${i}`)
      try {
        fs.writeFileSync(f, String(process.pid), { flag: 'wx' })
        got.push(f)
      } catch {
        // stale slot of a dead worker
        try {
          const pid = Number(fs.readFileSync(f, 'utf8'))
          if (pid && !alive(pid)) fs.rmSync(f, { force: true })
        } catch {
          /* gone */
        }
      }
    }
    if (got.length === n) return got
    for (const f of got) fs.rmSync(f, { force: true })
    await new Promise((r) => setTimeout(r, 300 + Math.random() * 400))
  }
}

export const baseUrl = () => {
  const b = process.env.PARITY_BASE
  if (!b) throw new Error('PARITY_BASE missing (global setup)')
  return b
}
const serverUrl = () => process.env.PARITY_SERVER!

export interface Viewport {
  width: number
  height: number
  touch?: boolean
}
export const DESKTOP: Viewport = { width: 1440, height: 900 }
export const PHONE: Viewport = { width: 390, height: 844, touch: true }
export const TABLET: Viewport = { width: 1024, height: 768, touch: true }
export const vpName = (v: Viewport) => `${v.width}x${v.height}`

export async function personContext(browser: Browser, user: Person, vp: Viewport = DESKTOP): Promise<BrowserContext> {
  const context = await browser.newContext({
    viewport: { width: vp.width, height: vp.height },
    hasTouch: !!vp.touch,
    isMobile: !!vp.touch && vp.width < 700,
    deviceScaleFactor: 1,
    locale: 'de-DE',
    timezoneId: 'Europe/Berlin',
    permissions: ['clipboard-read', 'clipboard-write'],
    acceptDownloads: true,
  })
  await context.addInitScript(
    ({ server, user }) => {
      ;(window as unknown as { __chukOfficeServer: string }).__chukOfficeServer = server
      if (!localStorage.getItem('chuk-office.settings.v1'))
        localStorage.setItem('chuk-office.settings.v1', JSON.stringify({ theme: 'light', language: 'de', user, ai: { provider: 'test', baseUrl: '', model: 'test', apiKey: '' } }))
    },
    { server: serverUrl(), user },
  )
  return context
}

export interface Session {
  page: Page
  context: BrowserContext
  user: Person
  vp: Viewport
  errors: string[]
}

/* ---------- the test fixture: sessions + recorder ---------- */

interface Fixtures {
  open: (user?: Person, vp?: Viewport) => Promise<Session>
  rec: Recorder
}

export const test = base.extend<Fixtures & { _slots: { need: number; take(n: number): Promise<void> } }>({
  _slots: async ({}, use) => {
    let held: string[] = []
    await use({
      need: 0,
      async take(n: number) {
        held = held.concat(await acquire(n))
      },
    })
    for (const f of held) fs.rmSync(f, { force: true })
  },
  open: async ({ browser, _slots }, use) => {
    const contexts: BrowserContext[] = []
    // Two-user tests call reserve(2) first; otherwise each open takes one slot.
    await use(async (user = ANNA, vp = DESKTOP) => {
      await _slots.take(1)
      const context = await personContext(browser, user, vp)
      contexts.push(context)
      const page = await context.newPage()
      const errors: string[] = []
      page.on('pageerror', (e) => errors.push(e.message.split('\n')[0]))
      page.on('dialog', (d) => void d.dismiss().catch(() => {}))
      return { page, context, user, vp, errors }
    })
    for (const c of contexts) await c.close().catch(() => {})
  },
  rec: async ({}, use, info) => {
    const r = new Recorder(info.titlePath.slice(1).join(' > ').replace(/[^\w.-]+/g, '_'))
    await use(r)
    r.flush()
  },
})

export class Recorder {
  results: Result[] = []
  constructor(public file: string) {}
  flush() {
    fs.writeFileSync(path.join(RESULTS, `${this.file}.json`), JSON.stringify(this.results, null, 1))
  }

  /**
   * Run one check. `fn` returns a verdict; a thrown VerdictError is that
   * verdict; any other exception is "broken" with the message (the probe
   * step that failed is the repro). The page is screenshot afterwards.
   */
  async check(id: string, s: Session, fn: () => Promise<Verdict>, o: { timeout?: number; shot?: boolean; fullPage?: boolean } = {}) {
    const t0 = Date.now()
    const vp = vpName(s.vp)
    let v: Verdict
    const errCount = s.errors.length
    await calm(s.page).catch(() => {})
    try {
      v = await Promise.race([fn(), new Promise<Verdict>((_, rej) => setTimeout(() => rej(new Error(`check timed out after ${(o.timeout ?? 180_000) / 1000}s`)), o.timeout ?? 180_000))])
    } catch (e) {
      if (e instanceof VerdictError) v = e.verdict
      else v = broken(`probe step failed: ${String((e as Error).message).split('\n')[0].slice(0, 220)}`)
    }
    const newErrors = s.errors.slice(errCount)
    if (newErrors.length) v = { ...v, note: `${v.note} [page error: ${newErrors[0].slice(0, 120)}]` }
    const suffix = vp === vpName(DESKTOP) ? '' : `@${vp}`
    let shot: string | undefined
    if (o.shot !== false) {
      const area = id.split('.')[0]
      const dir = path.join(SHOTS, area)
      fs.mkdirSync(dir, { recursive: true })
      shot = path.join(dir, `${id}${suffix}.png`)
      try {
        await s.page.screenshot({ path: shot, fullPage: o.fullPage ?? false, timeout: 15_000 })
      } catch {
        shot = undefined
      }
    }
    this.results.push({ id, vp, ...v, shot, ms: Date.now() - t0 })
    this.flush()
    console.log(`  [${v.status.padEnd(7)}] ${id}${suffix}: ${v.note.slice(0, 160)}`)
    return v
  }
}

/* ---------- app helpers ---------- */

export type App = 'docs' | 'sheets' | 'slides'

export async function waitEditor(page: Page, app: App) {
  await expect(page.locator(`[data-page="editor"][data-app="${app}"]`)).toBeVisible({ timeout: 60_000 })
  await expect(page.locator(`[data-editor="${app}"]`)).toBeVisible({ timeout: 120_000 })
  await page.waitForFunction(() => !!(window as unknown as { __chukOffice?: { api?: unknown } }).__chukOffice?.api, undefined, { timeout: 60_000 })
}

export async function waitSynced(page: Page, timeout = 25_000) {
  await expect(page.locator('[data-save-state="synced"]').first()).toBeAttached({ timeout })
}

/** New document through the /new route (what "Neu" on the start page does). Returns the doc id. */
export async function newDoc(page: Page, app: App, template?: string): Promise<string> {
  await page.goto(`${baseUrl()}/new/${app}${template ? `?template=${template}` : ''}`)
  await expect(page).toHaveURL(/\/d\/[\w-]+/, { timeout: 60_000 })
  try {
    await waitEditor(page, app)
  } catch {
    // machine under load: one reload
    await page.reload()
    await waitEditor(page, app)
  }
  await waitSynced(page).catch(() => {})
  await page.waitForTimeout(600)
  return new URL(page.url()).pathname.split('/').pop()!
}

export async function openDocUrl(page: Page, url: string, app: App) {
  await page.goto(url.startsWith('http') ? url : `${baseUrl()}${url}`)
  await waitEditor(page, app)
  await page.waitForTimeout(800)
}

/** Shell adapter state (mapped) and the raw package state. Used to verify, never to act. */
export async function pkgState<T = Record<string, unknown>>(page: Page): Promise<T> {
  return page.evaluate(() => (window as unknown as { __chukOffice: { api: { raw: { getState(): unknown } } } }).__chukOffice.api.raw.getState()) as Promise<T>
}
export async function status(page: Page): Promise<Record<string, unknown>> {
  return page.evaluate(() => {
    const a = (window as unknown as { __chukOffice: { api: { getStatus?: () => unknown; raw: { getStatus(): unknown } } } }).__chukOffice.api
    return (a.getStatus?.() ?? a.raw.getStatus()) as Record<string, unknown>
  })
}
export async function readView(page: Page): Promise<string> {
  return page.evaluate(() => (window as unknown as { __chukOffice: { api: { ai: { readView(): string } } } }).__chukOffice.api.ai.readView())
}
/** Read-only AI tool (e.g. sheet_read_range) to look at what the canvas shows. */
export async function aiRead(page: Page, tool: string, args: unknown): Promise<string> {
  return page.evaluate(
    async ([t, a]) => {
      const r = await (window as unknown as { __chukOffice: { api: { ai: { execute(n: string, a: unknown): Promise<{ result: string }> } } } }).__chukOffice.api.ai.execute(t as string, a)
      return r.result
    },
    [tool, args] as const,
  )
}

/* ---------- ribbon ---------- */

export const ribbonTabs = (page: Page) => page.locator('[role=tablist][aria-label="Menüband-Registerkarten"] [role=tab]')

export async function openTab(page: Page, tab: string) {
  const list = page.locator('[role=tablist][aria-label="Menüband-Registerkarten"]').first()
  let t = list.getByRole('tab', { name: tab, exact: true, includeHidden: true })
  if ((await t.count()) === 0) {
    await calm(page)
    t = list.getByRole('tab', { name: tab, exact: true, includeHidden: true })
  }
  t = t.first()
  if ((await t.count()) === 0) fail(broken(`ribbon tab "${tab}" not found (a popover may block the page)`))
  if ((await t.getAttribute('aria-selected')) !== 'true') await t.click()
  await page.waitForTimeout(150)
}

/**
 * The ribbon control for a command (data-cmd) on a tab; `label` picks one of
 * several with the same command (e.g. view.mode). A control marked "Folgt"
 * ends the check as "missing" with its tooltip.
 */
export async function ribbonControl(page: Page, tab: string, cmd: string, label?: string): Promise<Locator> {
  await openTab(page, tab)
  const loc = label ? page.locator(`[data-ribbon] [data-cmd="${cmd}"][aria-label*="${label}"], [data-ribbon] [data-cmd="${cmd}"][data-style="${label}"]`) : page.locator(`[data-ribbon] [data-cmd="${cmd}"]`)
  if ((await loc.count()) === 0) fail(missing(`no ribbon control ${cmd} on tab ${tab}`))
  const c = loc.first()
  if ((await c.getAttribute('data-unavailable')) !== null || (await c.getAttribute('aria-disabled')) === 'true') {
    await c.focus().catch(() => {})
    const tip = await page
      .getByRole('tooltip')
      .first()
      .textContent({ timeout: 1500 })
      .catch(() => '')
    fail(missing(`ribbon ${tab} > ${(await c.getAttribute('aria-label')) ?? cmd} is disabled ("${(tip ?? '').trim()}")`, { where: 'office/app/src/integration' }))
  }
  if (await c.isDisabled()) fail(broken(`ribbon ${tab} > ${cmd} is disabled in this state`))
  return c
}

export async function ribbon(page: Page, tab: string, cmd: string, label?: string) {
  const c = await ribbonControl(page, tab, cmd, label)
  await c.click()
  await page.waitForTimeout(250)
  return c
}

/** Pick an option of a ribbon select (font, size, number format). */
export async function ribbonSelect(page: Page, tab: string, cmd: string, option: string | RegExp) {
  if (typeof option === 'string') option = new RegExp(`^${option.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}$`)
  const c = await ribbonControl(page, tab, cmd)
  await c.click()
  const opt = page.getByRole('option', { name: option }).first()
  if ((await opt.count()) === 0) {
    await page.keyboard.press('Escape')
    fail(missing(`option ${option} not in ${cmd}`))
  }
  await opt.click()
  await page.waitForTimeout(250)
}

/** Alt+Q command palette: type, Enter on the first command hit. */
export async function palette(page: Page, query: string) {
  await page.keyboard.press('Alt+q')
  const input = page.locator('[data-palette-input]')
  await expect(input).toBeVisible({ timeout: 5000 })
  await input.fill(query)
  await page.waitForTimeout(300)
  return input
}

/** Close whatever a check left open. */
export async function calm(page: Page) {
  for (let i = 0; i < 3; i++) await page.keyboard.press('Escape').catch(() => {})
  await page.waitForTimeout(150)
  // dialogs that ignore Escape: press their close / cancel button
  for (let i = 0; i < 3; i++) {
    const d = page.locator('[role=dialog]:visible, [data-dialog]:visible').filter({ hasNot: page.locator('[data-testid="ai-pane"]') }).last()
    if (!(await d.count().catch(() => 0))) break
    if ((await d.getAttribute('data-backstage').catch(() => null)) === null && (await d.getAttribute('data-pane').catch(() => null)) !== null) break
    const close = d.getByRole('button', { name: /^(Schließen|Abbrechen|Fertig|Close|Cancel)$/ }).first()
    if (await close.count()) await close.click({ timeout: 3000 }).catch(() => {})
    else break
    await page.waitForTimeout(200)
  }
}

/** Text of a visible toast (sonner), or ''. */
export async function toastText(page: Page, timeout = 2500): Promise<string> {
  const t = page.locator('[data-sonner-toast]').last()
  try {
    await t.waitFor({ state: 'visible', timeout })
    return ((await t.textContent()) ?? '').trim()
  } catch {
    return ''
  }
}

/** A visible dialog (role=dialog or alertdialog), or null. */
export async function visibleDialog(page: Page, timeout = 6000): Promise<Locator | null> {
  const d = page.locator('[role=dialog]:visible, [role=alertdialog]:visible, [data-dialog]:visible').last()
  try {
    await d.waitFor({ state: 'visible', timeout })
    return d
  } catch {
    return null
  }
}

/** Save a download that the action triggers; returns the path and size, or null. */
export async function download(page: Page, action: () => Promise<unknown>, timeout = 60_000): Promise<{ path: string; name: string; size: number } | null> {
  const p = page.waitForEvent('download', { timeout }).catch(() => null)
  await action()
  const d = await p
  if (!d) return null
  const name = d.suggestedFilename()
  const file = path.join(DOWNLOADS, `${Date.now()}-${name}`)
  await d.saveAs(file)
  return { path: file, name, size: fs.statSync(file).size }
}

export async function setTestModel(page: Page, turns: unknown[]) {
  await page.evaluate((t) => {
    ;(window as unknown as { __chukOfficeTestModel: unknown }).__chukOfficeTestModel = t
  }, turns)
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

/** Wait until visible (true) or the time is up (false). */
export const seen = (l: Locator, timeout = 15_000) => l.first().waitFor({ state: 'visible', timeout }).then(
  () => true,
  () => false,
)

/** A command (not a search hit) in the Alt+Q palette; clicks it when found and enabled. Returns true if run. */
export async function paletteCommand(page: Page, query: string, label: RegExp, run = true): Promise<boolean> {
  const inp = await palette(page, query)
  const hit = page.locator('[role=option][data-palette-cmd]').filter({ hasText: label }).first()
  const ok = (await hit.count()) > 0 && (await hit.getAttribute('aria-disabled')) !== 'true'
  if (ok && run) await hit.click()
  else await inp.press('Escape')
  await page.waitForTimeout(300)
  return ok
}
