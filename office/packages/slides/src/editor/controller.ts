import type Quill from 'quill'
import { safeImageSrc, safeLinkUrl } from '../security/url'
import { sanitizeSvgDataUrl } from '../security/svg'
import type { Awareness } from 'y-protocols/awareness'
import * as Y from 'yjs'

import { animPlan } from '../model/anim'
import { listComments } from '../model/comments'
import { AiOrigin, SlidesModel, newId } from '../model/deck'
import { allHaveMark, formatAll, formatParagraphs, paragraphsToPlain, textToParagraphs } from '../model/richtext'
import type { ChartData, DeckSnapshot, ShapeKind, SlideElement, SlideSnapshot, SlideTransition } from '../model/schema'
import { THEMES } from '../model/themes'
import type { BlobStore, OfficeUser } from '../types'
import { COMMANDS2, runRound2 } from './commands2'
import { type AlignMode, alignBoxes, bounds, distributeBoxes } from './geometry'

/*
 * Editor state and commands of one editor instance. React components read
 * the state through subscribe/getVersion; the app shell's ribbon calls
 * run(command, args). Every change to the document goes through the model
 * with this editor's local origin, so each user has their own undo stack.
 */

export interface PresentState {
  index: number
  step: number
  presenter: boolean
  laser: boolean
  blank?: 'black' | 'white'
  startedAt: number
  /** Presenter view in its own browser window. */
  popout?: boolean
  /** Last move went forward (effects of the new step play) or back (they are shown at once). */
  forward?: boolean
  /** When the current slide appeared (ms). */
  enteredAt?: number
  /** Pen, highlighter or eraser over the slide (drawings are not saved). */
  ink?: 'pen' | 'highlighter' | 'eraser'
  inkColor?: string
  /** Rehearse timings: per slide time so far (ms). */
  rehearse?: { times: Record<string, number>; slideStart: number; pausedAt?: number; total: number }
  /** Thumbnail strip in the presenter view. */
  thumbs?: boolean
  /** Changes when the drawings are cleared. */
  inkReset?: number
  /** Show settings applied at start (loop, without animations). */
  loop?: boolean
  noAnimations?: boolean
}

export type DialogKind =
  | 'slideSize'
  | 'footer'
  | 'showSetup'
  | 'theme'
  | 'symbol'
  | 'icon'
  | 'chartData'
  | 'quickStyle'
  | 'rehearsal'
  | 'section'
  | 'background'
  | 'layoutName'

export interface DialogState {
  kind: DialogKind
  args?: Record<string, unknown>
}

export interface TableSel {
  id: string
  r0: number
  c0: number
  r1: number
  c1: number
}

export interface Painter {
  style: Partial<SlideElement>
  marks: Record<string, unknown>
  /** Keep the painter after one use (double click). */
  sticky?: boolean
}

export interface FindState {
  query: string
  replace: string
  matchCase: boolean
  current: number
  replaceOpen: boolean
}

export interface RemotePeer {
  clientId: number
  user: OfficeUser
  slide?: string
  sel: string[]
  editing?: string
  /** Caret inside a text box: element id and Y relative positions (JSON). */
  caret?: { el: string; anchor: unknown; head: unknown; cell?: [number, number] }
}

type Clip = { kind: 'elements'; elements: SlideElement[] } | { kind: 'slides'; slides: SlideSnapshot[] }
let clipboard: Clip | undefined
let pasteCount = 0

export const CLIP_MARK = 'chuk-office-slides:'

export const COMMANDS = [
  'slide.add', 'slide.duplicate', 'slide.delete', 'slide.hide', 'slide.move', 'slide.layout', 'slide.background', 'slide.transition',
  'slide.next', 'slide.prev', 'slide.goto',
  'insert.text', 'insert.shape', 'insert.image', 'insert.table', 'insert.chart', 'insert.icon',
  'edit.select', 'edit.undo', 'edit.redo', 'edit.copy', 'edit.cut', 'edit.paste', 'edit.duplicate', 'edit.delete', 'edit.selectAll', 'edit.deselect', 'edit.nudge', 'edit.text',
  'element.set', 'element.animation', 'element.link',
  'arrange.forward', 'arrange.backward', 'arrange.front', 'arrange.back', 'arrange.group', 'arrange.ungroup',
  'align.left', 'align.center', 'align.right', 'align.top', 'align.middle', 'align.bottom', 'distribute.h', 'distribute.v',
  'text.bold', 'text.italic', 'text.underline', 'text.strike', 'text.size', 'text.grow', 'text.shrink', 'text.color', 'text.font', 'text.align', 'text.list', 'text.autofit', 'text.valign',
  'shape.fill', 'shape.stroke',
  'theme.apply', 'deck.ratio',
  'view.zoom', 'view.zoomIn', 'view.zoomOut', 'view.sorter', 'view.normal', 'view.notes',
  'present.start', 'present.stop', 'present.next', 'present.prev', 'present.goto', 'present.presenter', 'present.laser', 'present.popout',
  'find.open', 'find.close', 'find.set', 'find.next', 'find.prev', 'find.replace', 'find.replaceAll',
] as const

export type CommandName = (typeof COMMANDS)[number]

/** Every command name (round 1 and round 2). */
export const ALL_COMMANDS: string[] = [...COMMANDS, ...COMMANDS2]

/** Commands that do not change the document (allowed in view mode). */
/** Commands a commenter may run (they only write the comment map). */
const COMMENT_COMMANDS = /^(addComment|replyComment|editComment|resolveComment|reopenComment|deleteComment|insert\.comment|view\.comments|comments\.migrate|comment\.cancel)$/
const READ_ONLY = /^(view\.|present\.|find\.(open|close|set|next|prev)|slide\.(next|prev|goto)|edit\.(copy|select|selectAll|deselect)|dialog\.|design\.ideas|animation\.(pane|preview)|transition\.preview|setActiveComment|review\.(prev|next)Comment|table\.selectCells|show\.(rehearse|discardTimings)|section\.collapse|format\.painter$|image\.crop$|master\.close|preview\.|table\.stopEdit|comment\.cancel)/

export class SlidesController {
  readonly model: SlidesModel
  readonly undo: Y.UndoManager
  readonly user: OfficeUser
  readonly awareness: Awareness
  readOnly: boolean
  /** Read only, but comment commands still run (mode 'comment'). */
  commentOnly = false

