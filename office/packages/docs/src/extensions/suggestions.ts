import { Extension, Mark, mergeAttributes } from '@tiptap/core'
import { Plugin, PluginKey, TextSelection, type EditorState, type Transaction } from '@tiptap/pm/state'
import { Fragment, Slice, type Mark as PMMark, type MarkType, type Node as PMNode, type ResolvedPos } from '@tiptap/pm/model'
import { Mapping, ReplaceStep, type Step } from '@tiptap/pm/transform'
import { ySyncPluginKey } from '@tiptap/y-tiptap'

export interface SuggestionAuthor {
  id: string
  name: string
  color: string
  kind: 'user' | 'ai'
}

export type SuggestionMode = 'edit' | 'suggest' | 'view'

export const SKIP_SUGGESTION = 'skipSuggestion'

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
  renderHTML({ HTMLAttributes, mark }) {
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

export function newSuggestionId(): string {
  return 's' + Math.random().toString(36).slice(2, 10)
}

function makeAttrs(author: SuggestionAuthor) {
  return { id: newSuggestionId(), authorId: author.id, author: author.name, color: author.color, time: Date.now(), kind: author.kind }
}

/** Attrs of an adjacent suggestion mark of the same type and author, so typing extends one suggestion. */
function adjacentAttrs($pos: ResolvedPos, type: MarkType, author: SuggestionAuthor) {
  for (const n of [$pos.nodeBefore, $pos.nodeAfter]) {
    const m = n?.marks.find((mk) => mk.type === type && mk.attrs.authorId === author.id)
    if (m) return m.attrs
  }
  return null
}

function mapFragment(frag: Fragment, fn: (node: PMNode) => PMNode | null): Fragment {
  const out: PMNode[] = []
  frag.forEach((child) => {
    if (child.isInline) {
      const r = fn(child)
      if (r) out.push(r)
    } else {
      out.push(child.copy(mapFragment(child.content, fn)))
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

interface TrackedStep {
  step: Step
  docBefore: PMNode
  tracked: boolean
}

/**
 * Turn the changes of `trs` into suggestions: inserted text gets an insertion mark,
 * deleted text comes back with a deletion mark. Deleting own suggested text deletes it for real.
 */
export function suggestTransaction(
  trs: readonly Transaction[],
  oldState: EditorState,
  newState: EditorState,
  author: SuggestionAuthor,
): Transaction | null {
  const insType = newState.schema.marks.insertion
  const delType = newState.schema.marks.deletion
  if (!insType || !delType) return null
  const all: TrackedStep[] = []
  for (const t of trs) {
    const tracked = t.docChanged && !t.getMeta(SKIP_SUGGESTION) && !t.getMeta(ySyncPluginKey)?.isChangeOrigin && !t.getMeta('suggestionApplied')
    t.steps.forEach((step, i) => all.push({ step, docBefore: t.docs[i], tracked }))
  }
  if (!all.some((s) => s.tracked)) return null
  const maps = all.map((s) => s.step.getMap())

  const ins: { from: number; to: number }[] = []
  const dels: { slice: Slice; pos: number; from: number; to: number; insSize: number }[] = []
  all.forEach((s, i) => {
    if (!s.tracked || !(s.step instanceof ReplaceStep)) return
    const step = s.step as ReplaceStep & { from: number; to: number; slice: Slice }
    const rest = new Mapping(maps.slice(i + 1))
    if (step.slice.size > 0) {
      const a = rest.map(step.from, 1)
      const b = rest.map(step.from + step.slice.size, -1)
      if (b > a) ins.push({ from: a, to: b })
    }
    if (step.to > step.from) {
      dels.push({ slice: s.docBefore.slice(step.from, step.to), pos: rest.map(step.from, -1), from: step.from, to: step.to, insSize: step.slice.size })
    }
  })
  if (!ins.length && !dels.length) return null

  const tr = newState.tr
  // 1. Insertions.
  for (const r of ins) {
    const attrs = adjacentAttrs(tr.doc.resolve(r.from), insType, author) ?? adjacentAttrs(tr.doc.resolve(r.to), insType, author) ?? makeAttrs(author)
    tr.removeMark(r.from, r.to, delType)
    tr.addMark(r.from, r.to, insType.create(attrs))
  }
  // 2. Deletions come back with a deletion mark (from the end, so positions stay valid).
  dels.sort((a, b) => b.pos - a.pos)
  let cursor: number | null = null
  const single = all.filter((s) => s.tracked).length === 1 && dels.length === 1 && !ins.length
  for (const d of dels) {
    const pos = tr.mapping.map(d.pos, -1)
    const delAttrs = adjacentAttrs(tr.doc.resolve(pos), delType, author) ?? makeAttrs(author)
    const content = mapFragment(d.slice.content, (node) => {
      const ownIns = node.marks.find((m) => m.type === insType && m.attrs.authorId === author.id)
      if (ownIns) return null
      if (node.marks.some((m) => m.type === delType)) return node
      return node.mark(delType.create(delAttrs).addToSet(node.marks))
    })
    if (!hasInline(content)) continue
    const slice = new Slice(content, d.slice.openStart, d.slice.openEnd)
    const before = tr.doc.content.size
    tr.replace(pos, pos, slice)
    const added = tr.doc.content.size - before
    if (single) {
      const sel = oldState.selection
      if (sel.empty && sel.from === d.to) cursor = pos // Backspace: cursor before the struck text
      else if (sel.empty && sel.from === d.from) cursor = pos + added // Delete: after it
    }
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

export interface SuggestionInfo {
  id: string
  type: 'insertion' | 'deletion'
  author: string
  authorId: string
  color: string | null
  kind: 'user' | 'ai'
  time: number
  from: number
  to: number
  text: string
  ranges: { from: number; to: number }[]
}

/** All suggestions in document order, one entry per id. */
export function collectSuggestions(doc: PMNode): SuggestionInfo[] {
  const map = new Map<string, SuggestionInfo>()
  doc.descendants((node, pos) => {
    if (!node.isInline) return true
    for (const m of node.marks) {
      if (m.type.name !== 'insertion' && m.type.name !== 'deletion') continue
      const id = (m.attrs.id as string) || `${m.type.name}-${pos}`
      const key = `${m.type.name}:${id}`
      const to = pos + node.nodeSize
      const text = node.isText ? node.text ?? '' : ' '
      let s = map.get(key)
      if (!s) {
        s = {
          id,
          type: m.type.name as 'insertion' | 'deletion',
          author: m.attrs.author,
          authorId: m.attrs.authorId,
          color: m.attrs.color,
          kind: m.attrs.kind,
          time: m.attrs.time,
          from: pos,
          to,
          text: '',
          ranges: [],
        }
        map.set(key, s)
      }
      const last = s.ranges[s.ranges.length - 1]
      if (last && last.to === pos) last.to = to
      else s.ranges.push({ from: pos, to })
      s.to = to
      s.text += text
    }
    return false
  })
  return [...map.values()].sort((a, b) => a.from - b.from)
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

/**
 * Accept or reject suggestions. `ids` null = all.
 * Accept insertion / reject deletion: drop the mark. Reject insertion / accept deletion: delete the text.
 */
export function decideSuggestions(state: EditorState, ids: Set<string> | null, accept: boolean): Transaction | null {
  const all = collectSuggestions(state.doc).filter((s) => !ids || ids.has(s.id))
  if (!all.length) return null
  const tr = state.tr
  tr.setMeta(SKIP_SUGGESTION, true)
  const ops: { from: number; to: number; remove: boolean; type: 'insertion' | 'deletion'; id: string }[] = []
  for (const s of all) {
    const remove = (s.type === 'insertion') !== accept
    for (const r of s.ranges) ops.push({ from: r.from, to: r.to, remove, type: s.type, id: s.id })
  }
  ops.sort((a, b) => b.from - a.from)
  for (const op of ops) {
    const from = tr.mapping.map(op.from, 1)
    const to = tr.mapping.map(op.to, -1)
    if (to <= from) continue
    if (op.remove) deleteRange(tr, from, to)
    else {
      const markType = state.schema.marks[op.type]
      tr.doc.nodesBetween(from, to, (node, pos) => {
        if (!node.isInline) return true
        const m = node.marks.find((mk: PMMark) => mk.type === markType && mk.attrs.id === op.id)
        if (m) tr.removeMark(Math.max(pos, from), Math.min(pos + node.nodeSize, to), m)
        return false
      })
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
