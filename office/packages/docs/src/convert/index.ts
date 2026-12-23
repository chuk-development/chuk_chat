import type { Node as PMNode, Schema } from '@tiptap/pm/model'
import type { DocSettings, Source } from '../collab/ydoc'
import type { CommentExport } from './docx-export'
import type { ImportedComment } from './docx-import'
import { docToHtml, docToText, htmlStringToDoc, textToDoc } from './html'
import { docToMarkdown, markdownToDoc } from './markdown'
import { docToTypst } from './typst'
import { compileTypstPdf } from './pdf'
import { docxToOdt, odtToDocx } from './odt'

// docx (docx, mammoth, jszip: about 1 MB) loads on first use.
const docxExport = () => import('./docx-export').then((m) => m.docToDocx)
const docxImport = () => import('./docx-import').then((m) => m.docxToDoc)

export const EXPORT_FORMATS = ['docx', 'odt', 'pdf', 'md', 'html', 'txt', 'typ'] as const
export const IMPORT_FORMATS = ['docx', 'odt', 'md', 'html', 'txt'] as const

export const MIME: Record<string, string> = {
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  odt: 'application/vnd.oasis.opendocument.text',
  pdf: 'application/pdf',
  md: 'text/markdown;charset=utf-8',
  html: 'text/html;charset=utf-8',
  txt: 'text/plain;charset=utf-8',
  typ: 'text/plain;charset=utf-8',
}

export interface ExportContext {
  comments?: CommentExport[]
  header?: string
  footer?: string
  title?: string
  /** All document settings (page setup, design, header/footer details). */
  settings?: DocSettings
  /** Page of a position (cached TOC page numbers); from the live view. */
  pageOf?: (pos: number) => number | null
  /** Sources for citations and the bibliography. */
  sources?: Source[]
}

export function normalizeFormat(f: string): string {
  const x = f.toLowerCase().replace(/^\./, '')
  if (x === 'markdown') return 'md'
  if (x === 'htm') return 'html'
  if (x === 'text' || x === 'plain') return 'txt'
  if (x === 'typst') return 'typ'
  return x
}

function typstOpts(ctx: ExportContext) {
  return { header: ctx.header, footer: ctx.footer, title: ctx.title, settings: ctx.settings, sources: ctx.sources }
}

export async function exportDoc(doc: PMNode, format: string, ctx: ExportContext = {}): Promise<Uint8Array> {
  const f = normalizeFormat(format)
  const enc = (s: string) => new TextEncoder().encode(s)
  switch (f) {
    case 'docx':
      return (await docxExport())(doc, ctx)
    case 'odt':
      return docxToOdt(await (await docxExport())(doc, ctx))
    case 'md':
      return enc(docToMarkdown(doc, { sources: ctx.sources }))
    case 'html':
      return enc(docToHtml(doc, ctx.title || 'Dokument', ctx))
    case 'txt':
      return enc(docToText(doc))
    case 'typ':
      return enc(docToTypst(doc, typstOpts(ctx)).source)
    case 'pdf':
      return compileTypstPdf(docToTypst(doc, typstOpts(ctx)))
    default:
      throw new Error(`Unbekanntes Exportformat: ${format}`)
  }
}

export interface ImportResult {
  doc: PMNode
  comments: ImportedComment[]
  warnings: string[]
  /** Page setup, header and footer from the file (docx). */
  settings?: Partial<DocSettings>
}

export async function importDoc(data: ArrayBuffer | Uint8Array, format: string, schema: Schema): Promise<ImportResult> {
  const f = normalizeFormat(format)
  const bytes = data instanceof Uint8Array ? data : new Uint8Array(data)
  const text = () => new TextDecoder().decode(bytes)
  switch (f) {
    case 'docx':
      return (await docxImport())(bytes, schema)
    case 'odt':
      return (await docxImport())(await odtToDocx(bytes), schema)
    case 'md':
      return { doc: markdownToDoc(text(), schema), comments: [], warnings: [] }
    case 'html':
      return { doc: htmlStringToDoc(text(), schema), comments: [], warnings: [] }
    case 'txt':
      return { doc: textToDoc(text(), schema), comments: [], warnings: [] }
    default:
      throw new Error(`Unbekanntes Importformat: ${format}`)
  }
}

export * from './markdown'
export * from './html'
export * from './typst'
export * from './pdf'
export * from './odt'
export * from './image'
export * from './blobs'
export type { CommentExport } from './docx-export'
export type { ImportedComment } from './docx-import'
export { cssColorToHex, cssSizeToPt, firstFamily } from './css'
