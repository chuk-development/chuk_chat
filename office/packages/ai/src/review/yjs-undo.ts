import * as Y from 'yjs'

import { isAiOrigin, runIdOfOrigin } from '../types'

/**
 * Undo for AI runs on a Y.Doc. Watches transactions whose origin is
 * `aiOrigin(ctx)` and keeps one Y.UndoManager per run. `undoRun` reverts
 * only that run's changes; later edits of people stay.
 *
 * Use it as the `undo` review hook:
 *   const tracker = createAiUndoTracker(doc, [doc.getXmlFragment('body')])
 *   hooks.undo = (_ids, runId) => tracker.undoRun(runId)
 */
export interface AiUndoTracker {
  undoRun(runId: string): boolean
  hasRun(runId: string): boolean
  forget(runId: string): void
  destroy(): void
}

export function createAiUndoTracker(doc: Y.Doc, scope: Y.AbstractType<any>[]): AiUndoTracker {
  const managers = new Map<string, Y.UndoManager>()

  const before = (tr: Y.Transaction) => {
    if (!isAiOrigin(tr.origin)) return
    const runId = runIdOfOrigin(tr.origin)!
    if (managers.has(runId)) return
    // Created before this transaction ends, so its afterTransaction handler
    // still sees it. Plain-object origins match through `Object`.
    const um = new Y.UndoManager(scope, {
      doc,
      captureTimeout: 0,
      trackedOrigins: new Set<any>([Object]),
      captureTransaction: (t) => isAiOrigin(t.origin) && runIdOfOrigin(t.origin) === runId,
    })
    managers.set(runId, um)
  }
  doc.on('beforeTransaction', before)

  return {
    undoRun(runId) {
      const um = managers.get(runId)
      if (!um) return false
      while (um.undoStack.length > 0) um.undo()
      um.destroy()
      managers.delete(runId)
      return true
    },
    hasRun: (runId) => managers.has(runId),
    forget(runId) {
      managers.get(runId)?.destroy()
      managers.delete(runId)
    },
    destroy() {
      doc.off('beforeTransaction', before)
      for (const um of managers.values()) um.destroy()
      managers.clear()
    },
  }
}
