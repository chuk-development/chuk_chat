import { parseSse } from './sse'
import type { ChatMessage, ChatProvider, ChatRequest, FetchLike, StopReason, StreamEvent, ToolCall } from './types'
import { ProviderError } from './types'
import { httpError, joinUrl, parseArgs } from './util'

export interface OpenAiConfig {
  /** e.g. `https://api.example.com/v1` (the path `/chat/completions` is added). */
  baseURL: string
  model: string
  /** Static key, or a getter (fresh session token per request). Never hard-code keys. */
  apiKey?: string | (() => string | Promise<string>)
  /** Send tool-result images as a follow-up user message with `image_url`. Default true. */
  supportsImages?: boolean
  /** Extra JSON fields for the body (e.g. `{ provider: 'fireworks' }` on api.chuk.chat). */
  extraBody?: Record<string, unknown>
  /** Extra headers (no identity headers, see README). */
  headers?: Record<string, string>
  fetch?: FetchLike
  /** Provider id shown in logs; default `openai:<model>`. */
  id?: string
}

type OpenAiMessage = Record<string, unknown>

/** Builds the `/chat/completions` request body. Exported for tests. */
export function buildOpenAiBody(cfg: OpenAiConfig, req: ChatRequest): Record<string, unknown> {
  const images = cfg.supportsImages ?? true
  const messages: OpenAiMessage[] = [{ role: 'system', content: req.system }]
  let pendingImages: { id: string; url: string }[] = []

  const flushImages = () => {
    if (pendingImages.length === 0) return
    // Tool messages carry strings only (also on api.chuk.chat), so render
    // images follow as one user message right after the tool results.
    const parts: unknown[] = []
    for (const p of pendingImages) {
      parts.push({ type: 'text', text: `Bild aus Werkzeugaufruf ${p.id}:` })
      parts.push({ type: 'image_url', image_url: { url: p.url } })
    }
    messages.push({ role: 'user', content: parts })
    pendingImages = []
  }

  for (const m of req.messages) {
    if (m.role !== 'tool') flushImages()
    if (m.role === 'user') {
      messages.push({
        role: 'user',
        content: m.content.map((p) =>
          p.type === 'text' ? { type: 'text', text: p.text } : { type: 'image_url', image_url: { url: p.dataUrl } },
        ),
      })
    } else if (m.role === 'assistant') {
      const msg: OpenAiMessage = { role: 'assistant', content: m.text === '' ? null : m.text }
      if (m.toolCalls.length > 0) {
        msg.tool_calls = m.toolCalls.map((c) => ({
          id: c.id,
          type: 'function',
          function: { name: c.name, arguments: c.argsError ? '{}' : JSON.stringify(c.args ?? {}) },
        }))
      }
      messages.push(msg)
    } else {
      messages.push({ role: 'tool', tool_call_id: m.toolCallId, content: m.content })
      if (m.image && images) pendingImages.push({ id: m.toolCallId, url: m.image })
    }
  }
  flushImages()

  const body: Record<string, unknown> = {
    model: cfg.model,
    messages,
    stream: true,
    stream_options: { include_usage: true },
    ...cfg.extraBody,
  }
  if (req.tools.length > 0) {
    body.tools = req.tools.map((t) => ({
      type: 'function',
      function: { name: t.name, description: t.description, parameters: t.parameters },
    }))
  }
  if (req.maxTokens) body.max_tokens = req.maxTokens
  if (req.temperature !== undefined) body.temperature = req.temperature
  return body
}

interface PartialCall {
  id: string
  name: string
  args: string
}

