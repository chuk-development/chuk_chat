import { animSequence } from '../model/anim'
import {
  COMMENT_ORIGIN,
  addCommentThread,
  deleteCommentThread,
  editComment,
  importShellComments,
  listComments,
  replyToComment,
  setCommentResolved,
} from '../model/comments'
import { layoutSlideId } from '../model/deck'
import { QUICK_STYLES, applyDesignIdea, designIdeas, themeColor, themeVariants } from '../model/design'
import { MASTER_PLACEHOLDERS, placeholderElements } from '../model/layouts'
import { formatAll, paragraphsToPlain } from '../model/richtext'
import {
  ANIM_TYPES,
  type AnimStart,
  type AnimType,
  CHART_KINDS,
  type ChartData,
  type DeckRatio,
  type ElementAnim,
  type ImageFilter,
  type SlideElement,
  type SlideTransition,
  TRANSITION_TYPES,
  type Theme,
  type TransitionType,
} from '../model/schema'
import type { DialogKind, SlidesController } from './controller'

/*
 * Commands added in round 2. Names follow the app's command ids
 * (office/app/src/commands/maps.ts) where there is one; the README has the
 * full table. A handler returns false to let the round-1 switch handle the
 * call (e.g. insert.icon with a name).
 */

type A = Record<string, unknown>
type Handler = (ctl: SlidesController, a: A) => boolean | void

/** Seconds as number or German text ("0,5"). */
function seconds(v: unknown): number | undefined {
  if (v === undefined || v === null || v === '') return undefined
  const n = typeof v === 'number' ? v : Number(String(v).replace(',', '.'))
  return Number.isFinite(n) ? n : undefined
}

function flag(v: unknown, current: boolean): boolean {
  return v === undefined ? !current : Boolean(v)
}

function openDialog(ctl: SlidesController, kind: DialogKind, args?: A) {
  ctl.dialog = { kind, ...(args ? { args } : {}) }
  ctl.changed()
}

function animTargets(ctl: SlidesController, a: A): SlideElement[] {
  const ids = Array.isArray(a.ids) ? (a.ids as string[]) : typeof a.id === 'string' ? [a.id] : ctl.selection
  const els = (ctl.currentSlide()?.elements ?? []).filter((e) => ids.includes(e.id) && e.anim)
  if (!els.length) throw new Error('Zuerst ein Element mit Animation wählen.')
  return els
}

function patchAnim(ctl: SlidesController, a: A, patch: (anim: ElementAnim) => ElementAnim) {
  const els = animTargets(ctl, a)
  ctl.model.transact(() => els.forEach((e) => ctl.model.updateElement(ctl.slideId, e.id, { anim: patch({ ...e.anim! }) })))
}

/** Renumber the pane order 1..n. Shapes that shared one click keep it as "with previous". */
function writeSequence(ctl: SlidesController, seq: SlideElement[]) {
  const before = animSequence(ctl.currentSlide()?.elements ?? [])
  const shared = new Set<string>()
  before.forEach((e, i) => {
    if (i > 0 && e.anim!.order === before[i - 1].anim!.order && (e.anim!.start ?? 'onClick') === 'onClick') shared.add(e.id)
  })
  ctl.model.transact(() =>
    seq.forEach((e, i) => {
      const anim: ElementAnim = { ...e.anim!, order: i + 1 }
      if (shared.has(e.id)) anim.start = 'withPrevious'
      if (JSON.stringify(anim) !== JSON.stringify(e.anim)) ctl.model.updateElement(ctl.slideId, e.id, { anim })
    }),
  )
}

function knownNames(ctl: SlidesController): string[] {
  const names = new Set<string>([ctl.user.name])
  ctl.awareness.getStates().forEach((st) => {
    const u = st?.user as { name?: string } | undefined
    if (u?.name) names.add(u.name)
  })
  for (const c of listComments(ctl.model.doc)) names.add(c.author)
  return [...names]
}

/** Label of a comment anchor: "Titel: Roadmap 2027" or "Folie 3". */
export function anchorLabel(ctl: SlidesController, slideId: string, elementId: string | null): string {
  const n = ctl.model.slideIndex(slideId) + 1
  const el = elementId ? ctl.model.element(slideId, elementId) : undefined
  if (!el) return `Folie ${n}`
  const kind = el.placeholder === 'title' ? 'Titel' : el.type === 'image' ? 'Bild' : el.type === 'table' ? 'Tabelle' : el.type === 'chart' ? 'Diagramm' : el.type === 'shape' ? 'Form' : el.type === 'icon' ? 'Symbol' : 'Text'
  const text = paragraphsToPlain(el.paragraphs).trim().replace(/\s+/g, ' ')
  return `Folie ${n}, ${kind}${text ? `: ${text.length > 40 ? `${text.slice(0, 40)} …` : text}` : ''}`
}

function tableTarget(ctl: SlidesController, a: A): SlideElement {
  const id = typeof a.id === 'string' ? a.id : (ctl.tableSel?.id ?? ctl.cellEdit?.id ?? ctl.selection[0])
  const sid = id ? ctl.model.slideOfElement(id) : undefined
  const el = sid && id ? ctl.model.element(sid, id) : undefined
  if (!el || el.type !== 'table') throw new Error('Zuerst eine Tabelle wählen.')
  return el
}

function tableRange(ctl: SlidesController, el: SlideElement, a: A) {
  if (a.r0 !== undefined) {
    const r0 = Number(a.r0)
    const c0 = Number(a.c0 ?? 0)
    return { r0, c0, r1: Number(a.r1 ?? r0), c1: Number(a.c1 ?? c0) }
  }
  const s = ctl.tableSel?.id === el.id ? ctl.tableSel : undefined
  if (s) return { r0: Math.min(s.r0, s.r1), c0: Math.min(s.c0, s.c1), r1: Math.max(s.r0, s.r1), c1: Math.max(s.c0, s.c1) }
  if (ctl.cellEdit?.id === el.id) return { r0: ctl.cellEdit.r, c0: ctl.cellEdit.c, r1: ctl.cellEdit.r, c1: ctl.cellEdit.c }
  return { r0: 0, c0: 0, r1: (el.rows ?? 1) - 1, c1: (el.cols ?? 1) - 1 }
}

