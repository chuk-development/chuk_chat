/*
 * Registry: app id -> editor adapter. Each editor is its own chunk and loads
 * only when a document of that type opens (Docs pulls TipTap, Sheets the
 * IronCalc WASM, Slides Quill and the pptx tools).
 */
import { lazy, type ComponentType, type LazyExoticComponent } from 'react'

import type { AppEditorProps, AppId } from './types'

export type EditorComponent = ComponentType<AppEditorProps>

export const loadEditor: Record<AppId, () => Promise<{ default: EditorComponent }>> = {
  docs: () => import('./docs').then((m) => ({ default: m.DocsEditor })),
  sheets: () => import('./sheets').then((m) => ({ default: m.SheetsEditor })),
  slides: () => import('./slides').then((m) => ({ default: m.SlidesEditor })),
}

export const EDITORS: Record<AppId, LazyExoticComponent<EditorComponent>> = {
  docs: lazy(loadEditor.docs),
  sheets: lazy(loadEditor.sheets),
  slides: lazy(loadEditor.slides),
}
