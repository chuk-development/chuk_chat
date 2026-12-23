import { parseSse } from './sse'
import type { ChatProvider, ChatRequest, FetchLike, StopReason, StreamEvent } from './types'
import { ProviderError } from './types'
import { httpError, joinUrl, parseArgs } from './util'

export interface AnthropicConfig {
  /** e.g. `https://api.anthropic.com/v1` (the path `/messages` is added). */
  baseURL: string
  model: string
  /** Static key or getter. Never hard-code keys. */
  apiKey?: string | (() => string | Promise<string>)
  /** `anthropic-version` header. Default `2023-06-01`. */
  version?: string
  /** Default 4096. The Messages API needs `max_tokens`. */
  maxTokens?: number
  /** Images in tool results. Default true. */
  supportsImages?: boolean
  /**
   * Adds `anthropic-dangerous-direct-browser-access: true`, which the
   * Anthropic API needs for CORS when the key is used from a browser.
   * Default true; set false for proxies that reject unknown headers.
   */
  browserAccess?: boolean
  /** Send the key as `authorization: Bearer` instead of `x-api-key` (some proxies). */
  bearerAuth?: boolean
  extraBody?: Record<string, unknown>
  headers?: Record<string, string>
  fetch?: FetchLike
  id?: string
}

type Block = Record<string, unknown>

function imageBlock(dataUrl: string): Block {
  const m = /^data:([^;,]+);base64,(.*)$/s.exec(dataUrl)
  if (!m) return { type: 'text', text: '[Bild in unbekanntem Format ausgelassen]' }
  return { type: 'image', source: { type: 'base64', media_type: m[1], data: m[2] } }
}

/** Builds the `/messages` request body. Exported for tests. */
export function buildAnthropicBody(cfg: AnthropicConfig, req: ChatRequest): Record<string, unknown> {
  const images = cfg.supportsImages ?? true
  const messages: { role: 'user' | 'assistant'; content: Block[] }[] = []

  const push = (role: 'user' | 'assistant', blocks: Block[]) => {
    const last = messages.at(-1)
    // The API wants user/assistant to alternate: merge neighbours.
    if (last && last.role === role) last.content.push(...blocks)
    else messages.push({ role, content: blocks })
  }

  for (const m of req.messages) {
    if (m.role === 'user') {
      push(
        'user',
        m.content.map((p) => (p.type === 'text' ? { type: 'text', text: p.text } : imageBlock(p.dataUrl))),
      )
    } else if (m.role === 'assistant') {
      const blocks: Block[] = []
      if (m.text) blocks.push({ type: 'text', text: m.text })
      for (const c of m.toolCalls) blocks.push({ type: 'tool_use', id: c.id, name: c.name, input: c.argsError ? {} : (c.args ?? {}) })
      if (blocks.length === 0) blocks.push({ type: 'text', text: '…' })
      push('assistant', blocks)
    } else {
      const content: Block[] = [{ type: 'text', text: m.content || '(leer)' }]
      if (m.image && images) content.push(imageBlock(m.image))
      const block: Block = { type: 'tool_result', tool_use_id: m.toolCallId, content }
      if (m.isError) block.is_error = true
      push('user', [block])
    }
  }

  const body: Record<string, unknown> = {
    model: cfg.model,
    max_tokens: req.maxTokens ?? cfg.maxTokens ?? 4096,
    system: req.system,
    messages,
    stream: true,
    ...cfg.extraBody,
  }
  if (req.tools.length > 0) {
    body.tools = req.tools.map((t) => ({ name: t.name, description: t.description, input_schema: t.parameters }))
  }
  if (req.temperature !== undefined) body.temperature = req.temperature
  return body
}

