import { Extension, Mark, mergeAttributes } from '@tiptap/core'
import { Plugin, PluginKey, TextSelection, type EditorState, type Transaction } from '@tiptap/pm/state'
import { Fragment, Slice, type Mark as PMMark, type MarkType, type Node as PMNode, type ResolvedPos, type Schema } from '@tiptap/pm/model'
import { AddMarkStep, AttrStep, Mapping, RemoveMarkStep, ReplaceAroundStep, ReplaceStep, type Step } from '@tiptap/pm/transform'
import { ySyncPluginKey } from '@tiptap/y-tiptap'

/*
 * Suggestion mode (track changes).
 *
 * Inline: inserted text gets an `insertion` mark, deleted text stays with a
 * `deletion` mark, changed formatting gets a `formatChange` mark that keeps
 * the marks from before. Block level (attribute `sug` on the block):
 * `insert` (image, table, rule, row … added), `delete` (removed), `split`
 * (a new paragraph: the boundary before it was added), `join` (the boundary
 * before it was removed), `format` (paragraph style or attributes changed;
 * the old type and attributes are kept).
 */

export interface SuggestionAuthor {
  id: string
  name: string
  color: string
  kind: 'user' | 'ai'
}

/** edit, suggest (track changes), comment (comments only), view (read only). */
export type SuggestionMode = 'edit' | 'suggest' | 'view' | 'comment'

export const SKIP_SUGGESTION = 'skipSuggestion'

export type BlockSugType = 'insert' | 'delete' | 'split' | 'join' | 'format'

export interface BlockSug {
  id: string
  type: BlockSugType
  authorId: string
  author: string
  color: string | null
  time: number
  kind: 'user' | 'ai'
  /** format: the block before the change. */
  before?: { type: string; attrs: Record<string, unknown> }
}

const suggestionAttrs = () => ({
  id: { default: null, parseHTML: (el: HTMLElement) => el.getAttribute('data-sid') },
  authorId: { default: null, parseHTML: (el: HTMLElement) => el.getAttribute('data-author-id') },
  author: { default: '', parseHTML: (el: HTMLElement) => el.getAttribute('data-author') ?? '' },
  color: { default: null, parseHTML: (el: HTMLElement) => el.getAttribute('data-color') },
  time: { default: 0, parseHTML: (el: HTMLElement) => Number(el.getAttribute('data-time') || 0) },
  kind: { default: 'user', parseHTML: (el: HTMLElement) => el.getAttribute('data-kind') ?? 'user' },
})

function renderAttrs(attrs: Record<string, unknown>) {
  return {
    'data-sid': attrs.id,
    'data-author-id': attrs.authorId,
    'data-author': attrs.author,
    'data-color': attrs.color,
    'data-time': attrs.time,
    'data-kind': attrs.kind,
    title: `${attrs.author || ''}`,
  }
}

export const Insertion = Mark.create({
  name: 'insertion',
  inclusive: false,
  excludes: '',
  addAttributes: suggestionAttrs,
  parseHTML: () => [{ tag: 'ins[data-sid]' }],
  renderHTML({ mark }) {
    return ['ins', mergeAttributes(renderAttrs(mark.attrs), { class: 'od-ins' }), 0]
  },
})

export const Deletion = Mark.create({
  name: 'deletion',
  inclusive: false,
  excludes: '',
  addAttributes: suggestionAttrs,
  parseHTML: () => [{ tag: 'del[data-sid]' }],
  renderHTML({ mark }) {
    return ['del', mergeAttributes(renderAttrs(mark.attrs), { class: 'od-del' }), 0]
  },
})

/** Changed character formatting. `before`: the marks (JSON) the text had before. */
export const FormatChange = Mark.create({
  name: 'formatChange',
  inclusive: false,
  excludes: '',
  addAttributes: () => ({ ...suggestionAttrs(), before: { default: null, parseHTML: () => null } }),
  parseHTML: () => [{ tag: 'span[data-fmt-sid]' }],
  renderHTML({ mark }) {
    return ['span', { 'data-fmt-sid': mark.attrs.id, class: 'od-fmt', title: `${mark.attrs.author || ''}: Formatierung` }, 0]
  },
})

