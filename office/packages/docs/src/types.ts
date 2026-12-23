// Contracts from office/ARCHITECTURE.md. Keep in step with that file.
import type * as Y from 'yjs'
import type { Awareness } from 'y-protocols/awareness'

export interface OfficeUser {
  id: string
  name: string
  color: string
}

/** Encrypted blob store (same shape as the blob client of @office/sync). */
export interface EditorBlobs {
  put(bytes: Uint8Array, mime: string): Promise<string>
  url(ref: string): Promise<string>
  get(ref: string): Promise<Uint8Array>
}

/** A document for a document chip (the "@" menu). */
export interface DocLink {
  id: string
  title: string
  url?: string
  app?: 'docs' | 'sheets' | 'slides'
}

export interface EditorProps {
  doc: Y.Doc
  awareness: Awareness
  user: OfficeUser
  readOnly?: boolean
  /** Contract extension: 'comment' = may comment, not edit or suggest (Google "Kommentator"). */
  mode?: 'edit' | 'suggest' | 'view' | 'comment'
  onReady?: (api: EditorApi) => void
  /** Contract extension: images go through the encrypted blob store; without it they stay data URLs (demo). */
  blobs?: EditorBlobs
  /** Contract extension: documents for document chips in the "@" menu. */
  searchDocuments?: (query: string) => Promise<DocLink[]>
  /** Contract extension: open a link of a document chip (default: new tab). */
  onOpenLink?: (url: string) => void
  /** Contract extension: people for "@" mentions (besides those in the awareness and comments). */
  people?: OfficeUser[]
}

export interface EditorApi {
  /** Command names are listed in the package README. Unknown name: throw. */
  run(command: string, args?: unknown): void
  /** Toolbar state: active marks, font, size, alignment, selection info. */
  getState(): Record<string, unknown>
  subscribe(listener: () => void): () => void
  importFile(data: ArrayBuffer, format: string): Promise<void>
  exportFile(format: string): Promise<Blob>
  ai: OfficeToolset
  /** Status bar numbers: words, pages, selection sum, slide n of m … */
  getStatus(): Record<string, string | number>
}

export interface ToolDef {
  name: string
  description: string
  parameters: object
  /** Contract extension: the tool only reads (no change). */
  readOnly?: boolean
}

export interface ToolResult {
  ok: boolean
  result: string
  image?: string
  /** Contract extension (@office/ai): what the call changed. `suggestionId` = the suggestion ids it made, space separated. */
  change?: { target?: string; summary?: string; suggestionId?: string }
}

/** Contract extension (@office/ai): the AI run and call this execute belongs to. */
export interface ToolCallContext {
  runId: string
  toolCallId: string
}

export interface OfficeToolset {
  app: 'docs' | 'sheets' | 'slides'
  tools: ToolDef[]
  readView(options?: { range?: string; slide?: number }): string
  execute(name: string, args: unknown, ctx?: ToolCallContext): Promise<ToolResult>
}

/** Origin of every Yjs transaction the AI toolset makes. A class so the undo manager can track it. */
export class AiOrigin {
  readonly kind = 'ai' as const
  /** Contract extension: the AI run id (one request = one run), when the agent loop passed it. */
  run?: string
  constructor(public toolCall: string, run?: string) {
    if (run) this.run = run
  }
}

/** Origin of imports (replace the whole document). */
export class ImportOrigin {
  readonly kind = 'import' as const
  constructor(public format: string) {}
}
