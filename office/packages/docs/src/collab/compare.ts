import * as Y from 'yjs'
import { Fragment, Mark, type Node as PMNode, type Schema } from '@tiptap/pm/model'
import { readDoc } from './ydoc'

/*
 * Compare two versions ("Überprüfen > Vergleichen"): a redline document with
 * insertion and deletion marks. Blocks are matched by their stable block id
 * (bid), so moved text is not shown as one big change; changed text blocks
 * get a word diff. Objects (tables, images) that changed show the old one as
 * deleted and the new one as inserted.
 */

export interface CompareStats {
  insertions: number
  deletions: number
  changedBlocks: number
}

export const COMPARE_AUTHOR = { id: 'compare', name: 'Vergleich', color: '#71717a' }

function markAttrs(kind: 'ins' | 'del', n: number) {
  return { id: `cmp-${kind}-${n}`, authorId: COMPARE_AUTHOR.id, author: COMPARE_AUTHOR.name, color: COMPARE_AUTHOR.color, time: 0, kind: 'user' }
}

/** Longest common subsequence of two key lists; returns pairs (i, j). */
function lcs<T>(a: T[], b: T[], eq: (x: T, y: T) => boolean): [number, number][] {
  const n = a.length
  const m = b.length
  if (n * m > 4_000_000) {
    // Too big for the table: greedy match.
    const out: [number, number][] = []
    let j = 0
    for (let i = 0; i < n && j < m; i++) {
      const k = b.findIndex((y, idx) => idx >= j && eq(a[i], y))
      if (k >= 0) {
        out.push([i, k])
        j = k + 1
      }
    }
    return out
  }
  const t = new Array(n + 1)
  for (let i = 0; i <= n; i++) t[i] = new Uint32Array(m + 1)
  for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) t[i][j] = eq(a[i], b[j]) ? t[i + 1][j + 1] + 1 : Math.max(t[i + 1][j], t[i][j + 1])
  const out: [number, number][] = []
  let i = 0
  let j = 0
  while (i < n && j < m) {
    if (eq(a[i], b[j])) {
      out.push([i, j])
      i++
      j++
    } else if (t[i + 1][j] >= t[i][j + 1]) i++
    else j++
  }
  return out
}

