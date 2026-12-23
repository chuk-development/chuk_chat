import { createOpenAiProvider } from './openai'
import type { ChatProvider, FetchLike } from './types'
import { ProviderError } from './types'

/**
 * Provider for api.chuk.chat with the signed-in user's session.
 *
 * api.chuk.chat already serves the OpenAI Chat Completions API at
 * `POST /v1/chat/completions` (api_server `routers/ai/openai_compat.py`):
 * Bearer = the user's Supabase access token, streaming SSE of
 * `chat.completion.chunk`, `tools` and `delta.tool_calls` (one complete
 * entry per call), reasoning as `delta.reasoning_content`, billing and rate
 * limits as in the app. So this provider is the OpenAI provider with a
 * token getter.
 *
 * TODO(office-ai, before live use):
 *  1. CORS: api_server `main.py` allows only chat.chuk.chat, chuk.chat and a
 *     few localhost ports. Add the office origin(s) there (and the WebView
 *     origin of the Flutter app), else the browser blocks the request.
 *  2. Session: the office app must pass `getAccessToken` from the same
 *     Supabase session the chat app uses (refresh before expiry; never copy
 *     the refresh token). A 401 here means the token expired.
 *  3. Tool messages on that endpoint are strings only; render images go as
 *     a user `image_url` part (done by the OpenAI provider). Check the
 *     upstream model supports images, else set `supportsImages: false`.
 *  4. Model ids: `z-ai/glm-5.3-flash`, `deepseek/deepseek-v4.1-flash-1017`
 *     (see chuk_chat CLAUDE.md). Optional `provider` pins a provider slug.
 *  5. Not yet tested against the live server (no session in this package's
 *     tests). The request and stream format are covered by the OpenAI tests.
 */
export interface ChukConfig {
  /** Returns the current Supabase access token of the signed-in user. */
  getAccessToken: () => string | Promise<string>
  /** e.g. `z-ai/glm-5.3-flash` */
  model: string
  /** Default `https://api.chuk.chat/v1`. */
  baseURL?: string
  /** Optional provider slug pin (api_server `provider` field). */
  providerSlug?: string
  supportsImages?: boolean
  fetch?: FetchLike
}

export const CHUK_API_BASE = 'https://api.chuk.chat/v1'

export function createChukProvider(cfg: ChukConfig): ChatProvider {
  const inner = createOpenAiProvider({
    id: `chuk:${cfg.model}`,
    baseURL: cfg.baseURL ?? CHUK_API_BASE,
    model: cfg.model,
    supportsImages: cfg.supportsImages ?? true,
    extraBody: cfg.providerSlug ? { provider: cfg.providerSlug } : undefined,
    fetch: cfg.fetch,
    apiKey: async () => {
      const token = await cfg.getAccessToken()
      if (!token) throw new ProviderError('Nicht angemeldet: bitte in Chuk anmelden.', { status: 401, code: 'no_session' })
      return token
    },
  })
  return inner
}
