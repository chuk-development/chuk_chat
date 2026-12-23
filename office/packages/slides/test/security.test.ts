/*
 * Hostile files and content for Slides (SEC-12, SEC-16, SVG, decode bombs).
 * Small fixtures: test/fixtures/malicious/ (make.mjs builds them); big ones
 * are built here at run time.
 */
import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import JSZip from 'jszip'
import { importPptx, type ImportedDeck } from '../src/io/pptxImport'
import { runPptxImport } from '../src/io/importRunner'
import { htmlToParagraphs } from '../src/io/html'
import { paragraphsToHtml } from '../src/model/richtext'
import { shownSrc } from '../src/render/blobs'
import { DEFAULT_LIMITS, ImportLimitError, sanitizeSvg, svgDataUrlText } from '../src/security'

const MAL = new URL('./fixtures/malicious/', import.meta.url)
const ab = (b: Buffer) => b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer
const buf = (n: string) => ab(readFileSync(new URL(n, MAL)))
const BASIC = ab(readFileSync(new URL('../fixtures/basic.pptx', import.meta.url)))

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

function allLinks(deck: ImportedDeck): string[] {
  const out: string[] = []
  const els = [...deck.slides.flatMap((s) => s.elements), ...(deck.layouts ?? []).flatMap((l) => l.elements)]
  for (const e of els) {
    if (e.link) out.push(e.link)
    for (const p of e.paragraphs ?? []) for (const r of p.runs) if (r.link) out.push(r.link)
  }
  return out
}

function allSrcs(deck: ImportedDeck): string[] {
  const out: string[] = []
  for (const s of deck.slides) {
    for (const e of s.elements) if (e.src) out.push(e.src)
    if (s.background?.image) out.push(s.background.image)
  }
  return out
}

describe('pptx import of hostile files (SEC-16)', () => {
  it('DTD / billion laughs: refused at once', async () => {
    const t0 = Date.now()
    expect((await limitError(importPptx(buf('billion-laughs.pptx')))).code).toBe('xml_dtd')
    expect(Date.now() - t0).toBeLessThan(20_000)
  })

  it('XML nested deeper than the limit: refused', async () => {
    expect((await limitError(importPptx(buf('deep-nesting.pptx')))).code).toBe('xml_depth')
  })

  it('malformed zip and an HTML file named .pptx', async () => {
    expect((await limitError(importPptx(buf('malformed.pptx')))).code).toBe('zip_invalid')
    expect((await limitError(importPptx(buf('not-a-zip.pptx')))).code).toBe('zip_invalid')
  })

  it('javascript:/vbscript: links are dropped, https stays; huge and SVG pictures are handled', async () => {
    const deck = await importPptx(buf('javascript-link.pptx'))
    const links = allLinks(deck)
    expect(links.filter((l) => /^(javascript|vbscript)/i.test(l))).toEqual([])
    expect(links).toContain('https://chuk.chat/gut')
    for (const src of allSrcs(deck)) {
      expect(src).toMatch(/^data:image\/(png|jpeg|gif|webp|svg\+xml)/)
      if (src.startsWith('data:image/svg')) expect(svgDataUrlText(src)).not.toMatch(/script|onload|foreignObject|javascript|evil\.example/i)
      else {
        // No picture whose header claims 30000 x 30000.
        const head = Buffer.from(src.split(',')[1].slice(0, 64), 'base64')
        if (head[0] === 0x89) expect(head.readUInt32BE(16)).toBeLessThanOrEqual(DEFAULT_LIMITS.imageMaxSide)
      }
    }
    expect(deck.warnings.join(' ')).toMatch(/Link|Bild/)
  })

  it('5000 slides: refused from the zip directory, before parsing', async () => {
    const z = await JSZip.loadAsync(BASIC)
    const slide = await z.file('ppt/slides/slide1.xml')!.async('uint8array')
    for (let i = 2; i <= 5000; i++) z.file(`ppt/slides/slide${i}.xml`, slide)
    const b = await z.generateAsync({ type: 'uint8array', compression: 'STORE' })
    const t0 = Date.now()
    expect((await limitError(importPptx(ab(Buffer.from(b))))).code).toBe('slides')
    expect(Date.now() - t0).toBeLessThan(DEFAULT_LIMITS.timeBudgetMs)
  }, 120_000)

  it('zip bomb: refused by the ratio limit', async () => {
    const z = await JSZip.loadAsync(BASIC)
    z.file('ppt/media/zeros.bin', new Uint8Array(8 * 1024 * 1024))
    const b = await z.generateAsync({ type: 'uint8array', compression: 'DEFLATE', compressionOptions: { level: 9 } })
    expect((await limitError(importPptx(ab(Buffer.from(b))))).code).toBe('zip_ratio')
  })

  it('time budget and file size limit (runner, main thread path)', async () => {
    expect((await limitError(runPptxImport(BASIC, { worker: false, limits: { timeBudgetMs: 1 } }))).code).toBe('time')
    expect((await limitError(runPptxImport(BASIC, { worker: false, limits: { maxFileBytes: 1000 } }))).code).toBe('file_size')
  })

  it('a normal deck still imports', async () => {
    const deck = await runPptxImport(BASIC, { worker: false })
    expect(deck.slides.length).toBeGreaterThan(0)
  })
})

describe('text HTML and render (SEC-12)', () => {
  it('pptxtojson HTML: links and styles are checked', () => {
    const p = htmlToParagraphs('<p><a href="javascript:alert(1)">a</a><a href="https://ok.de">b</a><span style="color: rgb(1,2,3) url(x); font-family: A&quot;;}x">c</span></p>')
    const runs = p[0].runs
    expect(runs.find((r) => r.text === 'a')?.link).toBeUndefined()
    expect(runs.find((r) => r.text === 'b')?.link).toBe('https://ok.de')
    expect(runs.find((r) => r.text === 'c')?.color).toBeUndefined()
  })

  it('paragraphsToHtml (dangerouslySetInnerHTML) escapes and checks every value from the Y.Doc', () => {
    const html = paragraphsToHtml([
      {
        runs: [
          { text: '<img src=x onerror=1>', link: 'javascript:window.__pwned=1', color: 'red;background:url(https://evil.example)', font: 'A";}</style><script>', size: '12px; x' as unknown as number },
          { text: 'ok', link: 'https://chuk.chat' },
        ],
        align: '"><script>' as never,
        list: '"><x' as never,
        indent: '1"><y' as never,
      },
    ])
    expect(html).not.toMatch(/<img|<script|javascript:|evil\.example|onerror=1"|"><x|"><y/)
    expect(html).toContain('href="https://chuk.chat"')
    expect(html).toContain('&lt;img')
  })

  it('shownSrc draws only safe sources', () => {
    expect(shownSrc('javascript:alert(1)')).toBeUndefined()
    expect(shownSrc('data:text/html,<script>1</script>')).toBeUndefined()
    expect(shownSrc('https://x/y.png')).toBe('https://x/y.png')
    expect(shownSrc('data:video/mp4;base64,AAAA')).toBe('data:video/mp4;base64,AAAA')
    const svg = shownSrc('data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" onload="x()"><script>1</script></svg>'))
    expect(svgDataUrlText(svg!)).not.toMatch(/script|onload/)
  })

  it('SVG sanitiser works without a DOM (Node, workers)', () => {
    expect(typeof (globalThis as { DOMParser?: unknown }).DOMParser).toBe('undefined')
    const out = sanitizeSvg(readFileSync(new URL('svg-script.svg', MAL), 'utf8'))
    expect(out).toContain('<circle')
    expect(out).not.toMatch(/script|onload|foreignObject/i)
  })
})
