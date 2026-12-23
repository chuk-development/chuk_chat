import { Node, mergeAttributes } from '@tiptap/core'
import Image from '@tiptap/extension-image'
import type { Node as PMNode } from '@tiptap/pm/model'

/** Manual page break. A block atom; the pagination puts the next block on a new page. */
export const PageBreak = Node.create({
  name: 'pageBreak',
  group: 'block',
  atom: true,
  selectable: true,
  parseHTML() {
    return [
      { tag: 'div[data-type="page-break"]' },
      {
        tag: 'br',
        getAttrs: (el) => ((el as HTMLElement).style?.pageBreakBefore === 'always' || (el as HTMLElement).getAttribute('type') === 'page' ? null : false),
      },
    ]
  },
  renderHTML({ HTMLAttributes }) {
    return ['div', mergeAttributes(HTMLAttributes, { 'data-type': 'page-break', class: 'od-page-break', contenteditable: 'false' })]
  },
})

/** Simple footnote: an inline atom that keeps its text in an attribute. Numbered by order (CSS counter). */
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
    }
  },
  parseHTML() {
    // Higher priority than the superscript mark, which also parses <sup>.
    return [{ tag: 'sup[data-footnote]', priority: 100 }]
  },
  renderHTML({ HTMLAttributes }) {
    return ['sup', mergeAttributes(HTMLAttributes, { 'data-footnote': '', class: 'od-footnote' })]
  },
  renderText() {
    return ''
  },
})

export interface TocEntry {
  level: number
  text: string
  bid: string | null
}

export function collectHeadings(doc: PMNode): TocEntry[] {
  const out: TocEntry[] = []
  doc.forEach((node) => {
    if (node.type.name === 'heading' && !node.attrs.isTitle && node.textContent.trim()) {
      out.push({ level: node.attrs.level as number, text: node.textContent, bid: node.attrs.bid })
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
      const render = () => {
        const entries = collectHeadings(editor.state.doc)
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
          row.textContent = e.text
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
      return {
        dom,
        update: (n) => n.type.name === 'tableOfContents',
        destroy: () => editor.off('update', render),
        ignoreMutation: () => true,
      }
    }
  },
})

export const MAX_IMAGE_BYTES = 5 * 1024 * 1024

/** Image stored as a data URL in the document, with an optional width in px. */
export const DocImage = Image.extend({
  addAttributes() {
    return {
      ...this.parent?.(),
      width: {
        default: null,
        parseHTML: (el) => {
          const w = el.getAttribute('width') || (el as HTMLElement).style?.width
          const n = w ? parseFloat(w) : NaN
          return Number.isFinite(n) && n > 0 ? Math.round(n) : null
        },
        renderHTML: (attrs) => (attrs.width ? { width: attrs.width, style: `width:${attrs.width}px` } : {}),
      },
    }
  },
}).configure({ allowBase64: true, inline: false })