const SUG_MARKS = new Set(['insertion', 'deletion', 'formatChange'])
/** Attributes that are bookkeeping, not formatting. */
const META_ATTRS = new Set(['bid', 'sug'])

export function newSuggestionId(): string {
  return 's' + Math.random().toString(36).slice(2, 10)
}

function makeAttrs(author: SuggestionAuthor) {
  return { id: newSuggestionId(), authorId: author.id, author: author.name, color: author.color, time: Date.now(), kind: author.kind }
}

function blockSug(type: BlockSugType, author: SuggestionAuthor, extra: Partial<BlockSug> = {}): BlockSug {
  return { ...makeAttrs(author), type, ...extra } as BlockSug
}

/** Attrs of an adjacent suggestion mark of the same type and author, so typing extends one suggestion. */
function adjacentAttrs($pos: ResolvedPos, type: MarkType, author: SuggestionAuthor) {
  for (const n of [$pos.nodeBefore, $pos.nodeAfter]) {
    const m = n?.marks.find((mk) => mk.type === type && mk.attrs.authorId === author.id)
    if (m) return m.attrs
  }
  return null
}

function isOwnBlockInsert(n: PMNode, author: SuggestionAuthor) {
  const s = n.attrs.sug as BlockSug | null
  return !!s && s.authorId === author.id && (s.type === 'insert' || s.type === 'split')
}

function mapFragment(frag: Fragment, fn: (node: PMNode) => PMNode | null, author: SuggestionAuthor): Fragment {
  const out: PMNode[] = []
  frag.forEach((child) => {
    if (child.isInline) {
      const r = fn(child)
      if (r) out.push(r)
    } else if (!child.isTextblock && isOwnBlockInsert(child, author) && child.attrs.sug?.type === 'insert') {
      // Own inserted object: deleting it removes it for real.
    } else {
      out.push(child.copy(mapFragment(child.content, fn, author)))
    }
  })
  return Fragment.fromArray(out)
}

function hasInline(frag: Fragment): boolean {
  let found = false
  frag.descendants((n) => {
    if (n.isInline) found = true
    return !found
  })
  return found
}

/** Blocks that are tracked as a whole when added or removed (not text blocks). */
function isObjectBlock(n: PMNode) {
  return n.isBlock && !n.isTextblock && 'sug' in n.attrs && !['bulletList', 'orderedList', 'taskList', 'listItem', 'taskItem', 'blockquote'].includes(n.type.name)
}

function hasObject(frag: Fragment): boolean {
  let found = false
  frag.descendants((n) => {
    if (isObjectBlock(n)) found = true
    return !found
  })
  return found
}

function cleanAttrs(attrs: Record<string, unknown>) {
  const out: Record<string, unknown> = {}
  for (const [k, v] of Object.entries(attrs)) if (!META_ATTRS.has(k)) out[k] = v
  return out
}

function sameAttrs(a: Record<string, unknown>, b: Record<string, unknown>) {
  const ka = Object.keys(a)
  if (ka.length !== Object.keys(b).length) return false
  return ka.every((k) => JSON.stringify(a[k] ?? null) === JSON.stringify(b[k] ?? null))
}

interface TrackedStep {
  step: Step
  docBefore: PMNode
  tracked: boolean
}

/** Text block that ends right before `pos` (a block start), or null. Returns its content end. */
function prevTextblockEnd(doc: PMNode, pos: number): number | null {
  let end: number | null = null
  doc.nodesBetween(0, pos, (n, p) => {
    if (n.isTextblock) {
      if (p + n.nodeSize <= pos) end = p + n.nodeSize - 1
      return false
    }
    return true
  })
  return end
}

