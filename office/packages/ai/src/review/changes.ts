import type { ToolCallRecord } from '../agent/loop'
import { targetOf } from './classify'

export type ChangeStatus = 'pending' | 'accepted' | 'rejected'

export interface ReviewChange {
  /** The AI tool call id (`<runId>:<n>`), as in the Yjs origin. */
  toolCallId: string
  tool: string
  target: string
  summary?: string
  /** Set when the editor stored the change as a suggestion. */
  suggestionId?: string
  status: ChangeStatus
}

/** Hooks the editor provides. All optional; missing hooks disable the matching button. */
export interface ReviewHooks {
  /** Undo the run's transactions (reject of direct edits). */
  undo?: (toolCallIds: string[], runId: string) => void | Promise<void>
  acceptSuggestion?: (suggestionId: string) => void | Promise<void>
  rejectSuggestion?: (suggestionId: string) => void | Promise<void>
}

export type ReviewState = 'empty' | 'pending' | 'accepted' | 'rejected' | 'partial'

/** The changes of one run, for the change card. */
export function collectChanges(toolCalls: ToolCallRecord[]): ReviewChange[] {
  return toolCalls
    .filter((c) => c.status === 'done' && !c.readOnly && c.result?.ok)
    .map((c) => ({
      toolCallId: c.id,
      tool: c.name,
      target: targetOf(c.args, c.result?.change?.target),
      summary: c.result?.change?.summary,
      suggestionId: c.result?.change?.suggestionId,
      status: 'pending' as const,
    }))
}

/**
 * Review model of one run: accept all, reject all (undo), and per change
 * accept/reject when the editor recorded suggestions.
 */
export class ChangeReview {
  readonly runId: string
  private items: ReviewChange[]
  private hooks: ReviewHooks
  private listeners = new Set<() => void>()
  private busy = false
  error: string | undefined

  constructor(runId: string, toolCalls: ToolCallRecord[], hooks: ReviewHooks = {}) {
    this.runId = runId
    this.items = collectChanges(toolCalls)
    this.hooks = hooks
  }

  get changes(): readonly ReviewChange[] {
    return this.items
  }

  get state(): ReviewState {
    if (this.items.length === 0) return 'empty'
    const s = new Set(this.items.map((c) => c.status))
    if (s.size > 1) return s.has('pending') ? 'pending' : 'partial'
    return [...s][0] as ReviewState
  }

  get pendingCount(): number {
    return this.items.filter((c) => c.status === 'pending').length
  }

  /** Per-change buttons only where the editor made a suggestion and can decide it. */
  canDecideEach(change: ReviewChange): boolean {
    return Boolean(change.suggestionId && this.hooks.acceptSuggestion && this.hooks.rejectSuggestion)
  }

  /** Reject needs undo for direct edits, or suggestion hooks for suggestions. */
  get canReject(): boolean {
    return this.items
      .filter((c) => c.status === 'pending')
      .every((c) => (c.suggestionId ? Boolean(this.hooks.rejectSuggestion) : Boolean(this.hooks.undo)))
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  private changed() {
    this.items = [...this.items]
    for (const l of this.listeners) l()
  }

  private async guard(fn: () => Promise<void>) {
    if (this.busy) return
    this.busy = true
    this.error = undefined
    try {
      await fn()
    } catch (e) {
      this.error = (e as Error).message || String(e)
    } finally {
      this.busy = false
      this.changed()
    }
  }

  private set(id: string, status: ChangeStatus) {
    this.items = this.items.map((c) => (c.toolCallId === id ? { ...c, status } : c))
  }

  acceptAll(): Promise<void> {
    return this.guard(async () => {
      for (const c of this.items.filter((x) => x.status === 'pending')) {
        if (c.suggestionId && this.hooks.acceptSuggestion) await this.hooks.acceptSuggestion(c.suggestionId)
        this.set(c.toolCallId, 'accepted')
      }
    })
  }

  rejectAll(): Promise<void> {
    return this.guard(async () => {
      if (!this.canReject) throw new Error('Ablehnen ist hier nicht möglich (der Editor bietet kein Rückgängig).')
      const pending = this.items.filter((x) => x.status === 'pending')
      for (const c of pending.filter((x) => x.suggestionId)) {
        await this.hooks.rejectSuggestion!(c.suggestionId!)
        this.set(c.toolCallId, 'rejected')
      }
      const direct = pending.filter((x) => !x.suggestionId)
      if (direct.length > 0) {
        await this.hooks.undo!(
          direct.map((c) => c.toolCallId),
          this.runId,
        )
        for (const c of direct) this.set(c.toolCallId, 'rejected')
      }
    })
  }

  accept(toolCallId: string): Promise<void> {
    return this.decide(toolCallId, true)
  }

  reject(toolCallId: string): Promise<void> {
    return this.decide(toolCallId, false)
  }

  private decide(toolCallId: string, accept: boolean): Promise<void> {
    return this.guard(async () => {
      const c = this.items.find((x) => x.toolCallId === toolCallId)
      if (!c || c.status !== 'pending') return
      if (!this.canDecideEach(c)) throw new Error('Diese Änderung kann nur zusammen mit den anderen entschieden werden.')
      if (accept) await this.hooks.acceptSuggestion!(c.suggestionId!)
      else await this.hooks.rejectSuggestion!(c.suggestionId!)
      this.set(toolCallId, accept ? 'accepted' : 'rejected')
    })
  }
}
