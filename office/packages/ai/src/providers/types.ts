import type { ToolDef } from '../types'

/** One part of a user message. Images are data URLs (`data:image/png;base64,…`). */
export type ContentPart = { type: 'text'; text: string } | { type: 'image'; dataUrl: string }

export interface ToolCall {
  /** Provider call id (e.g. `call_abc`, `toolu_01…`). */
  id: string
  name: string
  /** Parsed JSON arguments. */
  args: unknown
  /** Set when the model sent arguments that are not valid JSON. */
  argsError?: string
}

export type ChatMessage =
  | { role: 'user'; content: ContentPart[] }
  | { role: 'assistant'; text: string; toolCalls: ToolCall[] }
  | {
      role: 'tool'
      toolCallId: string
      name: string
      content: string
      isError?: boolean
      /** PNG data URL; only sent when the provider supports images. */
      image?: string
    }

export interface ChatRequest {
  system: string
  messages: ChatMessage[]
  tools: ToolDef[]
  maxTokens?: number
  temperature?: number
}

export type StopReason = 'end' | 'tool_calls' | 'max_tokens' | 'other'

export type StreamEvent =
  | { type: 'text'; delta: string }
  | { type: 'reasoning'; delta: string }
  /** A complete tool call (arguments fully received). */
  | { type: 'tool_call'; call: ToolCall }
  | { type: 'usage'; inputTokens: number; outputTokens: number }
  | { type: 'done'; stopReason: StopReason }

export interface ChatProvider {
  /** Stable id, e.g. `openai:gpt-x` or `scripted`. */
  readonly id: string
  /** True when tool results may carry images (render tools). */
  readonly supportsImages: boolean
  /** Streams one model turn. Throws `ProviderError` on HTTP or protocol errors. */
  stream(req: ChatRequest, signal?: AbortSignal): AsyncIterable<StreamEvent>
}

export class ProviderError extends Error {
  readonly status?: number
  readonly code?: string
  constructor(message: string, opts: { status?: number; code?: string } = {}) {
    super(message)
    this.name = 'ProviderError'
    this.status = opts.status
    this.code = opts.code
  }
}

/** `fetch` signature, injectable for tests. */
export type FetchLike = (input: string, init: RequestInit) => Promise<Response>
