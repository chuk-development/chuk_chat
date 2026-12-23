import { Node, mergeAttributes, type Editor } from '@tiptap/core'
import type { Node as PMNode } from '@tiptap/pm/model'
import { NodeSelection } from '@tiptap/pm/state'
import { citationLabel, listSources, bibliographyLine, SOURCES_KEY, type Source } from '../collab/ydoc'
import { resolveSrc, runtimeOf, isBlobRef } from './runtime'
import { uiIcon } from '../editor/icons'
import { cleanImageSrc } from '../security/sanitizeHtml'
import { safeLinkUrl } from '../security/url'

/*
 * Objects in the text: images (with resize handles, wrap and alt text),
 * smart chips (people, dates, documents), bookmarks, cross references,
 * citations, a bibliography, equations (KaTeX) and text boxes.
 */

export const MAX_IMAGE_BYTES = 5 * 1024 * 1024

export type ImageWrap = 'inline' | 'left' | 'right' | 'center'
export const IMAGE_WRAPS: ImageWrap[] = ['inline', 'left', 'center', 'right']

const WRAP_LABEL: Record<ImageWrap, string> = { inline: 'Mit Text in Zeile', left: 'Links, Text umfließt', center: 'Zentriert', right: 'Rechts, Text umfließt' }

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag)
  if (cls) e.className = cls
  if (text != null) e.textContent = text
  return e
}

function scaleOf(e: HTMLElement) {
  const r = e.getBoundingClientRect()
  return e.offsetWidth ? r.width / e.offsetWidth : 1
}

// ---------------------------------------------------------------------------
// Image

export const DocImage = Node.create({
  name: 'image',
  group: 'block',
  atom: true,
  draggable: true,
  selectable: true,
  addAttributes() {
    return {
      src: { default: null, parseHTML: (e) => cleanImageSrc(e.getAttribute('data-src') ?? e.getAttribute('src')) },
      alt: { default: null },
      title: { default: null },
      width: {
        default: null,
        parseHTML: (e) => {
          const w = e.getAttribute('width') || (e as HTMLElement).style?.width
          const n = w ? parseFloat(w) : NaN
          return Number.isFinite(n) && n > 0 ? Math.round(n) : null
        },
      },
      wrap: { default: 'inline', parseHTML: (e) => (IMAGE_WRAPS as string[]).includes(e.getAttribute('data-wrap') ?? '') ? e.getAttribute('data-wrap') : 'inline' },
    }
  },
  parseHTML() {
    return [{ tag: 'img[src]' }, { tag: 'img[data-src]' }]
  },
  renderHTML({ node }) {
    const a = node.attrs
    // The src comes from the Y.Doc (any collaborator): checked again on the way out.
    const clean = cleanImageSrc(a.src)
    const ref = !!clean && isBlobRef(clean)
    const attrs: Record<string, string> = { src: ref ? '' : clean ?? '' }
    if (ref) attrs['data-src'] = clean!
    if (a.alt) attrs.alt = a.alt
    if (a.title) attrs.title = a.title
    if (a.width) {
      attrs.width = String(a.width)
      attrs.style = `width:${a.width}px`
    }
    if (a.wrap && a.wrap !== 'inline') attrs['data-wrap'] = a.wrap
    return ['img', mergeAttributes(attrs, { class: 'od-img' })]
  },
  addNodeView() {
    return ({ editor, node, getPos }) => imageView(editor, node, getPos as () => number | undefined)
  },
})

