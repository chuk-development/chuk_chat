/*
 * SVG sanitiser without a DOM (runs in Node, workers and the page). The
 * input is tokenised and a new document is written from an allow list:
 * only known SVG elements and plain attributes survive, every value is
 * escaped again. Dropped: script, foreignObject, animation (set/animate
 * can rewrite href), event handlers, external references (href other than
 * #id or a raster data URL, url() other than url(#id)), DTDs and entities.
 *
 * This file is kept identical in office/packages/{docs,sheets,slides}/src/security/
 * (test/security-parity checks it). Change all three copies together.
 */
import { DEFAULT_LIMITS, type ImportLimits } from './limits'
import { isRasterDataUrl, isSafeCss, safeLinkUrl } from './url'

const ELEMENTS = new Set([
  'svg', 'g', 'defs', 'symbol', 'use', 'path', 'rect', 'circle', 'ellipse', 'line', 'polyline', 'polygon',
  'text', 'tspan', 'textPath', 'title', 'desc', 'linearGradient', 'radialGradient', 'stop', 'clipPath', 'mask',
  'pattern', 'image', 'marker', 'filter', 'switch', 'a', 'style',
  'feBlend', 'feColorMatrix', 'feComponentTransfer', 'feComposite', 'feConvolveMatrix', 'feDiffuseLighting',
  'feDisplacementMap', 'feDistantLight', 'feDropShadow', 'feFlood', 'feFuncA', 'feFuncB', 'feFuncG', 'feFuncR',
  'feGaussianBlur', 'feMerge', 'feMergeNode', 'feMorphology', 'feOffset', 'fePointLight', 'feSpecularLighting',
  'feSpotLight', 'feTile', 'feTurbulence', 'feImage',
])

/** Elements whose text content is kept. */
const TEXT_ELEMENTS = new Set(['text', 'tspan', 'textPath', 'title', 'desc', 'style', 'a'])

/** Elements whose href may hold a raster data URL; all others take #id only. */
const IMAGE_HREF = new Set(['image', 'feImage'])

const XML_ENT: Record<string, string> = { lt: '<', gt: '>', amp: '&', quot: '"', apos: "'" }

function decodeXml(s: string): string {
  return s.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, (_m, e: string) => {
    if (e[0] === '#') {
      const n = e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10)
      return Number.isFinite(n) && n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : ''
    }
    return XML_ENT[e] ?? ''
  })
}