/** Is the boundary deleted by [from,to) in `doc` a join of two non-empty text blocks? */
function isTextJoin(doc: PMNode, from: number, to: number): boolean {
  const $a = doc.resolve(from)
  const $b = doc.resolve(to)
  if (!$a.parent.isTextblock || !$b.parent.isTextblock || $a.sameParent($b)) return false
  return $a.parent.content.size > 0 && $b.parent.content.size > 0
}

/**
 * Turn the changes of `trs` into suggestions. Deleting or undoing own
 * suggested content removes it for real.
 */
export function suggestTransaction(
  trs: readonly Transaction[],
  oldState: EditorState,
  newState: EditorState,
  author: SuggestionAuthor,
): Transaction | null {
  const schema = newState.schema
  const insType = schema.marks.insertion
  const delType = schema.marks.deletion
  const fmtType = schema.marks.formatChange
  if (!insType || !delType) return null
  const all: TrackedStep[] = []
  for (const t of trs) {
    const tracked = t.docChanged && !t.getMeta(SKIP_SUGGESTION) && !t.getMeta(ySyncPluginKey)?.isChangeOrigin && !t.getMeta('suggestionApplied')
    t.steps.forEach((step, i) => all.push({ step, docBefore: t.docs[i], tracked }))
  }
  if (!all.some((s) => s.tracked)) return null
  const maps = all.map((s) => s.step.getMap())

  const ins: { from: number; to: number }[] = []
  const dels: { slice: Slice; pos: number; from: number; to: number; join: boolean }[] = []
  const fmts: { from: number; to: number; before: PMMark[] }[] = []
  const blockFmts: { pos: number; type: string; attrs: Record<string, unknown> }[] = []
  all.forEach((s, i) => {
    if (!s.tracked) return
    const rest = new Mapping(maps.slice(i + 1))
    if (s.step instanceof ReplaceStep) {
      const step = s.step as ReplaceStep & { from: number; to: number; slice: Slice }
      if (step.slice.size > 0) {
        const a = rest.map(step.from, 1)
        const b = rest.map(step.from + step.slice.size, -1)
        if (b > a) ins.push({ from: a, to: b })
      }
      if (step.to > step.from) {
        dels.push({ slice: s.docBefore.slice(step.from, step.to), pos: rest.map(step.from, -1), from: step.from, to: step.to, join: isTextJoin(s.docBefore, step.from, step.to) })
      }
    } else if ((s.step instanceof AddMarkStep || s.step instanceof RemoveMarkStep) && fmtType) {
      const step = s.step as (AddMarkStep | RemoveMarkStep) & { from: number; to: number; mark: PMMark }
      if (SUG_MARKS.has(step.mark.type.name)) return
      const m0 = new Mapping(maps.slice(i))
      s.docBefore.nodesBetween(step.from, step.to, (n, p) => {
        if (!n.isText) return true
        const from = Math.max(p, step.from)
        const to = Math.min(p + n.nodeSize, step.to)
        if (to > from) fmts.push({ from: m0.map(from, 1), to: m0.map(to, -1), before: n.marks.filter((m) => !SUG_MARKS.has(m.type.name)) as PMMark[] })
        return false
      })
    } else if (s.step instanceof AttrStep) {
      const step = s.step as AttrStep & { pos: number; attr: string }
      if (META_ATTRS.has(step.attr)) return
      const n = s.docBefore.nodeAt(step.pos)
      if (n?.isTextblock) blockFmts.push({ pos: new Mapping(maps.slice(i)).map(step.pos, 1), type: n.type.name, attrs: cleanAttrs(n.attrs) })
    } else if (s.step instanceof ReplaceAroundStep) {
      const step = s.step as ReplaceAroundStep & { from: number; to: number; gapFrom: number; gapTo: number }
      const m0 = new Mapping(maps.slice(i))
      s.docBefore.nodesBetween(step.from, step.to, (n, p) => {
        if (n.isTextblock) {
          if (p >= step.from) blockFmts.push({ pos: m0.map(p, 1), type: n.type.name, attrs: cleanAttrs(n.attrs) })
          return false
        }
        return true
      })
    }
  })
  if (!ins.length && !dels.length && !fmts.length && !blockFmts.length) return null

  const tr = newState.tr
  // 1. Insertions: marks on inline content.
  for (const r of ins) {
    const attrs = adjacentAttrs(tr.doc.resolve(r.from), insType, author) ?? adjacentAttrs(tr.doc.resolve(r.to), insType, author) ?? makeAttrs(author)
    tr.removeMark(r.from, r.to, delType)
    tr.addMark(r.from, r.to, insType.create(attrs))
  }
  // 1b. Inserted blocks: new paragraphs (split) and objects (insert). Marks did not move positions.
  for (const r of ins) {
    tr.doc.nodesBetween(r.from, r.to, (n, p) => {
      if (p < r.from) return true
      if (n.attrs.sug) return false
      if (n.isTextblock) {
        if ('sug' in n.attrs) tr.setNodeMarkup(p, undefined, { ...n.attrs, sug: blockSug('split', author) })
        return false
      }
      if (isObjectBlock(n) && p + n.nodeSize <= r.to) {
        tr.setNodeMarkup(p, undefined, { ...n.attrs, sug: blockSug('insert', author) })
        return false
      }
      return true
    })
  }
  // 2. Deletions come back with a deletion mark (from the end, so positions stay valid).
  dels.sort((a, b) => b.pos - a.pos)
  let cursor: number | null = null
  const single = all.filter((s) => s.tracked).length === 1 && dels.length === 1 && !ins.length
  for (const d of dels) {
    const delAttrs = adjacentAttrs(tr.doc.resolve(tr.mapping.map(d.pos, -1)), delType, author) ?? makeAttrs(author)
    const content = mapFragment(
      d.slice.content,
      (node) => {
        const ownIns = node.marks.find((m) => m.type === insType && m.attrs.authorId === author.id)
        if (ownIns) return null
        if (node.marks.some((m) => m.type === delType)) return node
        return node.mark(delType.create(delAttrs).addToSet(node.marks))
      },
      author,
    )
    const ownSplit = (() => {
      // Backspace right after an own Enter: the boundary was an own suggestion.
      const $b = d.slice.content.lastChild
      let n: PMNode | null | undefined = $b
      while (n && !n.isTextblock) n = n.lastChild
      return !!n && isOwnBlockInsert(n, author) && n.attrs.sug?.type === 'split'
    })()
    const keepJoin = d.join && !ownSplit
    if (!hasInline(content) && !hasObject(content) && !keepJoin) continue
    const pos = tr.mapping.map(d.pos, -1)
    const slice = new Slice(content, d.slice.openStart, d.slice.openEnd)
    const before = tr.doc.content.size
    try {
      tr.replace(pos, pos, slice)
    } catch {
      continue
    }
    const added = tr.doc.content.size - before
    // Mark joins (text blocks whose start came back) and removed objects.
    tr.doc.nodesBetween(pos, pos + added, (n, p) => {
      if (p < pos) return true
      if (p >= pos + added) return false
      if (n.isTextblock) {
        if (p > pos && !n.attrs.sug && 'sug' in n.attrs) tr.setNodeMarkup(p, undefined, { ...n.attrs, sug: blockSug('join', author) })
        return false
      }
      if (isObjectBlock(n) && p + n.nodeSize <= pos + added) {
        if (!n.attrs.sug) tr.setNodeMarkup(p, undefined, { ...n.attrs, sug: blockSug('delete', author) })
        return false
      }
      return true
    })
    if (single) {
      const sel = oldState.selection
      if (sel.empty && sel.from === d.to) cursor = pos // Backspace: cursor before the struck text
      else if (sel.empty && sel.from === d.from) cursor = pos + added // Delete: after it
    }
  }
  // 3. Character formatting.
  if (fmtType) {
    for (const f of fmts) {
      const from = tr.mapping.map(f.from, 1)
      const to = tr.mapping.map(f.to, -1)
      if (to <= from) continue
      let skip = false
      tr.doc.nodesBetween(from, to, (n) => {
        if (n.isText && n.marks.some((m) => (m.type === insType && m.attrs.authorId === author.id) || m.type === fmtType)) skip = true
        return !skip
      })
      if (skip) continue
      tr.addMark(from, to, fmtType.create({ ...makeAttrs(author), before: f.before.map((m) => m.toJSON()) }))
    }
  }
  // 4. Paragraph formatting and style.
  for (const b of blockFmts) {
    const p = tr.mapping.map(b.pos, 1)
    const n = tr.doc.nodeAt(p)
    if (!n || !n.isTextblock || !('sug' in n.attrs)) continue
    const cur = n.attrs.sug as BlockSug | null
    if (cur) continue
    if (n.type.name === b.type && sameAttrs(cleanAttrs(n.attrs), b.attrs)) continue
    tr.setNodeMarkup(p, undefined, { ...n.attrs, sug: blockSug('format', author, { before: { type: b.type, attrs: b.attrs } }) })
  }
  if (!tr.docChanged) return null
  if (cursor != null) {
    const c = Math.max(0, Math.min(cursor, tr.doc.content.size))
    tr.setSelection(TextSelection.near(tr.doc.resolve(c), cursor === c ? -1 : 1))
  }
  tr.setMeta('suggestionApplied', true)
  return tr
}

