/*
 * Hostile files and content (SEC-09, SEC-12, SEC-16, SVG, decode bombs).
 * Small fixtures: test/fixtures/malicious/ (make.mjs builds them); big ones
 * are built here at run time.
 */
import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import JSZip from 'jszip'
import type { Node as PMNode } from '@tiptap/pm/model'
import { importDoc } from '../src/convert'
import { docToHtml } from '../src/convert/html'
import { docToDocx } from '../src/convert/docx-export'
import { docToTypst } from '../src/convert/typst'
import { markdownToFragment } from '../src/convert/markdown'
import { sanitizeHtml, sanitizeHtmlString, cleanImageSrc } from '../src/security/sanitizeHtml'
import { ImportLimitError, DEFAULT_LIMITS, isSafeCss, safeCssColor, safeImageSrc, safeLinkUrl, sanitizeSvg, sanitizeSvgDataUrl, svgDataUrlText, checkOfficeZip, readZipDirectory, prepareImageBytes, rasterSize, checkXmlText } from '../src/security'
import { schema } from './helpers'

const here = dirname(fileURLToPath(import.meta.url))
const MAL = join(here, 'fixtures', 'malicious')
const file = (n: string) => new Uint8Array(readFileSync(join(MAL, n)))
const text = (n: string) => readFileSync(join(MAL, n), 'utf8')

/** Every href and src in a ProseMirror document. */
function urls(doc: PMNode): string[] {
  const out: string[] = []
  doc.descendants((n) => {
    if (n.attrs?.src) out.push(String(n.attrs.src))
    if (n.attrs?.url) out.push(String(n.attrs.url))
    for (const m of n.marks) if (m.attrs.href) out.push(String(m.attrs.href))
  })
  return out
}

const BAD = /^\s*(javascript|vbscript|file|data:text)/i

async function limitError(p: Promise<unknown>): Promise<ImportLimitError> {
  try {
    await p
  } catch (e) {
    expect(e).toBeInstanceOf(ImportLimitError)
    expect((e as Error).message).toMatch(/^[A-ZÄÖÜ][^\n]{10,}\.$/)
    return e as ImportLimitError
  }
  throw new Error('expected an ImportLimitError')
}

describe('one URL check (SEC-12)', () => {
  it('allows http, https, mailto, tel, #anchor and nothing else', () => {
    expect(safeLinkUrl('https://chuk.chat/a?b=c#d')).toBe('https://chuk.chat/a?b=c#d')
    expect(safeLinkUrl('http://x.de')).toBe('http://x.de')
    expect(safeLinkUrl('mailto:a@b.de')).toBe('mailto:a@b.de')
    expect(safeLinkUrl('tel:+49 30 1234')).toBe('tel:+49 30 1234')
    expect(safeLinkUrl('#h1')).toBe('#h1')
    expect(safeLinkUrl('#h1', { fragment: false })).toBeNull()
    for (const bad of [
      'javascript:alert(1)', 'JaVaScRiPt:alert(1)', ' javascript:alert(1)', 'java\tscript:alert(1)', 'java\nscript:x', '\u0000javascript:x',
      'vbscript:msgbox(1)', 'data:text/html,<script>1</script>', 'data:image/png;base64,AA', 'file:///etc/passwd', 'blob:https://x/1',
      'ftp://x', '//evil.example', '/relative', 'relative.html', 'https:evil', 'https://', 'http://x"onmouseover="1', 'https://x/<script>', '',
    ]) expect(safeLinkUrl(bad), bad).toBeNull()
    expect(safeLinkUrl(42)).toBeNull()
  })

  it('image sources: refs, http(s), blob:, raster data; SVG only sanitised', () => {
    expect(safeImageSrc('office-blob:1:abc')).toBe('office-blob:1:abc')
    expect(safeImageSrc('blob0')).toBe('blob0')
    expect(safeImageSrc('https://x/y.png')).toBe('https://x/y.png')
    expect(safeImageSrc('data:image/png;base64,iVBOR')).toBe('data:image/png;base64,iVBOR')
    expect(safeImageSrc('data:image/svg+xml;base64,PHN2Zz4=')).toBeNull()
    expect(safeImageSrc('data:text/html;base64,PHNjcmlwdD4=')).toBeNull()
    expect(safeImageSrc('javascript:alert(1)')).toBeNull()
    expect(safeImageSrc('file:///x.png')).toBeNull()
    const svg = cleanImageSrc('data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" onload="x()"><script>x()</script><rect width="1" height="1"/></svg>'))
    expect(svg).toMatch(/^data:image\/svg\+xml;base64,/)
    expect(svgDataUrlText(svg!)).not.toMatch(/onload|script/)
  })

  it('css values: colours and style lists that cannot load anything', () => {
    expect(safeCssColor('#AbC')).toBe('#abc')
    expect(safeCssColor('rgb(1, 2, 3)')).toBe('rgb(1, 2, 3)')
    expect(safeCssColor('red;background:url(x)')).toBeNull()
    expect(safeCssColor('red" onmouseover="1')).toBeNull()
    expect(isSafeCss('color:red;font-size:12pt')).toBe(true)
    expect(isSafeCss('fill:url(#g)')).toBe(true)
    expect(isSafeCss('background:url(https://evil/x)')).toBe(false)
    expect(isSafeCss('background:u\\72l(x)')).toBe(false)
    expect(isSafeCss('width:expression(alert(1))')).toBe(false)
  })
})