function enc(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

/** Attribute names that are never kept. */
const DROP_ATTR = /^(on|xml:base$|formaction$|attributename$|from$|to$|values$|by$|begin$|end$)/i

function cleanAttr(el: string, name: string, value: string): string | null {
  if (!/^[a-zA-Z_][a-zA-Z0-9_.:-]*$/.test(name) || DROP_ATTR.test(name)) return null
  const colon = name.indexOf(':')
  if (colon >= 0) {
    const pre = name.slice(0, colon)
    if (pre === 'xlink') {
      if (name !== 'xlink:href' && name !== 'xlink:title') return null
    } else if (pre === 'xml') {
      if (name !== 'xml:space' && name !== 'xml:lang') return null
    } else if (pre !== 'xmlns') return null
  }
  if (name === 'xmlns' || name.startsWith('xmlns:')) {
    return value === 'http://www.w3.org/2000/svg' || value === 'http://www.w3.org/1999/xlink' ? value : null
  }
  if (name === 'href' || name === 'xlink:href') {
    const v = value.trim()
    if (v.startsWith('#') && /^#[A-Za-z0-9_.:-]*$/.test(v)) return v
    if (IMAGE_HREF.has(el) && isRasterDataUrl(v)) return v
    if (el === 'a') return safeLinkUrl(v, { fragment: false })
    return null
  }
  if (/url\s*\(|expression|javascript:|vbscript:|data:|@import|\\/i.test(value)) {
    if (!isSafeCss(value) || /javascript:|vbscript:|data:/i.test(value)) return null
  }
  if (name === 'style' && !isSafeCss(value)) return null
  return value
}

/**
 * The SVG, rewritten from the allow list, or null when the input is not
 * an SVG we can read (DTD, no svg root, too large, too deep).
 */
export function sanitizeSvg(input: string, limits: ImportLimits = DEFAULT_LIMITS): string | null {
  if (typeof input !== 'string' || input.length > limits.svgMaxBytes) return null
  if (/<!DOCTYPE|<!ENTITY|<!ATTLIST|<!ELEMENT/i.test(input)) return null
  let out = ''
  const stack: { name: string; keep: boolean }[] = []
  let skip = 0
  let count = 0
  let root = false
  let i = 0
  const n = input.length
  const textOk = () => !skip && stack.length > 0 && TEXT_ELEMENTS.has(stack[stack.length - 1].name)
  while (i < n) {
    const lt = input.indexOf('<', i)
    const textEnd = lt < 0 ? n : lt
    if (textEnd > i) {
      if (textOk()) {
        const raw = decodeXml(input.slice(i, textEnd))
        const top = stack[stack.length - 1].name
        if (top !== 'style' || isSafeCss(raw)) out += enc(raw)
      }
      i = textEnd
      if (lt < 0) break
    }
    if (input.startsWith('<!--', i)) {
      const e = input.indexOf('-->', i + 4)
      i = e < 0 ? n : e + 3
      continue
    }
    if (input.startsWith('<![CDATA[', i)) {
      const e = input.indexOf(']]>', i + 9)
      const raw = input.slice(i + 9, e < 0 ? n : e)
      if (textOk()) {
        const top = stack[stack.length - 1].name
        if (top !== 'style' || isSafeCss(raw)) out += enc(raw)
      }
      i = e < 0 ? n : e + 3
      continue
    }
    if (input.startsWith('<?', i)) {
      const e = input.indexOf('?>', i + 2)
      i = e < 0 ? n : e + 2
      continue
    }
    if (input.startsWith('<!', i)) return null
    if (input[i + 1] === '/') {
      const e = input.indexOf('>', i)
      const name = input.slice(i + 2, e < 0 ? n : e).trim()
      i = e < 0 ? n : e + 1
      // Close up to the matching open element (bad nesting is closed for it).
      let k = stack.length - 1
      while (k >= 0 && stack[k].name !== name) k--
      if (k < 0) continue
      while (stack.length > k) {
        const top = stack.pop()!
        if (top.keep) out += `</${top.name}>`
        else skip--
      }
      continue
    }
    // Start tag: read up to the '>' that is outside quotes.
    let j = i + 1
    let q = ''
    while (j < n) {
      const c = input[j]
      if (q) {
        if (c === q) q = ''
      } else if (c === '"' || c === "'") q = c
      else if (c === '>') break
      j++
    }
    if (j >= n) break
    const body = input.slice(i + 1, j)
    i = j + 1
    const self = body.endsWith('/')
    const m = /^([A-Za-z_][A-Za-z0-9_.:-]*)/.exec(body)
    if (!m) continue
    const name = m[1]
    if (++count > 100_000 || stack.length >= limits.xmlMaxDepth) return null
    const keep = !skip && ELEMENTS.has(name) && (root || name === 'svg')
    if (keep && name === 'svg') root = true
    // Anything else (before the root, unknown, editor metadata) is dropped with its content.
    if (keep) {
      let attrs = ''
      const re = /([^\s=/]+)\s*(?:=\s*("([^"]*)"|'([^']*)'|([^\s"'>/]+)))?/g
      const rest = body.slice(name.length, self ? -1 : undefined)
      let a: RegExpExecArray | null
      const seen = new Set<string>()
      while ((a = re.exec(rest))) {
        const an = a[1]
        if (seen.has(an)) continue
        seen.add(an)
        const av = decodeXml(a[3] ?? a[4] ?? a[5] ?? '')
        const v = cleanAttr(name, an, av)
        if (v !== null) attrs += ` ${an}="${enc(v)}"`
      }
      if (name === 'svg' && stack.length === 0 && !/\sxmlns="/.test(attrs)) attrs = ' xmlns="http://www.w3.org/2000/svg"' + attrs
      if (self) out += `<${name}${attrs}/>`
      else {
        out += `<${name}${attrs}>`
        stack.push({ name, keep: true })
      }
    } else if (!self) {
      skip++
      stack.push({ name, keep: false })
    }
  }
  while (stack.length) {
    const top = stack.pop()!
    if (top.keep) out += `</${top.name}>`
  }
  return root ? out : null
}

function bytesToB64(b: Uint8Array): string {
  let bin = ''
  for (let i = 0; i < b.length; i += 0x8000) bin += String.fromCharCode(...b.subarray(i, i + 0x8000))
  return typeof btoa === 'function' ? btoa(bin) : Buffer.from(b).toString('base64')
}

function b64ToText(b64: string): string {
  const clean = b64.replace(/[^A-Za-z0-9+/=]/g, '')
  if (typeof atob === 'function') {
    const bin = atob(clean)
    const out = new Uint8Array(bin.length)
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i)
    return new TextDecoder().decode(out)
  }
  return Buffer.from(clean, 'base64').toString('utf8')
}

/** Text of an SVG data URL, or null. */
export function svgDataUrlText(src: string): string | null {
  const m = /^data:image\/svg\+xml([^,]*),([\s\S]*)$/i.exec(src.trim())
  if (!m) return null
  try {
    return /;base64/i.test(m[1]) ? b64ToText(m[2]) : decodeURIComponent(m[2])
  } catch {
    return null
  }
}

/** A clean SVG as a base64 data URL. */
export function svgToDataUrl(svg: string): string {
  return `data:image/svg+xml;base64,${bytesToB64(new TextEncoder().encode(svg))}`
}

/** An SVG data URL with its content sanitised, or null. */
export function sanitizeSvgDataUrl(src: string, limits: ImportLimits = DEFAULT_LIMITS): string | null {
  const text = svgDataUrlText(src)
  if (text === null) return null
  const clean = sanitizeSvg(text, limits)
  return clean === null ? null : svgToDataUrl(clean)
}

/** SVG bytes (a file, a zip entry) sanitised, or null. */
export function sanitizeSvgBytes(bytes: Uint8Array, limits: ImportLimits = DEFAULT_LIMITS): Uint8Array | null {
  if (bytes.length > limits.svgMaxBytes) return null
  const clean = sanitizeSvg(new TextDecoder().decode(bytes), limits)
  return clean === null ? null : new TextEncoder().encode(clean)
}
