import { Node, mergeAttributes } from '@tiptap/core'
import type { Node as PMNode } from '@tiptap/pm/model'
import { runtimeOf } from './runtime'

/** Manual page break. A block atom; the pagination puts the next block on a new page. */
export const PageBreak = Node.create({
  name: 'pageBreak',
  group: 'block',
  atom: true,
  selectable: true,
  addAttributes() {
    return { kind: { default: 'page', parseHTML: (el) => (el.getAttribute('data-kind') === 'column' ? 'column' : 'page') } }
  },
  parseHTML() {
    return [
      { tag: 'div[data-type="page-break"]' },
      {
        tag: 'br',
        getAttrs: (el) => ((el as HTMLElement).style?.pageBreakBefore === 'always' || (el as HTMLElement).getAttribute('type') === 'page' ? null : false),
      },
    ]
  },
  renderHTML({ node, HTMLAttributes }) {
    return ['div', mergeAttributes(HTMLAttributes, { 'data-type': 'page-break', 'data-kind': node.attrs.kind, class: 'od-page-break', contenteditable: 'false' })]
  },
})

/** Footnote or endnote (kind): an inline atom that keeps its text in an attribute. Numbered by order (CSS counter). */
export const Footnote = Node.create({
  name: 'footnote',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return {
      text: {
        default: '',
        parseHTML: (el) => el.getAttribute('data-text') ?? el.getAttribute('title') ?? '',
        renderHTML: (attrs) => ({ 'data-text': attrs.text, title: attrs.text }),
      },
      kind: {
        default: 'footnote',
        parseHTML: (el) => (el.getAttribute('data-kind') === 'endnote' ? 'endnote' : 'footnote'),
        renderHTML: (attrs) => (attrs.kind === 'endnote' ? { 'data-kind': 'endnote' } : {}),
      },
    }
  },
  parseHTML() {
    // Higher priority than the superscript mark, which also parses <sup>.
    return [{ tag: 'sup[data-footnote]', priority: 100 }]
  },
  renderHTML({ HTMLAttributes }) {
    return ['sup', mergeAttributes(HTMLAttributes, { 'data-footnote': '', class: HTMLAttributes['data-kind'] === 'endnote' ? 'od-footnote od-endnote' : 'od-footnote' })]
  },
  renderText() {
    return ''
  },
})

export interface TocEntry {
  level: number
  text: string
  bid: string | null
  /** Position of the heading in the document. */
  pos?: number
}

/** Headings for the table of contents and the outline (top level and inside text boxes). */
export function collectHeadings(doc: PMNode, maxLevel = 4): TocEntry[] {
  const out: TocEntry[] = []
  doc.forEach((node, offset) => {
    if (node.type.name === 'heading' && !node.attrs.isTitle && node.textContent.trim() && node.attrs.level <= maxLevel) {
      out.push({ level: node.attrs.level as number, text: node.textContent, bid: node.attrs.bid, pos: offset })
    }
  })
  return out
}

/** Table of contents, generated from the headings. A block atom with a live node view. */
export const TableOfContents = Node.create({
  name: 'tableOfContents',
  group: 'block',
  atom: true,
  selectable: true,
  parseHTML() {
    return [{ tag: 'div[data-type="toc"]' }]
  },
  renderHTML({ HTMLAttributes }) {
    return ['div', mergeAttributes(HTMLAttributes, { 'data-type': 'toc', class: 'od-toc' })]
  },
  addNodeView() {
    return ({ editor, node }) => {
      const dom = document.createElement('div')
      dom.className = 'od-toc'
      dom.setAttribute('data-type', 'toc')
      dom.contentEditable = 'false'
      if (node.attrs.bid) dom.setAttribute('data-bid', node.attrs.bid)
      let last = ''
      const rt = runtimeOf(editor)
      const render = () => {
        const entries = collectHeadings(editor.state.doc).map((e) => ({ ...e, page: e.pos != null ? rt.pageOf(e.pos) : null }))
        const key = JSON.stringify(entries)
        if (key === last) return
        last = key
        dom.textContent = ''
        const title = document.createElement('div')
        title.className = 'od-toc-title'
        title.textContent = 'Inhaltsverzeichnis'
        dom.appendChild(title)
        if (!entries.length) {
          const empty = document.createElement('div')
          empty.className = 'od-toc-empty'
          empty.textContent = 'Keine Überschriften im Dokument.'
          dom.appendChild(empty)
        }
        for (const e of entries) {
          const row = document.createElement('div')
          row.className = `od-toc-entry od-toc-l${e.level}`
          const t = document.createElement('span')
          t.className = 'od-toc-text'
          t.textContent = e.text
          const dots = document.createElement('span')
          dots.className = 'od-toc-dots'
          const pg = document.createElement('span')
          pg.className = 'od-toc-page'
          pg.textContent = e.page ? String(e.page) : ''
          row.append(t, dots, pg)
          row.addEventListener('mousedown', (ev) => {
            ev.preventDefault()
            const el = e.bid ? editor.view.dom.querySelector(`[data-bid="${e.bid}"]`) : null
            el?.scrollIntoView({ block: 'start', behavior: 'smooth' })
          })
          dom.appendChild(row)
        }
      }
      render()
      editor.on('update', render)
      rt.events.addEventListener('layout', render)
      return {
        dom,
        update: (n) => n.type.name === 'tableOfContents',
        destroy: () => {
          editor.off('update', render)
          rt.events.removeEventListener('layout', render)
        },
        ignoreMutation: () => true,
      }
    }
  },
})