export const suggestionKey = new PluginKey('suggestions')

export function createSuggestionPlugin(getCtx: () => { mode: SuggestionMode; author: SuggestionAuthor }) {
  return new Plugin({
    key: suggestionKey,
    appendTransaction(trs, oldState, newState) {
      const ctx = getCtx()
      if (ctx.mode !== 'suggest') return null
      return suggestTransaction(trs, oldState, newState, ctx.author)
    },
  })
}

export type SuggestionType = 'insertion' | 'deletion' | 'format' | 'split' | 'join'

export interface SuggestionInfo {
  id: string
  type: SuggestionType
  author: string
  authorId: string
  color: string | null
  kind: 'user' | 'ai'
  time: number
  from: number
  to: number
  text: string
  ranges: { from: number; to: number }[]
  /** Block suggestions: the node type (image, table, paragraph …). */
  node?: string
  /** Format suggestions: what changed, in German ("Fett", "Überschrift 2"). */
  detail?: string
}

const MARK_LABEL: Record<string, string> = {
  bold: 'Fett',
  italic: 'Kursiv',
  underline: 'Unterstrichen',
  strike: 'Durchgestrichen',
  code: 'Code',
  subscript: 'Tiefgestellt',
  superscript: 'Hochgestellt',
  highlight: 'Hervorhebung',
  textStyle: 'Schrift',
  link: 'Link',
}

