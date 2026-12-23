import { useCallback, useEffect, useMemo, useRef, useState } from 'react'

import { newRunId, runAgent, type Attachment, type RunStatus, type ToolCallRecord } from '../agent/loop'
import { makeBoundary } from '../agent/prompt'
import type { ChatMessage, ChatProvider } from '../providers/types'
import { ChangeReview, type ReviewHooks } from '../review/changes'
import type { OfficeToolset } from '../types'

export interface ModelOption {
  id: string
  label: string
  provider: ChatProvider
}

export interface UserUiMessage {
  id: string
  role: 'user'
  text: string
  attachments: { name: string; kind: Attachment['kind'] }[]
  at: Date
}

export interface AssistantUiMessage {
  id: string
  role: 'assistant'
  runId: string
  text: string
  /** True while the model thinks and has not written text yet. */
  thinking: boolean
  tools: ToolCallRecord[]
  status: 'running' | RunStatus
  error?: string
  review?: ChangeReview
  at: Date
  /** The request, for "Erneut versuchen". */
  request: { text: string; attachments: Attachment[] }
}

export type UiMessage = UserUiMessage | AssistantUiMessage

export interface AgentChatOptions {
  toolset: OfficeToolset
  models: ModelOption[]
  defaultModelId?: string
  hooks?: ReviewHooks
  maxSteps?: number
  tokenBudget?: number
  systemExtra?: string
}

export interface AgentChat {
  messages: UiMessage[]
  running: boolean
  modelId: string
  setModelId(id: string): void
  send(text: string, attachments?: Attachment[]): void
  stop(): void
  retry(messageId: string): void
  clear(): void
}

let msgSeq = 0
const mid = () => `m${++msgSeq}`

/** State and actions of the AI pane: one conversation over one toolset. */
export function useAgentChat(opts: AgentChatOptions): AgentChat {
  const [messages, setMessages] = useState<UiMessage[]>([])
  const [running, setRunning] = useState(false)
  const [modelId, setModelId] = useState(opts.defaultModelId ?? opts.models[0]?.id ?? '')
  const history = useRef<ChatMessage[]>([])
  const boundary = useRef(makeBoundary())
  const abort = useRef<AbortController | null>(null)
  const optsRef = useRef(opts)
  optsRef.current = opts
  const [, force] = useState(0)

  useEffect(() => () => abort.current?.abort(), [])

  const patch = useCallback((id: string, fn: (m: AssistantUiMessage) => AssistantUiMessage) => {
    setMessages((ms) => ms.map((m) => (m.id === id && m.role === 'assistant' ? fn(m) : m)))
  }, [])

  const send = useCallback(
    (text: string, attachments: Attachment[] = []) => {
      const o = optsRef.current
      const trimmed = text.trim()
      if ((!trimmed && attachments.length === 0) || abort.current) return
      const model = o.models.find((m) => m.id === modelId) ?? o.models[0]
      if (!model) return
      const runId = newRunId()
      const aId = mid()
      const now = new Date()
      setMessages((ms) => [
        ...ms,
        { id: mid(), role: 'user', text: trimmed, attachments: attachments.map((a) => ({ name: a.name, kind: a.kind })), at: now },
        { id: aId, role: 'assistant', runId, text: '', thinking: true, tools: [], status: 'running', at: now, request: { text: trimmed, attachments } },
      ])
      const ctrl = new AbortController()
      abort.current = ctrl
      setRunning(true)

      void runAgent({
        provider: model.provider,
        toolset: o.toolset,
        userText: trimmed || 'Siehe Anhang.',
        attachments,
        history: history.current,
        boundary: boundary.current,
        runId,
        signal: ctrl.signal,
        maxSteps: o.maxSteps,
        tokenBudget: o.tokenBudget,
        systemExtra: o.systemExtra,
        onEvent: (e) => {
          if (e.type === 'text') patch(aId, (m) => ({ ...m, text: m.text + e.delta, thinking: false }))
          else if (e.type === 'tool_start')
            patch(aId, (m) => ({ ...m, thinking: false, tools: [...m.tools, e.call] }))
          else if (e.type === 'tool_end')
            patch(aId, (m) => ({ ...m, tools: m.tools.map((t) => (t.id === e.call.id ? e.call : t)) }))
          else if (e.type === 'step_start' && e.step > 1) patch(aId, (m) => ({ ...m, thinking: true }))
        },
      }).then((res) => {
        history.current = res.messages
        let review: ChangeReview | undefined = new ChangeReview(res.runId, res.toolCalls, optsRef.current.hooks)
        if (review.state === 'empty') review = undefined
        review?.subscribe(() => force((n) => n + 1))
        patch(aId, (m) => ({
          ...m,
          thinking: false,
          text: res.text,
          tools: res.toolCalls.map((t) => ({ ...t })),
          status: res.status,
          error: res.error,
          review,
        }))
        if (abort.current === ctrl) abort.current = null
        setRunning(false)
      })
    },
    [modelId, patch],
  )

  const stop = useCallback(() => abort.current?.abort(), [])

  const retry = useCallback(
    (messageId: string) => {
      const m = messages.find((x) => x.id === messageId)
      if (m?.role === 'assistant') send(m.request.text, m.request.attachments)
    },
    [messages, send],
  )

  const clear = useCallback(() => {
    abort.current?.abort()
    abort.current = null
    history.current = []
    boundary.current = makeBoundary()
    setMessages([])
    setRunning(false)
  }, [])

  return useMemo(
    () => ({ messages, running, modelId, setModelId, send, stop, retry, clear }),
    [messages, running, modelId, send, stop, retry, clear],
  )
}