function imageView(editor: Editor, initial: PMNode, getPos: () => number | undefined) {
  const rt = runtimeOf(editor)
  let node = initial
  const dom = el('div', 'od-image')
  dom.contentEditable = 'false'
  const img = el('img')
  img.draggable = false
  dom.appendChild(img)
  const handles = (['nw', 'ne', 'sw', 'se'] as const).map((d) => {
    const h = el('span', `od-img-handle od-h-${d}`)
    h.setAttribute('data-dir', d)
    dom.appendChild(h)
    return h
  })
  const bar = el('div', 'od-img-bar')
  dom.appendChild(bar)
  let altEditing = false
  let srcShown = ''

  const set = (attrs: Record<string, unknown>) => {
    const pos = getPos()
    if (pos == null) return
    editor.view.dispatch(editor.state.tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...attrs }))
  }

  const renderBar = () => {
    bar.textContent = ''
    if (rt.readOnly() || !editor.isEditable) return
    for (const w of IMAGE_WRAPS) {
      const b = el('button', 'od-img-btn' + ((node.attrs.wrap ?? 'inline') === w ? ' on' : ''))
      b.type = 'button'
      b.title = WRAP_LABEL[w]
      b.setAttribute('aria-label', WRAP_LABEL[w])
      b.setAttribute('data-wrap', w)
      b.appendChild(uiIcon(w === 'inline' ? 'alignLeft' : w === 'left' ? 'wrap' : w === 'center' ? 'alignCenter' : 'alignRight'))
      b.addEventListener('mousedown', (e) => e.preventDefault())
      b.addEventListener('click', () => set({ wrap: w }))
      bar.appendChild(b)
    }
    bar.appendChild(el('span', 'od-img-sep'))
    if (altEditing) {
      const input = el('input', 'od-img-alt')
      input.value = node.attrs.alt ?? ''
      input.placeholder = 'Alternativtext'
      input.setAttribute('aria-label', 'Alternativtext')
      input.setAttribute('data-testid', 'image-alt-input')
      const commit = () => {
        altEditing = false
        set({ alt: input.value.trim() || null })
      }
      input.addEventListener('keydown', (e) => {
        e.stopPropagation()
        if (e.key === 'Enter') commit()
        if (e.key === 'Escape') {
          altEditing = false
          renderBar()
        }
      })
      input.addEventListener('blur', commit)
      bar.appendChild(input)
      requestAnimationFrame(() => input.focus())
    } else {
      const b = el('button', 'od-img-btn od-img-btn-text')
      b.type = 'button'
      b.title = 'Alternativtext bearbeiten'
      b.setAttribute('data-testid', 'image-alt')
      b.appendChild(uiIcon('alt'))
      b.appendChild(el('span', undefined, node.attrs.alt ? 'Alt' : 'Alt fehlt'))
      b.addEventListener('mousedown', (e) => e.preventDefault())
      b.addEventListener('click', () => {
        altEditing = true
        renderBar()
      })
      bar.appendChild(b)
    }
  }

  const apply = () => {
    const a = node.attrs
    dom.setAttribute('data-wrap', a.wrap ?? 'inline')
    dom.style.width = a.width ? `${a.width}px` : ''
    if (a.bid) dom.setAttribute('data-bid', a.bid)
    img.alt = a.alt ?? ''
    if (a.title) img.title = a.title
    const sug = a.sug as { type?: string } | null
    if (sug?.type) dom.setAttribute('data-sug', sug.type)
    else dom.removeAttribute('data-sug')
    if (a.src !== srcShown) {
      srcShown = a.src
      if (isBlobRef(a.src)) {
        dom.classList.add('od-image-loading')
        img.removeAttribute('src')
        void resolveSrc(rt, a.src).then(
          (u) => {
            if (srcShown !== a.src) return
            img.src = u
            dom.classList.remove('od-image-loading')
          },
          () => {
            dom.classList.remove('od-image-loading')
            dom.classList.add('od-image-missing')
            img.alt = 'Bild nicht verfügbar'
          },
        )
      } else {
        const shown = cleanImageSrc(a.src)
        if (shown) img.src = shown
        else img.removeAttribute('src')
      }
    }
    renderBar()
  }
  apply()

  // Resize from a corner; keeps the aspect ratio (height follows the width).
  for (const h of handles) {
    h.addEventListener('pointerdown', (e) => {
      if (rt.readOnly() || !editor.isEditable) return
      e.preventDefault()
      e.stopPropagation()
      const dir = h.getAttribute('data-dir')!
      const sign = dir.endsWith('e') ? 1 : -1
      const scale = scaleOf(dom)
      const startX = e.clientX
      const startW = img.getBoundingClientRect().width / scale
      const maxW = (dom.parentElement?.clientWidth ?? 2000) - 2
      h.setPointerCapture(e.pointerId)
      let w = startW
      const move = (ev: PointerEvent) => {
        w = Math.round(Math.max(32, Math.min(maxW, startW + (sign * (ev.clientX - startX)) / scale)))
        dom.style.width = `${w}px`
      }
      const up = () => {
        h.removeEventListener('pointermove', move)
        h.removeEventListener('pointerup', up)
        h.removeEventListener('pointercancel', up)
        set({ width: w })
      }
      h.addEventListener('pointermove', move)
      h.addEventListener('pointerup', up)
      h.addEventListener('pointercancel', up)
    })
  }
  img.addEventListener('load', () => dom.dispatchEvent(new Event('load', { bubbles: true })))

  return {
    dom,
    update(n: PMNode) {
      if (n.type !== node.type) return false
      node = n
      apply()
      return true
    },
    selectNode() {
      dom.classList.add('ProseMirror-selectednode')
      renderBar()
    },
    deselectNode() {
      dom.classList.remove('ProseMirror-selectednode')
      altEditing = false
    },
    stopEvent(e: Event) {
      const t = e.target as HTMLElement
      return !!(t.closest?.('.od-img-bar') || t.classList?.contains('od-img-handle'))
    },
    ignoreMutation: () => true,
  }
}

