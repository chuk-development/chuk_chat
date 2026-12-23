import { safeCssColor, safeCssFont, safeLinkUrl } from '../security/url'
import type { Align, Paragraph, Run } from '../model/schema'

/*
 * Small HTML reader for the text HTML that pptxtojson writes (p, span with
 * inline styles, ul/ol/li with data-pptx-level, a, b/strong, i/em, u, s,
 * br). No DOM needed, so import also runs in Node.
 */

const ENT: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0' }

export function decodeEntities(s: string): string {
  return s.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e: string) => {
    if (e[0] === '#') {
      const n = e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10)
      return Number.isFinite(n) ? String.fromCodePoint(n) : m
    }
    return ENT[e.toLowerCase()] ?? m
  })
}

function parseStyle(s: string): Record<string, string> {
  const out: Record<string, string> = {}
  for (const part of s.split(';')) {
    const i = part.indexOf(':')
    if (i < 0) continue
    out[part.slice(0, i).trim().toLowerCase()] = part.slice(i + 1).trim()
  }
  return out
}

function attr(attrs: string, name: string): string | undefined {
  const m = new RegExp(`${name}\\s*=\\s*("([^"]*)"|'([^']*)')`, 'i').exec(attrs)
  return m ? decodeEntities(m[2] ?? m[3] ?? '') : undefined
}

function toPt(v: string | undefined, scale: number): number | undefined {
  if (!v) return undefined
  const n = parseFloat(v)
  if (!Number.isFinite(n)) return undefined
  if (v.endsWith('px')) return Math.round(n * 0.75 * scale * 10) / 10
  return Math.round(n * scale * 10) / 10
}

function cleanFont(f: string | undefined): string | undefined {
  if (!f) return undefined
  const first = f.split(',')[0].trim().replace(/^["']|["']$/g, '')
  return safeCssFont(first) ?? undefined
}

interface Frame {
  tag: string
  style: Record<string, string>
  attrs: string
}

/** HTML from pptxtojson to paragraphs. `scale` converts pt sizes when the deck is resized. */
export function htmlToParagraphs(html: string, scale = 1): Paragraph[] {
  const out: Paragraph[] = []
  const stack: Frame[] = []
  let cur: Paragraph | null = null

  const listInfo = (): { list?: 'bullet' | 'ordered'; indent?: number } => {
    let li: Frame | undefined
    let list: Frame | undefined
    for (let i = stack.length - 1; i >= 0; i--) {
      if (!li && stack[i].tag === 'li') li = stack[i]
      if (!list && (stack[i].tag === 'ul' || stack[i].tag === 'ol')) list = stack[i]
    }
    if (!li || !list) return {}
    const type = list.style['list-style-type'] ?? ''
    if (type === 'none') return {}
    const level = Number(attr(li.attrs, 'data-pptx-level') ?? 0)
    const ordered = list.tag === 'ol' || /decimal|alpha|roman/.test(type)
    return { list: ordered ? 'ordered' : 'bullet', ...(level > 0 ? { indent: level } : {}) }
  }

  const open = (style?: Record<string, string>) => {
    if (cur) return cur
    cur = { runs: [], ...listInfo() }
    const ta = (style ?? {})['text-align']
    if (ta === 'center' || ta === 'right' || ta === 'justify') cur.align = ta as Align
    return cur
  }
  const close = () => {
    if (!cur) return
    // Merge neighbour runs with the same marks; drop pure nbsp placeholders.
    const text = cur.runs.map((r) => r.text).join('')
    if (!text.replace(/\u00a0/g, '').length) cur.runs = []
    cur.runs = cur.runs.map((r) => ({ ...r, text: r.text.replace(/\u00a0/g, ' ') }))
    out.push(cur)
    cur = null
  }

  const runStyle = (): Omit<Run, 'text'> => {
    const r: Omit<Run, 'text'> = {}
    for (const f of stack) {
      const st = f.style
      if (f.tag === 'b' || f.tag === 'strong' || /bold|[6-9]00/.test(st['font-weight'] ?? '')) r.bold = true
      if (f.tag === 'i' || f.tag === 'em' || st['font-style'] === 'italic') r.italic = true
      const deco = st['text-decoration'] ?? st['text-decoration-line'] ?? ''
      if (f.tag === 'u' || deco.includes('underline')) r.underline = true
      if (f.tag === 's' || f.tag === 'strike' || deco.includes('line-through')) r.strike = true
      const color = safeCssColor(st.color)
      if (color && /^#|^rgb/i.test(color)) r.color = color
      const size = toPt(st['font-size'], scale)
      if (size) r.size = size
      const font = cleanFont(st['font-family'])
      if (font) r.font = font
      if (f.tag === 'a') {
        // One URL check for every link (SEC-12).
        const href = safeLinkUrl(attr(f.attrs, 'href'))
        if (href) r.link = href
      }
    }
    return r
  }

  const re = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*?)(\/?)>|([^<]+)/g
  let m: RegExpExecArray | null
  while ((m = re.exec(html))) {
    if (m[5] !== undefined) {
      const text = decodeEntities(m[5])
      if (!text) continue
      if (!cur && !text.trim()) continue
      const p = open()
      const r = { text, ...runStyle() }
      const last = p.runs[p.runs.length - 1]
      if (last && JSON.stringify({ ...last, text: '' }) === JSON.stringify({ ...r, text: '' })) last.text += text
      else p.runs.push(r)
      continue
    }
    const closing = m[1] === '/'
    const tag = m[2].toLowerCase()
    const attrs = m[3] ?? ''
    const selfClosing = m[4] === '/' || tag === 'br' || tag === 'img'
    if (tag === 'br') {
      const p = cur as Paragraph | null
      const keep = p ? { align: p.align, list: p.list, indent: p.indent } : undefined
      close()
      cur = { runs: [] }
      if (keep?.align) cur.align = keep.align
      if (keep?.list) cur.list = keep.list
      if (keep?.indent) cur.indent = keep.indent
      continue
    }
    if (closing) {
      for (let i = stack.length - 1; i >= 0; i--) {
        if (stack[i].tag === tag) {
          stack.length = i
          break
        }
      }
      if (tag === 'p' || tag === 'li' || tag === 'div' || /^h[1-6]$/.test(tag)) close()
      continue
    }
    if (selfClosing) continue
    const style = parseStyle(attr(attrs, 'style') ?? '')
    if (tag === 'p' || tag === 'div' || /^h[1-6]$/.test(tag)) {
      close()
      stack.push({ tag, style, attrs })
      open(style)
      continue
    }
    if (tag === 'li' || tag === 'ul' || tag === 'ol') close()
    stack.push({ tag, style, attrs })
  }
  close()
  // Trailing empty paragraphs from markup noise.
  while (out.length > 1 && !out[out.length - 1].runs.length && !out[out.length - 1].list) out.pop()
  return out.length ? out : [{ runs: [] }]
}

/** Plain text of HTML (notes, table cells). Paragraphs become new lines. */
export function htmlToText(html: string): string {
  if (!/[<&]/.test(html)) return html
  return htmlToParagraphs(html)
    .map((p) => p.runs.map((r) => r.text).join(''))
    .join('\n')
    .trim()
}
