/*
 * HTML from outside (Markdown import, AI inserts, HTML import and paste,
 * mammoth's docx HTML) is parsed into an inert document (DOMParser: no
 * script runs, no image loads, no handler fires) and cleaned there before
 * ProseMirror reads it. Nothing of it ever goes through innerHTML of the
 * live page.
 *
 * Docs only (Sheets and Slides read their HTML without a DOM).
 */
import { DEFAULT_LIMITS, ImportLimitError, LIMIT_MESSAGES, type ImportLimits } from './limits'
import { cleanPictureDataUrl, dataUrlHead, dataUrlSizeAllowed, sniffImage } from './image'
import { sanitizeSvgDataUrl } from './svg'
import { isSafeCss, safeImageSrc, safeLinkUrl } from './url'

/** Elements removed with all their content. */
const DROP = new Set([
  'script', 'style', 'iframe', 'frame', 'frameset', 'object', 'embed', 'applet', 'link', 'meta', 'base', 'noscript',
  'template', 'form', 'button', 'textarea', 'select', 'option', 'optgroup', 'datalist', 'svg', 'math', 'video', 'audio',
  'source', 'track', 'canvas', 'portal', 'dialog', 'title', 'head', 'slot', 'noembed', 'noframes', 'xmp', 'plaintext',
  'marquee', 'param', 'picture', 'map', 'area', 'fencedframe', 'search',
])

/** Attributes that hold a link. */
const LINK_ATTRS = new Set(['href', 'xlink:href', 'cite', 'longdesc', 'action', 'formaction', 'ping', 'background', 'codebase', 'manifest', 'usemap'])
/** Attributes that hold an image. */
const IMAGE_ATTRS = new Set(['src', 'data-src', 'poster', 'lowsrc', 'dynsrc'])
/** Attributes always removed. */
const DROP_ATTRS = new Set(['srcset', 'imagesrcset', 'srcdoc', 'is', 'autofocus', 'contenteditable', 'formtarget', 'target', 'nonce'])

export interface SanitizeReport {
  removedElements: number
  removedAttributes: number
  flattened: number
  droppedImages: number
}

export interface SanitizeOptions {
  limits?: ImportLimits
  /** Keep `<input type=checkbox>` (marked's task lists). Default true. */
  checkboxes?: boolean
  report?: SanitizeReport
}

/** The body of an inert document for `html`, not cleaned yet (call sanitizeElement on it). */
export function inertBody(html: string, limits: ImportLimits = DEFAULT_LIMITS): HTMLElement {
  if (html.length > limits.maxTextBytes) throw new ImportLimitError('text_size', LIMIT_MESSAGES.textSize(html.length, limits.maxTextBytes))
  return inertDocument(html).body
}

function inertDocument(html: string): Document {
  if (typeof DOMParser !== 'undefined') return new DOMParser().parseFromString(html, 'text/html')
  const d = document.implementation.createHTMLDocument('')
  // createHTMLDocument is inert too (no browsing context): nothing loads or runs.
  d.body.innerHTML = html
  return d
}

const svgCache = new Map<string, string | null>()

/**
 * An image source that may be shown and stored: blob ref, http(s), blob:,
 * raster data URL within the size limits, or a sanitised SVG data URL.
 * Null for anything else (javascript:, data:text/html, decode bombs, …).
 */
export function cleanImageSrc(v: unknown, limits: ImportLimits = DEFAULT_LIMITS): string | null {
  const s = safeImageSrc(v, {
    svg: (u) => {
      if (svgCache.has(u)) return svgCache.get(u)!
      const clean = sanitizeSvgDataUrl(u, limits)
      if (svgCache.size > 64) svgCache.clear()
      svgCache.set(u, clean)
      return clean
    },
  })
  if (!s) return null
  if (s.startsWith('data:') && !s.startsWith('data:image/svg')) {
    // A raster label on SVG bytes: sanitised as SVG.
    const head = dataUrlHead(s, 1024)
    if (head && sniffImage(head) === 'svg') return cleanPictureDataUrl(s, limits)
    if (!dataUrlSizeAllowed(s, limits)) return null
  }
  return s
}