describe('inert HTML (SEC-09)', () => {
  it('strips scripts, handlers, frames and unsafe URLs, keeps the text and good links', () => {
    const body = sanitizeHtml(text('xss.html'))
    const html = body.innerHTML
    expect(html).not.toMatch(/<script|<iframe|<object|<embed|<svg|<math|<form|<noscript|srcdoc/i)
    expect(html).not.toMatch(/\son[a-z]+=/i)
    expect(html).not.toMatch(/javascript:|vbscript:|file:|data:text/i)
    expect(html).not.toContain('evil.example')
    expect(html).toContain('https://chuk.chat/ok')
    expect(html).toContain('mailto:a@b.de')
    expect(html).toContain('nach dem Bild')
    expect((globalThis as { __pwned?: unknown }).__pwned).toBeUndefined()
  })

  it('the parse happens in another document, not the live one', () => {
    const body = sanitizeHtml('<p>x</p>')
    expect(body.ownerDocument).not.toBe(document)
  })

  it('paste hook output is clean', () => {
    const out = sanitizeHtmlString('<p onclick="x()"><a href="javascript:x()">a</a><img src="data:text/html,1"></p>')
    expect(out).toBe('<p><a>a</a></p>')
  })

  it('deep nesting is flattened to text, too many nodes is an error', () => {
    const deep = '<div>'.repeat(3000) + 'Kern' + '</div>'.repeat(3000)
    const body = sanitizeHtml(deep)
    expect(body.textContent).toContain('Kern')
    let d = 0
    let el: Element | null = body
    while (el && el.firstElementChild) {
      el = el.firstElementChild
      d++
    }
    expect(d).toBeLessThanOrEqual(DEFAULT_LIMITS.htmlMaxDepth)
    expect(() => sanitizeHtml('<b>x</b>'.repeat(200), { limits: { ...DEFAULT_LIMITS, htmlMaxNodes: 100 } })).toThrow(ImportLimitError)
  })
})