function imageTarget(ctl: SlidesController, a: A): SlideElement {
  const id = typeof a.id === 'string' ? a.id : ctl.selection[0]
  const el = id ? ctl.currentSlide()?.elements.find((e) => e.id === id) : undefined
  if (!el || (el.type !== 'image' && el.type !== 'video')) throw new Error('Zuerst ein Bild wählen.')
  return el
}

export function checkChart(c: unknown): ChartData {
  const ch = c as ChartData
  if (!ch || !CHART_KINDS.includes(ch.kind) || !Array.isArray(ch.labels) || !Array.isArray(ch.series)) throw new Error(`chart braucht kind (${CHART_KINDS.join('|')}), labels und series`)
  return {
    kind: ch.kind,
    labels: ch.labels.map(String),
    series: ch.series.map((s) => ({ name: String(s.name ?? ''), values: (s.values ?? []).map((v) => Number(v) || 0) })),
    ...(ch.title ? { title: String(ch.title) } : {}),
  }
}

const FILTERS: Record<string, ImageFilter | undefined> = {
  none: undefined,
  grayscale: { grayscale: 1 },
  sepia: { sepia: 0.8 },
  bright: { brightness: 1.25 },
  dark: { brightness: 0.75 },
  contrast: { contrast: 1.35 },
  washout: { brightness: 1.35, contrast: 0.6, saturate: 0.5 },
}

const PAINT_KEYS = ['fill', 'stroke', 'strokeWidth', 'dash', 'opacity', 'fontFamily', 'fontSize', 'color', 'bold', 'valign', 'padding', 'lineHeight'] as const
const MARK_KEYS = ['bold', 'italic', 'underline', 'strike', 'color', 'size', 'font'] as const

function applyPainter(ctl: SlidesController, ids: string[]) {
  const p = ctl.painter
  if (!p) return
  ctl.model.transact(() => {
    for (const id of ids) {
      const sid = ctl.model.slideOfElement(id)
      const el = sid ? ctl.model.element(sid, id) : undefined
      if (!sid || !el) continue
      const patch: Record<string, unknown> = {}
      for (const k of PAINT_KEYS) {
        if (k in p.style && (el.type === 'text' || el.type === 'shape' || el.type === 'table' || !['fontFamily', 'fontSize', 'color', 'bold', 'valign'].includes(k))) patch[k] = (p.style as Record<string, unknown>)[k]
      }
      if (el.type === 'shape' && el.shape === 'line') delete patch.fill
      ctl.model.updateElement(sid, id, patch as Partial<SlideElement>)
      const t = ctl.model.yText(sid, id)
      if (t) for (const k of MARK_KEYS) formatAll(t, k, p.marks[k] ?? null)
    }
  })
  if (!p.sticky) ctl.painter = undefined
  ctl.changed()
}