function formatDetail(before: { type: string }[] | null, now: readonly PMMark[]): string {
  const b = new Set((before ?? []).map((m) => m.type))
  const n = new Set(now.filter((m) => !SUG_MARKS.has(m.type.name)).map((m) => m.type.name))
  const parts: string[] = []
  for (const t of n) if (!b.has(t)) parts.push(MARK_LABEL[t] ?? t)
  for (const t of b) if (!n.has(t)) parts.push(`nicht ${MARK_LABEL[t] ?? t}`)
  if (!parts.length) parts.push('Schrift')
  return parts.join(', ')
}

export function styleLabel(node: { type: { name: string } | string; attrs: Record<string, unknown> }): string {
  const t = typeof node.type === 'string' ? node.type : node.type.name
  if (t === 'heading') return node.attrs.isTitle ? 'Titel' : `Überschrift ${node.attrs.level}`
  if (t === 'codeBlock') return 'Code'
  if (node.attrs.subtitle) return 'Untertitel'
  if (node.attrs.caption) return 'Beschriftung'
  return 'Standard'
}

function blockDetail(n: PMNode, s: BlockSug): string {
  if (!s.before) return ''
  const was = styleLabel(s.before)
  const now = styleLabel(n)
  if (was !== now) return now
  const keys = ['textAlign', 'indent', 'firstLine', 'lineHeight', 'spaceBefore', 'spaceAfter', 'shading'].filter((k) => JSON.stringify(n.attrs[k] ?? null) !== JSON.stringify(s.before!.attrs[k] ?? null))
  const L: Record<string, string> = { textAlign: 'Ausrichtung', indent: 'Einzug', firstLine: 'Erstzeileneinzug', lineHeight: 'Zeilenabstand', spaceBefore: 'Abstand vor', spaceAfter: 'Abstand nach', shading: 'Schattierung' }
  return keys.map((k) => L[k]).join(', ') || 'Absatzformat'
}

