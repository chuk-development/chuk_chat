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
  'textBox',
  'bibliography',
]

/** Text blocks that take paragraph formatting. */
export const TEXT_BLOCK_TYPES = ['paragraph', 'heading']

/** Block types that can carry a block-level suggestion (`sug`). */
export const SUG_BLOCK_TYPES = [...ID_BLOCK_TYPES, 'tableRow']

export const INDENT_PX = 47.25 // 1.25 cm at 96 dpi
export const MAX_INDENT = 8

/**
 * Global attributes:
 * - `bid`: stable block id for the AI view (`[b12] ...`).
 * - `indent`, `firstLine` (pt, negative = hanging), `lineHeight`, `spaceBefore`, `spaceAfter` (pt), `shading`: paragraph format.
 * - heading `isTitle`: the style "Titel"; paragraph `subtitle`: "Untertitel"; paragraph `caption`: figure/table/equation caption.
 * - `sug`: a block-level suggestion (inserted, deleted, split, joined, formatted), see suggestions.ts.
 * - orderedList `multilevel` (1., 1.1., 1.1.1.), horizontalRule `variant`, table `borders`, cell `background`.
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
        types: SUG_BLOCK_TYPES,
        attributes: {
          sug: {
            default: null,
            keepOnSplit: false,
            parseHTML: () => null,
            renderHTML: (attrs) => {
              const s = attrs.sug as { type?: string; id?: string; kind?: string } | null
              return s?.type ? { 'data-sug': s.type, 'data-sug-id': s.id, ...(s.kind === 'ai' ? { 'data-sug-ai': '' } : {}) } : {}
            },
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
          firstLine: {
            default: null,
            parseHTML: (el) => numAttr(el.getAttribute('data-first-line')),
            renderHTML: (attrs) => {
              const v = attrs.firstLine as number | null
              if (!v) return {}
              // Hanging indent: the first line sticks out, the rest moves in.
              return v > 0
                ? { 'data-first-line': v, style: `text-indent:${v}pt` }
                : { 'data-first-line': v, style: `text-indent:${v}pt;padding-left:${-v}pt` }
            },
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
          shading: {
            default: null,
            parseHTML: (el) => el.getAttribute('data-shading'),
            renderHTML: (attrs) => (attrs.shading ? { 'data-shading': attrs.shading, style: `background-color:${attrs.shading}` } : {}),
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
      {
        types: ['paragraph'],
        attributes: {
          subtitle: {
            default: false,
            parseHTML: (el) => el.getAttribute('data-subtitle') === 'true' || el.classList.contains('subtitle'),
            renderHTML: (attrs) => (attrs.subtitle ? { 'data-subtitle': 'true', class: 'od-subtitle' } : {}),
          },
          caption: {
            default: null,
            parseHTML: (el) => el.getAttribute('data-caption'),
            renderHTML: (attrs) => (attrs.caption ? { 'data-caption': attrs.caption, class: 'od-caption' } : {}),
          },
        },
      },
      {
        types: ['orderedList'],
        attributes: {
          multilevel: {
            default: false,
            parseHTML: (el) => el.getAttribute('data-multilevel') === 'true',
            renderHTML: (attrs) => (attrs.multilevel ? { 'data-multilevel': 'true' } : {}),
          },
        },
      },
      {
        types: ['horizontalRule'],
        attributes: {
          variant: {
            default: 'solid',
            parseHTML: (el) => el.getAttribute('data-variant') ?? 'solid',
            renderHTML: (attrs) => (attrs.variant && attrs.variant !== 'solid' ? { 'data-variant': attrs.variant } : {}),
          },
        },
      },
      {
        types: ['table'],
        attributes: {
          borders: {
            default: 'all',
            parseHTML: (el) => el.getAttribute('data-borders') ?? 'all',
            renderHTML: (attrs) => (attrs.borders && attrs.borders !== 'all' ? { 'data-borders': attrs.borders } : {}),
          },
        },
      },
      {
        types: ['tableCell', 'tableHeader'],
        attributes: {
          background: {
            default: null,
            parseHTML: (el) => el.getAttribute('data-background') || (el as HTMLElement).style?.backgroundColor || null,
            renderHTML: (attrs) => (attrs.background ? { 'data-background': attrs.background, style: `background-color:${attrs.background}` } : {}),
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
