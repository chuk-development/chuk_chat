import { isStoreRef, safeLinkUrl } from '../security/url'
import { Extension, type Editor } from '@tiptap/core'
import type * as Y from 'yjs'

/** Encrypted blob store (same shape as the blob client of @office/sync). */
export interface BlobStore {
  put(bytes: Uint8Array, mime: string): Promise<string>
  url(ref: string): Promise<string>
  get(ref: string): Promise<Uint8Array>
}

export interface DocLinkInfo {
  id: string
  title: string
  url?: string
  app?: 'docs' | 'sheets' | 'slides'
}

/** Things node views need from the editor component. One object per editor (extension storage). */
export interface DocsRuntime {
  ydoc: Y.Doc | null
  blobs: BlobStore | null
  /** Page (1-based) of a document position, from the pagination. */
  pageOf: (pos: number) => number | null
  /** Open a link (document chip, internal link). */
  openLink: (url: string) => void
  /** Find documents for the @ menu (document chips). */
  searchDocuments: ((query: string) => Promise<DocLinkInfo[]>) | null
  /** Listeners for layout and source changes. */
  events: EventTarget
  /** Read only (view or comment mode): node views do not offer edit controls. */
  readOnly: () => boolean
}

export function createRuntime(): DocsRuntime {
  return {
    ydoc: null,
    blobs: null,
    pageOf: () => null,
    openLink: (url) => {
      const safe = safeLinkUrl(url, { fragment: false })
      if (safe && typeof window !== 'undefined') window.open(safe, '_blank', 'noopener,noreferrer')
    },
    searchDocuments: null,
    events: typeof EventTarget !== 'undefined' ? new EventTarget() : ({ addEventListener() {}, removeEventListener() {}, dispatchEvent: () => true } as unknown as EventTarget),
    readOnly: () => false,
  }
}

export const DocsContext = Extension.create<Record<string, never>, { runtime: DocsRuntime }>({
  name: 'docsContext',
  addStorage() {
    return { runtime: createRuntime() }
  },
})

export function runtimeOf(editor: Editor): DocsRuntime {
  const s = (editor.storage as unknown as Record<string, { runtime?: DocsRuntime } | undefined>).docsContext
  return s?.runtime ?? FALLBACK
}

const FALLBACK = createRuntime()

/** True for a src that is a blob ref (not a data, http or blob URL). */
export function isBlobRef(src: string | null | undefined): boolean {
  // `office-blob:…` or a scheme-less store token; never javascript:, file: and the like.
  return isStoreRef(src)
}

const urlCache = new WeakMap<BlobStore, Map<string, Promise<string>>>()

/** Displayable URL for an image src: data/http URLs as they are, blob refs through the store. */
export function resolveSrc(rt: DocsRuntime, src: string): Promise<string> {
  if (!isBlobRef(src)) return Promise.resolve(src)
  const store = rt.blobs
  if (!store) return Promise.reject(new Error('Kein Blob-Speicher.'))
  let m = urlCache.get(store)
  if (!m) urlCache.set(store, (m = new Map()))
  let p = m.get(src)
  if (!p) {
    p = store.url(src)
    p.catch(() => m!.delete(src))
    m.set(src, p)
  }
  return p
}
