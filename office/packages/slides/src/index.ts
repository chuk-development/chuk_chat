export { SlidesEditor, createApi, type SlidesCommentsApi } from './editor/SlidesEditor'
export { SlidesController, COMMANDS, ALL_COMMANDS } from './editor/controller'
export { COMMANDS2 } from './editor/commands2'
export { SlidesModel, AiOrigin, newId, sizeFor, ratioOf, MASTER_ID, layoutSlideId } from './model/deck'
export * from './model/schema'
export * from './model/richtext'
export { LAYOUTS, layoutById } from './model/layouts'
export { THEMES, themeById } from './model/themes'
export { animPlan, visibleAt, type AnimPlan, type PlannedEffect } from './model/anim'
export {
  listComments,
  parseMentions,
  addCommentThread,
  replyToComment,
  setCommentResolved,
  deleteCommentThread,
  importShellComments,
  COMMENTS_KEY,
  type CommentThread,
  type CommentReply,
} from './model/comments'
export { designIdeas, applyDesignIdea, previewIdea, themeVariants, TABLE_STYLES, QUICK_STYLES, type DesignIdea } from './model/design'
export { createSlidesToolset, SLIDE_TOOLS, describeElement } from './ai/toolset'
export { checkSlide, estimateTextHeight } from './ai/check'
export { importPptx, applyImport } from './io/pptxImport'
export { exportPptx, exportPptxBuffer } from './io/pptxExport'
export { buildPdf } from './io/pdf'
export { exportVectorPdf } from './io/pdfVector'
export { SlideView } from './render/SlideView'
export { renderSlidePng } from './render/rasterize'
export { ICON_NAMES } from './render/icons'
export { isBlobRef, resolveDeckRefs } from './render/blobs'
export type { BlobStore, EditorApi, EditorProps, OfficeToolset, OfficeUser, ToolDef, ToolResult } from './types'
export { runPptxImport } from './io/importRunner'
export { ImportLimitError, DEFAULT_LIMITS, safeLinkUrl, sanitizeSvg } from './security'
