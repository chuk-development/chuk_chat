import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'

import {
  ProviderError,
  buildAnthropicBody,
  buildOpenAiBody,
  createAnthropicProvider,
  createChukProvider,
  createOpenAiProvider,
  parseAnthropicStream,
  parseOpenAiStream,
  parseSse,
  type ChatRequest,
  type StreamEvent,
} from '../src/core'

const fixture = (name: string) => readFileSync(join(import.meta.dirname, 'fixtures', name))

/** Splits bytes into chunks of the given sizes (cycled), to test chunk boundaries. */
async function* chunked(bytes: Uint8Array, sizes: number[]): AsyncGenerator<Uint8Array> {
  let i = 0
  let k = 0
  while (i < bytes.length) {
    const n = sizes[k++ % sizes.length]
    yield bytes.slice(i, i + n)
    i += n
  }
}

async function collect(it: AsyncIterable<StreamEvent>): Promise<StreamEvent[]> {
  const out: StreamEvent[] = []
  for await (const e of it) out.push(e)
  return out
}

const req: ChatRequest = {
  system: 'SYS',
  tools: [{ name: 'doc_replace_block', description: 'Ersetzt', parameters: { type: 'object', properties: { id: { type: 'string' } } } }],
  messages: [
    { role: 'user', content: [{ type: 'text', text: 'Hallo' }, { type: 'image', dataUrl: 'data:image/png;base64,AAAA' }] },
    { role: 'assistant', text: 'Mache ich.', toolCalls: [{ id: 'c1', name: 'doc_replace_block', args: { id: 'b1' } }, { id: 'c2', name: 'doc_render', args: {} }] },
    { role: 'tool', toolCallId: 'c1', name: 'doc_replace_block', content: 'ok' },
    { role: 'tool', toolCallId: 'c2', name: 'doc_render', content: 'gerendert', image: 'data:image/png;base64,BBBB' },
    { role: 'assistant', text: 'Fertig.', toolCalls: [] },
    { role: 'user', content: [{ type: 'text', text: 'Danke' }] },
  ],
}

describe('SSE parser', () => {
  it('handles CRLF, comments, multi-line data and split UTF-8', async () => {
    const text = ': c\r\nevent: a\r\ndata: x\r\ndata: y\r\n\r\ndata: grün\n\ndata: tail'
    const bytes = new TextEncoder().encode(text)
    for (const sizes of [[1], [2, 3], [7], [1000]]) {
      const events = []
      for await (const e of parseSse(chunked(bytes, sizes))) events.push(e)
      expect(events).toEqual([
        { event: 'a', data: 'x\ny' },
        { event: '', data: 'grün' },
        { event: '', data: 'tail' },
      ])
    }
  })
})

