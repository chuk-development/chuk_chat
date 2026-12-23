import { DOMSerializer, type Node as PMNode, type Schema } from '@tiptap/pm/model'
import { htmlToDoc } from './markdown'

function esc(s: string) {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
}

export function docToHtmlFragment(doc: PMNode): string {
  const ser = DOMSerializer.fromSchema(doc.type.schema)
  const el = document.createElement('div')
  el.appendChild(ser.serializeFragment(doc.content, { document }))
  return el.innerHTML
}

const HTML_STYLE = `body{font-family:Geist,system-ui,sans-serif;font-size:11pt;line-height:1.5;max-width:42rem;margin:2rem auto;color:#09090b}
h1.od-title{font-size:26pt}table{border-collapse:collapse}td,th{border:1px solid #e4e4e7;padding:4px 8px}
ins.od-ins{color:#15803d;text-decoration:underline}del.od-del{color:#dc2626}div.od-page-break{break-after:page}
img{max-width:100%}blockquote{border-left:3px solid #e4e4e7;margin-left:0;padding-left:1rem;color:#52525b}`

/** A standalone HTML file. Footnotes are listed at the end. */
export function docToHtml(doc: PMNode, title = 'Dokument', _ctx: unknown = {}): string {
  let body = docToHtmlFragment(doc)
  const notes: string[] = []
  doc.descendants((n) => {
    if (n.type.name === 'footnote') notes.push(n.attrs.text)
  })
  if (notes.length) body += `<hr><ol class="footnotes">${notes.map((t) => `<li>${esc(t)}</li>`).join('')}</ol>`
  return `<!doctype html>\n<html lang="de"><head><meta charset="utf-8"><title>${esc(title)}</title><style>${HTML_STYLE}</style></head><body>${body}</body></html>\n`
}

export function htmlStringToDoc(html: string, schema: Schema): PMNode {
  const parsed = new DOMParser().parseFromString(html, 'text/html')
  // Drop the footnote list we write ourselves (it would come back as text).
  parsed.querySelectorAll('ol.footnotes').forEach((e) => e.remove())
  parsed.querySelectorAll('style,script,meta,title').forEach((e) => e.remove())
  return htmlToDoc(parsed.body as HTMLElement, schema)
}

export function docToText(doc: PMNode): string {
  const out: string[] = []
  const walk = (node: PMNode, prefix: string) => {
    node.forEach((child) => {
      if (child.isTextblock) out.push(prefix + child.textBetween(0, child.content.size, '\n', (leaf) => (leaf.type.name === 'hardBreak' ? '\n' : '')))
      else if (child.type.name === 'bulletList' || child.type.name === 'taskList') {
        child.forEach((item) => walkItem(item, prefix, child.type.name === 'taskList' ? (item.attrs.checked ? '[x] ' : '[ ] ') : '• '))
      } else if (child.type.name === 'orderedList') {
        let n = child.attrs.start ?? 1
        child.forEach((item) => walkItem(item, prefix, `${n++}. `))
      } else if (child.type.name === 'table') {
        child.forEach((row) => {
          const cells: string[] = []
          row.forEach((c) => cells.push(c.textContent))
          out.push(prefix + cells.join('\t'))
        })
      } else if (child.type.name === 'horizontalRule') out.push(prefix + '———')
      else if (child.type.name === 'pageBreak') out.push('\f')
      else if (child.type.name === 'image') out.push(prefix + `[Bild${child.attrs.alt ? ': ' + child.attrs.alt : ''}]`)
      else if (child.type.name === 'tableOfContents') out.push(prefix + '[Inhaltsverzeichnis]')
      else walk(child, prefix)
    })
  }
  const walkItem = (item: PMNode, prefix: string, marker: string) => {
    let first = true
    item.forEach((c) => {
      if (c.isTextblock) {
        out.push(prefix + (first ? marker : ' '.repeat(marker.length)) + c.textContent)
        first = false
      } else {
        const sub = { forEach: (fn: (n: PMNode) => void) => fn(c) } as unknown as PMNode
        walk(sub, prefix + '  ')
      }
    })
  }
  walk(doc, '')
  return out.join('\n') + '\n'
}

export function textToDoc(text: string, schema: Schema): PMNode {
  const paras = text.replace(/\r\n?/g, '\n').split('\n')
  const nodes = paras.map((line) => (line.length ? schema.nodes.paragraph.create(null, schema.text(line)) : schema.nodes.paragraph.create()))
  // Collapse runs of empty lines to one empty paragraph.
  const out = nodes.filter((n, i) => n.content.size > 0 || (i > 0 && nodes[i - 1].content.size > 0))
  return schema.topNodeType.create(null, out.length ? out : [schema.nodes.paragraph.create()])
}