describe('Markdown, HTML and AI inserts', () => {
  it('md import: no handler, no script URL in the document', async () => {
    const r = await importDoc(file('xss.md'), 'md', schema)
    expect(urls(r.doc).filter((u) => BAD.test(u))).toEqual([])
    expect(urls(r.doc)).toContain('https://chuk.chat')
    expect(JSON.stringify(r.doc.toJSON())).not.toMatch(/onerror|onload|__pwned=|javascript:/)
    expect(r.doc.textContent).toContain('nach dem Bild')
  })

  it('html import: same', async () => {
    const r = await importDoc(file('xss.html'), 'html', schema)
    expect(urls(r.doc).filter((u) => BAD.test(u))).toEqual([])
    expect(JSON.stringify(r.doc.toJSON())).not.toMatch(/onerror|javascript:/)
  })

  it('AI insert (model output with prompt injection)', () => {
    const frag = markdownToFragment('Hallo <img src=x onerror="window.__pwned=1"> [a](javascript:alert(1)) ![b](data:text/html,x)', schema)
    const json = JSON.stringify(frag.toJSON())
    expect(json).not.toMatch(/onerror|javascript:|data:text/)
    expect((globalThis as { __pwned?: unknown }).__pwned).toBeUndefined()
  })

  it('deeply nested lists and quotes finish (or fail cleanly) within the budget', async () => {
    const t0 = Date.now()
    // Sizes stay moderate: the CI box shares RAM; the code paths are the same as for 100k levels.
    const md = Array.from({ length: 400 }, (_, i) => '  '.repeat(i) + '- x').join('\n')
    const quotes = '>'.repeat(20000) + ' tief'
    const html = '<ul><li>'.repeat(2000) + 'x'
    for (const [src, f] of [[md, 'md'], [quotes, 'md'], [html, 'html']] as const) {
      try {
        const r = await importDoc(new TextEncoder().encode(src), f, schema)
        expect(r.doc.content.size).toBeGreaterThan(0)
      } catch (e) {
        expect(e).toBeInstanceOf(Error)
      }
    }
    expect(Date.now() - t0).toBeLessThan(DEFAULT_LIMITS.timeBudgetMs)
  })

  it('text formats above the size limit are refused', async () => {
    await limitError(importDoc(new TextEncoder().encode('x'.repeat(2000)), 'md', schema, { limits: { maxTextBytes: 1000 } }))
  })
})

