import type * as Y from 'yjs'
import type { Awareness } from 'y-protocols/awareness'

/* Contracts from office/ARCHITECTURE.md. Keep in sync with the other editor packages. */

export interface OfficeUser {
  id: string
  name: string
  color: string
}

export interface EditorProps {
  doc: Y.Doc
  awareness: Awareness
  user: OfficeUser
  readOnly?: boolean
  /** 'comment' (contract extension) = read only, but comments may be added and answered (commenter links). */
  mode?: 'edit' | 'suggest' | 'comment' | 'view'
  onReady?: (api: EditorApi) => void
  /** Contract extension: the encrypted blob store (images, video). Without it pictures are stored as data URLs. */
  blobs?: BlobStore
}

/** Shape of `opened.blobs` / `putBlob`, `blobUrl`, `getBlob` of @office/sync. */
export interface BlobStore {
  put(bytes: Uint8Array | ArrayBuffer | Blob, mime: string): Promise<string>
  url(ref: string): Promise<string>
  get(ref: string): Promise<Uint8Array>
}

export interface EditorApi {
  run(command: string, args?: unknown): void
  getState(): Record<string, unknown>
  subscribe(listener: () => void): () => void
  importFile(data: ArrayBuffer, format: string): Promise<void>
  exportFile(format: string): Promise<Blob>
  ai: OfficeToolset
  getStatus(): Record<string, string | number>
  /** Contract extension: comment threads in the shape of the app's CommentsApi (Slides: anchored to elements). */
  comments?: {
    list(): unknown[]
    subscribe(cb: () => void): () => void
    add(anchor: string, text: string, author?: unknown, createdAt?: number): string
    reply(id: string, text: string, author?: unknown): void
    setResolved(id: string, resolved: boolean): void
    remove(id: string): void
    focus?(id: string): void
  }
}

export interface ToolDef {
  name: string
  description: string
  parameters: object
  /** Contract extension: read/check/render tools. */
  readOnly?: boolean
}

export interface ToolResult {
  ok: boolean
  result: string
  image?: string
  /** Contract extension (@office/ai): what the call changed. */
  change?: { target?: string; summary?: string; suggestionId?: string }
}

export interface OfficeToolset {
  app: 'docs' | 'sheets' | 'slides'
  tools: ToolDef[]
  readView(options?: { range?: string; slide?: number }): string
  /** `ctx`: contract extension (@office/ai), the AI run and call id. */
  execute(name: string, args: unknown, ctx?: { runId: string; toolCallId: string }): Promise<ToolResult>
}
