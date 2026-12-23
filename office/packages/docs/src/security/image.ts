/*
 * Decode bombs: a small file with a 30000 × 30000 header makes the browser
 * allocate gigabytes when it draws it. The size is read from the header
 * before an image is accepted.
 *
 * This file is kept identical in office/packages/{docs,sheets,slides}/src/security/
 * (test/security-parity checks it). Change all three copies together.
 */
import { DEFAULT_LIMITS, ImportLimitError, LIMIT_MESSAGES, type ImportLimits } from './limits'
import { sanitizeSvgBytes, svgToDataUrl } from './svg'
import { isRasterDataUrl, isSvgDataUrl } from './url'

export type RasterKind = 'png' | 'jpeg' | 'gif' | 'bmp' | 'webp' | 'svg' | 'unknown'

export function sniffImage(b: Uint8Array): RasterKind {
  if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return 'png'
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'jpeg'
  if (b.length >= 6 && b[0] === 0x47 && b[1] === 0x49 && b[2] === 0x46) return 'gif'
  if (b.length >= 2 && b[0] === 0x42 && b[1] === 0x4d) return 'bmp'
  if (b.length >= 12 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 && b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50) return 'webp'
  const head = new TextDecoder().decode(b.subarray(0, 512)).trimStart()
  if (/^(<\?xml[\s\S]*?\?>\s*)?(<!--[\s\S]*?-->\s*)*<svg[\s>]/i.test(head) || /^<svg[\s>]/i.test(head)) return 'svg'
  return 'unknown'
}

/** Pixel size from the header of a PNG, JPEG, GIF, BMP or WebP. Null when it cannot be read. */
export function rasterSize(b: Uint8Array): { width: number; height: number } | null {
  const kind = sniffImage(b)
  const dv = new DataView(b.buffer, b.byteOffset, b.byteLength)
  if (kind === 'png' && b.length >= 24) return { width: dv.getUint32(16), height: dv.getUint32(20) }
  if (kind === 'gif' && b.length >= 10) return { width: dv.getUint16(6, true), height: dv.getUint16(8, true) }
  if (kind === 'bmp' && b.length >= 26) return { width: Math.abs(dv.getInt32(18, true)), height: Math.abs(dv.getInt32(22, true)) }
  if (kind === 'webp' && b.length >= 30) {
    const fourcc = String.fromCharCode(b[12], b[13], b[14], b[15])
    if (fourcc === 'VP8 ' && b.length >= 30) return { width: dv.getUint16(26, true) & 0x3fff, height: dv.getUint16(28, true) & 0x3fff }
    if (fourcc === 'VP8L' && b.length >= 25) {
      const v = dv.getUint32(21, true)
      return { width: (v & 0x3fff) + 1, height: ((v >> 14) & 0x3fff) + 1 }
    }
    if (fourcc === 'VP8X' && b.length >= 30) return { width: 1 + (b[24] | (b[25] << 8) | (b[26] << 16)), height: 1 + (b[27] | (b[28] << 8) | (b[29] << 16)) }
    return null
  }
  if (kind === 'jpeg') {
    let i = 2
    while (i + 9 < b.length) {
      if (b[i] !== 0xff) {
        i++
        continue
      }
      const marker = b[i + 1]
      if (marker === 0xff) {
        i++
        continue
      }
      if (marker === 0xd8 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) {
        i += 2
        continue
      }
      const len = (b[i + 2] << 8) | b[i + 3]
      if (marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc) {
        return { height: (b[i + 5] << 8) | b[i + 6], width: (b[i + 7] << 8) | b[i + 8] }
      }
      if (len < 2) return null
      i += 2 + len
    }
  }
  return null
}

/** True when a raster image of this size may be drawn. */
export function sizeAllowed(width: number, height: number, limits: ImportLimits = DEFAULT_LIMITS): boolean {
  return width > 0 && height > 0 && width <= limits.imageMaxSide && height <= limits.imageMaxSide && width * height <= limits.imageMaxPixels
}

/**
 * Throws ImportLimitError('image_size') when the header says the image is
 * too large. Images whose size cannot be read pass (the browser then
 * refuses or draws them; our limit is about the header claim).
 */
export function checkImageBytes(b: Uint8Array, limits: ImportLimits = DEFAULT_LIMITS): void {
  const s = rasterSize(b)
  if (s && !sizeAllowed(s.width, s.height, limits)) throw new ImportLimitError('image_size', LIMIT_MESSAGES.imageSize(s.width, s.height))
}

