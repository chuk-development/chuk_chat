import * as Y from 'yjs'
import { Awareness } from 'y-protocols/awareness'
import { Editor } from '@tiptap/core'
import Collaboration from '@tiptap/extension-collaboration'
import { EditorState } from '@tiptap/pm/state'
import { createDocsExtensions, ensureBlockIds, getDocsSchema, type SuggestionMode } from '../src/extensions'
import { CommentsHighlight } from '../src/collab/comments'
import { FRAGMENT, readDoc, writeDoc } from '../src/collab/ydoc'
import { markdownToDoc } from '../src/convert/markdown'
import { createCommandRunner, type CommandEnv } from '../src/editor/commands'
import { AiOrigin, type OfficeUser } from '../src/types'

export const ANNA: OfficeUser = { id: 'anna', name: 'Anna Berg', color: '#0d9488' }
export const JONAS: OfficeUser = { id: 'jonas', name: 'Jonas Keller', color: '#2563eb' }

export const schema = getDocsSchema()

/** Put markdown into a Y doc (with block ids), as one transaction. */
export function seedMarkdown(ydoc: Y.Doc, md: string) {
  let st = EditorState.create({ schema, doc: markdownToDoc(md, schema) })
  const tr = ensureBlockIds(st)
  if (tr) st = st.apply(tr)
  writeDoc(ydoc, st.doc, 'seed')
  return st.doc
}

export function docText(ydoc: Y.Doc) {
  return readDoc(ydoc, schema).textContent
}

const REMOTE = Symbol('remote')
export function linkedDocs() {
  const a = new Y.Doc()
  const b = new Y.Doc()
  a.on('update', (u: Uint8Array, o: unknown) => o !== REMOTE && Y.applyUpdate(b, u, REMOTE))
  b.on('update', (u: Uint8Array, o: unknown) => o !== REMOTE && Y.applyUpdate(a, u, REMOTE))
  return { a, b }
}

export interface TestEditor {
  editor: Editor
  run: (name: string, args?: unknown) => void
  env: CommandEnv & { mode: SuggestionMode; active: string | null; zoom: number; pageless: boolean; draft: boolean; error: string | null }
  ydoc: Y.Doc
}

/** A real TipTap editor (happy-dom) bound to a Y doc, with the command runner. */
export async function makeEditor(ydoc: Y.Doc, user: OfficeUser = ANNA, mode: SuggestionMode = 'edit'): Promise<TestEditor> {
  const state = { mode, active: null as string | null, zoom: 100, pageless: false, draft: false, error: null as string | null }
  const el = document.createElement('div')
  document.body.appendChild(el)
  const editor = new Editor({
    element: el,
    extensions: [
      ...createDocsExtensions({
        getMode: () => (state.mode === 'suggest' ? 'suggest' : 'edit'),
        getAuthor: () => ({ id: user.id, name: user.name, color: user.color, kind: 'user' }),
      }),
      Collaboration.configure({ document: ydoc, field: FRAGMENT, yUndoOptions: { trackedOrigins: [AiOrigin] } } as never),
      CommentsHighlight.configure({ doc: ydoc, fragment: ydoc.getXmlFragment(FRAGMENT) }),
    ],
  })
  // y-sync renders after a tick.
  await new Promise((r) => setTimeout(r, 10))
  const env = Object.assign(state, {
    editor,
    ydoc,
    user,
    getMode: () => state.mode,
    setMode: (m: SuggestionMode) => void (state.mode = m),
    getZoom: () => state.zoom,
    setZoom: (z: number) => void (state.zoom = z),
    getPageless: () => state.pageless,
    setPageless: (v: boolean) => void (state.pageless = v),
    setActiveComment: (id: string | null) => void (state.active = id),
    getActiveComment: () => state.active,
    openDraft: () => void (state.draft = true),
    knownNames: () => ['Anna Berg', 'Jonas Keller'],
    setError: (m: string | null) => void (state.error = m),
  })
  const runner = createCommandRunner(env)
  return { editor, run: runner.run, env, ydoc }
}

export function selectText(t: TestEditor, text: string, occurrence = 1) {
  t.run('selectText', { text, occurrence })
}

export function awareness(doc: Y.Doc) {
  return new Awareness(doc)
}

export const tick = (ms = 0) => new Promise((r) => setTimeout(r, ms))