  slideId = ''
  selection: string[] = []
  selectedSlides: string[] = []
  editingId: string | undefined
  view: 'normal' | 'sorter' | 'master' = 'normal'
  /** Side panel of the editor. */
  panel: 'comments' | 'animations' | 'designer' | null = null
  dialog: DialogState | undefined
  gridlines = false
  ruler = false
  snapToGrid = false
  readonly gridSize = 20
  spellcheck = false
  painter: Painter | undefined
  /** Image in crop mode. */
  cropId: string | undefined
  tableSel: TableSel | undefined
  /** Table cell in edit mode. */
  cellEdit: { id: string; r: number; c: number } | undefined
  activeComment: string | null = null
  /** A comment draft for this element or slide (the panel shows the box). */
  commentDraft: { slideId: string; elementId: string | null } | undefined
  /** Transition or animation preview on the stage. */
  preview: { kind: 'transition' | 'animation'; slideId: string; key: number } | undefined
  collapsedSections = new Set<string>()
  /** Rehearsal result waiting for "save timings?". */
  rehearsal: { times: Record<string, number>; total: number } | undefined
  /** Encrypted blob store of the app (images, video). */
  blobs: BlobStore | undefined
  /** Ask the UI for a video file. */
  pickVideo: (() => void) | undefined
  /** Ask the UI for an image that replaces the selected picture. */
  pickReplace: (() => void) | undefined
  zoom: 'fit' | number = 'fit'
  fitScale = 1
  notesOpen = true
  present: PresentState | undefined
  find: FindState | undefined
  /** Active in-place text editor (set by the stage). */
  quill: Quill | undefined
  /** Ask the UI for a file (image insert). Set by the editor component. */
  pickImage: (() => void) | undefined

  private version = 0
  private deckCache: { v: number; deck: DeckSnapshot } | undefined
  private listeners = new Set<() => void>()
  private disposers: (() => void)[] = []

  constructor(doc: Y.Doc, awareness: Awareness, user: OfficeUser, readOnly = false) {
    this.model = new SlidesModel(doc)
    this.model.localOrigin = { kind: 'user', user: user.id }
    this.user = user
    this.awareness = awareness
    this.readOnly = readOnly
    this.undo = new Y.UndoManager([this.model.deck, this.model.order, this.model.slides], {
      trackedOrigins: new Set<unknown>([this.model.localOrigin, AiOrigin]),
      captureTimeout: 400,
    })
    const bump = () => this.changed()
    doc.on('update', bump)
    awareness.on('change', bump)
    this.undo.on('stack-item-added', bump)
    this.undo.on('stack-item-popped', bump)
    this.disposers.push(
      () => doc.off('update', bump),
      () => awareness.off('change', bump),
    )
    if (!awareness.getLocalState()?.user) awareness.setLocalStateField('user', user)
    const ids = this.model.slideIds()
    this.slideId = ids[0] ?? ''
    this.selectedSlides = this.slideId ? [this.slideId] : []
    this.publish()
  }

  destroy() {
    this.disposers.forEach((d) => d())
    this.undo.destroy()
  }

  // ------------------------------------------------------------ plumbing

  subscribe = (fn: () => void) => {
    this.listeners.add(fn)
    return () => this.listeners.delete(fn)
  }

  getVersion = () => this.version

  /** Slide ids of the current view (master view: master and layouts). */
  viewIds(): string[] {
    return this.view === 'master' ? this.model.masterIds() : this.model.slideIds()
  }

  changed() {
    this.version++
    // Keep the current slide and selection valid after remote changes.
    const ids = this.viewIds()
    if (!ids.includes(this.slideId)) {
      const old = this.slideId
      this.slideId = ids[Math.min(ids.length - 1, Math.max(0, this.lastIndex))] ?? ''
      if (old !== this.slideId) {
        this.selection = []
        this.editingId = undefined
      }
    }
    this.lastIndex = ids.indexOf(this.slideId)
    if (this.selection.length) {
      const els = this.model.yElements(this.slideId)
      const keep = this.selection.filter((id) => els?.has(id))
      if (keep.length !== this.selection.length) {
        this.selection = keep
        if (this.editingId && !keep.includes(this.editingId)) this.editingId = undefined
      }
    }
    this.selectedSlides = this.selectedSlides.filter((id) => ids.includes(id))
    if (!this.selectedSlides.length && this.slideId) this.selectedSlides = [this.slideId]
    if (this.tableSel && !this.selection.includes(this.tableSel.id)) this.tableSel = undefined
    if (this.cellEdit && !this.selection.includes(this.cellEdit.id)) this.cellEdit = undefined
    if (this.cropId && !this.selection.includes(this.cropId)) this.cropId = undefined
    this.listeners.forEach((l) => l())
  }

  private lastIndex = 0

  deck(): DeckSnapshot {
    if (this.deckCache?.v !== this.version) this.deckCache = { v: this.version, deck: this.model.snapshot() }
    return this.deckCache.deck
  }

  private masterCache: { v: number; slides: SlideSnapshot[] } | undefined

  /** Master and layout pseudo slides (master view). */
  masterSlides(): SlideSnapshot[] {
    if (this.masterCache?.v !== this.version) this.masterCache = { v: this.version, slides: this.model.masterIds().map((id) => this.model.slide(id)!).filter(Boolean) }
    return this.masterCache.slides
  }

  /** Slides of the current view. */
  viewSlides(): SlideSnapshot[] {
    return this.view === 'master' ? this.masterSlides() : this.deck().slides
  }

  currentSlide(): SlideSnapshot | undefined {
    return this.viewSlides().find((s) => s.id === this.slideId)
  }

  selectedElements(): SlideElement[] {
    const s = this.currentSlide()
    return s ? s.elements.filter((e) => this.selection.includes(e.id)) : []
  }

  /** Publish slide, selection and editing state to the awareness. */
  publish(caret?: RemotePeer['caret'] | null) {
    const prev = this.awareness.getLocalState()?.slides as { caret?: unknown } | undefined
    const keep = caret === undefined ? (this.editingId || this.cellEdit ? prev?.caret : undefined) : caret
    this.awareness.setLocalStateField('slides', { slide: this.slideId, sel: this.selection, editing: this.editingId ?? (this.cellEdit?.id || null), ...(keep ? { caret: keep } : {}) })
  }

  peers(): RemotePeer[] {
    const out: RemotePeer[] = []
    this.awareness.getStates().forEach((st, clientId) => {
      if (clientId === this.awareness.clientID || !st?.user) return
      const s = st.slides as { slide?: string; sel?: string[]; editing?: string | null; caret?: RemotePeer['caret'] } | undefined
      out.push({ clientId, user: st.user as OfficeUser, slide: s?.slide, sel: s?.sel ?? [], editing: s?.editing ?? undefined, ...(s?.caret ? { caret: s.caret } : {}) })
    })
    return out
  }

