/*
 * Adapter for @office/ai. PLACEHOLDER: the mockup AI pane. It shows the demo
 * conversation for the sample files and answers every new prompt with a note
 * that the model is not connected yet. Settings (base URL, model, key) come
 * from the shell and are passed through unchanged.
 *
 * Integration: render the pane of '@office/ai' here (agent loop over
 * EditorApi.ai), keep the props. Only this file imports '@office/ai'.
 */
import { AiPanePlaceholder } from './placeholders/AiPanePlaceholder'
import type { AppId, EditorApi } from './types'

export interface AiPaneProps {
  app: AppId
  docId: string
  api: EditorApi | null
  model: string
  models: { id: string; label: string }[]
  onModelChange: (id: string) => void
  baseUrl: string
  apiKey: string
  /** Text to put into the composer (ribbon "Zusammenfassen" and so on). */
  prompt?: { text: string; nonce: number }
  onClose?: () => void
  /** Show the demo conversation (placeholder only). */
  demo?: boolean
}

export function AiPane(props: AiPaneProps) {
  return <AiPanePlaceholder {...props} />
}
