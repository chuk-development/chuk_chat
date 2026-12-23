/*
 * Adapter for @office/ai: the real AI pane (agent loop with tool calls over
 * the editor's toolset), a provider from the settings, and the change
 * review hooks (undo of one AI run, accept/reject of Docs suggestions).
 * Docs AI edits arrive as suggestions by default (package default
 * `aiSuggestions: true`).
 */
import {
  AiPane as Pane,
  createAiUndoTracker,
  createProvider,
  createScriptedProvider,
  useAgentChat,
  type ChatProvider,
  type ModelOption,
  type ReviewHooks,
  type ScriptedTurn,
} from '@office/ai'
import { useEffect, useMemo, useRef } from 'react'
import type * as Y from 'yjs'

import { t } from '@/lib/i18n'

import type { AiSettings } from '@/stores/settings'

import { getAccessToken } from './auth'
import type { AppEditorApi, AppId, OfficeToolset } from './types'

declare global {
  interface Window {
    /** Scripted model turns for tests (dev and e2e builds). */
    __chukOfficeTestModel?: ScriptedTurn[]
  }
}

export interface AiPaneProps {
  app: AppId
  docId: string
  doc: Y.Doc
  api: AppEditorApi | null
  settings: AiSettings
  models: { id: string; label: string }[]
  onModelChange: (id: string) => void
  /** Text to send now (ribbon "Zusammenfassen" and so on). */
  prompt?: { text: string; nonce: number }
  onClose?: () => void
}

const TEST_BUILD = !!(import.meta.env?.DEV || import.meta.env?.MODE === 'e2e')

/** One scripted provider per script the test sets (it walks through the turns across requests). */
let scripted: { script: unknown; provider: ChatProvider } | null = null
function testProvider(): ChatProvider {
  const script = window.__chukOfficeTestModel ?? [{ text: 'Testmodell: kein Skript gesetzt.' }]
  if (scripted?.script !== script) scripted = { script, provider: createScriptedProvider(script, { delayMs: 5, onEnd: 'empty' }) }
  return scripted.provider
}

function providerFor(s: AiSettings, model: string): ChatProvider {
  if (s.provider === 'test' && TEST_BUILD) return testProvider()
  if (s.provider === 'openai') return createProvider({ kind: 'openai', baseURL: s.baseUrl || 'https://api.openai.com/v1', model, apiKey: () => s.apiKey })
  if (s.provider === 'anthropic') return createProvider({ kind: 'anthropic', baseURL: s.baseUrl || 'https://api.anthropic.com/v1', model, apiKey: () => s.apiKey })
  return createProvider({ kind: 'chuk', model, ...(s.baseUrl ? { baseURL: s.baseUrl } : {}), getAccessToken })
}

/** Lazy provider: reads the test script at request time (tests set it after the pane opened). */
function lazyProvider(make: () => ChatProvider): ChatProvider {
  let p: ChatProvider | null = null
  return {
    id: 'lazy',
    get supportsImages() {
      return (p ??= make()).supportsImages
    },
    stream(req, signal) {
      p = make()
      return p.stream(req, signal)
    },
  }
}

function undoScope(app: AppId, doc: Y.Doc): Y.AbstractType<unknown>[] {
  if (app === 'docs') return [doc.getXmlFragment('default'), doc.getMap('comments'), doc.getMap('docSettings')] as Y.AbstractType<unknown>[]
  if (app === 'slides') return [doc.getMap('deck'), doc.getArray('order'), doc.getMap('slides')] as Y.AbstractType<unknown>[]
  // Sheets: every shared type that exists now (cells:<sid>, fmt:<sid> …).
  return [...doc.share.values()] as Y.AbstractType<unknown>[]
}

function Inner({ api, app, doc, settings, models: list, onModelChange, prompt, onClose }: AiPaneProps & { api: AppEditorApi }) {
  const models: ModelOption[] = useMemo(() => {
    if (settings.provider === 'test' && TEST_BUILD) return [{ id: 'test', label: t('settings.aiTest'), provider: lazyProvider(() => providerFor(settings, 'test')) }]
    if (settings.provider !== 'chuk') return [{ id: settings.model, label: settings.model || 'Eigenes Modell', provider: lazyProvider(() => providerFor(settings, settings.model)) }]
    return list.map((m) => ({ id: m.id, label: m.label, provider: lazyProvider(() => providerFor(settings, m.id)) }))
  }, [settings, list])

  const tracker = useMemo(() => createAiUndoTracker(doc, undoScope(app, doc)), [doc, app])
  useEffect(() => () => tracker.destroy(), [tracker])

  const hooks: ReviewHooks = useMemo(
    () => ({
      undo: (_ids, runId) => {
        if (!tracker.undoRun(runId)) throw new Error(t('adapter.cannotUndo'))
      },
      ...(api.suggestions
        ? {
            acceptSuggestion: (id: string) => api.suggestions!.accept(id.split(' ')),
            rejectSuggestion: (id: string) => api.suggestions!.reject(id.split(' ')),
          }
        : {}),
    }),
    [api, tracker],
  )

  const toolset = api.ai as OfficeToolset
  const chat = useAgentChat({
    toolset: toolset as never,
    models,
    defaultModelId: settings.provider === 'chuk' ? settings.model : models[0]?.id,
    hooks,
  })

  const sent = useRef<number | null>(null)
  useEffect(() => {
    if (!prompt || sent.current === prompt.nonce || chat.running) return
    sent.current = prompt.nonce
    chat.send(prompt.text)
  }, [prompt, chat])

  const modelId = chat.modelId
  useEffect(() => {
    if (settings.provider === 'chuk' && modelId && modelId !== settings.model) onModelChange(modelId)
  }, [modelId, settings.provider, settings.model, onModelChange])

  return <Pane toolset={toolset as never} models={models} hooks={hooks} chat={chat} onClose={onClose} className="w-full border-l-0" />
}

export function AiPane(props: AiPaneProps) {
  if (!props.api) return <div className="h-full bg-background" aria-busy="true" />
  return <Inner {...props} api={props.api} />
}
