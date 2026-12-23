/*
 * One URL check for everything that comes from a document: links, image
 * sources, chips, slide links, sheet hyperlinks, print and export HTML.
 *
 * This file is kept identical in office/packages/{docs,sheets,slides}/src/security/
 * (test/security-parity checks it). Change all three copies together.
 */

/** Schemes a link may use. Everything else (javascript:, vbscript:, data:, file:, blob:, …) is dropped. */
export const LINK_SCHEMES = ['http', 'https', 'mailto', 'tel'] as const

/** Raster image types a data: URL may carry. SVG goes through sanitizeSvg first. */
export const RASTER_IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/jpg', 'image/gif', 'image/webp', 'image/bmp', 'image/avif', 'image/x-icon', 'image/vnd.microsoft.icon'] as const

/** Like a browser before it resolves a URL: tab and newline go anywhere, C0 controls and spaces at the ends. */
function probe(raw: string): string {
  // eslint-disable-next-line no-control-regex
  return raw.replace(/[\t\n\r]/g, '').replace(/^[\u0000-\u0020\u00a0\ufeff]+|[\u0000-\u0020\u00a0\ufeff]+$/g, '')
}

/** The scheme of a URL in lower case, or null for a URL without one. */
export function urlScheme(raw: string): string | null {
  const m = /^([a-zA-Z][a-zA-Z0-9+.-]*):/.exec(probe(raw))
  return m ? m[1].toLowerCase() : null
}

/** A blob store ref (`office-blob:…`, or a scheme-less store token). It loads only through the store. */
export function isStoreRef(src: string | null | undefined): boolean {
  if (!src || typeof src !== 'string') return false
  const s = probe(src)
  if (/^office-blob:/i.test(s)) return true
  return /^[A-Za-z0-9_][A-Za-z0-9_~=+-]*$/.test(s) && s.length <= 512
}

export interface LinkOptions {
  /** Allow `#target` (in-document anchors, sheet cell refs). Default true. */
  fragment?: boolean
}

/**
 * The link, cleaned, when it is safe to open: http, https, mailto, tel and
 * (by default) `#anchor`. Anything else returns null.
 */
export function safeLinkUrl(raw: unknown, opts: LinkOptions = {}): string | null {
  if (typeof raw !== 'string') return null
  const s = probe(raw)
  if (!s || s.length > 8192) return null
  if (s.startsWith('#')) return opts.fragment === false ? null : s
  const scheme = urlScheme(s)
  if (!scheme) return null
  if (!(LINK_SCHEMES as readonly string[]).includes(scheme)) return null
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f<>"\\]/.test(s)) return null
  if (scheme === 'http' || scheme === 'https') {
    const t = s.replace(/ /g, '%20')
    if (!/^https?:\/\/[^\s/?#]/i.test(t) || /\s/.test(t)) return null
    return t
  }
  return s
}

/** True for a data: URL of an allowed raster type. */
export function isRasterDataUrl(src: string): boolean {
  const m = /^data:([a-z0-9.+/-]+)(;[^,]*)?,/i.exec(probe(src))
  return !!m && (RASTER_IMAGE_TYPES as readonly string[]).includes(m[1].toLowerCase())
}

/** True for a data: URL that claims to be SVG. */
export function isSvgDataUrl(src: string): boolean {
  return /^data:image\/svg\+xml[;,]/i.test(probe(src))
}

export interface ImageSrcOptions {
  /** Allow http(s) sources (default true). */
  remote?: boolean
  /** Allow blob: object URLs (default true; they can only point into this origin). */
  objectUrl?: boolean
  /** SVG data URLs: sanitise and return the clean one. Without it SVG data URLs are dropped. */
  svg?: (dataUrl: string) => string | null
}

/**
 * The image source, when it may be shown: a blob store ref, http(s), a
 * blob: URL, a raster data URL, or (with `opts.svg`) a sanitised SVG data
 * URL. Anything else returns null.
 */
export function safeImageSrc(raw: unknown, opts: ImageSrcOptions = {}): string | null {
  if (typeof raw !== 'string') return null
  const s = probe(raw)
  if (!s) return null
  if (isStoreRef(s)) return s
  const scheme = urlScheme(s)
  if (scheme === 'http' || scheme === 'https') return opts.remote === false || !/^https?:\/\/[^\s/\\?#]/i.test(s) ? null : s
  if (scheme === 'blob') return opts.objectUrl === false ? null : s
  if (scheme === 'data') {
    if (isRasterDataUrl(s)) return s
    if (isSvgDataUrl(s) && opts.svg) return opts.svg(s)
    return null
  }
  return null
}

const ESC: Record<string, string> = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }

/** Escapes text for HTML element content and for quoted attribute values. */
export function escapeHtml(s: unknown): string {
  return String(s ?? '').replace(/[&<>"']/g, (c) => ESC[c])
}

/** Same as escapeHtml; the name says where it goes. */
export const escapeAttr = escapeHtml

const NAMED_COLORS = new Set(
  'transparent black white red green blue yellow orange purple gray grey silver maroon olive lime aqua teal navy fuchsia pink brown cyan magenta gold indigo violet'.split(' '),
)

/** A CSS colour that cannot carry anything else: #rgb[a], #rrggbb[aa], rgb()/rgba()/hsl()/hsla() with numbers, or a common name. */
export function safeCssColor(raw: unknown): string | null {
  if (typeof raw !== 'string') return null
  const s = raw.trim().toLowerCase()
  if (/^#([0-9a-f]{3}|[0-9a-f]{4}|[0-9a-f]{6}|[0-9a-f]{8})$/.test(s)) return s
  if (/^(rgb|rgba|hsl|hsla)\(\s*[-+0-9.%\s,/deg]+\)$/.test(s) && s.length <= 64) return s
  if (NAMED_COLORS.has(s)) return s
  return null
}

/** A font family name with letters, digits, spaces, dots, dashes and underscores only. */
export function safeCssFont(raw: unknown): string | null {
  if (typeof raw !== 'string') return null
  const s = raw.replace(/[^\p{L}\p{N} ._-]/gu, '').trim().slice(0, 100)
  return s || null
}

/**
 * A style declaration list that cannot load or run anything: no url() other
 * than url(#id), no expression(), no @import, no escapes, no scripts.
 */
export function isSafeCss(css: string): boolean {
  if (/[\\<]|expression\s*\(|@import|javascript:|vbscript:|behavior\s*:|-moz-binding|image-set\s*\(|-webkit-image-set|src\s*\(/i.test(css)) return false
  for (const m of css.matchAll(/url\s*\(\s*(['"]?)([^'")]*)\1\s*\)/gi)) if (!m[2].startsWith('#')) return false
  // An url( that the regex above could not read is not safe either.
  const urls = css.match(/url\s*\(/gi)?.length ?? 0
  const good = [...css.matchAll(/url\s*\(\s*(['"]?)#[^'")]*\1\s*\)/gi)].length
  return urls === good
}
