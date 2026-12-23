// Builds the small hostile pptx files of this folder.
// Run from office/packages/slides: node test/fixtures/malicious/make.mjs
// Big files (5000 slides, zip bombs) are made inside the tests.
import fs from 'node:fs'
import JSZip from 'jszip'
import PptxGenJS from 'pptxgenjs'
import { BILLION_LAUGHS_DTD, SVG_SCRIPT, hugePng } from './payloads.mjs'

const dir = new URL('.', import.meta.url).pathname
const base = fs.readFileSync(new URL('../../../fixtures/basic.pptx', import.meta.url))
const write = (name, data) => fs.writeFileSync(dir + name, data)

async function variant(name, fn) {
  const z = await JSZip.loadAsync(base)
  await fn(z)
  write(name, await z.generateAsync({ type: 'nodebuffer', compression: 'DEFLATE' }))
}

await variant('billion-laughs.pptx', async (z) => {
  const x = await z.file('ppt/slides/slide1.xml').async('string')
  const i = x.indexOf('?>') + 2
  z.file('ppt/slides/slide1.xml', x.slice(0, i) + BILLION_LAUGHS_DTD + x.slice(i).replace('<a:t>', '<a:t>&lol9;'))
})

await variant('deep-nesting.pptx', async (z) => {
  const x = await z.file('ppt/slides/slide1.xml').async('string')
  z.file('ppt/slides/slide1.xml', x.replace('<p:spTree>', '<p:spTree>' + '<p:grpSp>'.repeat(300) + '</p:grpSp>'.repeat(300)))
})

const b64 = (u8) => Buffer.from(u8).toString('base64')
const p = new PptxGenJS()
const s1 = p.addSlide()
s1.addText(
  [
    { text: 'js ', options: { hyperlink: { url: 'javascript:window.__pwned=1' } } },
    { text: 'vb ', options: { hyperlink: { url: 'vbscript:msgbox(1)' } } },
    { text: 'gut', options: { hyperlink: { url: 'https://chuk.chat/gut' } } },
  ],
  { x: 0.5, y: 0.5, w: 6, h: 1, color: '363636' },
)
s1.addShape(p.ShapeType.rect, { x: 1, y: 2, w: 2, h: 1, fill: { color: 'FF0000' }, hyperlink: { url: 'javascript:window.__pwned=2' } })
const s2 = p.addSlide()
s2.addImage({ data: 'image/png;base64,' + b64(hugePng()), x: 1, y: 1, w: 2, h: 2 })
const s3 = p.addSlide()
s3.addImage({ data: 'image/svg+xml;base64,' + b64(Buffer.from(SVG_SCRIPT)), x: 1, y: 1, w: 2, h: 2 })
write('javascript-link.pptx', await p.write({ outputType: 'nodebuffer' }))

write('malformed.pptx', base.subarray(0, Math.floor(base.length / 2)))
write('svg-script.svg', SVG_SCRIPT)
write('not-a-zip.pptx', '<html><script>window.__pwned=1</script></html>')
console.log('ok')
