/*
 * Types the shell works with. The editor contract (EditorApi, EditorProps,
 * OfficeToolset) is the one of office/ARCHITECTURE.md; the adapters in this
 * folder turn each package's API into `AppEditorApi`, which speaks the
 * shell's command ids (src/commands/maps.ts).
 */
import type { CommentsApi } from './comments'
import type * as Y from 'yjs'
import type { Awareness } from 'y-protocols/awareness'

export type AppId = 'docs' | 'sheets' | 'slides'

export interface OfficeUser {
  id: string
  name: string
  color: string
}

export interface ToolDef {
  name: string
  description: string
  parameters: object
}

export interface ToolResult {
  ok: boolean
  result: string
  image?: string
  change?: { target?: string; summary?: string; suggestionId?: string }
}

export interface ToolCallContext {
  runId: string
  toolCallId: string
}

export interface OfficeToolset {
  app: AppId
  tools: ToolDef[]
  readView(options?: { range?: string; slide?: number }): string
  execute(name: string, args: unknown, ctx?: ToolCallContext): Promise<ToolResult>
}

export interface EditorApi {
  /** Command names: src/commands/maps.ts. Unknown name: throw. */
  run(command: string, args?: unknown): void
  getState(): Record<string, unknown>
  subscribe(listener: () => void): () => void
  importFile(data: ArrayBuffer, format: string): Promise<void>
  exportFile(format: string): Promise<Blob>
  ai: OfficeToolset
  getStatus(): Record<string, string | number>
  /** Contract extension (Sheets, Slides round 2): the package's own comment threads (the shape of CommentsApi). */
  comments?: unknown
}

/** What the shell gets from an adapter: the contract plus shell helpers. */
export interface AppEditorApi extends EditorApi {
  /** Why a command cannot run (shown as tooltip, button disabled): e.g. "Folgt". Null = available. */
  unavailable(command: string): string | null
  /** Comment threads of this document (the editor's own model where it has one). */
  comments: CommentsApi
  /** Follow another person's view (awareness client id), null = stop. */
  follow(clientId: number | null): void
  /** Formats importFile / exportFile accept. */
  importFormats: string[]
  exportFormats: string[]
  /** Accept / reject AI suggestions (docs); undefined = the editor has no suggestions. */
  suggestions?: { accept(ids: string[]): void; reject(ids: string[]): void }
  /** The raw package API (tests). */
  raw: EditorApi
}

/** The encrypted blob store of @office/sync (opened.blobs): pictures, videos. */
export interface EditorBlobs {
  put(bytes: Uint8Array | ArrayBuffer | Blob, mime: string): Promise<string>
  url(ref: string): Promise<string>
  get(ref: string): Promise<Uint8Array>
}

/** A document for a document chip (Docs "@" menu). */
export interface DocLink {
  id: string
  title: string
  url?: string
  app?: AppId
}

export interface EditorProps {
  doc: Y.Doc
  awareness: Awareness
  user: OfficeUser
  readOnly?: boolean
  /** 'comment' = may comment and reply, not edit (commenter links and members). */
  mode?: 'edit' | 'suggest' | 'comment' | 'view'
  onReady?: (api: EditorApi) => void
  /** Encrypted blob store: pictures go there, the Y.Doc keeps the ref. */
  blobs?: EditorBlobs
}

/** Props of an adapter component (the shell's view of an editor). */
export interface AppEditorProps extends Omit<EditorProps, 'onReady'> {
  onReady?: (api: AppEditorApi) => void
  /** Docs: documents for document chips. */
  searchDocuments?: (query: string) => Promise<DocLink[]>
  /** Docs: open the link of a document chip. */
  onOpenLink?: (url: string) => void
  /** Docs: people for "@" mentions besides the awareness. */
  people?: OfficeUser[]
}

export interface DocKeys {
  docKey: CryptoKey | string
  signKey?: string
  verifyKey: string
}

export interface VersionInfo {
  id: string
  /** Epoch ms. */
  createdAt: number
  label?: string
  author: { id: string; name: string; ai?: boolean }
  summary?: string
}

export type SyncStatus = 'connecting' | 'online' | 'offline' | 'synced'

export interface OpenedDocument {
  doc: Y.Doc
  awareness: Awareness
  status: () => SyncStatus
  onStatus: (cb: (s: SyncStatus) => void) => () => void
  versions: {
    list(): Promise<VersionInfo[]>
    create(label?: string): Promise<void>
    restore(id: string): Promise<void>
    load(id: string): Promise<Y.Doc>
  }
  destroy(): void
}

/** What the awareness state of one client holds (y-protocols convention: `user`). */
export interface PresenceState {
  user?: OfficeUser & { ai?: boolean }
  /** Free form, owned by the editor package (cursor, selection, slide …). */
  cursor?: unknown
}
