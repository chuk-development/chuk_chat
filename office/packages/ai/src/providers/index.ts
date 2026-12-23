import { createAnthropicProvider, type AnthropicConfig } from './anthropic'
import { createChukProvider, type ChukConfig } from './chuk'
import { createOpenAiProvider, type OpenAiConfig } from './openai'
import type { ChatProvider } from './types'

export * from './types'
export * from './sse'
export * from './openai'
export * from './anthropic'
export * from './chuk'
export * from './scripted'

/** Runtime provider config (from the app settings; never from code). */
export type ProviderConfig =
  | ({ kind: 'openai' } & OpenAiConfig)
  | ({ kind: 'anthropic' } & AnthropicConfig)
  | ({ kind: 'chuk' } & ChukConfig)

export function createProvider(cfg: ProviderConfig): ChatProvider {
  switch (cfg.kind) {
    case 'openai':
      return createOpenAiProvider(cfg)
    case 'anthropic':
      return createAnthropicProvider(cfg)
    case 'chuk':
      return createChukProvider(cfg)
  }
}
