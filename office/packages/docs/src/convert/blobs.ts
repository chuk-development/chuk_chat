import { EditorState } from '@tiptap/pm/state'
import type { Node as PMNode } from '@tiptap/pm/model'
import { isBlobRef, type BlobStore } from '../extensions/runtime'
import { base64ToBytes, bytesToBase64 } from './image'

/** Images of a document whose src is a blob ref. */
export function blobRefs(doc: PMNode): string[] {
  const out = new Set<string>()
  doc.descendants((n) => {
    if (n.type.name === 'image' && isBlobRef(n.attrs.src)) out.add(n.attrs.src)
    return !n.isTextblock
  })
  return [...out]
}

function sniffMime(b: Uint8Array): string {
  if (b[0] === 0x89 && b[1] === 0x50) return 'image/png'
  if (b[0] === 0xff && b[1] === 0xd8) return 'image/jpeg'
  if (b[0] === 0x47 && b[1] === 0x49) return 'image/gif'
  if (b[0] === 0x42 && b[1] === 0x4d) return 'image/bmp'
  if (b[0] === 0x52 && b[1] === 0x49) return 'image/webp'
  const head = new TextDecoder().decode(b.subarray(0, 200))
  if (/<svg|<\?xml/.test(head)) return 'image/svg+xml'
  return 'application/octet-stream'
}

/** The same document with blob refs replaced by data URLs (for export). Missing blobs stay as they are. */
export async function resolveImages(doc: PMNode, blobs: BlobStore | null | undefined): Promise<PMNode> {
  const refs = blobRefs(doc)
  if (!refs.length || !blobs) return doc
  const data = new Map<string, string>()
  await Promise.all(
    refs.map(async (r) => {
      try {
        const bytes = await blobs.get(r)
        data.set(r, `data:${sniffMime(bytes)};base64,${bytesToBase64(bytes)}`)
      } catch {
        /* not available: export without it */
      }
    }),
  )
  const st = EditorState.create({ doc })
  const tr = st.tr
  doc.descendants((n, pos) => {
    if (n.type.name === 'image' && data.has(n.attrs.src)) tr.setNodeMarkup(pos, undefined, { ...n.attrs, src: data.get(n.attrs.src) })
    return !n.isTextblock
  })
  return tr.doc
}

/** Upload the data-URL images of a document; returns data URL -> ref. */
export async function uploadDataImages(doc: PMNode, blobs: BlobStore): Promise<Map<string, string>> {
  const srcs = new Set<string>()
  doc.descendants((n) => {
    if (n.type.name === 'image' && typeof n.attrs.src === 'string' && n.attrs.src.startsWith('data:')) srcs.add(n.attrs.src)
    return !n.isTextblock
  })
  const out = new Map<string, string>()
  await Promise.all(
    [...srcs].map(async (src) => {
      const m = /^data:([^;,]+)(;base64)?,(.*)$/s.exec(src)
      if (!m) return
      const bytes = m[2] ? base64ToBytes(m[3]) : new TextEncoder().encode(decodeURIComponent(m[3]))
      out.set(src, await blobs.put(bytes, m[1]))
    }),
  )
  return out
}