/** Cleans one element in place (attributes only). */
function cleanAttributes(el: Element, limits: ImportLimits, rep: SanitizeReport, checkboxes: boolean): void {
  for (const a of [...el.attributes]) {
    const name = a.name.toLowerCase()
    let drop = false
    if (name.startsWith('on') || DROP_ATTRS.has(name)) drop = true
    else if (LINK_ATTRS.has(name)) {
      const v = safeLinkUrl(a.value)
      if (v === null) drop = true
      else if (v !== a.value) el.setAttribute(a.name, v)
    } else if (IMAGE_ATTRS.has(name)) {
      const v = cleanImageSrc(a.value, limits)
      if (v === null) drop = true
      else if (v !== a.value) el.setAttribute(a.name, v)
    } else if (name === 'style') {
      if (!isSafeCss(a.value)) drop = true
    } else if (/^(javascript|vbscript|data):/i.test(a.value.replace(/[\s\u0000-\u001f]/g, '')) && name !== 'data-text' && name !== 'data-latex') drop = true
    if (drop) {
      el.removeAttribute(a.name)
      rep.removedAttributes++
    }
  }
  if (el.localName === 'input' && !(checkboxes && (el.getAttribute('type') ?? '').toLowerCase() === 'checkbox')) el.remove()
}

/**
 * Parses `html` in an inert document and cleans it: dangerous elements
 * removed, event handlers and unsafe URLs stripped, too deep content
 * flattened to text. Returns the body (of the inert document).
 */
export function sanitizeHtml(html: string, opts: SanitizeOptions = {}): HTMLElement {
  const limits = opts.limits ?? DEFAULT_LIMITS
  const rep = opts.report ?? { removedElements: 0, removedAttributes: 0, flattened: 0, droppedImages: 0 }
  const bytes = html.length
  if (bytes > limits.maxTextBytes) throw new ImportLimitError('text_size', LIMIT_MESSAGES.textSize(bytes, limits.maxTextBytes))
  const doc = inertDocument(html)
  const body = doc.body
  cleanTree(body, limits, rep, opts.checkboxes !== false)
  return body
}

/** Cleans an element that already lives in an inert document (mammoth output). */
export function sanitizeElement(root: HTMLElement, opts: SanitizeOptions = {}): HTMLElement {
  const limits = opts.limits ?? DEFAULT_LIMITS
  const rep = opts.report ?? { removedElements: 0, removedAttributes: 0, flattened: 0, droppedImages: 0 }
  cleanTree(root, limits, rep, opts.checkboxes !== false)
  return root
}

/** Text of a subtree without recursion (textContent recurses in some DOMs and overflows on deep input). */
function flatText(root: Node): string {
  let out = ''
  const stack: Node[] = [root]
  while (stack.length) {
    const n = stack.pop()!
    if (n.nodeType === 3) out += n.nodeValue ?? ''
    else if (n.nodeType === 1) {
      const tag = (n as Element).localName
      if (DROP.has(tag)) continue
      for (let c = n.lastChild; c; c = c.previousSibling) stack.push(c)
    }
  }
  return out
}

function cleanTree(root: Element, limits: ImportLimits, rep: SanitizeReport, checkboxes: boolean): void {
  let count = 0
  // Iterative walk: no recursion, so deep input cannot overflow the stack.
  const stack: { el: Element; depth: number }[] = [{ el: root, depth: 0 }]
  while (stack.length) {
    const { el, depth } = stack.pop()!
    const children = [...el.children]
    for (const child of children) {
      if (++count > limits.htmlMaxNodes) throw new ImportLimitError('html_nodes', LIMIT_MESSAGES.htmlNodes(count, limits.htmlMaxNodes))
      const tag = child.localName.toLowerCase()
      if (DROP.has(tag) || child.namespaceURI !== el.namespaceURI) {
        child.remove()
        rep.removedElements++
        continue
      }
      if (depth + 1 > limits.htmlMaxDepth) {
        // Too deep: keep the words, lose the structure.
        child.replaceWith(child.ownerDocument.createTextNode(flatText(child)))
        rep.flattened++
        continue
      }
      cleanAttributes(child, limits, rep, checkboxes)
      if (tag === 'img' && !child.getAttribute('src') && !child.getAttribute('data-src')) {
        child.remove()
        rep.droppedImages++
        continue
      }
      if (child.isConnected || child.parentNode) stack.push({ el: child, depth: depth + 1 })
    }
  }
}

/** The cleaned HTML as a string (for ProseMirror's paste hook). */
export function sanitizeHtmlString(html: string, opts: SanitizeOptions = {}): string {
  return sanitizeHtml(html, opts).innerHTML
}
