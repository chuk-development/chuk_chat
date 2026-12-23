import * as Y from 'yjs'

/*
 * Text positions <-> DOM. The static text body and the Quill editor share
 * one structure (p / ol > li, a `.ql-ui` marker in list items, "\n" between
 * blocks), so one walker serves both. Used to draw the carets and
 * selections of other users inside text boxes and table cells.
 */

function blocks(root: Element): Element[] {
  const out: Element[] = []
  for (const c of Array.from(root.children)) {
    if (c.tagName === 'OL' || c.tagName === 'UL') out.push(...Array.from(c.children))
    else out.push(c)
  }
  return out
}

function textNodes(el: Node): Text[] {
  const out: Text[] = []
  const walk = (n: Node) => {
    if (n.nodeType === 3) out.push(n as Text)
    else if (n.nodeType === 1 && !(n as Element).classList.contains('ql-ui')) n.childNodes.forEach(walk)
  }
  walk(el)
  return out
}

/** DOM point of a text index inside a Quill-like root (or a plain element with text nodes). */
export function locate(root: Element, index: number): { node: Node; offset: number } | undefined {
  const bs = root.classList.contains('ql-editor') ? blocks(root) : [root]
  let pos = 0
  for (const b of bs) {
    const ts = textNodes(b)
    const len = ts.reduce((a, t) => a + (t.data?.length ?? 0), 0)
    if (index <= pos + len) {
      let rest = index - pos
      for (const t of ts) {
        if (rest <= t.data.length) return { node: t, offset: rest }
        rest -= t.data.length
      }
      return { node: b, offset: 0 }
    }
    pos += len + 1
  }
  const last = bs[bs.length - 1]
  if (!last) return undefined
  const ts = textNodes(last)
  const t = ts[ts.length - 1]
  return t ? { node: t, offset: t.data.length } : { node: last, offset: 0 }
}

/** Client rects of a caret (length 0) or a selection. */
export function rangeRects(root: Element, index: number, length: number): DOMRect[] {
  const a = locate(root, index)
  if (!a) return []
  const doc = root.ownerDocument
  const r = doc.createRange()
  if (a.node.nodeType === 1) {
    const box = (a.node as Element).getBoundingClientRect()
    const lh = parseFloat(getComputedStyle(a.node as Element).lineHeight) || box.height
    return [new DOMRect(box.left, box.top, 0, Math.min(box.height || lh, lh))]
  }
  r.setStart(a.node, a.offset)
  if (length > 0) {
    const b = locate(root, index + length)
    if (b && b.node.nodeType === 3) r.setEnd(b.node, b.offset)
    else r.setEnd(a.node, a.offset)
  } else r.collapse(true)
  const rects = Array.from(r.getClientRects())
  if (!rects.length && length === 0) {
    // Collapsed at a line end: use the previous character.
    if (a.offset > 0) {
      r.setStart(a.node, a.offset - 1)
      r.setEnd(a.node, a.offset)
      const p = r.getBoundingClientRect()
      return [new DOMRect(p.right, p.top, 0, p.height)]
    }
    const p = (a.node.parentElement ?? root).getBoundingClientRect()
    return [new DOMRect(p.left, p.top, 0, p.height)]
  }
  return length > 0 ? rects.filter((x) => x.width > 0.5) : [new DOMRect(rects[0].left, rects[0].top, 0, rects[0].height)]
}

export interface CaretJson {
  el: string
  anchor: unknown
  head: unknown
  cell?: [number, number]
}

export function caretOf(ytext: Y.Text, el: string, index: number, length: number, cell?: [number, number]): CaretJson {
  return {
    el,
    anchor: Y.relativePositionToJSON(Y.createRelativePositionFromTypeIndex(ytext, index)),
    head: Y.relativePositionToJSON(Y.createRelativePositionFromTypeIndex(ytext, index + length)),
    ...(cell ? { cell } : {}),
  }
}

/** Absolute index range of a remote caret in a Y.Text, or undefined when it points elsewhere. */
export function resolveCaret(doc: Y.Doc, ytext: Y.Text, c: CaretJson): { index: number; length: number } | undefined {
  try {
    const a = Y.createAbsolutePositionFromRelativePosition(Y.createRelativePositionFromJSON(c.anchor), doc)
    const h = Y.createAbsolutePositionFromRelativePosition(Y.createRelativePositionFromJSON(c.head), doc)
    if (!a || !h || a.type !== ytext || h.type !== ytext) return undefined
    return { index: Math.min(a.index, h.index), length: Math.abs(h.index - a.index) }
  } catch {
    return undefined
  }
}