// ---------------------------------------------------------------------------
// Smart chips

export const Mention = Node.create({
  name: 'mention',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      id: { default: null, parseHTML: (e) => e.getAttribute('data-id') },
      name: { default: '', parseHTML: (e) => e.getAttribute('data-name') ?? (e.textContent ?? '').replace(/^@/, '') },
      color: { default: null, parseHTML: (e) => e.getAttribute('data-color') },
    }
  },
  parseHTML() {
    return [{ tag: 'span[data-mention]' }]
  },
  renderHTML({ node }) {
    return ['span', { 'data-mention': '', 'data-id': node.attrs.id, 'data-name': node.attrs.name, 'data-color': node.attrs.color, class: 'od-smart od-mention-chip' }, '@' + node.attrs.name]
  },
  renderText({ node }) {
    return '@' + node.attrs.name
  },
})

export function formatDate(iso: string, style: 'long' | 'short' = 'long'): string {
  const d = new Date(iso.length <= 10 ? iso + 'T12:00:00' : iso)
  if (Number.isNaN(d.getTime())) return iso
  return style === 'long' ? d.toLocaleDateString('de-DE', { day: 'numeric', month: 'long', year: 'numeric' }) : d.toLocaleDateString('de-DE')
}

export function todayIso(offsetDays = 0): string {
  const d = new Date()
  d.setDate(d.getDate() + offsetDays)
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

export const DateChip = Node.create({
  name: 'dateChip',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return { date: { default: todayIso(), parseHTML: (e) => e.getAttribute('data-date') } }
  },
  parseHTML() {
    return [{ tag: 'span[data-date-chip]' }]
  },
  renderHTML({ node }) {
    return ['span', { 'data-date-chip': '', 'data-date': node.attrs.date, class: 'od-smart od-date-chip' }, formatDate(node.attrs.date)]
  },
  renderText({ node }) {
    return formatDate(node.attrs.date)
  },
  addNodeView() {
    return ({ editor, node, getPos }) => {
      const rt = runtimeOf(editor)
      const dom = el('span', 'od-smart od-date-chip')
      dom.setAttribute('data-date-chip', '')
      dom.contentEditable = 'false'
      const label = el('span')
      dom.appendChild(uiIcon('calendar', 12))
      dom.appendChild(label)
      const input = el('input', 'od-date-input')
      input.type = 'date'
      input.tabIndex = -1
      dom.appendChild(input)
      let cur = node
      const show = () => {
        label.textContent = formatDate(cur.attrs.date)
        dom.setAttribute('data-date', cur.attrs.date)
        input.value = cur.attrs.date
      }
      show()
      dom.addEventListener('mousedown', (e) => {
        if (rt.readOnly() || !editor.isEditable) return
        e.preventDefault()
        try {
          input.showPicker()
        } catch {
          input.focus()
        }
      })
      input.addEventListener('change', () => {
        const pos = (getPos as () => number | undefined)()
        if (pos == null || !input.value) return
        editor.view.dispatch(editor.state.tr.setNodeMarkup(pos, undefined, { ...cur.attrs, date: input.value }))
      })
      return {
        dom,
        update(n) {
          if (n.type !== cur.type) return false
          cur = n
          show()
          return true
        },
        stopEvent: (e) => e.target === input,
        ignoreMutation: () => true,
      }
    }
  },
})