describe('OpenAI provider', () => {
  it('builds the request body', () => {
    const body = buildOpenAiBody({ baseURL: 'x', model: 'm', extraBody: { provider: 'p' } }, { ...req, maxTokens: 500, temperature: 0.2 })
    expect(body.model).toBe('m')
    expect(body.stream).toBe(true)
    expect(body.provider).toBe('p')
    expect(body.max_tokens).toBe(500)
    expect(body.tools).toEqual([
      { type: 'function', function: { name: 'doc_replace_block', description: 'Ersetzt', parameters: req.tools[0].parameters } },
    ])
    const msgs = body.messages as any[]
    expect(msgs[0]).toEqual({ role: 'system', content: 'SYS' })
    expect(msgs[1].content[1]).toEqual({ type: 'image_url', image_url: { url: 'data:image/png;base64,AAAA' } })
    expect(msgs[2].tool_calls[0]).toEqual({ id: 'c1', type: 'function', function: { name: 'doc_replace_block', arguments: '{"id":"b1"}' } })
    expect(msgs[3]).toEqual({ role: 'tool', tool_call_id: 'c1', content: 'ok' })
    expect(msgs[4]).toEqual({ role: 'tool', tool_call_id: 'c2', content: 'gerendert' })
    // Render image follows the tool results as a user message.
    expect(msgs[5].role).toBe('user')
    expect(msgs[5].content[1]).toEqual({ type: 'image_url', image_url: { url: 'data:image/png;base64,BBBB' } })
    expect(msgs[6]).toEqual({ role: 'assistant', content: 'Fertig.' })
    expect(msgs[7].role).toBe('user')
  })

  it('drops tool images when the model has no vision', () => {
    const msgs = buildOpenAiBody({ baseURL: 'x', model: 'm', supportsImages: false }, req).messages as any[]
    expect(msgs.filter((m) => m.role === 'user')).toHaveLength(2)
  })

  it('parses streamed text, reasoning, fragmented tool calls and usage', async () => {
    for (const sizes of [[5], [64], [100000]]) {
      const events = await collect(parseOpenAiStream(chunked(fixture('openai_tool_calls.sse'), sizes)))
      expect(events.filter((e) => e.type === 'reasoning')).toEqual([{ type: 'reasoning', delta: 'Preisteil kürzen' }])
      expect(events.filter((e) => e.type === 'text').map((e: any) => e.delta).join('')).toBe('Ich ändere zwei Blöcke.')
      expect(events.filter((e) => e.type === 'tool_call')).toEqual([
        { type: 'tool_call', call: { id: 'call_a1', name: 'doc_replace_block', args: { id: 'b12', markdown: 'Preise netto.' } } },
        { type: 'tool_call', call: { id: 'call_a2', name: 'doc_insert_after', args: { id: 'b14', markdown: '50 % bei Auftrag.' } } },
      ])
      expect(events).toContainEqual({ type: 'usage', inputTokens: 812, outputTokens: 64 })
      expect(events.at(-1)).toEqual({ type: 'done', stopReason: 'tool_calls' })
    }
  })

  it('parses a plain answer', async () => {
    const events = await collect(parseOpenAiStream(chunked(fixture('openai_text.sse'), [3])))
    expect(events.filter((e) => e.type === 'text').map((e: any) => e.delta).join('')).toBe('Fertig: Größe geändert ✓')
    expect(events.at(-1)).toEqual({ type: 'done', stopReason: 'end' })
  })

  it('raises stream errors and cut-off streams', async () => {
    await expect(collect(parseOpenAiStream(chunked(fixture('openai_error.sse'), [50])))).rejects.toThrow('interrupted')
    await expect(collect(parseOpenAiStream(chunked(fixture('openai_truncated.sse'), [50])))).rejects.toThrow('brach ab')
  })

  it('marks invalid JSON arguments instead of throwing', async () => {
    const sse =
      'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c","function":{"name":"t","arguments":"{bad"}}]},"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n'
    const events = await collect(parseOpenAiStream(chunked(new TextEncoder().encode(sse), [9])))
    const call = (events.find((e) => e.type === 'tool_call') as any).call
    expect(call.argsError).toMatch(/kein gültiges JSON/)
  })

  it('sends POST with bearer key from a getter and maps HTTP errors', async () => {
    const seen: { url: string; init: RequestInit }[] = []
    const p = createOpenAiProvider({
      baseURL: 'https://llm.test/v1/',
      model: 'm',
      apiKey: () => 'k-123',
      fetch: async (url, init) => {
        seen.push({ url, init })
        return new Response(fixture('openai_text.sse'), { status: 200, headers: { 'content-type': 'text/event-stream' } })
      },
    })
    const events = await collect(p.stream(req))
    expect(events.at(-1)?.type).toBe('done')
    expect(seen[0].url).toBe('https://llm.test/v1/chat/completions')
    const h = seen[0].init.headers as Record<string, string>
    expect(h.authorization).toBe('Bearer k-123')
    expect(Object.keys(h).map((k) => k.toLowerCase())).not.toContain('user-agent')

    const bad = createOpenAiProvider({
      baseURL: 'https://llm.test/v1',
      model: 'm',
      fetch: async () => new Response(JSON.stringify({ error: { message: 'Invalid key' } }), { status: 401 }),
    })
    const err = await collect(bad.stream(req)).catch((e) => e)
    expect(err).toBeInstanceOf(ProviderError)
    expect(err.status).toBe(401)
    expect(err.message).toContain('Invalid key')
  })
})