/** Turns OpenAI `chat.completion.chunk` SSE data into stream events. Exported for tests. */
export async function* parseOpenAiStream(
  body: ReadableStream<Uint8Array> | AsyncIterable<Uint8Array>,
  signal?: AbortSignal,
): AsyncGenerator<StreamEvent> {
  const calls = new Map<number, PartialCall>()
  let finish: string | null = null
  let sawDone = false

  const flushCalls = function* (): Generator<StreamEvent> {
    const sorted = [...calls.entries()].sort((a, b) => a[0] - b[0])
    calls.clear()
    for (const [, c] of sorted) {
      const call: ToolCall = { id: c.id, name: c.name, ...parseArgs(c.args) }
      yield { type: 'tool_call', call }
    }
  }

  for await (const ev of parseSse(body, signal)) {
    if (ev.data === '[DONE]') {
      sawDone = true
      break
    }
    let chunk: any
    try {
      chunk = JSON.parse(ev.data)
    } catch {
      throw new ProviderError('Ungültige Antwort vom Modell (kein JSON im Stream).', { code: 'bad_stream' })
    }
    if (chunk.error) {
      const e = chunk.error
      throw new ProviderError(String(e.message ?? 'Fehler vom Modell'), { code: e.code ?? e.type })
    }
    if (chunk.usage) {
      yield {
        type: 'usage',
        inputTokens: Number(chunk.usage.prompt_tokens ?? 0),
        outputTokens: Number(chunk.usage.completion_tokens ?? 0),
      }
    }
    const choice = chunk.choices?.[0]
    if (!choice) continue
    const delta = choice.delta ?? {}
    const reasoning = delta.reasoning_content ?? delta.reasoning
    if (typeof reasoning === 'string' && reasoning) yield { type: 'reasoning', delta: reasoning }
    if (typeof delta.content === 'string' && delta.content) yield { type: 'text', delta: delta.content }
    if (Array.isArray(delta.tool_calls)) {
      for (const tc of delta.tool_calls) {
        // Some upstreams omit `index`; then a fragment with a new id starts a
        // new call and a fragment without id continues the last one.
        let index: number = typeof tc.index === 'number' ? tc.index : -1
        if (index < 0) {
          const last = [...calls.entries()].at(-1)
          index = !last || (tc.id && tc.id !== last[1].id) ? calls.size : last[0]
        }
        const cur = calls.get(index) ?? { id: '', name: '', args: '' }
        if (tc.id) cur.id = tc.id
        if (tc.function?.name) cur.name += tc.function.name
        if (typeof tc.function?.arguments === 'string') cur.args += tc.function.arguments
        calls.set(index, cur)
      }
    }
    if (choice.finish_reason) finish = choice.finish_reason
  }

  if (!sawDone && finish === null) {
    throw new ProviderError('Die Verbindung zum Modell brach ab.', { code: 'stream_interrupted' })
  }
  const hadCalls = calls.size > 0
  yield* flushCalls()
  const stop: StopReason =
    finish === 'tool_calls' || (hadCalls && (finish === 'stop' || finish === null))
      ? 'tool_calls'
      : finish === 'length'
        ? 'max_tokens'
        : finish === 'stop' || finish === null
          ? 'end'
          : 'other'
  yield { type: 'done', stopReason: stop }
}

export function createOpenAiProvider(cfg: OpenAiConfig): ChatProvider {
  const doFetch: FetchLike = cfg.fetch ?? ((u, i) => fetch(u, i))
  return {
    id: cfg.id ?? `openai:${cfg.model}`,
    supportsImages: cfg.supportsImages ?? true,
    async *stream(req: ChatRequest, signal?: AbortSignal) {
      const key = typeof cfg.apiKey === 'function' ? await cfg.apiKey() : cfg.apiKey
      const headers: Record<string, string> = { 'content-type': 'application/json', accept: 'text/event-stream', ...cfg.headers }
      if (key) headers.authorization = `Bearer ${key}`
      const res = await doFetch(joinUrl(cfg.baseURL, 'chat/completions'), {
        method: 'POST',
        headers,
        body: JSON.stringify(buildOpenAiBody(cfg, req)),
        signal,
      })
      if (!res.ok) throw await httpError(res)
      if (!res.body) throw new ProviderError('Leere Antwort vom Modell.', { code: 'no_body' })
      yield* parseOpenAiStream(res.body, signal)
    },
  }
}

export type { ChatMessage }