export const DocChip = Node.create({
  name: 'docChip',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      docId: { default: null, parseHTML: (e) => e.getAttribute('data-doc-id') },
      title: { default: '', parseHTML: (e) => e.getAttribute('data-title') ?? e.textContent ?? '' },
      url: { default: null, parseHTML: (e) => safeLinkUrl(e.getAttribute('href')) },
      app: { default: 'docs', parseHTML: (e) => e.getAttribute('data-app') ?? 'docs' },
    }
  },
  parseHTML() {
    return [{ tag: 'a[data-doc-chip]' }]
  },
  renderHTML({ node }) {
    return ['a', { 'data-doc-chip': '', 'data-doc-id': node.attrs.docId, 'data-title': node.attrs.title, 'data-app': node.attrs.app, href: safeLinkUrl(node.attrs.url), class: 'od-smart od-doc-chip' }, node.attrs.title]
  },
  renderText({ node }) {
    return node.attrs.title
  },
  addNodeView() {
    return ({ editor, node }) => {
      const rt = runtimeOf(editor)
      const dom = el('span', 'od-smart od-doc-chip')
      dom.contentEditable = 'false'
      dom.setAttribute('data-doc-chip', '')
      const app = (['docs', 'sheets', 'slides'].includes(node.attrs.app) ? node.attrs.app : 'docs') as 'docs' | 'sheets' | 'slides'
      dom.appendChild(uiIcon(app, 12))
      dom.appendChild(el('span', undefined, node.attrs.title || 'Dokument'))
      dom.title = safeLinkUrl(node.attrs.url) ? `Öffnen: ${node.attrs.title}` : node.attrs.title
      const url = safeLinkUrl(node.attrs.url)
      dom.addEventListener('click', (e) => {
        if (!url) return
        if (editor.isEditable && !(e.ctrlKey || e.metaKey)) return
        e.preventDefault()
        rt.openLink(url)
      })
      dom.addEventListener('dblclick', () => url && rt.openLink(url))
      return { dom, ignoreMutation: () => true }
    }
  },
})

// ---------------------------------------------------------------------------
// Bookmarks and cross references

export const Bookmark = Node.create({
  name: 'bookmark',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      id: { default: null, parseHTML: (e) => e.getAttribute('data-bookmark') || e.getAttribute('id') },
      name: { default: '', parseHTML: (e) => e.getAttribute('data-name') ?? '' },
    }
  },
  parseHTML() {
    return [{ tag: 'span[data-bookmark]' }]
  },
  renderHTML({ node }) {
    return ['span', { 'data-bookmark': node.attrs.id, id: 'bm-' + node.attrs.id, 'data-name': node.attrs.name, class: 'od-bookmark', title: `Lesezeichen: ${node.attrs.name}` }]
  },
  renderText() {
    return ''
  },
  addNodeView() {
    return ({ node }) => {
      const dom = el('span', 'od-bookmark')
      dom.contentEditable = 'false'
      dom.setAttribute('data-bookmark', node.attrs.id)
      dom.id = 'bm-' + node.attrs.id
      dom.title = `Lesezeichen: ${node.attrs.name}`
      dom.appendChild(uiIcon('bookmark', 11))
      return { dom, ignoreMutation: () => true }
    }
  },
})