describe('docx import of hostile files (SEC-16)', () => {
  it('DTD / billion laughs / XXE: refused at once', async () => {
    const t0 = Date.now()
    const e = await limitError(importDoc(file('billion-laughs.docx'), 'docx', schema))
    expect(e.code).toBe('xml_dtd')
    expect(Date.now() - t0).toBeLessThan(20_000)
  })

  it('XML nested deeper than the limit: refused', async () => {
    const e = await limitError(importDoc(file('deep-nesting.docx'), 'docx', schema))
    expect(e.code).toBe('xml_depth')
  })

  it('javascript:, vbscript:, data: and file: links are dropped, https stays', async () => {
    const r = await importDoc(file('javascript-link.docx'), 'docx', schema)
    const u = urls(r.doc)
    expect(u.filter((x) => BAD.test(x))).toEqual([])
    expect(u).toContain('https://chuk.chat/gut')
    expect(r.doc.textContent).toContain('link0')
  })

  it('a picture whose header claims 30000 x 30000 is not taken', async () => {
    const r = await importDoc(file('huge-image.docx'), 'docx', schema)
    expect(urls(r.doc).filter((x) => x.startsWith('data:image/png'))).toEqual([])
    expect(r.warnings.join(' ')).toMatch(/Bild/)
  })

  it('an SVG with script as picture is sanitised or dropped', async () => {
    const r = await importDoc(file('svg-image.docx'), 'docx', schema)
    for (const u of urls(r.doc)) {
      expect(u).not.toMatch(BAD)
      if (u.startsWith('data:image/svg')) expect(svgDataUrlText(u)).not.toMatch(/script|onload|foreignObject|javascript|evil\.example/i)
    }
  })

  it('malformed zip and wrong format: German error, no crash', async () => {
    expect((await limitError(importDoc(file('malformed.docx'), 'docx', schema))).code).toBe('zip_invalid')
    expect((await limitError(importDoc(file('not-a-zip.docx'), 'docx', schema))).code).toBe('format')
    expect((await limitError(importDoc(file('xss.html'), 'odt', schema))).code).toBe('format')
  })

  it('zip bomb: total size, entry size and ratio limits (built at run time)', async () => {
    const z = new JSZip()
    z.file('word/document.xml', '<w:document/>')
    z.file('word/media/zeros.bin', new Uint8Array(3 * 1024 * 1024))
    const bomb = await z.generateAsync({ type: 'uint8array', compression: 'DEFLATE', compressionOptions: { level: 9 } })
    expect(bomb.length).toBeLessThan(20_000)
    expect((await limitError(checkOfficeZip(bomb, JSZip, { ...DEFAULT_LIMITS, zipMaxTotalBytes: 2 * 1024 * 1024 }))).code).toBe('zip_total')
    expect((await limitError(checkOfficeZip(bomb, JSZip, { ...DEFAULT_LIMITS, zipMaxEntryBytes: 1024 * 1024 }))).code).toBe('zip_entry')
    expect((await limitError(checkOfficeZip(bomb, JSZip))).code).toBe('zip_ratio')
  })

  it('a zip that claims small sizes but inflates large is stopped at the claim', async () => {
    const z = new JSZip()
    z.file('word/document.xml', '<w:document>' + 'A'.repeat(4 * 1024 * 1024) + '</w:document>')
    const b = await z.generateAsync({ type: 'uint8array', compression: 'DEFLATE' })
    // Patch the uncompressed size in the local header and the central directory to 1000.
    const dv = new DataView(b.buffer, b.byteOffset, b.byteLength)
    for (let i = 0; i < b.length - 4; i++) {
      const sig = dv.getUint32(i, true)
      if (sig === 0x04034b50) dv.setUint32(i + 22, 1000, true)
      if (sig === 0x02014b50) dv.setUint32(i + 24, 1000, true)
    }
    const t0 = Date.now()
    const e = await limitError(checkOfficeZip(b, JSZip))
    expect(['zip_mismatch', 'zip_invalid', 'zip_ratio']).toContain(e.code)
    expect(Date.now() - t0).toBeLessThan(10_000)
  })

  it('a directory that declares 300 MB is refused without inflating anything', () => {
    const z = new JSZip()
    z.file('a.xml', '<a/>')
    return z.generateAsync({ type: 'uint8array' }).then((b) => {
      const dv = new DataView(b.buffer, b.byteOffset, b.byteLength)
      for (let i = 0; i < b.length - 4; i++) if (dv.getUint32(i, true) === 0x02014b50) dv.setUint32(i + 24, 300 * 1024 * 1024, true)
      expect(() => readZipDirectory(b)).toThrow(/entpackt zu groß/)
    })
  })

  it('too many entries', async () => {
    const z = new JSZip()
    for (let i = 0; i < 60; i++) z.file(`x/${i}.xml`, '<a/>')
    const b = await z.generateAsync({ type: 'uint8array' })
    expect((await limitError(checkOfficeZip(b, JSZip, { ...DEFAULT_LIMITS, zipMaxEntries: 50 }))).code).toBe('zip_entries')
  })

  it('the time budget stops a slow import', async () => {
    const t0 = Date.now()
    const e = await limitError(importDoc(readFileSync(join(here, 'fixtures', 'pydocx_full.docx')), 'docx', schema, { limits: { timeBudgetMs: 1 } }))
    expect(e.code).toBe('time')
    expect(Date.now() - t0).toBeLessThan(5_000)
  })

  it('a normal docx still imports', async () => {
    const r = await importDoc(readFileSync(join(here, 'fixtures', 'pydocx_full.docx')), 'docx', schema)
    expect(r.doc.textContent.length).toBeGreaterThan(10)
    expect(urls(r.doc).some((u) => u.startsWith('data:image/png'))).toBe(true)
  })
})