describe('Anthropic provider', () => {
  it('builds the request body with tool_use and tool_result blocks', () => {
    const body = buildAnthropicBody({ baseURL: 'x', model: 'claude-x' }, req) as any
    expect(body.system).toBe('SYS')
    expect(body.max_tokens).toBe(4096)
    expect(body.tools).toEqual([{ name: 'doc_replace_block', description: 'Ersetzt', input_schema: req.tools[0].parameters }])
    const m = body.messages
    expect(m.map((x: any) => x.role)).toEqual(['user', 'assistant', 'user', 'assistant', 'user'])
    expect(m[0].content[1]).toEqual({ type: 'image', source: { type: 'base64', media_type: 'image/png', data: 'AAAA' } })
    expect(m[1].content).toEqual([
      { type: 'text', text: 'Mache ich.' },
      { type: 'tool_use', id: 'c1', name: 'doc_replace_block', input: { id: 'b1' } },
      { type: 'tool_use', id: 'c2', name: 'doc_render', input: {} },
    ])
    // Both tool results merge into one user message; the image sits inside the result.
    expect(m[2].content).toHaveLength(2)
    expect(m[2].content[0]).toEqual({ type: 'tool_result', tool_use_id: 'c1', content: [{ type: 'text', text: 'ok' }] })
    expect(m[2].content[1].content[1]).toEqual({ type: 'image', source: { type: 'base64', media_type: 'image/png', data: 'BBBB' } })
  })

  it('parses streamed text, thinking, tool_use and usage', async () => {
    for (const sizes of [[4], [33], [100000]]) {
      const events = await collect(parseAnthropicStream(chunked(fixture('anthropic_tool_use.sse'), sizes)))
      expect(events.filter((e) => e.type === 'text').map((e: any) => e.delta).join('')).toBe('Ich füge die Marge hinzu.')
      expect(events).toContainEqual({ type: 'reasoning', delta: 'Spalte E fehlt.' })
      expect(events.filter((e) => e.type === 'tool_call')).toEqual([
        { type: 'tool_call', call: { id: 'toolu_01A', name: 'sheet_set_cells', args: { range: 'E1:E2', values: [['Marge'], ['=D2/B2']] } } },
      ])
      expect(events).toContainEqual({ type: 'usage', inputTokens: 950, outputTokens: 88 })
      expect(events.at(-1)).toEqual({ type: 'done', stopReason: 'tool_calls' })
    }
  })

  it('raises error events', async () => {
    await expect(collect(parseAnthropicStream(chunked(fixture('anthropic_error.sse'), [20])))).rejects.toThrow('Overloaded')
  })

  it('sends the key and version headers', async () => {
    let headers: Record<string, string> = {}
    let url = ''
    const p = createAnthropicProvider({
      baseURL: 'https://anthropic.test/v1',
      model: 'claude-x',
      apiKey: 'sk-test',
      fetch: async (u, init) => {
        url = u
        headers = init.headers as Record<string, string>
        return new Response(fixture('anthropic_tool_use.sse'), { status: 200 })
      },
    })
    await collect(p.stream(req))
    expect(url).toBe('https://anthropic.test/v1/messages')
    expect(headers['x-api-key']).toBe('sk-test')
    expect(headers['anthropic-version']).toBe('2023-06-01')
    expect(headers['anthropic-dangerous-direct-browser-access']).toBe('true')
  })
})

describe('chuk provider', () => {
  it('calls api.chuk.chat chat completions with the session token', async () => {
    let url = ''
    let auth = ''
    let body: any
    const p = createChukProvider({
      model: 'z-ai/glm-5.3-flash',
      getAccessToken: async () => 'jwt-abc',
      providerSlug: 'fireworks',
      fetch: async (u, init) => {
        url = u
        auth = (init.headers as Record<string, string>).authorization
        body = JSON.parse(init.body as string)
        return new Response(fixture('openai_text.sse'), { status: 200 })
      },
    })
    await collect(p.stream(req))
    expect(url).toBe('https://api.chuk.chat/v1/chat/completions')
    expect(auth).toBe('Bearer jwt-abc')
    expect(body.model).toBe('z-ai/glm-5.3-flash')
    expect(body.provider).toBe('fireworks')
  })

  it('refuses without a session', async () => {
    const p = createChukProvider({ model: 'm', getAccessToken: () => '', fetch: async () => new Response('') })
    await expect(collect(p.stream(req))).rejects.toThrow('Nicht angemeldet')
  })
})