export interface RefTarget {
  id: string
  kind: 'heading' | 'bookmark' | 'caption'
  label: string
  pos: number
}

/** Headings, bookmarks and captions a cross reference can point to. */
export function refTargets(doc: PMNode): RefTarget[] {
  const out: RefTarget[] = []
  doc.descendants((n, pos) => {
    if (n.type.name === 'heading' && n.attrs.bid && n.textContent.trim()) out.push({ id: n.attrs.bid, kind: 'heading', label: n.textContent.trim(), pos })
    else if (n.type.name === 'paragraph' && n.attrs.caption && n.attrs.bid) out.push({ id: n.attrs.bid, kind: 'caption', label: captionLabels(doc).get(n.attrs.bid) ?? n.textContent, pos })
    else if (n.type.name === 'bookmark' && n.attrs.id) out.push({ id: n.attrs.id, kind: 'bookmark', label: n.attrs.name || n.attrs.id, pos })
    return !n.isTextblock || n.childCount > 0
  })
  return out
}

// Positions of all block ids and bookmark ids, built once per document (cross references
// redraw on every change, so a walk per reference would be slow in long documents).
const targetIndex = new WeakMap<PMNode, Map<string, number>>()

/** Find a target position: block id (heading, caption) or bookmark id. */
export function targetPos(doc: PMNode, id: string): number | null {
  let idx = targetIndex.get(doc)
  if (!idx) {
    idx = new Map()
    const m = idx
    doc.descendants((n, pos) => {
      if (n.attrs.bid && !m.has(n.attrs.bid)) m.set(n.attrs.bid, pos)
      if (n.type.name === 'bookmark' && n.attrs.id && !m.has(n.attrs.id)) m.set(n.attrs.id, pos)
      // Bookmarks sit in text; other inline content has no targets.
      return !n.isTextblock || n.childCount > 0
    })
    targetIndex.set(doc, idx)
  }
  return idx.get(id) ?? null
}

export const CAPTION_KINDS: Record<string, string> = { figure: 'Abbildung', table: 'Tabelle', equation: 'Gleichung' }

const captionCache = new WeakMap<PMNode, Map<string, string>>()
// Caption paragraphs of one top-level block: [kind, bid] in order (unchanged blocks keep their node).
const blockCaptions = new WeakMap<PMNode, [string, string | null][]>()

function captionsOf(block: PMNode): [string, string | null][] {
  let c = blockCaptions.get(block)
  if (!c) {
    c = []
    const visit = (node: PMNode) => {
      if (node.type.name === 'paragraph') {
        if (node.attrs.caption) c!.push([String(node.attrs.caption), node.attrs.bid ?? null])
        return
      }
      if (node.isTextblock || node.isAtom) return
      node.forEach(visit)
    }
    visit(block)
    blockCaptions.set(block, c)
  }
  return c
}

/** "Abbildung 2" etc. for each caption paragraph, by block id. */
export function captionLabels(doc: PMNode): Map<string, string> {
  const hit = captionCache.get(doc)
  if (hit) return hit
  const n: Record<string, number> = {}
  const out = new Map<string, string>()
  doc.forEach((block) => {
    for (const [k, bid] of captionsOf(block)) {
      n[k] = (n[k] ?? 0) + 1
      if (bid) out.set(bid, `${CAPTION_KINDS[k] ?? k} ${n[k]}`)
    }
  })
  captionCache.set(doc, out)
  return out
}

export type RefShow = 'text' | 'page' | 'number' | 'above'