// Per-block cache: unchanged blocks keep their node object, so their suggestions are not walked again.
const blockCache = new WeakMap<PMNode, SuggestionInfo[]>()

function blockSuggestions(block: PMNode): SuggestionInfo[] {
  const hit = blockCache.get(block)
  if (hit) return hit
  const map = new Map<string, SuggestionInfo>()
  const add = (key: string, init: () => SuggestionInfo, from: number, to: number, text: string) => {
    let s = map.get(key)
    if (!s) map.set(key, (s = init()))
    const last = s.ranges[s.ranges.length - 1]
    if (last && last.to === from) last.to = to
    else s.ranges.push({ from, to })
    s.from = Math.min(s.from, from)
    s.to = Math.max(s.to, to)
    s.text += text
  }
  const visit = (node: PMNode, pos: number) => {
    const bs = node.attrs?.sug as BlockSug | null | undefined
    if (bs?.type) {
      const type: SuggestionType = bs.type === 'insert' ? 'insertion' : bs.type === 'delete' ? 'deletion' : bs.type
      add(
        `block:${bs.id}`,
        () => ({ id: bs.id, type, author: bs.author, authorId: bs.authorId, color: bs.color, kind: bs.kind, time: bs.time, from: pos, to: pos + node.nodeSize, text: '', ranges: [], node: node.type.name, detail: bs.type === 'format' ? blockDetail(node, bs) : undefined }),
        pos,
        pos + node.nodeSize,
        bs.type === 'insert' || bs.type === 'delete' ? '' : '',
      )
    }
    if (node.isInline) {
      for (const m of node.marks) {
        const name = m.type.name
        if (!SUG_MARKS.has(name)) continue
        const type: SuggestionType = name === 'insertion' ? 'insertion' : name === 'deletion' ? 'deletion' : 'format'
        const id = (m.attrs.id as string) || `${name}-${pos}`
        const text = node.isText ? node.text ?? '' : ' '
        add(
          `${name}:${id}`,
          () => ({ id, type, author: m.attrs.author, authorId: m.attrs.authorId, color: m.attrs.color, kind: m.attrs.kind, time: m.attrs.time, from: pos, to: pos + node.nodeSize, text: '', ranges: [], detail: type === 'format' ? formatDetail(m.attrs.before, node.marks) : undefined }),
          pos,
          pos + node.nodeSize,
          text,
        )
      }
      return
    }
    node.forEach((child, offset) => visit(child, pos + 1 + offset))
  }
  // Positions relative to the block start (0 = before the block).
  visit(block, 0)
  const out = [...map.values()]
  blockCache.set(block, out)
  return out
}

const docCache = new WeakMap<PMNode, SuggestionInfo[]>()