function tokens(s: string): string[] {
  return s.match(/\s+|[\p{L}\p{N}_'’-]+|[^\s\p{L}\p{N}]/gu) ?? []
}

interface Ctx {
  schema: Schema
  stats: CompareStats
  n: number
}

function withMark(frag: Fragment, mark: Mark): Fragment {
  const out: PMNode[] = []
  frag.forEach((c) => out.push(c.isInline ? c.mark(mark.addToSet(c.marks)) : c.copy(withMark(c.content, mark))))
  return Fragment.fromArray(out)
}

function mark(ctx: Ctx, kind: 'ins' | 'del'): Mark {
  return ctx.schema.marks[kind === 'ins' ? 'insertion' : 'deletion'].create(markAttrs(kind, ++ctx.n))
}

/** Text of an inline content with one char per inline leaf (positions = char offsets). */
function flat(node: PMNode) {
  return node.textBetween(0, node.content.size, undefined, '\uFFFC')
}

function diffTextblock(a: PMNode, b: PMNode, ctx: Ctx): PMNode {
  const ta = tokens(flat(a))
  const tb = tokens(flat(b))
  const pairs = lcs(ta, tb, (x, y) => x === y)
  const out: PMNode[] = []
  let ia = 0
  let ib = 0
  let ca = 0
  let cb = 0
  const push = (f: Fragment) => f.forEach((c) => out.push(c))
  const flush = (ea: number, eb: number) => {
    // Deleted tokens ia..ea of a, inserted tokens ib..eb of b.
    let la = 0
    for (let k = ia; k < ea; k++) la += ta[k].length
    let lb = 0
    for (let k = ib; k < eb; k++) lb += tb[k].length
    if (la) {
      push(withMark(a.content.cut(ca, ca + la), mark(ctx, 'del')))
      ctx.stats.deletions++
    }
    if (lb) {
      push(withMark(b.content.cut(cb, cb + lb), mark(ctx, 'ins')))
      ctx.stats.insertions++
    }
    ca += la
    cb += lb
  }
  for (const [pa, pb] of pairs) {
    flush(pa, pb)
    const len = tb[pb].length
    push(b.content.cut(cb, cb + len))
    ca += ta[pa].length
    cb += len
    ia = pa + 1
    ib = pb + 1
  }
  flush(ta.length, tb.length)
  return b.type.create(b.attrs, Fragment.fromArray(out).size ? joinText(out, ctx.schema) : null, b.marks)
}

/** Merge adjacent text nodes with the same marks. */
function joinText(nodes: PMNode[], schema: Schema): Fragment {
  const out: PMNode[] = []
  for (const n of nodes) {
    const last = out[out.length - 1]
    if (last && last.isText && n.isText && Mark.sameSet(last.marks, n.marks)) out[out.length - 1] = schema.text((last.text ?? '') + (n.text ?? ''), n.marks)
    else out.push(n)
  }
  return Fragment.fromArray(out)
}

function asDeleted(node: PMNode, ctx: Ctx): PMNode {
  ctx.stats.deletions++
  if (node.isTextblock) return node.type.create(node.attrs, withMark(node.content, mark(ctx, 'del')), node.marks)
  const sug = 'sug' in node.attrs ? { sug: { ...markAttrs('del', ++ctx.n), type: 'delete' } } : {}
  return node.type.create({ ...node.attrs, ...sug }, withMark(node.content, mark(ctx, 'del')), node.marks)
}

function asInserted(node: PMNode, ctx: Ctx): PMNode {
  ctx.stats.insertions++
  if (node.isTextblock) return node.type.create(node.attrs, withMark(node.content, mark(ctx, 'ins')), node.marks)
  const sug = 'sug' in node.attrs ? { sug: { ...markAttrs('ins', ++ctx.n), type: 'insert' } } : {}
  return node.type.create({ ...node.attrs, ...sug }, withMark(node.content, mark(ctx, 'ins')), node.marks)
}

const LISTS = new Set(['bulletList', 'orderedList', 'taskList', 'blockquote', 'listItem', 'taskItem', 'textBox'])

function key(n: PMNode): string {
  return n.attrs.bid ? `id:${n.attrs.bid}` : `t:${n.type.name}:${n.textContent.slice(0, 200)}`
}

function diffChildren(a: PMNode, b: PMNode, ctx: Ctx): Fragment {
  const ca: PMNode[] = []
  const cb: PMNode[] = []
  a.forEach((c) => ca.push(c))
  b.forEach((c) => cb.push(c))
  const pairs = lcs(ca, cb, (x, y) => x.type === y.type && key(x) === key(y))
  const out: PMNode[] = []
  let i = 0
  let j = 0
  const pair = (x: PMNode, y: PMNode) => {
    if (x.eq(y)) return out.push(y)
    ctx.stats.changedBlocks++
    if (x.isTextblock && y.isTextblock) return out.push(diffTextblock(x, y, ctx))
    if (LISTS.has(y.type.name)) return out.push(y.type.create(y.attrs, diffChildren(x, y, ctx), y.marks))
    out.push(asDeleted(x, ctx), asInserted(y, ctx))
  }
  for (const [pi, pj] of pairs) {
    // Unmatched blocks between the pairs: same type and position pairs up as a change.
    while (i < pi && j < pj && ca[i].type === cb[j].type && ca[i].isTextblock) pair(ca[i++], cb[j++])
    while (i < pi) out.push(asDeleted(ca[i++], ctx))
    while (j < pj) out.push(asInserted(cb[j++], ctx))
    pair(ca[pi], cb[pj])
    i = pi + 1
    j = pj + 1
  }
  while (i < ca.length && j < cb.length && ca[i].type === cb[j].type && ca[i].isTextblock) pair(ca[i++], cb[j++])
  while (i < ca.length) out.push(asDeleted(ca[i++], ctx))
  while (j < cb.length) out.push(asInserted(cb[j++], ctx))
  return Fragment.fromArray(out)
}

/** Redline of `older` -> `newer`. */
export function diffDocs(older: PMNode, newer: PMNode): { doc: PMNode; stats: CompareStats } {
  // Both in the schema of the newer document (a version read elsewhere may use another schema instance).
  if (older.type.schema !== newer.type.schema) older = newer.type.schema.nodeFromJSON(older.toJSON())
  const ctx: Ctx = { schema: newer.type.schema, stats: { insertions: 0, deletions: 0, changedBlocks: 0 }, n: 0 }
  const content = diffChildren(older, newer, ctx)
  const doc = newer.type.create(newer.attrs, content.size ? content : newer.type.schema.nodes.paragraph.create())
  return { doc, stats: ctx.stats }
}

/** Read a version: a Y.Doc, a Yjs update or state (bytes), or a ProseMirror document. */
export function versionDoc(v: Y.Doc | Uint8Array | ArrayBuffer | PMNode, schema: Schema): PMNode {
  if (v instanceof Y.Doc) return readDoc(v, schema)
  if (v instanceof Uint8Array || v instanceof ArrayBuffer) {
    const d = new Y.Doc()
    Y.applyUpdate(d, v instanceof Uint8Array ? v : new Uint8Array(v))
    return readDoc(d, schema)
  }
  return v as PMNode
}
