/** One Server-Sent Event. `event` is empty when the stream sends no `event:` line. */
export interface SseEvent {
  event: string
  data: string
}

/**
 * Parses an SSE byte stream (WHATWG rules: `\n`, `\r\n` or `\r` line ends,
 * blank line ends an event, `:` lines are comments, several `data:` lines
 * join with `\n`). Chunks may split anywhere, also inside a UTF-8 character.
 */
export async function* parseSse(
  body: ReadableStream<Uint8Array> | AsyncIterable<Uint8Array>,
  signal?: AbortSignal,
): AsyncGenerator<SseEvent> {
  const decoder = new TextDecoder()
  let buffer = ''
  let event = ''
  let data: string[] = []

  const takeLines = function* (final: boolean): Generator<SseEvent> {
    for (;;) {
      const m = /\r\n|\r|\n/.exec(buffer)
      if (!m) break
      // A lone \r at the very end may be the first half of \r\n.
      if (m[0] === '\r' && m.index === buffer.length - 1 && !final) break
      const line = buffer.slice(0, m.index)
      buffer = buffer.slice(m.index + m[0].length)
      if (line === '') {
        if (data.length > 0) yield { event, data: data.join('\n') }
        event = ''
        data = []
        continue
      }
      if (line.startsWith(':')) continue
      const colon = line.indexOf(':')
      const field = colon === -1 ? line : line.slice(0, colon)
      let value = colon === -1 ? '' : line.slice(colon + 1)
      if (value.startsWith(' ')) value = value.slice(1)
      if (field === 'data') data.push(value)
      else if (field === 'event') event = value
    }
  }

  const iterable: AsyncIterable<Uint8Array> =
    Symbol.asyncIterator in body ? (body as AsyncIterable<Uint8Array>) : readerIterable(body as ReadableStream<Uint8Array>)

  for await (const chunk of iterable) {
    if (signal?.aborted) return
    buffer += decoder.decode(chunk, { stream: true })
    yield* takeLines(false)
  }
  buffer += decoder.decode()
  // Tolerate a last line without line end (some proxies cut it).
  if (buffer !== '' && !/[\r\n]$/.test(buffer)) buffer += '\n'
  yield* takeLines(true)
  if (data.length > 0) yield { event, data: data.join('\n') }
}

async function* readerIterable(stream: ReadableStream<Uint8Array>): AsyncGenerator<Uint8Array> {
  const reader = stream.getReader()
  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) return
      if (value) yield value
    }
  } finally {
    reader.releaseLock()
  }
}