const H: Record<string, Handler> = {
  // ----------------------------------------------------------- transitions
  'transition.set': (ctl, a) => {
    const type = String(a.value ?? a.type ?? 'fade') as TransitionType
    if (!TRANSITION_TYPES.includes(type)) throw new Error(`Unbekannter Übergang: ${type} (${TRANSITION_TYPES.join(', ')})`)
    const ids = a.all ? ctl.model.slideIds() : ctl.slideTargets(a)
    ctl.model.transact(() =>
      ids.forEach((id) => {
        const cur = ctl.model.slide(id)?.transition
        const next: SlideTransition = { type, duration: Number(a.duration ?? cur?.duration ?? (type === 'morph' ? 1000 : 500)) }
        const dir = a.dir ?? (cur?.type === type ? cur?.dir : undefined)
        if (dir) next.dir = dir as SlideTransition['dir']
        ctl.model.setSlideProps(id, { transition: type === 'none' ? null : next })
      }),
    )
  },
  'transition.dir': (ctl, a) => {
    ctl.model.transact(() =>
      ctl.slideTargets(a).forEach((id) => {
        const cur = ctl.model.slide(id)?.transition
        if (cur) ctl.model.setSlideProps(id, { transition: { ...cur, dir: String(a.value ?? a.dir) as SlideTransition['dir'] } })
      }),
    )
  },
  'transition.duration': (ctl, a) => {
    const s = a.ms !== undefined ? Number(a.ms) / 1000 : seconds(a.value ?? a.seconds)
    if (s === undefined || s < 0) throw new Error('Dauer in Sekunden angeben.')
    ctl.model.transact(() =>
      ctl.slideTargets(a).forEach((id) => {
        const cur = ctl.model.slide(id)?.transition
        ctl.model.setSlideProps(id, { transition: { ...(cur ?? { type: 'fade' }), duration: Math.round(Math.min(10, s) * 1000) } })
      }),
    )
  },
  'transition.onClick': (ctl, a) => {
    const cur = ctl.currentSlide()?.advance
    const on = flag(a.value ?? a.on, cur?.onClick !== false)
    ctl.model.transact(() =>
      ctl.slideTargets(a).forEach((id) => {
        const adv = { ...(ctl.model.slide(id)?.advance ?? {}), onClick: on }
        ctl.model.setSlideProps(id, { advance: adv })
      }),
    )
  },
  'transition.after': (ctl, a) => {
    const s = seconds(a.value ?? a.seconds)
    ctl.model.transact(() =>
      ctl.slideTargets(a).forEach((id) => {
        const adv = { ...(ctl.model.slide(id)?.advance ?? {}) }
        if (s === undefined || s <= 0) delete adv.after
        else adv.after = Math.round(s * 1000)
        ctl.model.setSlideProps(id, { advance: Object.keys(adv).length ? adv : null })
      }),
    )
  },
  'transition.applyAll': (ctl) => {
    const cur = ctl.currentSlide()
    ctl.model.transact(() =>
      ctl.model.slideIds().forEach((id) => ctl.model.setSlideProps(id, { transition: cur?.transition ?? null, advance: cur?.advance ?? null })),
    )
  },
  'transition.preview': (ctl, a) => {
    ctl.stopEditing(false)
    ctl.preview = { kind: 'transition', slideId: String(a.id ?? ctl.slideId), key: Date.now() }
    ctl.changed()
  },
  'animation.preview': (ctl, a) => {
    ctl.stopEditing(false)
    ctl.preview = { kind: 'animation', slideId: String(a.id ?? ctl.slideId), key: Date.now() }
    ctl.changed()
  },
  'preview.stop': (ctl) => {
    ctl.preview = undefined
    ctl.changed()
  },

  // ------------------------------------------------------------ animations
  'animation.set': (ctl, a) => {
    const type = String(a.value ?? a.type ?? 'fade')
    if (type !== 'none' && !ANIM_TYPES.includes(type as AnimType)) throw new Error(`Unbekannte Animation: ${type} (${ANIM_TYPES.join(', ')})`)
    ctl.setAnimation(type, a)
  },
  'animation.start': (ctl, a) => {
    const v = String(a.value ?? a.start ?? 'onClick') as AnimStart
    if (!['onClick', 'withPrevious', 'afterPrevious'].includes(v)) throw new Error(`Unbekannter Start: ${v}`)
    patchAnim(ctl, a, (x) => ({ ...x, start: v }))
  },
  'animation.duration': (ctl, a) => {
    const s = a.ms !== undefined ? Number(a.ms) / 1000 : seconds(a.value ?? a.seconds)
    if (s === undefined || s < 0) return openDialogOrThrow(ctl, 'Dauer in Sekunden angeben.')
    patchAnim(ctl, a, (x) => ({ ...x, duration: Math.round(Math.min(20, s) * 1000) }))
  },
  'animation.delay': (ctl, a) => {
    const s = a.ms !== undefined ? Number(a.ms) / 1000 : seconds(a.value ?? a.seconds)
    if (s === undefined || s < 0) return openDialogOrThrow(ctl, 'Verzögerung in Sekunden angeben.')
    patchAnim(ctl, a, (x) => ({ ...x, delay: Math.round(Math.min(60, s) * 1000) }))
  },
  'animation.dir': (ctl, a) => patchAnim(ctl, a, (x) => ({ ...x, dir: String(a.value ?? a.dir) as ElementAnim['dir'] })),
  'animation.remove': (ctl, a) => {
    const els = animTargets(ctl, a)
    ctl.model.transact(() => els.forEach((e) => ctl.model.updateElement(ctl.slideId, e.id, { anim: undefined })))
  },
  'animation.move': (ctl, a) => {
    const seq = animSequence(ctl.currentSlide()?.elements ?? [])
    const id = String(a.id ?? ctl.selection.find((x) => seq.some((e) => e.id === x)) ?? '')
    const i = seq.findIndex((e) => e.id === id)
    if (i < 0) throw new Error('Zuerst ein Element mit Animation wählen.')
    const to = a.to !== undefined ? Number(a.to) - 1 : i + Number(a.by ?? 0)
    const j = Math.max(0, Math.min(seq.length - 1, to))
    if (j === i) return
    const [el] = seq.splice(i, 1)
    seq.splice(j, 0, el)
    writeSequence(ctl, seq)
  },
  'animation.up': (ctl, a) => H['animation.move'](ctl, { ...a, by: -1 }),
  'animation.down': (ctl, a) => H['animation.move'](ctl, { ...a, by: 1 }),
  'animation.pane': (ctl, a) => {
    ctl.panel = flag(a.open ?? a.value, ctl.panel === 'animations') ? 'animations' : null
    ctl.changed()
  },

  // ---------------------------------------------------------------- design
  'design.theme': (ctl, a) => {
    ctl.model.applyTheme(String(a.value ?? a.id ?? a.theme))
  },
  'design.variant': (ctl, a) => {
    const n = a.index ?? a.value
    if (n === undefined) return openDialog(ctl, 'theme', { tab: 'variants' })
    const list = themeVariants(ctl.model.theme)
    const t = list[Number(n)]
    if (!t) throw new Error(`Variante ${String(n)} gibt es nicht (0 bis ${list.length - 1})`)
    ctl.model.applyTheme(t)
  },
  'design.themeEditor': (ctl) => openDialog(ctl, 'theme', { tab: 'editor' }),
  'theme.set': (ctl, a) => {
    const t: Theme = { ...ctl.model.theme }
    const keys = ['background', 'text', 'muted', 'accent', 'accent2', 'accent3', 'headingFont', 'bodyFont', 'name'] as const
    let changed = false
    for (const k of keys) {
      if (typeof a[k] === 'string' && a[k]) {
        t[k] = a[k] as string
        changed = true
      }
    }
    if (!changed) return
    if (!/^eigen/.test(t.id)) t.id = 'eigen'
    if (typeof a.name !== 'string') t.name = 'Eigenes Design'
    ctl.model.applyTheme(t)
  },
  'design.slideSize': (ctl, a) => {
    const v = a.value ?? a.ratio
    if (a.w !== undefined && a.h !== undefined) return void ctl.model.setSize(Number(a.w), Number(a.h), a.mode === 'max' ? 'max' : 'fit')
    if (v === undefined) return openDialog(ctl, 'slideSize')
    const r = String(v) as DeckRatio
    if (!['16:9', '4:3', '16:10', 'a4'].includes(r)) throw new Error(`Unbekannte Foliengröße: ${r}`)
    ctl.model.setRatio(r)
  },
  'deck.size': (ctl, a) => ctl.model.setSize(Number(a.w), Number(a.h), a.mode === 'max' ? 'max' : 'fit'),
  'design.background': (ctl, a) => {
    if (a.color === undefined && a.image === undefined && !a.reset) return openDialog(ctl, 'background')
    ctl.run('slide.background', a)
  },
  'design.ideas': (ctl, a) => {
    ctl.panel = flag(a.open ?? a.value, ctl.panel === 'designer') ? 'designer' : null
    ctl.changed()
  },
  'design.apply': (ctl, a) => {
    const slide = ctl.currentSlide()
    if (!slide) return
    const ideas = designIdeas(slide, ctl.model.size, ctl.model.theme)
    const idea = typeof a.id === 'string' ? ideas.find((x) => x.id === a.id) : ideas[Number(a.index ?? a.value ?? 0)]
    if (!idea) throw new Error(`Diesen Designvorschlag gibt es nicht. Möglich: ${ideas.map((x) => x.id).join(', ')}`)
    applyDesignIdea(ctl.model, slide.id, idea)
    ctl.select([])
  },

  // -------------------------------------------------------------- sections
  'slide.section': (ctl, a) => {
    if (typeof a.name !== 'string') return openDialog(ctl, 'section', { mode: 'add' })
    ctl.model.addSection(a.name.trim() || 'Neuer Abschnitt', String(a.start ?? ctl.slideId))
  },
  'section.add': (ctl, a) => {
    ctl.model.addSection(String(a.name ?? 'Neuer Abschnitt'), String(a.start ?? ctl.slideId))
  },
  'section.rename': (ctl, a) => {
    if (typeof a.name !== 'string') return openDialog(ctl, 'section', { mode: 'rename', id: a.id })
    ctl.model.renameSection(String(a.id), a.name.trim() || 'Abschnitt')
  },
  'section.delete': (ctl, a) => ctl.model.deleteSection(String(a.id), Boolean(a.withSlides)),
  'section.move': (ctl, a) => ctl.model.moveSection(String(a.id), Number(a.dir) < 0 ? -1 : 1),
  'section.collapse': (ctl, a) => {
    const id = String(a.id)
    const on = flag(a.collapsed, ctl.collapsedSections.has(id))
    if (on) ctl.collapsedSections.add(id)
    else ctl.collapsedSections.delete(id)
    ctl.changed()
  },

  'slide.reset': (ctl, a) => {
    // Placeholders back to the place, size and font size of the layout.
    ctl.model.transact(() => ctl.slideTargets(a).forEach((id) => ctl.model.applyLayout(id, ctl.model.slide(id)?.layout ?? 'leer')))
  },

  // ---------------------------------------------------------------- master
  'view.master': (ctl) => {
    if (!ctl.model.hasMasters) {
      if (ctl.readOnly) return
      ctl.model.ensureMasters()
    }
    ctl.stopEditing(false)
    const layout = ctl.currentSlide()?.layout
    if (ctl.panel === 'designer') ctl.panel = null
    ctl.view = 'master'
    ctl.selection = []
    const ids = ctl.model.masterIds()
    const target = layout && ids.includes(layoutSlideId(layout)) ? layoutSlideId(layout) : ids[0]
    ctl.slideId = target
    ctl.selectedSlides = [target]
    ctl.publish()
    ctl.changed()
  },
  'master.close': (ctl) => {
    ctl.leaveMaster()
    ctl.changed()
  },
  'master.addLayout': (ctl, a) => {
    const lid = ctl.model.addLayout(String(a.name ?? 'Eigenes Layout'), String(a.copyOf ?? 'titel-inhalt'))
    if (ctl.view === 'master') ctl.goToSlide(layoutSlideId(lid))
  },
  'master.renameLayout': (ctl, a) => {
    const id = String(a.id ?? ctl.currentSlide()?.layout ?? '')
    if (typeof a.name !== 'string') return openDialog(ctl, 'layoutName', { id })
    ctl.model.renameLayout(id, a.name.trim() || id)
  },
  'master.deleteLayout': (ctl, a) => ctl.model.deleteLayout(String(a.id ?? ctl.currentSlide()?.layout ?? '')),
  'master.addPlaceholder': (ctl, a) => {
    if (ctl.view !== 'master') throw new Error('Platzhalter gibt es nur in der Masteransicht.')
    const role = String(a.role ?? 'body') as 'title' | 'body' | 'image' | 'subtitle'
    const defs: Record<string, Parameters<typeof placeholderElements>[0][number]> = {
      title: { role: 'title', x: 64, y: 40, w: 832, h: 76, fontSize: 36, bold: true, valign: 'middle', hint: 'Titel hinzufügen' },
      subtitle: { role: 'subtitle', x: 64, y: 130, w: 832, h: 50, fontSize: 20, muted: true, hint: 'Untertitel hinzufügen' },
      body: { role: 'body', x: 64, y: 136, w: 832, h: 352, fontSize: 22, list: true, hint: 'Text hinzufügen' },
      image: { role: 'image', x: 424, y: 64, w: 472, h: 412, hint: 'Bild einfügen' },
      ...Object.fromEntries(MASTER_PLACEHOLDERS.map((p) => [p.role, p])),
    }
    const def = defs[role]
    if (!def) throw new Error(`Unbekannter Platzhalter: ${role}`)
    const [el] = placeholderElements([def], ctl.model.size.w, ctl.model.size.h)
    const id = ctl.model.addElement(ctl.slideId, el)
    ctl.select([id])
  },

  // ------------------------------------------------------- footer, numbers
  'insert.footer': (ctl, a) => {
    const keys = ['number', 'text', 'date', 'dateText', 'skipTitle']
    if (!keys.some((k) => a[k] !== undefined)) return openDialog(ctl, 'footer')
    return H['footer.set'](ctl, a)
  },
  'footer.set': (ctl, a) => {
    const patch: Record<string, unknown> = {}
    if (a.number !== undefined) patch.number = Boolean(a.number)
    if (a.text !== undefined) patch.text = String(a.text)
    if (a.date !== undefined) patch.date = a.date === true ? 'auto' : a.date === false ? 'none' : String(a.date)
    if (a.dateText !== undefined) patch.dateText = String(a.dateText)
    if (a.skipTitle !== undefined) patch.skipTitle = Boolean(a.skipTitle)
    ctl.model.setFooter(patch)
  },
  'insert.slideNumber': (ctl, a) => ctl.model.setFooter({ number: flag(a.on ?? a.value, Boolean(ctl.model.footer?.number)) }),
  'insert.date': (ctl, a) => ctl.model.setFooter({ date: flag(a.on ?? a.value, (ctl.model.footer?.date ?? 'none') !== 'none') ? 'auto' : 'none' }),

  // ---------------------------------------------------------------- insert
  'insert.icon': (ctl, a) => {
    if (!a.name) return openDialog(ctl, 'icon')
    return false
  },
  'insert.symbol': (ctl, a) => {
    const ch = (a.char ?? a.value) as string | undefined
    if (!ch) return openDialog(ctl, 'symbol')
    if (ctl.quill && ctl.editingId) {
      const r = ctl.quill.getSelection() ?? { index: Math.max(0, ctl.quill.getLength() - 1), length: 0 }
      ctl.quill.deleteText(r.index, r.length, 'user')
      ctl.quill.insertText(r.index, ch, 'user')
      ctl.quill.setSelection(r.index + ch.length, 0, 'user')
      ctl.changed()
      return
    }
    if (ctl.cellEdit) {
      const { id, r, c } = ctl.cellEdit
      const sid = ctl.model.slideOfElement(id)!
      const t = ctl.model.yCellText(sid, id, r, c)
      if (t) ctl.model.transact(() => t.insert(t.length, ch))
      return
    }
    const el = ctl.textTargets().find((e) => e.type !== 'table')
    if (el) {
      const t = ctl.model.yText(ctl.slideId, el.id)
      if (t) ctl.model.transact(() => t.insert(Math.max(0, t.length - 1), ch))
      return
    }
    ctl.run('insert.text', { text: ch, noEdit: true })
  },
  'insert.video': (ctl, a) => {
    if (!a.src) {
      ctl.pickVideo?.()
      return
    }
    const w0 = Number(a.width ?? 640)
    const h0 = Number(a.height ?? 360)
    const k = Math.min(1, (ctl.model.size.w * 0.6) / w0, (ctl.model.size.h * 0.6) / h0)
    ctl.insert({ type: 'video', x: 0, y: 0, w: Math.round(w0 * k), h: Math.round(h0 * k), rot: 0, src: String(a.src), ...(a.poster ? { poster: String(a.poster) } : {}), natural: { w: w0, h: h0 } }, a)
  },
  'insert.comment': (ctl, a) => {
    if (typeof a.text === 'string' && a.text.trim()) return H.addComment(ctl, a)
    ctl.commentDraft = { slideId: ctl.slideId, elementId: (a.elementId as string | undefined) ?? ctl.selection[0] ?? null }
    ctl.panel = 'comments'
    ctl.changed()
  },

  // ---------------------------------------------------------------- format
  'format.painter': (ctl, a) => {
    if (Array.isArray(a.apply)) return ctl.readOnly ? undefined : applyPainter(ctl, a.apply as string[])
    if (ctl.painter && a.sticky === undefined) {
      ctl.painter = undefined
      ctl.changed()
      return
    }
    const el = ctl.selectedElements()[0]
    if (!el) throw new Error('Zuerst ein Element wählen, dessen Format übertragen werden soll.')
    const style: Record<string, unknown> = {}
    for (const k of PAINT_KEYS) if (el[k] !== undefined) style[k] = el[k]
    for (const k of ['fill', 'stroke'] as const) if (el[k] === null) style[k] = null
    const run = el.paragraphs?.flatMap((p) => p.runs).find((r) => r.text) ?? {}
    const marks: Record<string, unknown> = {}
    for (const k of MARK_KEYS) {
      const v = (run as Record<string, unknown>)[k]
      if (v !== undefined) marks[k] = k === 'size' ? `${v}px` : v
    }
    ctl.painter = { style: style as Partial<SlideElement>, marks, sticky: Boolean(a.sticky) }
    ctl.changed()
  },
  'format.clear': (ctl) => {
    if (ctl.quill && ctl.editingId) {
      const r = ctl.quill.getSelection() ?? { index: 0, length: ctl.quill.getLength() }
      ctl.quill.removeFormat(r.index, r.length || ctl.quill.getLength(), 'user')
      ctl.changed()
      return
    }
    const els = ctl.textTargets()
    ctl.model.transact(() => {
      for (const e of els) {
        const patch: Partial<SlideElement> = { color: undefined, fontFamily: e.placeholder === 'title' ? '$heading' : undefined }
        if (e.type === 'text') Object.assign(patch, { fill: undefined, stroke: undefined })
        ctl.model.updateElement(ctl.slideId, e.id, patch)
        const t = ctl.model.yText(ctl.slideId, e.id)
        if (t) for (const k of MARK_KEYS) formatAll(t, k, null)
      }
    })
  },
  'arrange.quickStyle': (ctl, a) => {
    const id = (a.style ?? a.value) as string | undefined
    if (!id) return openDialog(ctl, 'quickStyle')
    const qs = QUICK_STYLES.find((q) => q.id === id)
    if (!qs) throw new Error(`Unbekanntes Schnellformat: ${id} (${QUICK_STYLES.map((q) => q.id).join(', ')})`)
    const els = ctl.selectedElements().filter((e) => e.type === 'shape' || e.type === 'text')
    if (!els.length) throw new Error('Zuerst eine Form oder ein Textfeld wählen.')
    const props = qs.props(ctl.model.theme)
    ctl.model.transact(() =>
      els.forEach((e) => {
        const p = { ...props }
        if (e.type === 'shape' && e.shape === 'line') {
          delete p.fill
          p.stroke = p.stroke ?? (themeColor(String(props.fill ?? '$text'), ctl.model.theme) || '$text')
        }
        ctl.model.updateElement(ctl.slideId, e.id, p)
      }),
    )
  },
  'review.spelling': (ctl, a) => {
    ctl.spellcheck = flag(a.on ?? a.value, ctl.spellcheck)
    ctl.changed()
  },

  // -------------------------------------------------------------- comments
  addComment: (ctl, a) => {
    const text = String(a.text ?? '').trim()
    if (!text) throw new Error('Der Kommentar ist leer.')
    const draft = ctl.commentDraft
    const slideId = String(a.slideId ?? draft?.slideId ?? ctl.slideId)
    const elementId = (a.elementId as string | null | undefined) !== undefined ? ((a.elementId as string | null) ?? null) : (draft?.elementId ?? ctl.selection[0] ?? null)
    const id = addCommentThread(ctl.model.doc, { slideId, elementId, quote: anchorLabel(ctl, slideId, elementId), user: ctl.user, text, known: knownNames(ctl) })
    ctl.commentDraft = undefined
    ctl.activeComment = id
    ctl.panel = 'comments'
    ctl.changed()
  },
  replyComment: (ctl, a) => {
    replyToComment(ctl.model.doc, String(a.id), ctl.user, String(a.text ?? ''), knownNames(ctl))
  },
  editComment: (ctl, a) => editComment(ctl.model.doc, String(a.id), String(a.text ?? ''), knownNames(ctl)),
  resolveComment: (ctl, a) => {
    setCommentResolved(ctl.model.doc, String(a.id), true, ctl.user)
    if (ctl.activeComment === a.id) ctl.activeComment = null
    ctl.changed()
  },
  reopenComment: (ctl, a) => setCommentResolved(ctl.model.doc, String(a.id), false, ctl.user),
  deleteComment: (ctl, a) => {
    deleteCommentThread(ctl.model.doc, String(a.id))
    if (ctl.activeComment === a.id) ctl.activeComment = null
    ctl.changed()
  },
  setActiveComment: (ctl, a) => {
    const id = a.id ? String(a.id) : null
    ctl.activeComment = id
    if (id) {
      const t = listComments(ctl.model.doc).find((c) => c.id === id)
      if (t && ctl.model.slideIds().includes(t.slideId)) {
        if (ctl.view !== 'normal') ctl.run('view.normal')
        if (ctl.slideId !== t.slideId) ctl.goToSlide(t.slideId)
        if (t.elementId && ctl.model.yElement(t.slideId, t.elementId)) ctl.select([t.elementId])
      }
      ctl.panel = 'comments'
    }
    ctl.changed()
  },
  'review.nextComment': (ctl) => cycleComment(ctl, 1),
  'review.prevComment': (ctl) => cycleComment(ctl, -1),
  'view.comments': (ctl, a) => {
    ctl.panel = flag(a.open ?? a.value, ctl.panel === 'comments') ? 'comments' : null
    if (ctl.panel !== 'comments') ctl.commentDraft = undefined
    ctl.changed()
  },
  'comments.migrate': (ctl) => {
    importShellComments(ctl.model.doc, ctl.model.slideIds())
    ctl.changed()
  },
  'comment.cancel': (ctl) => {
    ctl.commentDraft = undefined
    ctl.changed()
  },

  // ---------------------------------------------------------------- tables
  'table.selectCells': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const clamp = (n: unknown, max: number) => Math.max(0, Math.min(max - 1, Number(n ?? 0)))
    const rows = el.rows ?? 1
    const cols = el.cols ?? 1
    const r0 = clamp(a.r0 ?? a.r, rows)
    const c0 = clamp(a.c0 ?? a.c, cols)
    ctl.tableSel = { id: el.id, r0, c0, r1: clamp(a.r1 ?? r0, rows), c1: clamp(a.c1 ?? c0, cols) }
    if (!ctl.selection.includes(el.id) || ctl.selection.length > 1) {
      ctl.selection = [el.id]
      ctl.publish()
    }
    if (ctl.cellEdit && (ctl.cellEdit.r !== r0 || ctl.cellEdit.c !== c0)) ctl.cellEdit = undefined
    ctl.changed()
  },
  'table.editCell': (ctl, a) => {
    const el = tableTarget(ctl, a)
    if (ctl.readOnly) return
    ctl.stopEditing(false)
    const r = Math.max(0, Math.min((el.rows ?? 1) - 1, Number(a.r ?? 0)))
    const c = Math.max(0, Math.min((el.cols ?? 1) - 1, Number(a.c ?? 0)))
    // A merged cell is edited at its first cell.
    const m = el.merges?.find((x) => r >= x.r && r < x.r + x.rs && c >= x.c && c < x.c + x.cs)
    const rr = m ? m.r : r
    const cc = m ? m.c : c
    ctl.selection = [el.id]
    ctl.tableSel = { id: el.id, r0: rr, c0: cc, r1: rr, c1: cc }
    ctl.cellEdit = { id: el.id, r: rr, c: cc }
    ctl.undo.stopCapturing()
    ctl.publish()
    ctl.changed()
  },
  'table.stopEdit': (ctl) => {
    ctl.cellEdit = undefined
    ctl.undo.stopCapturing()
    ctl.publish(null)
    ctl.changed()
  },
  'table.setCell': (ctl, a) => {
    const el = tableTarget(ctl, a)
    ctl.model.setTableCell(ctl.model.slideOfElement(el.id)!, el.id, Number(a.r), Number(a.c), String(a.text ?? ''))
  },
  'table.insertRow': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const rg = tableRange(ctl, el, { ...a, r0: a.r0 ?? (ctl.tableSel || ctl.cellEdit ? undefined : (el.rows ?? 1) - 1) })
    const at = a.at !== undefined ? Number(a.at) : a.where === 'above' ? rg.r0 : rg.r1 + 1
    ctl.model.tableInsertRows(ctl.model.slideOfElement(el.id)!, el.id, at, Number(a.count ?? 1))
    const after = ctl.model.element(ctl.model.slideOfElement(el.id)!, el.id)!
    const grow = (el.h / Math.max(1, el.rows ?? 1)) * Number(a.count ?? 1)
    ctl.model.updateElement(ctl.model.slideOfElement(el.id)!, el.id, { h: Math.round(el.h + grow) })
    ctl.tableSel = { id: el.id, r0: at, c0: rg.c0, r1: Math.min((after.rows ?? 1) - 1, at), c1: rg.c1 }
    ctl.changed()
  },
  'table.insertCol': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const rg = tableRange(ctl, el, { ...a, c0: a.c0 ?? (ctl.tableSel || ctl.cellEdit ? undefined : (el.cols ?? 1) - 1), r0: a.r0 ?? (ctl.tableSel || ctl.cellEdit ? undefined : 0) })
    const at = a.at !== undefined ? Number(a.at) : a.where === 'left' ? rg.c0 : rg.c1 + 1
    ctl.model.tableInsertCols(ctl.model.slideOfElement(el.id)!, el.id, at, Number(a.count ?? 1))
    ctl.tableSel = { id: el.id, r0: rg.r0, c0: at, r1: rg.r1, c1: at }
    ctl.changed()
  },
  'table.deleteRow': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const rg = tableRange(ctl, el, a)
    const rows = Array.from({ length: rg.r1 - rg.r0 + 1 }, (_, i) => rg.r0 + i)
    if (rows.length >= (el.rows ?? 1)) return ctl.run('edit.delete')
    const sid = ctl.model.slideOfElement(el.id)!
    ctl.model.transact(() => {
      ctl.model.tableDeleteRows(sid, el.id, rows)
      ctl.model.updateElement(sid, el.id, { h: Math.round(el.h - (el.h / Math.max(1, el.rows ?? 1)) * rows.length) })
    })
    ctl.tableSel = undefined
    ctl.cellEdit = undefined
    ctl.changed()
  },
  'table.deleteCol': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const rg = tableRange(ctl, el, a)
    const cols = Array.from({ length: rg.c1 - rg.c0 + 1 }, (_, i) => rg.c0 + i)
    if (cols.length >= (el.cols ?? 1)) return ctl.run('edit.delete')
    ctl.model.tableDeleteCols(ctl.model.slideOfElement(el.id)!, el.id, cols)
    ctl.tableSel = undefined
    ctl.cellEdit = undefined
    ctl.changed()
  },
  'table.merge': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const rg = tableRange(ctl, el, a)
    ctl.model.tableMerge(ctl.model.slideOfElement(el.id)!, el.id, rg.r0, rg.c0, rg.r1, rg.c1)
    ctl.tableSel = { id: el.id, r0: rg.r0, c0: rg.c0, r1: rg.r0, c1: rg.c0 }
    ctl.changed()
  },
  'table.unmerge': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const rg = tableRange(ctl, el, a)
    ctl.model.tableUnmerge(ctl.model.slideOfElement(el.id)!, el.id, rg.r0, rg.c0)
  },
  'table.cellStyle': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const rg = tableRange(ctl, el, a)
    const patch: Record<string, unknown> = {}
    for (const k of ['fill', 'color', 'bold', 'italic', 'align', 'valign']) if (k in a) patch[k] = a[k] === 'none' && k === 'fill' ? null : a[k]
    if (a.reset) for (const k of ['fill', 'color', 'bold', 'italic', 'align', 'valign']) patch[k] = undefined
    ctl.model.tableCellStyle(ctl.model.slideOfElement(el.id)!, el.id, rg, patch)
  },
  'table.style': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const patch: Partial<SlideElement> = {}
    if (a.style !== undefined || a.value !== undefined) patch.tableStyle = String(a.style ?? a.value)
    for (const k of ['headerRow', 'bandRows', 'firstCol', 'lastRow'] as const) if (a[k] !== undefined) patch[k] = Boolean(a[k])
    ctl.model.updateElement(ctl.model.slideOfElement(el.id)!, el.id, patch)
  },
  'table.colWidths': (ctl, a) => {
    const el = tableTarget(ctl, a)
    const w = (a.widths as number[]) ?? []
    const sum = w.reduce((x, y) => x + y, 0) || 1
    ctl.model.setTableColWidths(ctl.model.slideOfElement(el.id)!, el.id, w.map((x) => x / sum))
  },

  // ---------------------------------------------------------------- charts
  'chart.edit': (ctl, a) => {
    const id = String(a.id ?? ctl.selection[0] ?? '')
    const el = ctl.currentSlide()?.elements.find((e) => e.id === id)
    if (!el || el.type !== 'chart') throw new Error('Zuerst ein Diagramm wählen.')
    openDialog(ctl, 'chartData', { id })
  },
  'chart.data': (ctl, a) => {
    const id = String(a.id ?? ctl.selection[0] ?? '')
    const sid = ctl.model.slideOfElement(id)
    const el = sid ? ctl.model.element(sid, id) : undefined
    if (!sid || !el || el.type !== 'chart') throw new Error('Zuerst ein Diagramm wählen.')
    ctl.model.updateElement(sid, id, { chart: checkChart(a.chart) })
  },
  'chart.type': (ctl, a) => {
    const kind = String(a.kind ?? a.value) as ChartData['kind']
    if (!CHART_KINDS.includes(kind)) throw new Error(`Unbekannter Diagrammtyp: ${kind}`)
    const els = ctl.selectedElements().filter((e) => e.type === 'chart')
    if (!els.length) throw new Error('Zuerst ein Diagramm wählen.')
    ctl.model.transact(() => els.forEach((e) => ctl.model.updateElement(ctl.slideId, e.id, { chart: { ...e.chart!, kind } })))
  },

  // ---------------------------------------------------------------- images
  'image.crop': (ctl, a) => {
    const el = imageTarget(ctl, a)
    if (a.crop && typeof a.crop === 'object') {
      if (ctl.readOnly) return
      const c = a.crop as Record<string, number>
      const cl = (v: unknown) => Math.max(0, Math.min(0.9, Number(v ?? 0) || 0))
      let crop = { l: cl(c.l), t: cl(c.t), r: cl(c.r), b: cl(c.b) }
      if (crop.l + crop.r > 0.95) crop = { ...crop, r: 0.95 - crop.l }
      if (crop.t + crop.b > 0.95) crop = { ...crop, b: 0.95 - crop.t }
      const none = !crop.l && !crop.t && !crop.r && !crop.b
      ctl.model.updateElement(ctl.slideId, el.id, { crop: none ? undefined : crop })
      return
    }
    if (ctl.readOnly) return
    ctl.cropId = flag(a.on ?? a.value, ctl.cropId === el.id) ? el.id : undefined
    ctl.undo.stopCapturing()
    ctl.changed()
  },
  'image.replace': (ctl, a) => {
    const el = imageTarget(ctl, a)
    if (!a.src) {
      ctl.pickReplace?.()
      return
    }
    const w0 = Number(a.width ?? el.natural?.w ?? el.w)
    const h0 = Number(a.height ?? el.natural?.h ?? el.h)
    ctl.model.updateElement(ctl.slideId, el.id, { src: String(a.src), crop: undefined, natural: { w: w0, h: h0 }, fit: el.fit === 'contain' ? 'contain' : 'cover' })
  },
  'image.reset': (ctl, a) => {
    const el = imageTarget(ctl, a)
    const patch: Partial<SlideElement> = { crop: undefined, filter: undefined, rot: 0, flipH: undefined, flipV: undefined }
    if (el.natural?.w && el.natural?.h) patch.h = Math.round((el.w * el.natural.h) / el.natural.w)
    ctl.model.updateElement(ctl.slideId, el.id, patch)
    ctl.cropId = undefined
  },
  'image.filter': (ctl, a) => {
    const el = imageTarget(ctl, a)
    const preset = (a.preset ?? a.value) as string | undefined
    let filter: ImageFilter | undefined
    if (preset !== undefined) {
      if (!(preset in FILTERS)) throw new Error(`Unbekannter Filter: ${preset} (${Object.keys(FILTERS).join(', ')})`)
      filter = FILTERS[preset]
    } else {
      filter = { ...(el.filter ?? {}) }
      for (const k of ['grayscale', 'brightness', 'contrast', 'saturate', 'sepia'] as const) if (a[k] !== undefined) filter[k] = Number(a[k])
      for (const k of Object.keys(filter) as (keyof ImageFilter)[]) {
        const neutral = k === 'grayscale' || k === 'sepia' ? 0 : 1
        if (filter[k] === neutral) delete filter[k]
      }
      if (!Object.keys(filter).length) filter = undefined
    }
    ctl.model.updateElement(ctl.slideId, el.id, { filter })
  },

  // ------------------------------------------------------------------ view
  'view.ruler': (ctl, a) => {
    ctl.ruler = flag(a.on ?? a.value, ctl.ruler)
    ctl.changed()
  },
  'view.gridlines': (ctl, a) => {
    ctl.gridlines = flag(a.on ?? a.value, ctl.gridlines)
    ctl.snapToGrid = ctl.gridlines
    ctl.changed()
  },
  'view.snapToGrid': (ctl, a) => {
    ctl.snapToGrid = flag(a.on ?? a.value, ctl.snapToGrid)
    ctl.changed()
  },

  // ------------------------------------------------------------------ show
  'show.setup': (ctl, a) => {
    const keys = ['loop', 'noAnimations', 'useTimings', 'from', 'to', 'penColor']
    if (!keys.some((k) => a[k] !== undefined)) return openDialog(ctl, 'showSetup')
    return H['show.set'](ctl, a)
  },
  'show.set': (ctl, a) => {
    const patch: Record<string, unknown> = {}
    for (const k of ['loop', 'noAnimations', 'useTimings'] as const) if (a[k] !== undefined) patch[k] = Boolean(a[k])
    for (const k of ['from', 'to'] as const) if (a[k] !== undefined) patch[k] = a[k] === null || a[k] === '' ? null : Math.max(1, Math.round(Number(a[k])))
    if (a.penColor !== undefined) patch.penColor = String(a.penColor)
    ctl.model.setShow(patch)
  },
  'show.rehearse': (ctl) => ctl.run('present.start', { from: 0, rehearse: true }),
  'show.saveTimings': (ctl, a) => {
    const times = (a.times as Record<string, number> | undefined) ?? ctl.rehearsal?.times ?? {}
    ctl.model.transact(() => {
      for (const [id, ms] of Object.entries(times)) {
        if (!ctl.model.slides.has(id)) continue
        const adv = { ...(ctl.model.slide(id)?.advance ?? {}), after: Math.max(1000, Math.round(ms / 1000) * 1000) }
        ctl.model.setSlideProps(id, { advance: adv })
      }
      ctl.model.setShow({ useTimings: true })
    })
    ctl.rehearsal = undefined
    if (ctl.dialog?.kind === 'rehearsal') ctl.dialog = undefined
    ctl.changed()
  },
  'show.discardTimings': (ctl) => {
    ctl.rehearsal = undefined
    if (ctl.dialog?.kind === 'rehearsal') ctl.dialog = undefined
    ctl.changed()
  },
  'present.pen': (ctl, a) => {
    if (!ctl.present) return
    const tool = (a.tool ?? a.value) as string | undefined
    const next = tool === 'none' || tool === undefined ? (ctl.present.ink ? undefined : 'pen') : (tool as 'pen' | 'highlighter' | 'eraser')
    ctl.present = { ...ctl.present, ink: next === ctl.present.ink && tool !== undefined ? undefined : next, laser: false, ...(a.color ? { inkColor: String(a.color) } : {}) }
    ctl.changed()
  },
  'present.clearInk': (ctl) => {
    if (!ctl.present) return
    ctl.present = { ...ctl.present, inkReset: Date.now() }
    ctl.changed()
  },
  'present.black': (ctl) => ctl.setBlank('black'),
  'present.white': (ctl) => ctl.setBlank('white'),
  'present.thumbs': (ctl, a) => {
    if (!ctl.present) return
    ctl.present = { ...ctl.present, thumbs: flag(a.on ?? a.value, Boolean(ctl.present.thumbs)) }
    ctl.changed()
  },
  'present.pause': (ctl) => {
    const p = ctl.present
    if (!p?.rehearse) return
    const r = p.rehearse
    ctl.present = {
      ...p,
      rehearse: r.pausedAt ? { ...r, slideStart: r.slideStart + (Date.now() - r.pausedAt), pausedAt: undefined } : { ...r, pausedAt: Date.now() },
    }
    ctl.changed()
  },
  'present.repeat': (ctl) => {
    const p = ctl.present
    if (!p?.rehearse) return
    ctl.present = { ...p, rehearse: { ...p.rehearse, slideStart: Date.now(), pausedAt: undefined } }
    ctl.changed()
  },

  // ---------------------------------------------------------------- dialog
  'dialog.open': (ctl, a) => openDialog(ctl, String(a.kind) as DialogKind, a.args as A | undefined),
  'dialog.close': (ctl) => {
    if (ctl.dialog?.kind === 'rehearsal') ctl.rehearsal = undefined
    ctl.dialog = undefined
    ctl.changed()
  },
}

function openDialogOrThrow(_ctl: SlidesController, msg: string): never {
  throw new Error(msg)
}

function cycleComment(ctl: SlidesController, dir: 1 | -1) {
  const order = new Map(ctl.model.slideIds().map((id, i) => [id, i]))
  const list = listComments(ctl.model.doc)
    .filter((t) => !t.resolved && order.has(t.slideId))
    .sort((a, b) => order.get(a.slideId)! - order.get(b.slideId)! || a.createdAt - b.createdAt)
  if (!list.length) throw new Error('Keine offenen Kommentare')
  const cur = list.findIndex((t) => t.id === ctl.activeComment)
  const next = list[(cur + dir + list.length) % list.length]
  H.setActiveComment(ctl, { id: next.id })
}

export const COMMANDS2 = Object.keys(H)

export function runRound2(ctl: SlidesController, command: string, a: A): boolean {
  const h = H[command]
  if (!h) return false
  const r = h(ctl, a)
  return r !== false
}

export { COMMENT_ORIGIN }
