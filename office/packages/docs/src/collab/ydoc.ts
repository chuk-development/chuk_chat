import * as Y from 'yjs'
import type { Node as PMNode, Schema } from '@tiptap/pm/model'
import { initProseMirrorDoc, updateYFragment, yXmlFragmentToProseMirrorRootNode, type BindingMetadata } from '@tiptap/y-tiptap'

export const FRAGMENT = 'default'
export const SETTINGS_KEY = 'docSettings'

export function getFragment(doc: Y.Doc): Y.XmlFragment {
  return doc.getXmlFragment(FRAGMENT)
}

export function readDoc(doc: Y.Doc, schema: Schema): PMNode {
  return yXmlFragmentToProseMirrorRootNode(getFragment(doc), schema)
}

/** A detached binding (no view): maps Y types to the nodes of the returned document. */
export function detachedBinding(doc: Y.Doc, schema: Schema): { doc: PMNode; meta: BindingMetadata } {
  const r = initProseMirrorDoc(getFragment(doc), schema) as unknown as { doc: PMNode; meta: BindingMetadata }
  return { doc: r.doc, meta: r.meta }
}

/** Write a whole ProseMirror document into the Y fragment (diffs against the current content). */
export function writeDoc(doc: Y.Doc, node: PMNode, origin: unknown, meta?: BindingMetadata) {
  const m = meta ?? detachedBinding(doc, node.type.schema).meta
  doc.transact(() => updateYFragment(doc, getFragment(doc), node, m), origin)
  return m
}

export interface DocSettings {
  header: string
  footer: string
  title: string
}

export const DEFAULT_FOOTER = 'Seite {page} von {pages}'

export function getSettings(doc: Y.Doc): DocSettings {
  const m = doc.getMap<string>(SETTINGS_KEY)
  return {
    header: m.get('header') ?? '',
    footer: m.get('footer') ?? DEFAULT_FOOTER,
    title: m.get('title') ?? '',
  }
}

export function setSetting(doc: Y.Doc, key: keyof DocSettings, value: string, origin: unknown = null) {
  doc.transact(() => doc.getMap<string>(SETTINGS_KEY).set(key, value), origin)
}
