import type { ChatProvider, ChatRequest, StreamEvent } from './types'
import { ProviderError } from './types'

/** One scripted model turn. */
export interface ScriptedTurn {
  /** Answer text, streamed in small pieces. */
  text?: string
  reasoning?: string
  /** Tool calls the model "makes" in this turn (ids are generated when missing). */
  toolCalls?: { id?: string; name: string; args: unknown }[]
  /** Throw this error instead of answering (after `text`, if any). */
  error?: string
  usage?: { inputTokens: number; outputTokens: number }
  /** Make the turn depend on the request (e.g. on the last tool result). */
  when?: (req: ChatRequest) => ScriptedTurn | undefined
}

export interface ScriptedOptions {
  /** Delay between streamed pieces in ms. Default 0. */
  delayMs?: number
  /** Characters per streamed text piece. Default 6. */
  chunkSize?: number
  supportsImages?: boolean
  /** When the script is used up: repeat the last turn (default) or end with an empty answer. */
  onEnd?: 'repeat-last' | 'empty'
}

export interface ScriptedProvider extends ChatProvider {
  /** Every request received, in order. */
  readonly requests: ChatRequest[]
  reset(turns?: ScriptedTurn[]): void
}

const sleep = (ms: number, signal?: AbortSignal) =>
  new Promise<void>((resolve, reject) => {
    if (signal?.aborted) return reject(abortError())
    const t = setTimeout(resolve, ms)
    signal?.addEventListener(
      'abort',
      () => {
        clearTimeout(t)
        reject(abortError())
      },
      { once: true },
    )
  })

function abortError() {
  const e = new Error('Abgebrochen')
  e.name = 'AbortError'
  return e
}

/** A test model that replays given turns: text, tool calls, errors. */
export function createScriptedProvider(turns: ScriptedTurn[], opts: ScriptedOptions = {}): ScriptedProvider {
  let script = [...turns]
  let index = 0
  let callSeq = 0
  const requests: ChatRequest[] = []
  const delay = opts.delayMs ?? 0
  const size = Math.max(1, opts.chunkSize ?? 6)

  return {
    id: 'scripted',
    supportsImages: opts.supportsImages ?? true,
    requests,
    reset(next?: ScriptedTurn[]) {
      if (next) script = [...next]
      index = 0
      requests.length = 0
    },
    async *stream(req: ChatRequest, signal?: AbortSignal): AsyncGenerator<StreamEvent> {
      requests.push(structuredClone(req))
      let turn: ScriptedTurn | undefined = script[index]
      if (turn) index++
      else turn = opts.onEnd === 'empty' ? { text: '' } : script.at(-1) ?? { text: '' }
      if (turn.when) turn = turn.when(req) ?? turn
      const pause = async () => {
        if (delay > 0) await sleep(delay, signal)
        if (signal?.aborted) throw abortError()
      }
      if (turn.reasoning) {
        yield { type: 'reasoning', delta: turn.reasoning }
      }
      const text = turn.text ?? ''
      for (let i = 0; i < text.length; i += size) {
        await pause()
        yield { type: 'text', delta: text.slice(i, i + size) }
      }
      if (turn.error) {
        await pause()
        throw new ProviderError(turn.error, { status: 500 })
      }
      for (const c of turn.toolCalls ?? []) {
        await pause()
        yield { type: 'tool_call', call: { id: c.id ?? `call_${++callSeq}`, name: c.name, args: c.args } }
      }
      const promptChars = JSON.stringify(req).length
      yield {
        type: 'usage',
        inputTokens: turn.usage?.inputTokens ?? Math.ceil(promptChars / 4),
        outputTokens: turn.usage?.outputTokens ?? Math.ceil(text.length / 4) + 20 * (turn.toolCalls?.length ?? 0),
      }
      yield { type: 'done', stopReason: turn.toolCalls?.length ? 'tool_calls' : 'end' }
    },
  }
}
