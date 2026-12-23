import { getSchema, type AnyExtension } from '@tiptap/core'
import type { Schema } from '@tiptap/pm/model'
import StarterKit from '@tiptap/starter-kit'
import { TaskList, TaskItem } from '@tiptap/extension-list'
import { Table, TableRow, TableHeader, TableCell } from '@tiptap/extension-table'
import { TextStyle, Color, FontFamily, FontSize } from '@tiptap/extension-text-style'
import Highlight from '@tiptap/extension-highlight'
import Subscript from '@tiptap/extension-subscript'
import Superscript from '@tiptap/extension-superscript'
import TextAlign from '@tiptap/extension-text-align'
import Typography from '@tiptap/extension-typography'
import { BlockAttrs } from './blockAttrs'
import { BlockIds } from './blockIds'
import { Footnote, PageBreak, TableOfContents } from './nodes'
import { Bibliography, Bookmark, Citation, CrossRef, DateChip, DocChip, DocImage, Equation, Mention, TextBox } from './objects'
import { DocsContext } from './runtime'
import { Deletion, FormatChange, Insertion, Suggestions, type SuggestionAuthor, type SuggestionMode } from './suggestions'
import { FindReplace } from './findReplace'
import { safeLinkUrl } from '../security/url'

export const GERMAN_QUOTES = { openDoubleQuote: '„', closeDoubleQuote: '“', openSingleQuote: '‚', closeSingleQuote: '‘' }

export interface DocsExtensionOptions {
  getMode?: () => SuggestionMode
  getAuthor?: () => SuggestionAuthor
  /** 'de' = „…“ and ‚…‘ (default), 'en' = “…”. */
  quotes?: 'de' | 'en'
}

/** The schema-defining extensions plus editing helpers. No view-only plugins (collaboration, pagination). */
export function createDocsExtensions(o: DocsExtensionOptions = {}): AnyExtension[] {
  return [
    StarterKit.configure({
      undoRedo: false,
      trailingNode: false,
      heading: { levels: [1, 2, 3, 4, 5, 6] },
      // One URL check for every link (SEC-12): http, https, mailto, tel, #anchor.
      link: { openOnClick: false, autolink: true, defaultProtocol: 'https', isAllowedUri: (url) => safeLinkUrl(url) !== null },
      dropcursor: { color: '#2563eb', width: 2 },
    }),
    TaskList,
    TaskItem.configure({ nested: true }),
    Table.configure({ resizable: false, allowTableNodeSelection: true }),
    TableRow,
    TableHeader,
    TableCell,
    TextStyle,
    Color,
    FontFamily,
    FontSize,
    Highlight.configure({ multicolor: true }),
    Subscript,
    Superscript,
    TextAlign.configure({ types: ['heading', 'paragraph'] }),
    Typography.configure(o.quotes === 'en' ? {} : GERMAN_QUOTES),
    BlockAttrs,
    BlockIds,
    DocImage,
    PageBreak,
    Footnote,
    TableOfContents,
    Mention,
    DateChip,
    DocChip,
    Bookmark,
    CrossRef,
    Citation,
    Bibliography,
    Equation,
    TextBox,
    DocsContext,
    Insertion,
    Deletion,
    FormatChange,
    Suggestions.configure({
      ...(o.getMode ? { getMode: o.getMode } : {}),
      ...(o.getAuthor ? { getAuthor: o.getAuthor } : {}),
    }),
    FindReplace,
  ]
}

let cached: Schema | null = null
export function getDocsSchema(): Schema {
  if (!cached) cached = getSchema(createDocsExtensions())
  return cached
}

export * from './blockAttrs'
export * from './blockIds'
export * from './nodes'
export * from './objects'
export * from './runtime'
export * from './suggestions'
export * from './findReplace'
export * from './pagination'
export * from './showMarks'
export * from './atMenu'
