import type { ChatMessage, ChatProvider, ContentPart, ToolCall } from '../providers/types'
import type { OfficeToolset, ToolDef, ToolResult } from '../types'
import { isReadOnlyTool } from '../review/classify'
import { READ_VIEW_TOOL, STALE_VIEW, buildSystemPrompt, buildUserTurn, makeBoundary, wrapData } from './prompt'

export type Attachment = { kind: 'text'; name: string; text: string } | { kind: 'image'; name: string; dataUrl: string }

export interface ToolCallRecord {
  /** Our id `<runId>:<n>`; goes into the Yjs origin. */
  id: string
  /** The model's call id. */
  providerCallId: string
  name: string
  args: unknown
  status: 'running' | 'done' | 'error'
  result?: ToolResult
  readOnly: boolean
  step: number
}

export type RunStatus = 'done' | 'cancelled' | 'max_steps' | 'budget' | 'error'

export interface AgentRunResult {
  runId: string
  status: RunStatus
  /** All answer text of the run. */
  text: string
  toolCalls: ToolCallRecord[]
  /** The full history after the run (pass it as `history` next time). */
  messages: ChatMessage[]
  usage: { inputTokens: number; outputTokens: number }
  steps: number
  error?: string
}

export type AgentEvent =
  | { type: 'run_start'; runId: string }
  | { type: 'step_start'; runId: string; step: number }
  | { type: 'text'; runId: string; delta: string }
  | { type: 'reasoning'; runId: string; delta: string }
  | { type: 'tool_start'; runId: string; call: ToolCallRecord }
  | { type: 'tool_end'; runId: string; call: ToolCallRecord }
  | { type: 'usage'; runId: string; inputTokens: number; outputTokens: number }
  | { type: 'run_end'; runId: string; result: AgentRunResult }

export interface AgentRunOptions {
  provider: ChatProvider
  toolset: OfficeToolset
  userText: string
  attachments?: Attachment[]
  /** Earlier messages of this conversation. */
  history?: ChatMessage[]
  /** Model calls per run. Default 12. */
  maxSteps?: number
  /** Input + output tokens per run. Default 300 000. */
  tokenBudget?: number
  signal?: AbortSignal
  runId?: string
  /** Delimiter token for data blocks; keep one per conversation. */
  boundary?: string
  onEvent?: (e: AgentEvent) => void
  /** Extra system prompt text (e.g. the app's skill text). */
  systemExtra?: string
  maxTokens?: number
  temperature?: number
}

let runSeq = 0
export function newRunId(): string {
  const rand = Math.random().toString(36).slice(2, 8)
  return `run-${Date.now().toString(36)}-${(++runSeq).toString(36)}${rand}`
}

const READ_VIEW_DEF: ToolDef = {
  name: READ_VIEW_TOOL,
  description: 'Liest die aktuelle Lesesicht des Dokuments (optional nur einen Bereich oder eine Folie).',
  parameters: {
    type: 'object',
    properties: {
      range: { type: 'string', description: 'Bereich, z. B. "Kosten!A1:F40" oder Block-Ids "b10-b20"' },
      slide: { type: 'integer', description: 'Foliennummer, ab 1' },
    },
    additionalProperties: false,
  },
  readOnly: true,
}

function isAbort(e: unknown, signal?: AbortSignal): boolean {
  return Boolean(signal?.aborted) || (e instanceof Error && e.name === 'AbortError')
}

/** Replaces old read views in earlier user turns with a short note. */
export function pruneHistory(history: ChatMessage[], boundary: string): ChatMessage[] {
  const re = new RegExp(`<<<DOKUMENT ${boundary}[\\s\\S]*?>>>ENDE DOKUMENT ${boundary}`, 'g')
  return history.map((m) => {
    if (m.role !== 'user') return m
    return {
      ...m,
      content: m.content.map((p) => (p.type === 'text' ? { ...p, text: p.text.replace(re, STALE_VIEW) } : p)),
    }
  })
}

/**
 * Runs one AI request: model turn, tool calls through the toolset, results
 * back to the model, until the model answers without tools or a limit hits.
 * Never throws; the result says how it ended.
 */