describe('XML guard', () => {
  it('passes comments, CDATA and PIs, refuses declarations', () => {
    expect(() => checkXmlText('<?xml version="1.0"?><!-- <!DOCTYPE x> --><a><![CDATA[<!ENTITY>]]><b/></a>')).not.toThrow()
    expect(() => checkXmlText('<!DOCTYPE a [<!ENTITY x "y">]><a>&x;</a>')).toThrow(/DTD/)
    expect(() => checkXmlText('<a>' + '<b>'.repeat(300) + '</b>'.repeat(300) + '</a>')).toThrow(/verschachtelt/)
    expect(() => checkXmlText('<a>' + '<b/>'.repeat(10000) + '</a>')).not.toThrow()
  })
})

describe('SVG and decode bombs', () => {
  it('sanitizeSvg removes script, handlers, foreignObject, animation and external refs', () => {
    const out = sanitizeSvg(text('svg-script.svg'))!
    expect(out).toContain('<circle')
    expect(out).not.toMatch(/script|onload|onclick|foreignObject|iframe|<set|<animate|@import|evil\.example|javascript/i)
    expect(sanitizeSvg('<!DOCTYPE svg [<!ENTITY a "b">]><svg/>')).toBeNull()
    expect(sanitizeSvg('<html><body>no svg</body></html>')).toBeNull()
    expect(sanitizeSvg('<svg xmlns="http://www.w3.org/2000/svg"><use href="#a"/><linearGradient id="a"/><rect fill="url(#a)" width="2" height="2"/></svg>')).toBe('<svg xmlns="http://www.w3.org/2000/svg"><use href="#a"/><linearGradient id="a"/><rect fill="url(#a)" width="2" height="2"/></svg>')
  })

  it('an SVG data URL is rewritten', () => {
    const u = sanitizeSvgDataUrl('data:image/svg+xml;utf8,' + encodeURIComponent(text('svg-script.svg')))!
    expect(svgDataUrlText(u)).not.toMatch(/script/i)
  })

  it('a 30000 x 30000 PNG header is refused before decoding', () => {
    const png = file('huge-header.png')
    expect(rasterSize(png)).toEqual({ width: 30000, height: 30000 })
    expect(() => prepareImageBytes(png, 'image/png')).toThrow(/zu groß/)
    expect(cleanImageSrc('data:image/png;base64,' + Buffer.from(png).toString('base64'))).toBeNull()
    expect(prepareImageBytes(readFileSync(join(here, 'fixtures', 'blue.png')), 'image/png').mime).toBe('image/png')
  })

  it('an SVG file is sanitised on insert', () => {
    const r = prepareImageBytes(file('svg-script.svg'), 'image/png')
    expect(r.mime).toBe('image/svg+xml')
    expect(new TextDecoder().decode(r.bytes)).not.toMatch(/script/i)
  })
})

describe('export of a hostile Y.Doc (links and images written by another client)', () => {
  const evil = () =>
    schema.node('doc', null, [
      schema.node('paragraph', null, [
        schema.text('böse', [schema.marks.link.create({ href: 'javascript:window.__pwned=1' })]),
        schema.text(' gut', [schema.marks.link.create({ href: 'https://chuk.chat' })]),
        schema.node('docChip', { docId: 'd', title: 'Chip', url: 'javascript:alert(1)', app: 'docs' }),
      ]),
      schema.node('image', { src: 'javascript:alert(1)' }),
      schema.node('image', { src: 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" onload="x()"/>') }),
    ])

  it('html export has no script URL and no SVG handler', () => {
    const html = docToHtml(evil())
    expect(html).not.toMatch(/javascript:|onload/i)
    expect(html).toContain('https://chuk.chat')
  })

  it('typst and docx export drop the link', async () => {
    expect(docToTypst(evil()).source).not.toMatch(/javascript:/)
    const docx = await docToDocx(evil(), {})
    const rels = await (await JSZip.loadAsync(docx)).file('word/_rels/document.xml.rels')!.async('string')
    expect(rels).not.toMatch(/javascript:/)
    expect(rels).toContain('https://chuk.chat')
  })
})
