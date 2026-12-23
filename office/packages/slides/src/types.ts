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
  mode?: 'edit' | 'suggest' | 'view'
  onReady?: (api: EditorApi) => void
}

export interface EditorApi {
  run(command: string, args?: unknown): void
  getState(): Record<string, unknown>
  subscribe(listener: () => void): () => void
  importFile(data: ArrayBuffer, format: string): Promise<void>
  exportFile(format: string): Promise<Blob>
  ai: OfficeToolset
  getStatus(): Record<string, string | number>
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
  app: 'docs' | 'sheets' | 'slides'
  tools: ToolDef[]
  readView(options?: { range?: string; slide?: number }): string
  /** `ctx`: contract extension (@office/ai), the AI run and call id. */
  execute(name: string, args: unknown, ctx?: { runId: string; toolCallId: string }): Promise<ToolResult>
}
