// Browser half of the format tests: the Slides PDF and PNG export need a real
// layout engine. Exposes window.qa for e2e/browser.spec.ts.
import '@fontsource-variable/geist'
import * as Y from 'yjs'
import { applyImport, importPptx } from '../../../packages/slides/src/io/pptxImport'
import { exportVectorPdf } from '../../../packages/slides/src/io/pdfVector'
import { renderSlidePng } from '../../../packages/slides/src/render/rasterize'
import { SlidesModel } from '../../../packages/slides/src/model/deck'

const b64ToBytes = (b64: string) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))
async function blobToB64(b: Blob) {
  const buf = new Uint8Array(await b.arrayBuffer())
  let s = ''
  for (let i = 0; i < buf.length; i += 0x8000) s += String.fromCharCode(...buf.subarray(i, i + 0x8000))
  return btoa(s)
}

async function deckOf(pptxB64: string) {
  const bytes = b64ToBytes(pptxB64)
  const deck = await importPptx(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer)
  const m = new SlidesModel(new Y.Doc())
  m.init()
  applyImport(m, deck, 'import')
  return m.snapshot()
}

;(window as any).qa = {
  async slidesPdf(pptxB64: string) {
    const snap = await deckOf(pptxB64)
    return blobToB64(await exportVectorPdf(snap, { title: 'qa' }))
  },
  async slidesPngs(pptxB64: string, max = 30) {
    const snap = await deckOf(pptxB64)
    const out: string[] = []
    for (const s of snap.slides.slice(0, max)) out.push(await renderSlidePng(snap, s.id, { scale: 1 }))
    return out
  },
}
document.getElementById('status')!.textContent = 'bereit'