/** All suggestions in document order, one entry per id. Cached per document (read several times per key press). */
export function collectSuggestions(doc: PMNode): SuggestionInfo[] {
  const hit = docCache.get(doc)
  if (hit) return hit
  const out = collectUncached(doc)
  docCache.set(doc, out)
  return out
}

function collectUncached(doc: PMNode): SuggestionInfo[] {
  const merged = new Map<string, SuggestionInfo>()
  doc.forEach((block, offset) => {
    for (const s of blockSuggestions(block)) {
      const key = `${s.type}:${s.node ? 'b' : 'i'}:${s.id}`
      const ranges = s.ranges.map((r) => ({ from: r.from + offset, to: r.to + offset }))
      const prev = merged.get(key)
      if (prev) {
        prev.ranges.push(...ranges)
        prev.to = Math.max(prev.to, s.to + offset)
        prev.text += s.text
      } else merged.set(key, { ...s, from: s.from + offset, to: s.to + offset, ranges })
    }
  })
  return [...merged.values()].sort((a, b) => a.from - b.from)
}

/** Delete [from,to). If that empties a whole text block (or list item), delete the block too. */
function deleteRange(tr: Transaction, from: number, to: number) {
  const $from = tr.doc.resolve(from)
  const $to = tr.doc.resolve(to)
  if ($from.parent.isTextblock && $from.sameParent($to) && from === $from.start() && to === $from.end()) {
    // Climb: paragraph -> list item -> list while the parent has only this child.
    let depth = $from.depth
    while (depth > 1) {
      const parent = $from.node(depth - 1)
      const isItem = parent.type.name === 'listItem' || parent.type.name === 'taskItem'
      const isList = ['bulletList', 'orderedList', 'taskList'].includes(parent.type.name)
      if ((isItem || isList) && parent.childCount === 1) depth--
      else break
    }
    const parent = $from.node(depth - 1)
    if (parent.childCount > 1) {
      tr.delete($from.before(depth), $from.after(depth))
      return
    }
  }
  tr.delete(from, to)
}

function restoreMarks(schema: Schema, before: unknown, keep: readonly PMMark[]): PMMark[] {
  const list = Array.isArray(before) ? before : []
  let set = keep.filter((m) => m.type.name === 'insertion' || m.type.name === 'deletion') as PMMark[]
  for (const j of list) {
    try {
      set = schema.markFromJSON(j).addToSet(set) as PMMark[]
    } catch {
      /* unknown mark */
    }
  }
  return set
}

/**
 * Accept or reject suggestions. `ids` null = all.
 * Accept insertion / reject deletion: drop the mark. Reject insertion / accept deletion: delete the text.
 * Format: accept keeps the new formatting, reject restores the old.
 */
