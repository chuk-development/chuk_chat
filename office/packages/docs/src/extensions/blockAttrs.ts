import { Extension } from '@tiptap/core'

/** Block types that carry a stable block id (`bid`). Top-level blocks and list items. */
export const ID_BLOCK_TYPES = [
  'paragraph',
  'heading',
  'blockquote',
  'codeBlock',
  'bulletList',
  'orderedList',
  'taskList',
  'listItem',
  'taskItem',
  'table',
  'image',
  'horizontalRule',
  'pageBreak',
  'tableOfContents',
]

/** Text blocks that take paragraph formatting. */
export const TEXT_BLOCK_TYPES = ['paragraph', 'heading']

export const INDENT_PX = 47.25 // 1.25 cm at 96 dpi
export const MAX_INDENT = 8

/**
 * Global attributes:
 * - `bid`: stable block id for the AI view (`[b12] ...`).
 * - `indent`, `lineHeight`, `spaceBefore`, `spaceAfter` (pt): paragraph format.
 * - heading `isTitle`: the style "Titel".
 */
export const BlockAttrs = Extension.create({
  name: 'blockAttrs',
  addGlobalAttributes() {
    return [
      {
        types: ID_BLOCK_TYPES,
        attributes: {
          bid: {
            default: null,
            keepOnSplit: false,
            parseHTML: (el) => el.getAttribute('data-bid'),
            renderHTML: (attrs) => (attrs.bid ? { 'data-bid': attrs.bid } : {}),
          },
        },
      },
      {
        types: TEXT_BLOCK_TYPES,
        attributes: {
          indent: {
            default: 0,
            parseHTML: (el) => {
              const v = el.getAttribute('data-indent')
              if (v) return Number(v) || 0
              const ml = parseFloat((el as HTMLElement).style?.marginLeft || '')
              return ml > 0 ? Math.min(MAX_INDENT, Math.round(ml / INDENT_PX)) : 0
            },
            renderHTML: (attrs) =>
              attrs.indent ? { 'data-indent': attrs.indent, style: `margin-left:${attrs.indent * INDENT_PX}px` } : {},
          },
          lineHeight: {
            default: null,
            parseHTML: (el) => {
              const v = (el as HTMLElement).style?.lineHeight
              return v && /^[\d.]+$/.test(v) ? Number(v) : null
            },
            renderHTML: (attrs) => (attrs.lineHeight ? { style: `line-height:${attrs.lineHeight}` } : {}),
          },
          spaceBefore: {
            default: null,
            parseHTML: (el) => numAttr(el.getAttribute('data-space-before')),
            renderHTML: (attrs) =>
              attrs.spaceBefore != null
                ? { 'data-space-before': attrs.spaceBefore, style: `padding-top:${attrs.spaceBefore}pt` }
                : {},
          },
          spaceAfter: {
            default: null,
            parseHTML: (el) => numAttr(el.getAttribute('data-space-after')),
            renderHTML: (attrs) =>
              attrs.spaceAfter != null
                ? { 'data-space-after': attrs.spaceAfter, style: `padding-bottom:${attrs.spaceAfter}pt` }
                : {},
          },
        },
      },
      {
        types: ['heading'],
        attributes: {
          isTitle: {
            default: false,
            parseHTML: (el) => el.getAttribute('data-title') === 'true' || el.classList.contains('title'),
            renderHTML: (attrs) => (attrs.isTitle ? { 'data-title': 'true', class: 'od-title' } : {}),
          },
        },
      },
    ]
  },
})

function numAttr(v: string | null): number | null {
  if (v == null || v === '') return null
  const n = Number(v)
  return Number.isFinite(n) ? n : null
}