  // ------------------------------------------------------------ selection

  goToSlide(id: string, opts: { keepSlides?: boolean } = {}) {
    if (!id) return
    this.stopEditing()
    this.cellEdit = undefined
    if (this.slideId !== id) {
      this.selection = []
      this.tableSel = undefined
      this.cropId = undefined
    }
    this.slideId = id
    if (!opts.keepSlides) this.selectedSlides = [id]
    this.publish()
    this.changed()
  }

  /** Expand to whole groups. */
  expandGroups(ids: string[]): string[] {
    const els = this.currentSlide()?.elements ?? []
    const groups = new Set(els.filter((e) => ids.includes(e.id) && e.group).map((e) => e.group))
    const out = new Set(ids)
    for (const e of els) if (e.group && groups.has(e.group)) out.add(e.id)
    return els.filter((e) => out.has(e.id)).map((e) => e.id)
  }

  select(ids: string[], mode: 'set' | 'toggle' | 'add' = 'set') {
    const want = this.expandGroups(ids)
    if (mode === 'set') this.selection = want
    else if (mode === 'add') this.selection = [...new Set([...this.selection, ...want])]
    else {
      const allIn = want.every((id) => this.selection.includes(id))
      this.selection = allIn ? this.selection.filter((id) => !want.includes(id)) : [...new Set([...this.selection, ...want])]
    }
    if (this.editingId && !this.selection.includes(this.editingId)) this.stopEditing(false)
    this.publish()
    this.changed()
  }

  startEditing(id: string) {
    if (this.readOnly) return
    const el = this.currentSlide()?.elements.find((e) => e.id === id)
    if (!el || (el.type !== 'text' && !(el.type === 'shape' && el.shape !== 'line'))) return
    this.selection = this.expandGroups([id]).includes(id) ? [id] : [id]
    this.editingId = id
    this.undo.stopCapturing()
    this.publish()
    this.changed()
  }

  stopEditing(notify = true) {
    if (!this.editingId) return
    this.editingId = undefined
    this.quill = undefined
    this.undo.stopCapturing()
    this.publish(null)
    if (notify) this.changed()
  }

  // ------------------------------------------------------------- commands

