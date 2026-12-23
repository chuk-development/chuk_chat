import { createContext, useContext, useEffect, useState } from 'react'

import type { DeckSnapshot, SlideElement, SlideSnapshot } from '../model/schema'
import type { BlobStore } from '../types'
import { safeImageSrc } from '../security/url'
import { sanitizeSvgDataUrl } from '../security/svg'

/*
 * Pictures and videos may be blob store refs ("office-blob:…", encrypted on
 * the server). On screen they become object URLs of the store; exports and
 * the PNG renderer need data URLs (an SVG image cannot load blob: URLs).
 */

export const BlobContext = createContext<BlobStore | undefined>(undefined)

/** A stored ref rather than something the browser can load. */
export function isBlobRef(src: string | undefined | null): src is string {
  return Boolean(src) && !/^(data:|https?:|blob:|\/|\.|file:)/i.test(src!)
}

const urls = new Map<string, string>()

/** Loadable URL of a src (refs resolve through the blob store). */
export function useSrc(src: string | undefined): string | undefined {
  const blobs = useContext(BlobContext)
  const ref = isBlobRef(src)
  const [url, setUrl] = useState<string | undefined>(() => (ref ? urls.get(src!) : src))
  useEffect(() => {
    if (!ref) {
      setUrl(src)
      return
    }
    const known = urls.get(src!)
    if (known) {
      setUrl(known)
      return
    }
    if (!blobs) return
    let live = true
    blobs
      .url(src!)
      .then((u) => {
        urls.set(src!, u)
        if (live) setUrl(u)
      })
      .catch(() => undefined)
    return () => {
      live = false
    }
  }, [src, ref, blobs])
  // Not a ref: only sources that pass the image check are drawn (src comes from the Y.Doc, any collaborator).
  return ref ? url : shownSrc(src)
}

const svgSeen = new Map<string, string | null>()

/** A non-ref src as it may be drawn: http(s), blob:, raster data URL, or the sanitised form of an SVG data URL. */
export function shownSrc(src: string | undefined): string | undefined {
  if (!src) return undefined
  // Videos may be data URLs of their own types (a <video> cannot run script).
  if (/^data:(video\/(mp4|webm|ogg|quicktime)|audio\/(mpeg|mp4|ogg|wav|webm))[;,]/i.test(src.trim())) return src
  return (
    safeImageSrc(src, {
      svg: (u) => {
        if (!svgSeen.has(u)) {
          if (svgSeen.size > 64) svgSeen.clear()
          svgSeen.set(u, sanitizeSvgDataUrl(u))
        }
        return svgSeen.get(u)!
      },
    }) ?? undefined
  )
}

const dataUrls = new Map<string, string>()

function sniffMime(b: Uint8Array): string {
  if (b[0] === 0x89 && b[1] === 0x50) return 'image/png'
  if (b[0] === 0xff && b[1] === 0xd8) return 'image/jpeg'
  if (b[0] === 0x47 && b[1] === 0x49) return 'image/gif'
  if (b[0] === 0x52 && b[1] === 0x49 && b[8] === 0x57) return 'image/webp'
  if (b[0] === 0x3c) return 'image/svg+xml'
  if (b[4] === 0x66 && b[5] === 0x74 && b[6] === 0x79 && b[7] === 0x70) return 'video/mp4'
  if (b[0] === 0x1a && b[1] === 0x45) return 'video/webm'
  return 'application/octet-stream'
}

export function bytesToDataUrl(bytes: Uint8Array, mime = sniffMime(bytes)): string {
  let bin = ''
  const step = 0x8000
  for (let i = 0; i < bytes.length; i += step) bin += String.fromCharCode(...bytes.subarray(i, i + step))
  return `data:${mime};base64,${btoa(bin)}`
}

export async function refToDataUrl(blobs: BlobStore, ref: string): Promise<string> {
  const have = dataUrls.get(ref)
  if (have) return have
  const url = bytesToDataUrl(await blobs.get(ref))
  dataUrls.set(ref, url)
  return url
}

async function resolveEl(e: SlideElement, blobs: BlobStore | undefined): Promise<SlideElement> {
  const out = { ...e }
  for (const k of ['src', 'poster'] as const) {
    const v = out[k]
    if (isBlobRef(v)) out[k] = blobs ? await refToDataUrl(blobs, v).catch(() => '') : ''
  }
  return out
}

/** The deck with every blob ref replaced by a data URL (exports, PNG). Without a store, refs become empty. */
export async function resolveDeckRefs(deck: DeckSnapshot, blobs: BlobStore | undefined): Promise<DeckSnapshot> {
  const has = (s: SlideSnapshot) =>
    [...s.elements, ...(s.underlay ?? [])].some((e) => isBlobRef(e.src) || isBlobRef(e.poster)) || isBlobRef(s.background?.image) || isBlobRef(s.baseBackground?.image)
  if (!deck.slides.some(has)) return deck
  const slides = await Promise.all(
    deck.slides.map(async (s) => {
      if (!has(s)) return s
      const bg = async (b: SlideSnapshot['background']) => (b && isBlobRef(b.image) ? { ...b, image: blobs ? await refToDataUrl(blobs, b.image).catch(() => '') : '' } : b)
      return {
        ...s,
        elements: await Promise.all(s.elements.map((e) => resolveEl(e, blobs))),
        ...(s.underlay ? { underlay: await Promise.all(s.underlay.map((e) => resolveEl(e, blobs))) } : {}),
        background: await bg(s.background),
        baseBackground: await bg(s.baseBackground),
      }
    }),
  )
  return { ...deck, slides }
}
