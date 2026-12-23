/*
 * Contract types from office/ARCHITECTURE.md ("Contracts between packages").
 * They are copied here so the shell builds before the packages exist.
 * When a package lands, its adapter re-exports the package's own types and
 * these copies are deleted (see README, "Integration").
 */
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
}

export interface OfficeToolset {
  app: AppId
  tools: ToolDef[]
  readView(options?: { range?: string; slide?: number }): string
  execute(name: string, args: unknown): Promise<ToolResult>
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
}

export interface EditorProps {
  doc: Y.Doc
  awareness: Awareness
  user: OfficeUser
  readOnly?: boolean
  mode?: 'edit' | 'suggest' | 'view'
  onReady?: (api: EditorApi) => void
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