/** Turns Anthropic Messages SSE into stream events. Exported for tests. */
export async function* parseAnthropicStream(
  body: ReadableStream<Uint8Array> | AsyncIterable<Uint8Array>,
  signal?: AbortSignal,
): AsyncGenerator<StreamEvent> {
  const blocks = new Map<number, { type: string; id?: string; name?: string; json: string }>()
  let inputTokens = 0
  let outputTokens = 0
  let stop: string | null = null
  let stopped = false

  for await (const ev of parseSse(body, signal)) {
    let msg: any
    try {
      msg = JSON.parse(ev.data)
    } catch {
      throw new ProviderError('Ungültige Antwort vom Modell (kein JSON im Stream).', { code: 'bad_stream' })
    }
    const type: string = msg.type ?? ev.event
    switch (type) {
      case 'message_start':
        inputTokens = Number(msg.message?.usage?.input_tokens ?? 0) +
          Number(msg.message?.usage?.cache_read_input_tokens ?? 0) +
          Number(msg.message?.usage?.cache_creation_input_tokens ?? 0)
        outputTokens = Number(msg.message?.usage?.output_tokens ?? 0)
        break
      case 'content_block_start': {
        const b = msg.content_block ?? {}
        blocks.set(msg.index, { type: b.type, id: b.id, name: b.name, json: '' })
        if (b.type === 'text' && b.text) yield { type: 'text', delta: b.text }
        break
      }
      case 'content_block_delta': {
        const d = msg.delta ?? {}
        if (d.type === 'text_delta') yield { type: 'text', delta: d.text }
        else if (d.type === 'thinking_delta') yield { type: 'reasoning', delta: d.thinking }
        else if (d.type === 'input_json_delta') {
          const b = blocks.get(msg.index)
          if (b) b.json += d.partial_json ?? ''
        }
        break
      }
      case 'content_block_stop': {
        const b = blocks.get(msg.index)
        if (b?.type === 'tool_use') {
          yield { type: 'tool_call', call: { id: b.id ?? `toolu_${msg.index}`, name: b.name ?? '', ...parseArgs(b.json) } }
        }
        blocks.delete(msg.index)
        break
      }
      case 'message_delta':
        if (msg.delta?.stop_reason) stop = msg.delta.stop_reason
        if (msg.usage?.output_tokens !== undefined) outputTokens = Number(msg.usage.output_tokens)
        if (msg.usage?.input_tokens !== undefined) inputTokens = Math.max(inputTokens, Number(msg.usage.input_tokens))
        break
      case 'message_stop':
        stopped = true
        break
      case 'error':
        throw new ProviderError(String(msg.error?.message ?? 'Fehler vom Modell'), { code: msg.error?.type })
      default:
        break // ping and future event types
    }
    if (stopped) break
  }
  if (!stopped) throw new ProviderError('Die Verbindung zum Modell brach ab.', { code: 'stream_interrupted' })
  yield { type: 'usage', inputTokens, outputTokens }
  const reason: StopReason =
    stop === 'tool_use' ? 'tool_calls' : stop === 'max_tokens' ? 'max_tokens' : stop === 'end_turn' || stop === 'stop_sequence' || stop === null ? 'end' : 'other'
  yield { type: 'done', stopReason: reason }
}

export function createAnthropicProvider(cfg: AnthropicConfig): ChatProvider {
  const doFetch: FetchLike = cfg.fetch ?? ((u, i) => fetch(u, i))
  return {
    id: cfg.id ?? `anthropic:${cfg.model}`,
    supportsImages: cfg.supportsImages ?? true,
    async *stream(req: ChatRequest, signal?: AbortSignal) {
      const key = typeof cfg.apiKey === 'function' ? await cfg.apiKey() : cfg.apiKey
      const headers: Record<string, string> = {
        'content-type': 'application/json',
        accept: 'text/event-stream',
        'anthropic-version': cfg.version ?? '2023-06-01',
        ...cfg.headers,
      }
      if (cfg.browserAccess ?? true) headers['anthropic-dangerous-direct-browser-access'] = 'true'
      if (key) {
        if (cfg.bearerAuth) headers.authorization = `Bearer ${key}`
        else headers['x-api-key'] = key
      }
      const res = await doFetch(joinUrl(cfg.baseURL, 'messages'), {
        method: 'POST',
        headers,
        body: JSON.stringify(buildAnthropicBody(cfg, req)),
        signal,
      })
      if (!res.ok) throw await httpError(res)
      if (!res.body) throw new ProviderError('Leere Antwort vom Modell.', { code: 'no_body' })
      yield* parseAnthropicStream(res.body, signal)
    },
  }
}