function b64ToBytes(b64: string, max: number): Uint8Array {
  const norm = b64.replace(/[^A-Za-z0-9+/_-]/g, '').replace(/-/g, '+').replace(/_/g, '/')
  // Whole groups of four only: a cut group is lost, which is fine for a header.
  const quads = norm.slice(0, Math.floor(Math.min(norm.length, Math.ceil((max * 4) / 3) + 4) / 4) * 4)
  if (typeof atob === 'function') {
    const bin = atob(quads)
    const out = new Uint8Array(bin.length)
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i)
    return out
  }
  return new Uint8Array(Buffer.from(quads, 'base64'))
}

/** The first `max` bytes of a data: URL (enough for any image header). */
export function dataUrlHead(src: string, max = 256 * 1024): Uint8Array | null {
  const comma = src.indexOf(',')
  if (!src.startsWith('data:') || comma < 0) return null
  const meta = src.slice(5, comma)
  const body = src.slice(comma + 1, comma + 1 + Math.ceil((max * 4) / 3) + 8)
  try {
    if (/;base64$/i.test(meta)) return b64ToBytes(body, max)
    return new TextEncoder().encode(decodeURIComponent(body)).subarray(0, max)
  } catch {
    return null
  }
}

/** True when a raster data URL has a header size within the limits (or none that can be read). */
export function dataUrlSizeAllowed(src: string, limits: ImportLimits = DEFAULT_LIMITS): boolean {
  const head = dataUrlHead(src)
  if (!head) return true
  const s = rasterSize(head)
  return !s || sizeAllowed(s.width, s.height, limits)
}

/**
 * Bytes of a picture from outside (file picker, paste, drop, zip entry)
 * made safe to store and show: raster images are checked against the size
 * limits, SVG is sanitised. Throws ImportLimitError otherwise.
 */
export function prepareImageBytes(bytes: Uint8Array, mime: string, limits: ImportLimits = DEFAULT_LIMITS): { bytes: Uint8Array; mime: string } {
  const kind = sniffImage(bytes)
  if (kind === 'svg' || /svg/i.test(mime)) {
    const clean = sanitizeSvgBytes(bytes, limits)
    if (!clean) throw new ImportLimitError('svg_invalid', LIMIT_MESSAGES.svgInvalid())
    return { bytes: clean, mime: 'image/svg+xml' }
  }
  checkImageBytes(bytes, limits)
  const real = kind === 'unknown' ? mime : kind === 'jpeg' ? 'image/jpeg' : `image/${kind}`
  return { bytes, mime: real || 'application/octet-stream' }
}

function dataUrlBytes(src: string): Uint8Array | null {
  const comma = src.indexOf(',')
  if (!src.startsWith('data:') || comma < 0) return null
  const body = src.slice(comma + 1)
  try {
    if (/;base64/i.test(src.slice(5, comma))) {
      const clean = body.replace(/[^A-Za-z0-9+/=]/g, '')
      if (typeof atob === 'function') {
        const bin = atob(clean)
        const out = new Uint8Array(bin.length)
        for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i)
        return out
      }
      return new Uint8Array(Buffer.from(clean, 'base64'))
    }
    return new TextEncoder().encode(decodeURIComponent(body))
  } catch {
    return null
  }
}

/**
 * A picture data URL from a file, made safe whatever its label says: the
 * bytes decide (an "image/png" that is really SVG is sanitised as SVG), a
 * raster image must pass the size limits, anything else is dropped (null).
 */
export function cleanPictureDataUrl(src: string, limits: ImportLimits = DEFAULT_LIMITS): string | null {
  if (!isRasterDataUrl(src) && !isSvgDataUrl(src)) return null
  const head = dataUrlHead(src, 4096)
  const kind = head ? sniffImage(head) : 'unknown'
  if (kind === 'svg' || (kind === 'unknown' && isSvgDataUrl(src))) {
    const bytes = dataUrlBytes(src)
    const clean = bytes ? sanitizeSvgBytes(bytes, limits) : null
    return clean ? svgToDataUrl(new TextDecoder().decode(clean)) : null
  }
  if (kind === 'unknown') return null
  return dataUrlSizeAllowed(src, limits) ? src : null
}