export function crossRefText(doc: PMNode, target: string, show: RefShow, pageOf: (pos: number) => number | null, from?: number): string {
  const pos = targetPos(doc, target)
  if (pos == null) return 'Fehler! Verweisquelle nicht gefunden.'
  const node = doc.nodeAt(pos)
  if (show === 'page') {
    const p = pageOf(pos)
    return p ? String(p) : '?'
  }
  if (show === 'above') return from != null && from > pos ? 'oben' : 'unten'
  if (node?.type.name === 'bookmark') {
    // Text of the paragraph that holds the bookmark.
    const $p = doc.resolve(pos)
    return show === 'number' ? '' : $p.parent.textContent.trim().slice(0, 80)
  }
  if (node?.attrs.caption) {
    const label = captionLabels(doc).get(node.attrs.bid) ?? ''
    return show === 'number' ? label : `${label}: ${node.textContent}`.trim()
  }
  return node?.textContent.trim() ?? ''
}

export const CrossRef = Node.create({
  name: 'crossRef',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      target: { default: null, parseHTML: (e) => e.getAttribute('data-target') },
      show: { default: 'text', parseHTML: (e) => e.getAttribute('data-show') ?? 'text' },
      cached: { default: '', parseHTML: (e) => e.textContent ?? '' },
    }
  },
  parseHTML() {
    return [{ tag: 'a[data-xref]' }]
  },
  renderHTML({ node }) {
    return ['a', { 'data-xref': '', 'data-target': node.attrs.target, 'data-show': node.attrs.show, href: '#' + node.attrs.target, class: 'od-xref' }, node.attrs.cached || '→']
  },
  renderText({ node }) {
    return node.attrs.cached || ''
  },
  addNodeView() {
    return ({ editor, node, getPos }) => {
      const rt = runtimeOf(editor)
      const dom = el('span', 'od-xref')
      dom.contentEditable = 'false'
      dom.setAttribute('data-xref', '')
      let cur = node
      const render = () => {
        const pos = (getPos as () => number | undefined)()
        dom.textContent = crossRefText(editor.state.doc, cur.attrs.target, cur.attrs.show, rt.pageOf, pos)
        dom.title = 'Querverweis (Strg+Klick springt zum Ziel)'
      }
      render()
      const onUpdate = () => render()
      editor.on('update', onUpdate)
      rt.events.addEventListener('layout', onUpdate)
      dom.addEventListener('click', (e) => {
        if (editor.isEditable && !(e.ctrlKey || e.metaKey)) return
        const p = targetPos(editor.state.doc, cur.attrs.target)
        if (p == null) return
        const t = editor.view.nodeDOM(p) as HTMLElement | null
        ;(t?.nodeType === 1 ? t : t?.parentElement)?.scrollIntoView({ block: 'center', behavior: 'smooth' })
      })
      return {
        dom,
        update(n) {
          if (n.type !== cur.type) return false
          cur = n
          render()
          return true
        },
        destroy() {
          editor.off('update', onUpdate)
          rt.events.removeEventListener('layout', onUpdate)
        },
        ignoreMutation: () => true,
      }
    }
  },
})

// ---------------------------------------------------------------------------
// Citations and bibliography

function sourcesOf(editor: Editor): Map<string, Source> {
  const ydoc = runtimeOf(editor).ydoc
  return new Map((ydoc ? listSources(ydoc) : []).map((s) => [s.id, s]))
}

function watchSources(editor: Editor, fn: () => void): () => void {
  const ydoc = runtimeOf(editor).ydoc
  if (!ydoc) return () => {}
  const m = ydoc.getMap(SOURCES_KEY)
  m.observe(fn)
  return () => m.unobserve(fn)
}

