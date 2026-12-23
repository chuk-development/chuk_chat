// Builds the small hostile docx/md/html/svg/png files of this folder.
// Run from office/packages/docs: node test/fixtures/malicious/make.mjs
// Big files (zip bombs, 100k nesting) are made inside the tests at run time.
import fs from 'node:fs'
import JSZip from 'jszip'
import { BILLION_LAUGHS_DTD, SVG_SCRIPT, XSS_HTML, hugePng } from './payloads.mjs'

const dir = new URL('.', import.meta.url).pathname
const base = fs.readFileSync(new URL('../pydocx_full.docx', import.meta.url))
const write = (name, data) => fs.writeFileSync(dir + name, data)

async function variant(name, fn) {
  const z = await JSZip.loadAsync(base)
  await fn(z)
  write(name, await z.generateAsync({ type: 'nodebuffer', compression: 'DEFLATE' }))
}
const doc = async (z) => z.file('word/document.xml').async('string')

// DTD with entity expansion and an external entity in word/document.xml.
await variant('billion-laughs.docx', async (z) => {
  const x = await doc(z)
  const i = x.indexOf('?>') + 2
  z.file('word/document.xml', x.slice(0, i) + BILLION_LAUGHS_DTD + x.slice(i).replace('<w:t>', '<w:t>&lol9;&xxe;'))
})

// 400 nested elements (the XML nesting limit is 256).
await variant('deep-nesting.docx', async (z) => {
  const x = await doc(z)
  const open = '<w:sdt><w:sdtContent>'.repeat(200)
  const close = '</w:sdtContent></w:sdt>'.repeat(200)
  z.file('word/document.xml', x.replace('<w:body>', `<w:body>${open}<w:p><w:r><w:t>tief</w:t></w:r></w:p>${close}`))
})

// Hyperlinks to javascript:, vbscript:, data: and file:, plus one good link.
await variant('javascript-link.docx', async (z) => {
  let rels = await z.file('word/_rels/document.xml.rels').async('string')
  const targets = ['javascript:window.__pwned=1', 'vbscript:msgbox(1)', 'data:text/html,<script>window.__pwned=2</script>', 'file:///etc/passwd', 'https://chuk.chat/gut']
  const H = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink'
  rels = rels.replace('</Relationships>', targets.map((t, i) => `<Relationship Id="rIdEvil${i}" Type="${H}" Target="${t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/"/g, '&quot;')}" TargetMode="External"/>`).join('') + '</Relationships>')
  z.file('word/_rels/document.xml.rels', rels)
  const x = await doc(z)
  const links = targets.map((_, i) => `<w:hyperlink r:id="rIdEvil${i}"><w:r><w:t xml:space="preserve">link${i} </w:t></w:r></w:hyperlink>`).join('')
  z.file('word/document.xml', x.replace('<w:body>', `<w:body><w:p>${links}</w:p>`))
})

// The picture's header claims 30000 x 30000 pixels.
await variant('huge-image.docx', async (z) => {
  z.file('word/media/image1.png', hugePng())
})

// SVG with script as the picture (content type stays png: mime sniffing must not matter).
await variant('svg-image.docx', async (z) => {
  z.file('word/media/image1.png', SVG_SCRIPT)
})

// A cut zip, a text file named .docx, and a pptx named .docx.
write('malformed.docx', base.subarray(0, Math.floor(base.length / 2)))
write('not-a-zip.docx', 'Das ist keine docx-Datei.\n<script>window.__pwned=1</script>\n')
write('xss.html', XSS_HTML)
write('xss.md', `# Markdown\n\n${XSS_HTML}\n\n[js](javascript:window.__pwned='md-link') [ok](https://chuk.chat)\n\n![bild](javascript:window.__pwned='md-img')\n`)
write('svg-script.svg', SVG_SCRIPT)
write('huge-header.png', hugePng())
console.log('ok')
