/*
 * The open editors the host's AI may drive (./ai-bridge.ts). The editor
 * page registers its live editor when it is ready and removes it when it
 * goes:
 *
 *   useEffect(() => (api ? registerAiEditor(doc.id, { app, api, mode: editorMode }) : undefined), [api, doc.id, app, editorMode])
 *
 * (office/INTEGRATION_REQUESTS.md, "AI from the Flutter chat"). The version
 * preview is never registered.
 */
import type { AppId, OfficeToolset } from '@/integration/types'

/** What the AI bridge needs of an editor (a part of AppEditorApi). */
export interface AiEditorApi {
  ai: OfficeToolset
  exportFile(format: string): Promise<Blob>
  exportFormats?: string[]
}

export interface AiEditor {
  app: AppId
  api: AiEditorApi
  /** 'view' and 'comment' refuse edits. */
  mode?: 'edit' | 'suggest' | 'comment' | 'view'
}

const editors = new Map<string, AiEditor>()
const waiters = new Map<string, Set<(e: AiEditor) => void>>()

/** Registers the live editor of [docId]. Returns the removal. */
export function registerAiEditor(docId: string, editor: AiEditor): () => void {
  editors.set(docId, editor)
  const wait = waiters.get(docId)
  if (wait) {
    waiters.delete(docId)
    for (const w of wait) w(editor)
  }
  return () => {
    if (editors.get(docId) === editor) editors.delete(docId)
  }
}

export function aiEditor(docId: string): AiEditor | undefined {
  return editors.get(docId)
}

/** The editor of [docId] once it is registered, null after [timeoutMs]. */
export function waitForAiEditor(docId: string, timeoutMs = 30_000): Promise<AiEditor | null> {
  const now = editors.get(docId)
  if (now) return Promise.resolve(now)
  return new Promise((resolve) => {
    let set = waiters.get(docId)
    if (!set) waiters.set(docId, (set = new Set()))
    const done = (e: AiEditor | null) => {
      clearTimeout(timer)
      set!.delete(done as (e: AiEditor) => void)
      if (set!.size === 0 && waiters.get(docId) === set) waiters.delete(docId)
      resolve(e)
    }
    const timer = setTimeout(() => done(null), timeoutMs)
    set.add(done as (e: AiEditor) => void)
  })
}

/** For tests. */
export function resetAiEditorsForTests() {
  editors.clear()
  waiters.clear()
}