export const Citation = Node.create({
  name: 'citation',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      source: { default: null, parseHTML: (e) => e.getAttribute('data-source') },
      page: { default: null, parseHTML: (e) => e.getAttribute('data-page') },
      cached: { default: '', parseHTML: (e) => e.textContent ?? '' },
    }
  },
  parseHTML() {
    return [{ tag: 'span[data-citation]' }]
  },
  renderHTML({ node }) {
    return ['span', { 'data-citation': '', 'data-source': node.attrs.source, 'data-page': node.attrs.page, class: 'od-cite' }, node.attrs.cached || '(Quelle)']
  },
  renderText({ node }) {
    return node.attrs.cached || ''
  },
  addNodeView() {
    return ({ editor, node }) => {
      const dom = el('span', 'od-cite')
      dom.contentEditable = 'false'
      dom.setAttribute('data-citation', '')
      let cur = node
      const render = () => {
        const s = sourcesOf(editor).get(cur.attrs.source)
        dom.textContent = citationLabel(s, cur.attrs.page ?? undefined)
        dom.title = s ? `${s.author}: ${s.title} (${s.year})` : 'Quelle fehlt'
      }
      render()
      const off = watchSources(editor, render)
      return {
        dom,
        update(n) {
          if (n.type !== cur.type) return false
          cur = n
          render()
          return true
        },
        destroy: off,
        ignoreMutation: () => true,
      }
    }
  },
})

const citedCache = new WeakMap<PMNode, Set<string>>()

/** Sources cited in the document, in bibliography order. */
export function citedSources(doc: PMNode, sources: Source[]): Source[] {
  let ids = citedCache.get(doc)
  if (!ids) {
    const set = new Set<string>()
    doc.descendants((n) => {
      if (n.type.name === 'citation' && n.attrs.source) set.add(n.attrs.source)
      return true
    })
    citedCache.set(doc, (ids = set))
  }
  return sources.filter((s) => ids!.has(s.id))
}

export const Bibliography = Node.create({
  name: 'bibliography',
  group: 'block',
  atom: true,
  selectable: true,
  parseHTML() {
    return [{ tag: 'div[data-type="bibliography"]' }]
  },
  renderHTML({ HTMLAttributes }) {
    return ['div', mergeAttributes(HTMLAttributes, { 'data-type': 'bibliography', class: 'od-bib' })]
  },
  addNodeView() {
    return ({ editor, node }) => {
      const dom = el('div', 'od-bib')
      dom.contentEditable = 'false'
      dom.setAttribute('data-type', 'bibliography')
      if (node.attrs.bid) dom.setAttribute('data-bid', node.attrs.bid)
      let last = ''
      const render = () => {
        const ydoc = runtimeOf(editor).ydoc
        const list = citedSources(editor.state.doc, ydoc ? listSources(ydoc) : [])
        const key = JSON.stringify(list)
        if (key === last) return
        last = key
        dom.textContent = ''
        dom.appendChild(el('div', 'od-bib-title', 'Literaturverzeichnis'))
        if (!list.length) dom.appendChild(el('div', 'od-toc-empty', 'Noch keine Zitate im Dokument.'))
        for (const s of list) dom.appendChild(el('div', 'od-bib-entry', bibliographyLine(s)))
      }
      render()
      const off = watchSources(editor, () => {
        last = ''
        render()
      })
      editor.on('update', render)
      return {
        dom,
        update: (n) => n.type.name === 'bibliography',
        destroy() {
          off()
          editor.off('update', render)
        },
        ignoreMutation: () => true,
      }
    }
  },
})

// ---------------------------------------------------------------------------
// Equations (LaTeX, rendered with KaTeX, MIT; loaded on first use)

type Katex = { render: (tex: string, el: HTMLElement, o: Record<string, unknown>) => void; renderToString: (tex: string, o: Record<string, unknown>) => string }
let katexPromise: Promise<Katex> | null = null
export function loadKatex(): Promise<Katex> {
  if (!katexPromise) {
    katexPromise = Promise.all([import('katex'), import('katex/dist/katex.min.css').catch(() => null)]).then(([m]) => ((m as { default?: Katex }).default ?? (m as unknown as Katex)))
  }
  return katexPromise
}

