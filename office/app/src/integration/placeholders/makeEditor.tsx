/* Turns a static placeholder view into an editor component with a placeholder EditorApi. */
import { useEffect, useMemo, useRef, useSyncExternalStore, type ComponentType } from 'react'

import type { AppId, EditorProps } from '../types'
import { createPlaceholderApi } from './api'
import type { PlaceholderViewProps } from './types'

export interface ShellExtras {
  /** Template id of a new document (placeholder content). */
  template: string
  title: string
  importInfo?: string
}

export type EditorComponent = ComponentType<EditorProps & ShellExtras>

export function placeholderEditor(app: AppId, View: ComponentType<PlaceholderViewProps>): EditorComponent {
  function PlaceholderEditor({ onReady, readOnly, template, title, importInfo }: EditorProps & ShellExtras) {
    const titleRef = useRef(title)
    titleRef.current = title
    const api = useMemo(() => createPlaceholderApi(app, template, () => titleRef.current), [template])
    const state = useSyncExternalStore(api.subscribe, api.getState)
    useEffect(() => {
      onReady?.(api)
    }, [api, onReady])
    return <View template={template} state={state} readOnly={readOnly} importInfo={importInfo} run={(c, a) => api.run(c, a)} title={title} />
  }
  PlaceholderEditor.displayName = `${app}PlaceholderEditor`
  return PlaceholderEditor
}
