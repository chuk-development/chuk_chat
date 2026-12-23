/*
 * Minimal PDF writer: one page per slide, each page a full-page JPEG
 * (DCTDecode, no re-encoding). Page size in pt = deck size, so a 16:9 deck
 * gives 960 x 540 pt pages like PowerPoint's PDF export.
 */

export interface PdfPage {
  jpeg: Uint8Array
  /** Pixel size of the JPEG. */
  px: { w: number; h: number }
  /** Page size in pt. */
  pt: { w: number; h: number }
}

export function dataUrlToBytes(url: string): Uint8Array {
  const b64 = url.slice(url.indexOf(',') + 1)
  const bin = atob(b64)
  const out = new Uint8Array(bin.length)
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i)
  return out
}

export function buildPdf(pages: PdfPage[], title = 'Präsentation'): Uint8Array {
  const enc = new TextEncoder()
  const chunks: Uint8Array[] = []
  const offsets: number[] = []
  let length = 0
  const push = (b: Uint8Array | string) => {
    const u = typeof b === 'string' ? enc.encode(b) : b
    chunks.push(u)
    length += u.length
  }
  const obj = (n: number, body: () => void) => {
    offsets[n] = length
    push(`${n} 0 obj\n`)
    body()
    push('\nendobj\n')
  }

  push('%PDF-1.4\n%\xe2\xe3\xcf\xd3\n')
  const n = pages.length
  // 1 catalog, 2 pages, 3 info, then per page: page, content, image.
  const pageObj = (i: number) => 4 + i * 3
  obj(1, () => push('<< /Type /Catalog /Pages 2 0 R >>'))
  obj(2, () => push(`<< /Type /Pages /Count ${n} /Kids [${pages.map((_, i) => `${pageObj(i)} 0 R`).join(' ')}] >>`))
  const utf16 = (s: string) => {
    let hex = 'FEFF'
    for (const ch of s) {
      const c = ch.codePointAt(0)!
      hex += c.toString(16).padStart(4, '0').toUpperCase()
    }
    return `<${hex}>`
  }
  obj(3, () => push(`<< /Title ${utf16(title)} /Producer (Chuk Office) >>`))
  pages.forEach((p, i) => {
    const page = pageObj(i)
    const content = page + 1
    const image = page + 2
    const stream = `q ${p.pt.w} 0 0 ${p.pt.h} 0 0 cm /Im0 Do Q`
    obj(page, () =>
      push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${p.pt.w} ${p.pt.h}] /Resources << /XObject << /Im0 ${image} 0 R >> >> /Contents ${content} 0 R >>`),
    )
    obj(content, () => push(`<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`))
    obj(image, () => {
      push(`<< /Type /XObject /Subtype /Image /Width ${p.px.w} /Height ${p.px.h} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${p.jpeg.length} >>\nstream\n`)
      push(p.jpeg)
      push('\nendstream')
    })
  })
  const total = 3 + n * 3
  const xref = length
  push(`xref\n0 ${total + 1}\n0000000000 65535 f \n`)
  for (let i = 1; i <= total; i++) push(`${String(offsets[i]).padStart(10, '0')} 00000 n \n`)
  push(`trailer\n<< /Size ${total + 1} /Root 1 0 R /Info 3 0 R >>\nstartxref\n${xref}\n%%EOF\n`)

  const out = new Uint8Array(length)
  let o = 0
  for (const c of chunks) {
    out.set(c, o)
    o += c.length
  }
  return out
}