export function decideSuggestions(state: EditorState, ids: Set<string> | null, accept: boolean): Transaction | null {
  const all = collectSuggestions(state.doc).filter((s) => !ids || ids.has(s.id))
  if (!all.length) return null
  const schema = state.schema
  const tr = state.tr
  tr.setMeta(SKIP_SUGGESTION, true)
  const want = new Set(all.map((s) => s.id))
  // Pass 1: inline marks.
  const ops: { from: number; to: number; remove: boolean; type: SuggestionType; id: string }[] = []
  for (const s of all) {
    if (s.node) continue
    const remove = s.type === 'format' ? false : (s.type === 'insertion') !== accept
    for (const r of s.ranges) ops.push({ from: r.from, to: r.to, remove, type: s.type, id: s.id })
  }
  ops.sort((a, b) => b.from - a.from)
  for (const op of ops) {
    const from = tr.mapping.map(op.from, 1)
    const to = tr.mapping.map(op.to, -1)
    if (to <= from) continue
    if (op.remove) {
      deleteRange(tr, from, to)
      continue
    }
    const markType = schema.marks[op.type === 'format' ? 'formatChange' : op.type]
    tr.doc.nodesBetween(from, to, (node, pos) => {
      if (!node.isInline) return true
      const m = node.marks.find((mk: PMMark) => mk.type === markType && mk.attrs.id === op.id)
      if (!m) return false
      const a = Math.max(pos, from)
      const b = Math.min(pos + node.nodeSize, to)
      if (op.type === 'format' && !accept && node.isText) {
        // Put back the old marks; keep insertion/deletion marks.
        const marks = restoreMarks(schema, m.attrs.before, node.marks)
        for (const old of node.marks) tr.removeMark(a, b, old)
        for (const nm of marks) tr.addMark(a, b, nm)
      } else tr.removeMark(a, b, m)
      return false
    })
  }
  // Pass 2: block suggestions, last first.
  const blocks: { pos: number; node: PMNode; sug: BlockSug }[] = []
  tr.doc.descendants((n, p) => {
    const s = n.attrs?.sug as BlockSug | null | undefined
    if (s?.type && want.has(s.id)) blocks.push({ pos: p, node: n, sug: s })
    return !n.isTextblock
  })
  blocks.sort((a, b) => b.pos - a.pos)
  const mapStart = tr.steps.length
  for (const b of blocks) {
    // Earlier steps of this pass may have moved or removed the block.
    const pos = tr.mapping.slice(mapStart).map(b.pos, 1)
    const node = tr.doc.nodeAt(pos)
    if (!node || node.type !== b.node.type || (node.attrs.sug as BlockSug | null)?.id !== b.sug.id) continue
    const sug = b.sug
    const clear = () => tr.setNodeMarkup(pos, undefined, { ...node.attrs, sug: null })
    const removeNode = () => {
      if (tr.doc.childCount === 1 && pos === 0) tr.replaceWith(0, tr.doc.content.size, schema.nodes.paragraph.create())
      else tr.delete(pos, pos + node.nodeSize)
    }
    const join = () => {
      // Only with a text block right before (the boundary between them); after an object
      // an empty paragraph goes away and a full one stays.
      const $p = tr.doc.resolve(pos)
      const before = $p.nodeBefore
      let prevText: PMNode | null | undefined = before
      while (prevText && !prevText.isTextblock && prevText.lastChild && ['listItem', 'taskItem', 'bulletList', 'orderedList', 'taskList', 'blockquote'].includes(prevText.type.name)) prevText = prevText.lastChild
      if (!prevText?.isTextblock) {
        if (node.isTextblock && node.content.size === 0) removeNode()
        else clear()
        return
      }
      const end = prevTextblockEnd(tr.doc, pos)
      if (end == null) return clear()
      clear()
      try {
        tr.delete(end, pos + 1)
      } catch {
        /* cannot join here */
      }
    }
    switch (sug.type) {
      case 'insert':
        if (accept) clear()
        else removeNode()
        break
      case 'delete':
        if (accept) removeNode()
        else clear()
        break
      case 'split':
        if (accept) clear()
        else join()
        break
      case 'join':
        if (accept) join()
        else clear()
        break
      case 'format':
        if (accept || !sug.before) clear()
        else {
          const type = schema.nodes[sug.before.type] ?? node.type
          try {
            tr.setNodeMarkup(pos, type, { ...sug.before.attrs, bid: node.attrs.bid, sug: null })
          } catch {
            clear()
          }
        }
        break
    }
  }
  return tr.docChanged ? tr : null
}

export interface SuggestionOptions {
  getMode: () => SuggestionMode
  getAuthor: () => SuggestionAuthor
}

export const Suggestions = Extension.create<SuggestionOptions>({
  name: 'suggestions',
  priority: 900,
  addOptions() {
    return {
      getMode: () => 'edit',
      getAuthor: () => ({ id: 'local', name: 'Ich', color: '#2563eb', kind: 'user' }),
    }
  },
  addProseMirrorPlugins() {
    return [createSuggestionPlugin(() => ({ mode: this.options.getMode(), author: this.options.getAuthor() }))]
  },
})
