/**
 * Contract types shared with the editor packages (office/ARCHITECTURE.md,
 * section "AI toolset"). The editors implement `OfficeToolset`; this package
 * runs it. The optional fields marked "extension" are additive: a toolset
 * that ignores them still works.
 */

export type OfficeApp = 'docs' | 'sheets' | 'slides'

export interface ToolDef {
  /** e.g. doc_replace_block */
  name: string
  /** Short, for the model. */
  description: string
  /** JSON Schema of the arguments (type: object). */
  parameters: object
  /**
   * Extension: true when the tool never changes the document (read, check,
   * render). Without it the review uses the naming convention
   * (`read_*`, `*_read*`, `*_check`, `*_render`, `*_overview`, `*_find`).
   */
  readOnly?: boolean
}

export interface ToolChangeInfo {
  /** Short target label for the review row, e.g. `b12` or `E1:E13`. */
  target?: string
  /** Short human summary (German) of the change. */
  summary?: string
  /**
   * Set when the editor recorded the change as a suggestion (mode
   * "suggest"). Then the review can accept or reject it one by one.
   */
  suggestionId?: string
}

export interface ToolResult {
  ok: boolean
  /** Text for the model, also errors and checks. */
  result: string
  /** Optional PNG data URL (render tools). */
  image?: string
  /** Extension: the editor says what this call changed. */
  change?: ToolChangeInfo
}

/**
 * Extension: the third argument of `execute`. The editor puts
 * `aiOrigin(ctx)` as the Yjs transaction origin, so undo and history can
 * group one AI request ("run") into one step group.
 */
export interface ToolCallContext {
  runId: string
  /** Unique per call: `<runId>:<n>`. */
  toolCallId: string
}

export interface OfficeToolset {
  app: OfficeApp
  tools: ToolDef[]
  /** Compact text view with stable ids, for the model. */
  readView(options?: { range?: string; slide?: number }): string
  execute(name: string, args: unknown, ctx?: ToolCallContext): Promise<ToolResult>
}

/** The Yjs transaction origin for an AI tool call. */
export interface AiOrigin {
  kind: 'ai'
  toolCall: string
  run: string
}

export function aiOrigin(ctx: ToolCallContext): AiOrigin {
  return { kind: 'ai', toolCall: ctx.toolCallId, run: ctx.runId }
}

export function isAiOrigin(origin: unknown): origin is AiOrigin {
  return (
    typeof origin === 'object' &&
    origin !== null &&
    (origin as { kind?: unknown }).kind === 'ai' &&
    typeof (origin as { toolCall?: unknown }).toolCall === 'string'
  )
}

/** Run id of an AI origin; falls back to the `<runId>:<n>` call id. */
export function runIdOfOrigin(origin: unknown): string | undefined {
  if (!isAiOrigin(origin)) return undefined
  if (typeof origin.run === 'string') return origin.run
  const i = origin.toolCall.lastIndexOf(':')
  return i > 0 ? origin.toolCall.slice(0, i) : origin.toolCall
}