  run(command: string, args?: unknown): void {
    const a = (args ?? {}) as Record<string, unknown>
    const write = !READ_ONLY.test(command)
    if (write && this.readOnly && !(this.commentOnly && COMMENT_COMMANDS.test(command))) return
    // Each command is its own undo step (drags and typing do not come through here).
    if (write) this.undo.stopCapturing()
    if (runRound2(this, command, a)) return
    switch (command as CommandName) {
      case 'slide.add': {
        const idx = this.model.slideIndex(this.slideId)
        const id = this.model.addSlide(String(a.layout ?? 'titel-inhalt'), idx + 1)
        this.goToSlide(id)
        return
      }
      case 'slide.duplicate': {
        const ids = this.slideTargets(a)
        let last: string | undefined
        const end = Math.max(...ids.map((i) => this.model.slideIndex(i)))
        this.model.transact(() => {
          ids.forEach((id, k) => {
            const snap = this.model.slide(id)
            if (snap) last = this.model.insertSlideSnapshot(snap, end + 1 + k, { morph: true })
          })
        })
        if (last) this.goToSlide(last)
        return
      }
      case 'slide.delete': {
        const ids = this.slideTargets(a)
        const all = this.model.slideIds()
        if (ids.length >= all.length) {
          // Keep at least one slide.
          this.model.transact(() => {
            this.model.addSlide('leer')
            this.model.deleteSlides(ids)
          })
        } else this.model.deleteSlides(ids)
        this.lastIndex = Math.max(0, Math.min(...ids.map((i) => all.indexOf(i))) - 0)
        this.changed()
        return
      }
      case 'slide.hide': {
        const ids = this.slideTargets(a)
        const hidden = a.hidden !== undefined ? Boolean(a.hidden) : !this.model.slide(ids[0])?.hidden
        this.model.transact(() => ids.forEach((id) => this.model.setSlideProps(id, { hidden })))
        return
      }
      case 'slide.move': {
        const ids = this.slideTargets(a)
        this.model.moveSlides(ids, Number(a.to ?? 0))
        return
      }
      case 'slide.layout':
        this.model.transact(() => this.slideTargets(a).forEach((id) => this.model.applyLayout(id, String(a.layout))))
        return
      case 'slide.background': {
        const bg = a.reset ? null : { ...(a.color ? { color: String(a.color) } : {}), ...(a.image ? { image: String(a.image) } : {}) }
        const ids = a.all ? this.model.slideIds() : this.slideTargets(a)
        this.model.transact(() => ids.forEach((id) => this.model.setSlideProps(id, { background: bg })))
        return
      }
      case 'slide.transition': {
        const t: SlideTransition = { type: (a.type as SlideTransition['type']) ?? 'fade', duration: Number(a.duration ?? 500), ...(a.dir ? { dir: a.dir as SlideTransition['dir'] } : {}) }
        const ids = a.all ? this.model.slideIds() : this.slideTargets(a)
        this.model.transact(() => ids.forEach((id) => this.model.setSlideProps(id, { transition: t.type === 'none' ? null : t })))
        return
      }
      case 'slide.next':
      case 'slide.prev': {
        const ids = this.model.slideIds()
        const i = ids.indexOf(this.slideId) + (command === 'slide.next' ? 1 : -1)
        if (i >= 0 && i < ids.length) this.goToSlide(ids[i])
        return
      }
      case 'slide.goto': {
        const ids = this.model.slideIds()
        const target = typeof a.id === 'string' ? a.id : ids[Number(a.index ?? 0)]
        if (target) this.goToSlide(target)
        return
      }
      case 'insert.text':
        return this.insert({ type: 'text', x: 0, y: 0, w: 360, h: 60, rot: 0, paragraphs: textToParagraphs(String(a.text ?? 'Text')), fontSize: 24, autofit: 'resize' }, a, true)
      case 'insert.shape': {
        const shape = (a.shape as ShapeKind) ?? 'rect'
        const line = shape === 'line'
        return this.insert(
          {
            type: 'shape',
            shape,
            x: 0,
            y: 0,
            w: line ? 240 : 200,
            h: line ? 0 : shape === 'arrow' ? 100 : 140,
            rot: 0,
            fill: line ? undefined : '$accent',
            ...(line ? { stroke: '$text', strokeWidth: 2 } : { paragraphs: [{ runs: [], align: 'center' as const }] }),
          },
          a,
        )
      }
      case 'insert.image': {
        if (!a.src) {
          this.pickImage?.()
          return
        }
        // Store refs, http(s), blob:, raster data URLs; SVG data URLs come out sanitised.
        const cleanSrc = safeImageSrc(String(a.src), { svg: (u) => sanitizeSvgDataUrl(u) })
        if (!cleanSrc) throw new Error('Diese Bildquelle ist nicht erlaubt.')
        a.src = cleanSrc
        const w0 = Number(a.width ?? 400)
        const h0 = Number(a.height ?? 300)
        const size = this.model.size
        const k = Math.min(1, (size.w * 0.6) / w0, (size.h * 0.6) / h0)
        // An empty image placeholder takes the picture.
        const ph = this.selectedElements().find((e) => e.type === 'image' && !e.src) ?? this.currentSlide()?.elements.find((e) => e.type === 'image' && !e.src)
        if (ph && !a.x) {
          this.model.updateElement(this.slideId, ph.id, { src: String(a.src) })
          this.select([ph.id])
          return
        }
        return this.insert({ type: 'image', x: 0, y: 0, w: Math.round(w0 * k), h: Math.round(h0 * k), rot: 0, src: String(a.src), fit: 'cover' }, a)
      }
      case 'insert.table': {
        const rows = Math.max(1, Number(a.rows ?? 3))
        const cols = Math.max(1, Number(a.cols ?? 3))
        const cells = (a.cells as string[][]) ?? Array.from({ length: rows }, (_, r) => Array.from({ length: cols }, (_, c) => (r === 0 ? `Spalte ${c + 1}` : '')))
        return this.insert({ type: 'table', x: 0, y: 0, w: Math.min(720, cols * 180), h: rows * 40, rot: 0, rows: cells.length, cols: cells[0]?.length ?? cols, cells, fontSize: 16, headerRow: true }, a)
      }
      case 'insert.chart': {
        const chart: ChartData = (a.chart as ChartData) ?? {
          kind: (a.kind as ChartData['kind']) ?? 'bar',
          labels: ['Q1', 'Q2', 'Q3', 'Q4'],
          series: a.kind === 'pie' ? [{ name: 'Anteil', values: [40, 25, 20, 15] }] : [{ name: 'Umsatz', values: [12, 19, 15, 24] }, { name: 'Kosten', values: [8, 11, 10, 13] }],
        }
        return this.insert({ type: 'chart', x: 0, y: 0, w: 480, h: 300, rot: 0, chart }, a)
      }
      case 'insert.icon':
        return this.insert({ type: 'icon', x: 0, y: 0, w: 80, h: 80, rot: 0, icon: String(a.name ?? 'star'), color: '$accent' }, a)

      case 'edit.select': {
        const ids = (a.ids as string[]) ?? []
        const sid = ids[0] ? this.model.slideOfElement(ids[0]) : undefined
        if (sid && sid !== this.slideId) this.goToSlide(sid)
        this.select(ids, (a.mode as 'set' | 'toggle' | 'add') ?? 'set')
        return
      }
      case 'edit.undo':
        this.stopEditing(false)
        this.undo.undo()
        return
      case 'edit.redo':
        this.stopEditing(false)
        this.undo.redo()
        return
      case 'edit.copy':
        this.copy()
        return
      case 'edit.cut':
        this.copy()
        this.deleteSelection()
        return
      case 'edit.paste':
        this.paste(a.clip as Clip | undefined)
        return
      case 'edit.duplicate': {
        if (!this.selection.length) return this.run('slide.duplicate')
        this.copy()
        this.paste()
        return
      }
      case 'edit.delete':
        if (!this.selection.length && a.slides) return this.run('slide.delete')
        this.deleteSelection()
        return
      case 'edit.selectAll':
        this.select(this.currentSlide()?.elements.map((e) => e.id) ?? [])
        return
      case 'edit.deselect':
        this.stopEditing(false)
        this.select([])
        return
      case 'edit.nudge':
        this.moveSelection(Number(a.dx ?? 0), Number(a.dy ?? 0))
        return
      case 'edit.text': {
        const id = String(a.id ?? this.selection[0] ?? '')
        if (a.text !== undefined) {
          const sid = this.model.slideOfElement(id)
          if (sid) this.model.setText(sid, id, textToParagraphs(String(a.text)))
        } else this.startEditing(id)
        return
      }
      case 'element.set': {
        const patch = (a.props ?? a) as Partial<SlideElement>
        const ids = (a.ids as string[]) ?? this.selection
        this.model.transact(() => ids.forEach((id) => this.model.updateElement(this.slideId, id, patch)))
        return
      }
      case 'element.animation':
        return this.setAnimation(String(a.type ?? 'none'), a)
      case 'element.link':
        {
          // One URL check (SEC-12): http, https, mailto, tel, #anchor.
          const link = a.url ? safeLinkUrl(String(a.url)) : undefined
          if (a.url && !link) throw new Error('Dieser Link ist nicht erlaubt (nur http, https, mailto und tel).')
          this.model.transact(() => this.selection.forEach((id) => this.model.updateElement(this.slideId, id, { link: link ?? undefined })))
        }
        return

      case 'arrange.forward':
        return this.model.bringForward(this.slideId, this.selection)
      case 'arrange.backward':
        return this.model.sendBackward(this.slideId, this.selection)
      case 'arrange.front':
        return this.model.bringToFront(this.slideId, this.selection)
      case 'arrange.back':
        return this.model.sendToBack(this.slideId, this.selection)
      case 'arrange.group':
        this.model.group(this.slideId, this.selection)
        return
      case 'arrange.ungroup':
        return this.model.ungroup(this.slideId, this.selection)

      case 'align.left':
      case 'align.center':
      case 'align.right':
      case 'align.top':
      case 'align.middle':
      case 'align.bottom':
        return this.applyMoves(alignBoxes(this.selectionItems(), command.split('.')[1] as AlignMode, this.model.size))
      case 'distribute.h':
      case 'distribute.v':
        return this.applyMoves(distributeBoxes(this.selectionItems(), command === 'distribute.h' ? 'h' : 'v'))

      case 'text.bold':
        return this.toggleMark('bold')
      case 'text.italic':
        return this.toggleMark('italic')
      case 'text.underline':
        return this.toggleMark('underline')
      case 'text.strike':
        return this.toggleMark('strike')
      case 'text.size':
        return this.setTextStyle('size', Number(a.size ?? a))
      case 'text.grow':
      case 'text.shrink': {
        const cur = Number(this.getState().fontSize ?? 18)
        const steps = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 40, 44, 48, 54, 60, 66, 72, 80, 96]
        const next = command === 'text.grow' ? (steps.find((s) => s > cur) ?? cur + 8) : ([...steps].reverse().find((s) => s < cur) ?? Math.max(6, cur - 2))
        return this.setTextStyle('size', next)
      }
      case 'text.color':
        return this.setTextStyle('color', String(a.color ?? a))
      case 'text.font':
        return this.setTextStyle('font', String(a.font ?? a))
      case 'text.align':
        return this.setParagraph('align', a.align === 'left' ? null : (a.align ?? null))
      case 'text.list': {
        const kind = (a.list ?? 'bullet') as string
        const cur = this.getState().list
        return this.setParagraph('list', cur === kind ? null : kind)
      }
      case 'text.autofit':
        this.model.transact(() => this.textTargets().forEach((e) => this.model.updateElement(this.slideId, e.id, { autofit: (a.mode as SlideElement['autofit']) ?? 'shrink' })))
        return
      case 'text.valign':
        this.model.transact(() => this.textTargets().forEach((e) => this.model.updateElement(this.slideId, e.id, { valign: (a.valign as SlideElement['valign']) ?? 'top' })))
        return
      case 'shape.fill':
        this.model.transact(() => this.selection.forEach((id) => this.model.updateElement(this.slideId, id, { fill: a.color === 'none' ? null : String(a.color ?? a) })))
        return
      case 'shape.stroke':
        this.model.transact(() =>
          this.selection.forEach((id) =>
            this.model.updateElement(this.slideId, id, { stroke: a.color === 'none' ? null : String(a.color ?? '$text'), ...(a.width !== undefined ? { strokeWidth: Number(a.width) } : {}) }),
          ),
        )
        return

      case 'theme.apply':
        this.model.applyTheme(String(a.id ?? a.theme ?? a))
        return
      case 'deck.ratio':
        this.model.setRatio(a.ratio === '4:3' ? '4:3' : '16:9')
        return

      case 'view.zoom':
        this.zoom = a.value === 'fit' || a.value === undefined ? 'fit' : Math.max(0.1, Math.min(4, Number(a.value)))
        this.changed()
        return
      case 'view.zoomIn':
      case 'view.zoomOut': {
        const cur = this.zoom === 'fit' ? this.fitScale : this.zoom
        const steps = [0.25, 0.33, 0.5, 0.67, 0.75, 0.9, 1, 1.25, 1.5, 2, 3, 4]
        this.zoom = command === 'view.zoomIn' ? (steps.find((s) => s > cur + 0.01) ?? 4) : ([...steps].reverse().find((s) => s < cur - 0.01) ?? 0.25)
        this.changed()
        return
      }
      case 'view.sorter':
        this.stopEditing(false)
        if (this.view === 'master') this.leaveMaster()
        this.view = 'sorter'
        this.changed()
        return
      case 'view.normal':
        if (this.view === 'master') this.leaveMaster()
        this.view = 'normal'
        this.changed()
        return
      case 'view.notes':
        this.notesOpen = a.open !== undefined ? Boolean(a.open) : !this.notesOpen
        this.changed()
        return

      case 'present.start': {
        this.stopEditing(false)
        if (this.view === 'master') this.leaveMaster()
        this.preview = undefined
        const show = this.model.show ?? {}
        const ids = this.showSlideIds()
        let index = a.from === 'current' ? Math.max(0, ids.indexOf(this.slideId)) : Number(a.from ?? 0)
        if (index < 0 || index >= ids.length) index = 0
        const now = Date.now()
        this.present = {
          index,
          step: 0,
          presenter: Boolean(a.presenter),
          laser: false,
          startedAt: now,
          enteredAt: now,
          forward: true,
          loop: Boolean(show.loop),
          noAnimations: Boolean(show.noAnimations),
          inkColor: show.penColor ?? '#ef4444',
          ...(a.rehearse ? { rehearse: { times: {}, slideStart: now, total: 0 } } : {}),
        }
        this.changed()
        return
      }
      case 'present.stop': {
        const p = this.present
        if (p?.rehearse) {
          const r = this.closeRehearsalSlide(p)
          this.rehearsal = { times: r.times, total: r.total }
          this.dialog = { kind: 'rehearsal' }
        }
        this.present = undefined
        this.changed()
        return
      }
      case 'present.next':
        return this.presentStep(1)
      case 'present.prev':
        return this.presentStep(-1)
      case 'present.goto':
        if (this.present) {
          const n = this.showSlideIds().length
          const index = Math.max(0, Math.min(n - 1, Number(a.index ?? 0)))
          this.enterPresentSlide({ ...this.present, index, step: 0, blank: undefined, forward: true })
        }
        return
      case 'present.presenter':
        if (this.present) {
          this.present = { ...this.present, presenter: a.on !== undefined ? Boolean(a.on) : !this.present.presenter }
          this.changed()
        }
        return
      case 'present.laser':
        if (this.present) {
          this.present = { ...this.present, laser: a.on !== undefined ? Boolean(a.on) : !this.present.laser }
          this.changed()
        }
        return
      case 'present.popout':
        if (this.present) {
          this.present = { ...this.present, popout: a.on !== undefined ? Boolean(a.on) : !this.present.popout, presenter: false }
          this.changed()
        }
        return

      case 'find.open':
        this.find = { query: this.find?.query ?? '', replace: this.find?.replace ?? '', matchCase: false, current: 0, replaceOpen: Boolean(a.replace) }
        this.changed()
        return
      case 'find.close':
        this.find = undefined
        this.changed()
        return
      case 'find.set':
        this.find = { ...(this.find ?? { query: '', replace: '', matchCase: false, current: 0, replaceOpen: false }), ...(a as Partial<FindState>), current: a.query !== undefined ? 0 : (this.find?.current ?? 0) }
        this.changed()
        return
      case 'find.next':
      case 'find.prev':
        return this.findStep(command === 'find.next' ? 1 : -1)
      case 'find.replace':
        return this.replaceCurrent()
      case 'find.replaceAll':
        this.replaceAll(String(a.find ?? this.find?.query ?? ''), String(a.replace ?? this.find?.replace ?? ''), Boolean(a.matchCase ?? this.find?.matchCase))
        return
    }
    throw new Error(`Unbekannter Befehl: ${command}`)
  }

  slideTargets(a: Record<string, unknown>): string[] {
    if (Array.isArray(a.ids)) return a.ids as string[]
    if (typeof a.id === 'string') return [a.id]
    return this.selectedSlides.length ? this.selectedSlides : [this.slideId]
  }

  visibleSlideIds(): string[] {
    const d = this.deck()
    return d.slides.filter((s) => !s.hidden).map((s) => s.id)
  }

  /** Slides of the show: not hidden, inside the range of the show settings. */
  showSlideIds(): string[] {
    const d = this.deck()
    const show = this.model.show
    const from = Math.max(1, Number(show?.from ?? 1))
    const to = Math.min(d.slides.length, Number(show?.to ?? d.slides.length))
    const ids = d.slides.filter((s, i) => !s.hidden && i + 1 >= from && i + 1 <= to).map((s) => s.id)
    return ids.length ? ids : this.visibleSlideIds()
  }

  /** Click steps of a slide in the show (0 when the show runs without animations). */
  presentSteps(slide: SlideSnapshot | undefined): number {
    if (!slide || this.present?.noAnimations) return 0
    return animPlan(slide.elements).steps
  }

  /** Go to a slide in present mode; the rehearsal clock books the time of the slide left. */
  enterPresentSlide(next: PresentState) {
    const p = this.present
    if (!p) return
    let n = next
    if (p.rehearse && next.index !== p.index) n = { ...next, rehearse: this.closeRehearsalSlide(p) }
    if (next.index !== p.index) n = { ...n, enteredAt: Date.now() }
    this.present = n
    this.changed()
  }

  private closeRehearsalSlide(p: PresentState): NonNullable<PresentState['rehearse']> {
    const r = p.rehearse!
    const id = this.showSlideIds()[p.index]
    const now = r.pausedAt ?? Date.now()
    const spent = Math.max(0, now - r.slideStart)
    const times = { ...r.times, [id]: (r.times[id] ?? 0) + spent }
    return { times, slideStart: Date.now(), total: r.total + spent }
  }

  /** Leave the master view (back to the first slide). */
  leaveMaster() {
    if (this.view !== 'master') return
    this.view = 'normal'
    this.selection = []
    this.editingId = undefined
    const ids = this.model.slideIds()
    this.slideId = ids[0] ?? ''
    this.selectedSlides = this.slideId ? [this.slideId] : []
    this.publish()
  }

  /** Set the animation of the selected elements (none removes it). */
  setAnimation(type: string, a: Record<string, unknown> = {}) {
    const els = this.currentSlide()?.elements ?? []
    let order = Math.max(0, ...els.map((e) => e.anim?.order ?? 0))
    const ids = Array.isArray(a.ids) ? (a.ids as string[]) : this.selection
    if (!ids.length) throw new Error('Zuerst ein Element auf der Folie wählen.')
    this.model.transact(() =>
      ids.forEach((id) => {
        const el = els.find((e) => e.id === id)
        if (!el) return
        if (type === 'none') this.model.updateElement(this.slideId, id, { anim: undefined })
        else {
          const prev = el.anim
          const anim = { ...(prev ?? {}), type, order: prev?.order ?? ++order } as NonNullable<SlideElement['anim']>
          if (a.dir) anim.dir = a.dir as NonNullable<SlideElement['anim']>['dir']
          else if (prev?.type !== type) delete anim.dir
          if (prev && prev.type !== type) delete anim.duration
          this.model.updateElement(this.slideId, id, { anim })
        }
      }),
    )
  }

  insert(el: Omit<SlideElement, 'id' | 'z'>, a: Record<string, unknown>, edit = false) {
    const size = this.model.size
    const x = a.x !== undefined ? Number(a.x) : Math.round((size.w - el.w) / 2)
    const y = a.y !== undefined ? Number(a.y) : Math.round((size.h - el.h) / 2)
    const id = this.model.addElement(this.slideId, { ...el, x, y, ...(a.props as object) })
    this.selection = [id]
    this.publish()
    if (edit && !a.noEdit) this.startEditing(id)
    else this.changed()
  }

  private selectionItems() {
    return this.selectedElements().map((e) => ({ id: e.id, box: bounds(e) }))
  }

  private applyMoves(moves: Map<string, { dx: number; dy: number }>) {
    const els = this.selectedElements()
    this.model.transact(() => {
      for (const e of els) {
        const m = moves.get(e.id)
        if (m && (m.dx || m.dy)) this.model.updateElement(this.slideId, e.id, { x: Math.round((e.x + m.dx) * 100) / 100, y: Math.round((e.y + m.dy) * 100) / 100 })
      }
    })
  }

  moveSelection(dx: number, dy: number) {
    const els = this.selectedElements()
    if (!els.length) return
    this.model.transact(() => els.forEach((e) => this.model.updateElement(this.slideId, e.id, { x: e.x + dx, y: e.y + dy })))
  }

  deleteSelection() {
    if (!this.selection.length) return
    this.stopEditing(false)
    this.model.deleteElements(this.slideId, this.selection)
    this.selection = []
    this.publish()
    this.changed()
  }

  copy(): Clip | undefined {
    if (this.selection.length) clipboard = { kind: 'elements', elements: structuredClone(this.selectedElements()) }
    else {
      const d = this.deck()
      clipboard = { kind: 'slides', slides: structuredClone(d.slides.filter((s) => this.selectedSlides.includes(s.id))) }
    }
    pasteCount = 0
    return clipboard
  }

  clipboardText(): string {
    const c = this.copy()
    return CLIP_MARK + JSON.stringify(c)
  }

  paste(clip?: Clip) {
    const c = clip ?? clipboard
    if (!c || this.readOnly) return
    if (c.kind === 'slides') {
      const at = this.model.slideIndex(this.slideId) + 1
      let last: string | undefined
      this.model.transact(() => c.slides.forEach((s, i) => (last = this.model.insertSlideSnapshot(s, at + i))))
      if (last) this.goToSlide(last)
      return
    }
    pasteCount++
    const off = 16 * pasteCount
    const groups = new Map<string, string>()
    const ids: string[] = []
    this.model.transact(() => {
      for (const e of c.elements) {
        const { id: _id, z: _z, ...rest } = e
        if (rest.group) {
          if (!groups.has(rest.group)) groups.set(rest.group, newId('g'))
          rest.group = groups.get(rest.group)
        }
        ids.push(this.model.addElement(this.slideId, { ...rest, x: e.x + off, y: e.y + off }))
      }
    })
    this.selection = ids
    this.publish()
    this.changed()
  }

  // ------------------------------------------------------------------ text

  /** Elements a text command applies to: the edited one, or the selected text boxes and shapes. */
  textTargets(): SlideElement[] {
    return this.selectedElements().filter((e) => e.type === 'text' || (e.type === 'shape' && e.shape !== 'line') || e.type === 'table')
  }

  toggleMark(mark: 'bold' | 'italic' | 'underline' | 'strike') {
    if (this.quill && this.editingId) {
      const f = this.quill.getFormat()
      this.quill.format(mark, !f[mark], 'user')
      this.changed()
      return
    }
    const els = this.textTargets()
    if (!els.length) return
    const on = !els.every((e) => (mark === 'bold' && e.bold) || allHaveMark(e.paragraphs, mark))
    this.model.transact(() => {
      for (const e of els) {
        if (mark === 'bold' && (e.bold || e.type === 'table')) this.model.updateElement(this.slideId, e.id, { bold: on })
        const t = this.model.yText(this.slideId, e.id)
        if (t) formatAll(t, mark, on ? true : null)
      }
    })
  }

  private setTextStyle(key: 'size' | 'color' | 'font', value: number | string) {
    if (this.quill && this.editingId) {
      const range = this.quill.getSelection()
      if (range && range.length > 0) {
        this.quill.format(key, key === 'size' ? `${value}px` : value, 'user')
        this.changed()
        return
      }
    }
    const els = this.editingId ? this.selectedElements().filter((e) => e.id === this.editingId) : this.textTargets()
    const prop = key === 'size' ? 'fontSize' : key === 'color' ? 'color' : 'fontFamily'
    this.model.transact(() => {
      for (const e of els) {
        this.model.updateElement(this.slideId, e.id, { [prop]: value } as Partial<SlideElement>)
        const t = this.model.yText(this.slideId, e.id)
        if (t) formatAll(t, key, null)
      }
    })
  }

  private setParagraph(key: 'align' | 'list', value: unknown) {
    if (this.quill && this.editingId) {
      this.quill.format(key, value, 'user')
      this.changed()
      return
    }
    this.model.transact(() => {
      for (const e of this.textTargets()) {
        const t = this.model.yText(this.slideId, e.id)
        if (!t) continue
        if (!t.length) t.insert(0, '\n')
        formatParagraphs(t, key, value)
      }
    })
  }

  // ------------------------------------------------------------------ find

  findMatches(query = this.find?.query ?? '', matchCase = this.find?.matchCase ?? false) {
    const out: { slideId: string; elementId: string; cell?: [number, number]; offset: number; length: number }[] = []
    if (!query) return out
    const q = matchCase ? query : query.toLowerCase()
    const scan = (text: string, push: (offset: number) => void) => {
      const t = matchCase ? text : text.toLowerCase()
      let i = t.indexOf(q)
      while (i >= 0) {
        push(i)
        i = t.indexOf(q, i + q.length)
      }
    }
    for (const s of this.deck().slides) {
      for (const e of s.elements) {
        if (e.paragraphs) scan(paragraphsToPlain(e.paragraphs), (offset) => out.push({ slideId: s.id, elementId: e.id, offset, length: query.length }))
        if (e.cells)
          e.cells.forEach((row, r) =>
            row.forEach((cell, c) => scan(cell, (offset) => out.push({ slideId: s.id, elementId: e.id, cell: [r, c], offset, length: query.length }))),
          )
      }
    }
    return out
  }

  private findStep(dir: number) {
    if (!this.find) return
    const m = this.findMatches()
    if (!m.length) return
    const cur = (this.find.current + dir + m.length) % m.length
    this.find = { ...this.find, current: cur }
    const hit = m[cur]
    if (hit.slideId !== this.slideId) this.goToSlide(hit.slideId)
    this.select([hit.elementId])
  }

  private replaceCurrent() {
    if (!this.find?.query) return
    const m = this.findMatches()
    const hit = m[Math.min(this.find.current, m.length - 1)]
    if (!hit) return
    this.model.transact(() => this.replaceHit(hit, this.find!.replace))
    this.find = { ...this.find, current: Math.max(0, Math.min(this.find.current, m.length - 2)) }
    this.changed()
  }

  private replaceHit(hit: ReturnType<SlidesController['findMatches']>[number], replacement: string) {
    if (hit.cell) {
      const el = this.model.element(hit.slideId, hit.elementId)
      const cell = el?.cells?.[hit.cell[0]]?.[hit.cell[1]] ?? ''
      this.model.setTableCell(hit.slideId, hit.elementId, hit.cell[0], hit.cell[1], cell.slice(0, hit.offset) + replacement + cell.slice(hit.offset + hit.length))
      return
    }
    const t = this.model.yText(hit.slideId, hit.elementId)
    if (!t) return
    const delta = t.toDelta() as { insert: string; attributes?: Record<string, unknown> }[]
    let pos = 0
    let attrs: Record<string, unknown> | undefined
    for (const op of delta) {
      if (typeof op.insert === 'string' && pos + op.insert.length > hit.offset) {
        attrs = op.attributes
        break
      }
      pos += typeof op.insert === 'string' ? op.insert.length : 1
    }
    t.delete(hit.offset, hit.length)
    if (replacement) t.insert(hit.offset, replacement, attrs ?? {})
  }

  /** Replace every match. Returns the number of replacements. */
  replaceAll(query: string, replacement: string, matchCase = false): number {
    const m = this.findMatches(query, matchCase)
    if (!m.length) return 0
    this.model.transact(() => {
      // Back to front so offsets stay valid.
      for (const hit of [...m].reverse()) this.replaceHit(hit, replacement)
    })
    return m.length
  }

  // --------------------------------------------------------------- present

  private presentStep(dir: 1 | -1) {
    const p = this.present
    if (!p) return
    if (p.blank) {
      this.present = { ...p, blank: undefined }
      this.changed()
      return
    }
    const ids = this.showSlideIds()
    const slide = this.deck().slides.find((s) => s.id === ids[p.index])
    const steps = this.presentSteps(slide)
    if (dir === 1) {
      if (p.step < steps) this.present = { ...p, step: p.step + 1, forward: true }
      else if (p.index < ids.length - 1) return this.enterPresentSlide({ ...p, index: p.index + 1, step: 0, forward: true })
      else if (p.loop) return this.enterPresentSlide({ ...p, index: 0, step: 0, forward: true })
      else return
    } else {
      if (p.step > 0) this.present = { ...p, step: p.step - 1, forward: false }
      else if (p.index > 0) {
        const prev = this.deck().slides.find((s) => s.id === ids[p.index - 1])
        return this.enterPresentSlide({ ...p, index: p.index - 1, step: this.presentSteps(prev), forward: false })
      } else return
    }
    this.changed()
  }

  setBlank(kind: 'black' | 'white') {
    if (!this.present) return
    this.present = { ...this.present, blank: this.present.blank === kind ? undefined : kind }
    this.changed()
  }

  // ----------------------------------------------------------------- state

  getState(): Record<string, unknown> {
    const els = this.selectedElements()
    const first = els[0]
    const editing = this.editingId !== undefined
    let fmt: Record<string, unknown> = {}
    if (editing && this.quill) {
      try {
        // getFormat() without a range calls getSelection(true), which focuses the
        // editor: reading the toolbar state must never take the focus away (e.g.
        // from a comment box). Use the current or the last saved range instead.
        const q = this.quill as unknown as { getSelection(focus?: boolean): { index: number; length: number } | null; selection?: { savedRange?: { index: number; length: number } } }
        const r = q.getSelection(false) ?? q.selection?.savedRange ?? { index: 0, length: 0 }
        fmt = this.quill.getFormat(r.index, r.length) as Record<string, unknown>
      } catch {
        fmt = {}
      }
    } else if (first?.paragraphs) {
      const runs = first.paragraphs.flatMap((p) => p.runs).filter((r) => r.text)
      const all = (k: 'bold' | 'italic' | 'underline' | 'strike') => runs.length > 0 && runs.every((r) => r[k])
      fmt = { bold: all('bold') || first.bold, italic: all('italic'), underline: all('underline'), strike: all('strike'), align: first.paragraphs[0]?.align, list: first.paragraphs[0]?.list }
      const size = runs[0]?.size
      if (size) fmt.size = `${size}px`
    }
    if (editing && first?.bold) fmt.bold = true
    const d = this.deck()
    const idx = d.slides.findIndex((s) => s.id === this.slideId)
    const cur = this.currentSlide()
    return {
      slideId: this.slideId,
      slideIndex: idx,
      slideCount: d.slides.length,
      selection: [...this.selection],
      selectionTypes: [...new Set(els.map((e) => e.type))],
      selectedSlides: [...this.selectedSlides],
      editingText: editing,
      bold: Boolean(fmt.bold),
      italic: Boolean(fmt.italic),
      underline: Boolean(fmt.underline),
      strike: Boolean(fmt.strike),
      align: (fmt.align as string) ?? 'left',
      list: (fmt.list as string) ?? null,
      fontSize: fmt.size ? parseFloat(String(fmt.size)) : (first?.fontSize ?? (first ? 18 : undefined)),
      fontFamily: first?.fontFamily ?? d.theme.bodyFont,
      color: (fmt.color as string) ?? first?.color,
      fill: first?.fill,
      autofit: first?.autofit,
      layout: cur?.layout,
      hidden: cur?.hidden,
      transition: cur?.transition?.type ?? 'none',
      transitionDuration: (cur?.transition?.duration ?? 500) / 1000,
      transitionDir: cur?.transition?.dir ?? null,
      advanceOnClick: cur?.advance?.onClick !== false,
      advanceAfter: cur?.advance?.after !== undefined ? cur.advance.after / 1000 : null,
      animation: first?.anim?.type ?? 'none',
      animationStart: first?.anim?.start ?? 'onClick',
      animationDuration: first?.anim ? (first.anim.duration ?? (first.anim.type === 'appear' || first.anim.type === 'disappear' ? 0 : first.anim.type === 'pulse' || first.anim.type === 'spin' ? 800 : 500)) / 1000 : null,
      animationDelay: first?.anim ? (first.anim.delay ?? 0) / 1000 : null,
      animationDir: first?.anim?.dir ?? null,
      animationPane: this.panel === 'animations',
      commentsPane: this.panel === 'comments',
      designerOpen: this.panel === 'designer',
      panel: this.panel,
      dialog: this.dialog?.kind ?? null,
      gridlines: this.gridlines,
      ruler: this.ruler,
      snapToGrid: this.snapToGrid,
      spellcheck: this.spellcheck,
      painter: Boolean(this.painter),
      cropping: this.cropId ?? null,
      tableSel: this.tableSel ? { ...this.tableSel } : null,
      cellEditing: this.cellEdit ? { ...this.cellEdit } : null,
      masterView: this.view === 'master',
      sections: this.model.sections().map((x) => ({ id: x.id, name: x.name, start: x.start, slides: this.model.sectionSlides(x.id).length })),
      section: this.view === 'master' ? null : (this.model.sectionOf(this.slideId)?.name ?? null),
      footer: this.model.footer ?? null,
      show: this.model.show ?? null,
      layouts: this.model.layouts(),
      presenterView: Boolean(this.present?.presenter || this.present?.popout),
      rehearsing: Boolean(this.present?.rehearse),
      ink: this.present?.ink ?? null,
      activeComment: this.activeComment,
      comments: listComments(this.model.doc).map((c) => ({
        id: c.id,
        author: c.author,
        text: c.text,
        resolved: c.resolved,
        replies: c.replies.length,
        slideId: c.slideId,
        elementId: c.elementId,
        anchored: Boolean(c.elementId && this.model.slideOfElement(c.elementId)),
      })),
      theme: d.theme.id,
      themes: THEMES.map((t) => t.id),
      ratio: d.size.ratio,
      zoom: this.zoom === 'fit' ? this.fitScale : this.zoom,
      zoomFit: this.zoom === 'fit',
      view: this.view,
      notesOpen: this.notesOpen,
      presenting: Boolean(this.present),
      findOpen: Boolean(this.find),
      canUndo: this.undo.canUndo(),
      canRedo: this.undo.canRedo(),
      readOnly: this.readOnly,
      canComment: !this.readOnly || this.commentOnly,
    }
  }

  getStatus(): Record<string, string | number> {
    const d = this.deck()
    const idx = d.slides.findIndex((s) => s.id === this.slideId)
    if (this.view === 'master') {
      const cur = this.currentSlide()
      return { slide: idx + 1, slides: d.slides.length, text: `Folienmaster: ${cur?.name ?? ''}`, selected: this.selection.length }
    }
    return { slide: idx + 1, slides: d.slides.length, text: `Folie ${idx + 1} von ${d.slides.length}`, selected: this.selection.length }
  }
}
