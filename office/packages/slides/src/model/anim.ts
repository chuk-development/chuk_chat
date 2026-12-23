import { type AnimType, type ElementAnim, type SlideElement, animClass } from './schema'

/*
 * Click animations of a slide as a plan: which click (step) plays each
 * effect, and when inside that click (ms). Step 0 = when the slide appears
 * (effects "with/after previous" before the first click).
 *
 * Grouping: elements in pane order (anim.order, then id). An "onClick"
 * effect starts a new click unless it has the same order as the effect
 * before (imported decks put several shapes on one click that way).
 * "withPrevious" starts with the effect before it, "afterPrevious" when the
 * effect before it ends; both stay in the click of the effect before.
 */

export interface PlannedEffect {
  id: string
  step: number
  /** ms after the click. */
  begin: number
  dur: number
  type: AnimType
  cls: 'entr' | 'emph' | 'exit'
  dir?: ElementAnim['dir']
}

export interface AnimPlan {
  /** Number of clicks the slide needs. */
  steps: number
  effects: Map<string, PlannedEffect>
  /** Effects per step, in start order. */
  byStep: PlannedEffect[][]
}

export function defaultDuration(t: AnimType): number {
  return t === 'appear' || t === 'disappear' ? 1 : t === 'pulse' || t === 'spin' ? 800 : 500
}

/** Animated elements in pane order. */
export function animSequence(elements: SlideElement[]): SlideElement[] {
  return elements.filter((e) => e.anim).sort((a, b) => a.anim!.order - b.anim!.order || (a.id < b.id ? -1 : 1))
}

export function animPlan(elements: SlideElement[], opts: { off?: boolean } = {}): AnimPlan {
  const effects = new Map<string, PlannedEffect>()
  const byStep: PlannedEffect[][] = [[]]
  if (opts.off) return { steps: 0, effects, byStep }
  let step = 0
  let prevOrder: number | undefined
  let prevBegin = 0
  let prevEnd = 0
  let started = false
  for (const el of animSequence(elements)) {
    const a = el.anim!
    const start = a.start ?? 'onClick'
    const dur = Math.max(1, a.duration ?? defaultDuration(a.type))
    const delay = Math.max(0, a.delay ?? 0)
    let base: number
    if (start === 'onClick' && (!started || a.order !== prevOrder)) {
      step++
      byStep[step] = []
      base = 0
      prevEnd = 0
    } else if (start === 'afterPrevious') base = prevEnd
    else if (start === 'withPrevious') base = prevBegin
    else base = prevBegin
    started = true
    const begin = base + delay
    const fx: PlannedEffect = { id: el.id, step, begin, dur, type: a.type, cls: animClass(a.type), ...(a.dir ? { dir: a.dir } : {}) }
    effects.set(el.id, fx)
    byStep[step].push(fx)
    prevOrder = a.order
    prevBegin = begin
    prevEnd = Math.max(prevEnd, begin + dur)
  }
  return { steps: step, effects, byStep }
}

/** Is an element visible after `step` clicks? (entrance: hidden before, exit: hidden after). */
export function visibleAt(plan: AnimPlan, id: string, step: number): boolean {
  const fx = plan.effects.get(id)
  if (!fx) return true
  if (fx.cls === 'entr') return fx.step <= step
  if (fx.cls === 'exit') return fx.step > step
  return true
}

/** Total time of the effects of one step (ms). */
export function stepDuration(plan: AnimPlan, step: number): number {
  return Math.max(0, ...(plan.byStep[step] ?? []).map((f) => f.begin + f.dur))
}

/** CSS animation for an effect that plays now. */
export function effectCss(fx: PlannedEffect): string {
  const dir = fx.dir ?? (fx.type === 'flyOut' ? 'bottom' : fx.type === 'wipe' ? 'left' : 'bottom')
  const name =
    fx.type === 'appear'
      ? 'os-a-appear'
      : fx.type === 'disappear'
        ? 'os-a-disappear'
        : fx.type === 'flyIn' || fx.type === 'flyOut' || fx.type === 'wipe'
          ? `os-a-${fx.type}-${dir}`
          : `os-a-${fx.type}`
  const ease = fx.type === 'pulse' || fx.type === 'spin' ? 'ease-in-out' : 'cubic-bezier(0.2, 0.7, 0.2, 1)'
  return `${name} ${fx.dur}ms ${ease} ${fx.begin}ms both`
}