export const Equation = Node.create({
  name: 'equation',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      latex: { default: '', parseHTML: (e) => e.getAttribute('data-latex') ?? e.textContent ?? '' },
      display: { default: false, parseHTML: (e) => e.getAttribute('data-display') === 'true' },
    }
  },
  parseHTML() {
    return [{ tag: 'span[data-equation]' }]
  },
  renderHTML({ node }) {
    return ['span', { 'data-equation': '', 'data-latex': node.attrs.latex, 'data-display': String(!!node.attrs.display), class: 'od-eq' }, node.attrs.latex]
  },
  renderText({ node }) {
    return node.attrs.latex
  },
  addNodeView() {
    return ({ editor, node, getPos }) => {
      const rt = runtimeOf(editor)
      const dom = el('span', 'od-eq')
      dom.contentEditable = 'false'
      dom.setAttribute('data-equation', '')
      const out = el('span', 'od-eq-out')
      dom.appendChild(out)
      let cur = node
      let editing: HTMLInputElement | null = null
      const render = () => {
        dom.classList.toggle('od-eq-display', !!cur.attrs.display)
        out.textContent = cur.attrs.latex || 'Formel'
        void loadKatex().then(
          (k) => {
            try {
              k.render(cur.attrs.latex || '\\square', out, { throwOnError: false, displayMode: !!cur.attrs.display, output: 'htmlAndMathml' })
              dom.dispatchEvent(new Event('load', { bubbles: true }))
            } catch {
              out.textContent = cur.attrs.latex
            }
          },
          () => void 0,
        )
      }
      const edit = () => {
        if (editing || rt.readOnly() || !editor.isEditable) return
        const input = el('input', 'od-eq-input')
        input.value = cur.attrs.latex
        input.placeholder = 'LaTeX, z. B. \\frac{a}{b}'
        input.setAttribute('data-testid', 'equation-input')
        editing = input
        dom.appendChild(input)
        const commit = () => {
          if (!editing) return
          editing = null
          input.remove()
          const pos = (getPos as () => number | undefined)()
          if (pos != null && input.value !== cur.attrs.latex) editor.view.dispatch(editor.state.tr.setNodeMarkup(pos, undefined, { ...cur.attrs, latex: input.value }))
        }
        input.addEventListener('keydown', (e) => {
          e.stopPropagation()
          if (e.key === 'Enter') commit()
          if (e.key === 'Escape') {
            editing = null
            input.remove()
          }
        })
        input.addEventListener('blur', commit)
        requestAnimationFrame(() => input.focus())
      }
      dom.addEventListener('dblclick', edit)
      render()
      return {
        dom,
        update(n) {
          if (n.type !== cur.type) return false
          const changed = n.attrs.latex !== cur.attrs.latex || n.attrs.display !== cur.attrs.display
          cur = n
          if (changed) render()
          return true
        },
        selectNode() {
          dom.classList.add('ProseMirror-selectednode')
        },
        deselectNode() {
          dom.classList.remove('ProseMirror-selectednode')
        },
        stopEvent: (e) => !!editing && e.target === editing,
        ignoreMutation: () => true,
      }
    }
  },
})

// ---------------------------------------------------------------------------
// Text box

export const TextBox = Node.create({
  name: 'textBox',
  group: 'block',
  content: 'block+',
  defining: true,
  addAttributes() {
    return { align: { default: 'full', parseHTML: (e) => e.getAttribute('data-align') ?? 'full' } }
  },
  parseHTML() {
    return [{ tag: 'div[data-type="text-box"]' }]
  },
  renderHTML({ node, HTMLAttributes }) {
    return ['div', mergeAttributes(HTMLAttributes, { 'data-type': 'text-box', 'data-align': node.attrs.align, class: 'od-textbox' }), 0]
  },
})

export function selectNodeAt(editor: Editor, pos: number) {
  editor.view.dispatch(editor.state.tr.setSelection(NodeSelection.create(editor.state.doc, pos)))
}