export async function runAgent(opts: AgentRunOptions): Promise<AgentRunResult> {
  const { provider, toolset, signal } = opts
  const runId = opts.runId ?? newRunId()
  const boundary = opts.boundary ?? makeBoundary()
  const maxSteps = opts.maxSteps ?? 12
  const budget = opts.tokenBudget ?? 300_000
  const emit = (e: AgentEvent) => {
    try {
      opts.onEvent?.(e)
    } catch {
      /* a UI listener must not break the run */
    }
  }

  const ownNames = new Set(toolset.tools.map((t) => t.name))
  const tools: ToolDef[] = ownNames.has(READ_VIEW_TOOL) ? toolset.tools : [...toolset.tools, READ_VIEW_DEF]
  const toolByName = new Map(tools.map((t) => [t.name, t]))
  const system = buildSystemPrompt(toolset, boundary, opts.systemExtra)

  const messages: ChatMessage[] = pruneHistory(opts.history ?? [], boundary)
  let view: string
  try {
    view = toolset.readView()
  } catch (e) {
    view = `[Lesesicht nicht verfügbar: ${(e as Error).message}]`
  }
  const textAttachments = (opts.attachments ?? []).filter((a) => a.kind === 'text').map((a) => `Datei: ${a.name}\n${a.text}`)
  const userContent: ContentPart[] = [{ type: 'text', text: buildUserTurn(opts.userText, view, boundary, textAttachments) }]
  for (const a of opts.attachments ?? []) if (a.kind === 'image') userContent.push({ type: 'image', dataUrl: a.dataUrl })
  messages.push({ role: 'user', content: userContent })

  const toolCalls: ToolCallRecord[] = []
  const usage = { inputTokens: 0, outputTokens: 0 }
  let text = ''
  let steps = 0
  let callSeq = 0

  const finish = (status: RunStatus, error?: string): AgentRunResult => {
    const result: AgentRunResult = { runId, status, text, toolCalls, messages, usage, steps, error }
    emit({ type: 'run_end', runId, result })
    return result
  }

  emit({ type: 'run_start', runId })

  for (;;) {
    if (signal?.aborted) return finish('cancelled')
    if (steps >= maxSteps) return finish('max_steps')
    if (usage.inputTokens + usage.outputTokens >= budget) return finish('budget')
    steps++
    emit({ type: 'step_start', runId, step: steps })

    let stepText = ''
    const calls: ToolCall[] = []
    let gotUsage = false
    try {
      for await (const ev of provider.stream(
        { system, messages, tools, maxTokens: opts.maxTokens, temperature: opts.temperature },
        signal,
      )) {
        if (signal?.aborted) break
        if (ev.type === 'text') {
          // Separate the text of two steps with a paragraph break.
          const delta = stepText === '' && text !== '' && !text.endsWith('\n\n') ? `\n\n${ev.delta}` : ev.delta
          stepText += ev.delta
          text += delta
          emit({ type: 'text', runId, delta })
        } else if (ev.type === 'reasoning') {
          emit({ type: 'reasoning', runId, delta: ev.delta })
        } else if (ev.type === 'tool_call') {
          calls.push(ev.call)
        } else if (ev.type === 'usage') {
          gotUsage = true
          usage.inputTokens += ev.inputTokens
          usage.outputTokens += ev.outputTokens
          emit({ type: 'usage', runId, inputTokens: usage.inputTokens, outputTokens: usage.outputTokens })
        }
      }
    } catch (e) {
      if (stepText) messages.push({ role: 'assistant', text: stepText, toolCalls: [] })
      if (isAbort(e, signal)) return finish('cancelled')
      return finish('error', (e as Error).message || String(e))
    }
    if (!gotUsage) {
      // Rough estimate (4 characters per token) so the budget still holds.
      usage.inputTokens += Math.ceil((system.length + JSON.stringify(messages).length) / 4)
      usage.outputTokens += Math.ceil((stepText.length + JSON.stringify(calls).length) / 4)
    }
    if (signal?.aborted) {
      if (stepText) messages.push({ role: 'assistant', text: stepText, toolCalls: [] })
      return finish('cancelled')
    }

    messages.push({ role: 'assistant', text: stepText, toolCalls: calls })
    if (calls.length === 0) return finish('done')

    let cancelled = false
    for (const call of calls) {
      if (cancelled || signal?.aborted) {
        cancelled = true
        // Every tool call needs a result, else the next request is invalid.
        messages.push({ role: 'tool', toolCallId: call.id, name: call.name, content: 'Nicht ausgeführt: vom Nutzer abgebrochen.', isError: true })
        continue
      }
      const def = toolByName.get(call.name)
      const record: ToolCallRecord = {
        id: `${runId}:${++callSeq}`,
        providerCallId: call.id,
        name: call.name,
        args: call.args,
        status: 'running',
        readOnly: def ? isReadOnlyTool(def) : true,
        step: steps,
      }
      toolCalls.push(record)
      emit({ type: 'tool_start', runId, call: { ...record } })

      let result: ToolResult
      if (!def) {
        result = { ok: false, result: `Unbekanntes Werkzeug "${call.name}". Verfügbar: ${tools.map((t) => t.name).join(', ')}.` }
      } else if (call.argsError) {
        result = { ok: false, result: call.argsError }
      } else if (call.name === READ_VIEW_TOOL && !ownNames.has(READ_VIEW_TOOL)) {
        try {
          const a = (call.args ?? {}) as { range?: string; slide?: number }
          result = { ok: true, result: toolset.readView({ range: a.range, slide: a.slide }) }
        } catch (e) {
          result = { ok: false, result: (e as Error).message }
        }
      } else {
        try {
          result = await toolset.execute(call.name, call.args, { runId, toolCallId: record.id })
          if (!result || typeof result.result !== 'string') result = { ok: false, result: 'Das Werkzeug gab kein Ergebnis zurück.' }
        } catch (e) {
          result = { ok: false, result: `Fehler: ${(e as Error).message || String(e)}` }
        }
      }
      record.status = result.ok ? 'done' : 'error'
      record.result = result
      emit({ type: 'tool_end', runId, call: { ...record } })

      let content = wrapData('ERGEBNIS', result.ok ? result.result : `FEHLER: ${result.result}`, boundary)
      if (result.image && !provider.supportsImages) content += '\n(Ein Bild wurde erzeugt, aber dieses Modell kann keine Bilder sehen.)'
      messages.push({
        role: 'tool',
        toolCallId: call.id,
        name: call.name,
        content,
        isError: !result.ok || undefined,
        image: result.image && provider.supportsImages ? result.image : undefined,
      })
    }
    if (cancelled) return finish('cancelled')
  }
}
