import { type Page, expect } from '@playwright/test'

export const SHOTS = '../../../_scratch/office/slides'

export async function open(page: Page, query = '') {
  const errors: string[] = []
  page.on('pageerror', (e) => errors.push(String(e)))
  await page.goto(`/${query}`)
  await expect(page.getByTestId('slides-editor').first()).toBeVisible()
  await page.waitForFunction(() => Boolean(window.__slides?.a && (window.__slides?.b || new URLSearchParams(location.search).get('single'))))
  return { errors, A: page.getByTestId('pane-a'), B: page.getByTestId('pane-b') }
}

/** readView of an editor's toolset (the model as the AI sees it). */
export function view(page: Page, slot: 'a' | 'b', slide?: number) {
  return page.evaluate(([s, n]) => window.__slides[s as 'a' | 'b']!.ai.readView(n ? { slide: n as number } : undefined), [slot, slide] as const)
}

export function state(page: Page, slot: 'a' | 'b') {
  return page.evaluate((s) => window.__slides[s as 'a' | 'b']!.getState(), slot)
}

export function run(page: Page, slot: 'a' | 'b', cmd: string, args?: unknown) {
  return page.evaluate(([s, c, a]) => window.__slides[s as 'a' | 'b']!.run(c as string, a), [slot, cmd, args] as const)
}

/** Geometry of one element from readView: "id type x=.. y=.. w=.. h=..". */
export function geom(v: string, id: string) {
  const m = new RegExp(`${id} \\S+ x=(-?[\\d.]+) y=(-?[\\d.]+) w=([\\d.]+) h=([\\d.]+)`).exec(v)
  if (!m) throw new Error(`element ${id} not in view`)
  return { x: Number(m[1]), y: Number(m[2]), w: Number(m[3]), h: Number(m[4]) }
}
