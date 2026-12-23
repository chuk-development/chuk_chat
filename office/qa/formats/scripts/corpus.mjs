// Builds the test corpus in _scratch/office/qa/formats/corpus/<format>/ and
// writes corpus/manifest.json: [{ file, format, family, origin }].
// Sources: Word-like raw OOXML (corpus/gen_docx.py), openpyxl, python-pptx,
// pandoc, LibreOffice headless (from our flat ODF sources and by re-saving the
// generated files), hand-made encodings for csv/txt, and the small public
// fixtures in fixtures/ (committed, each < 200 KB).
import { execFileSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { basename, extname, join } from 'node:path'
import { CORPUS, QA, loConvert } from './lo.mjs'

const SRC = join(QA, 'corpus/src')
const dir = (f) => {
  const d = join(CORPUS, f)
  mkdirSync(d, { recursive: true })
  return d
}
const sh = (cmd, args, opts = {}) => execFileSync(cmd, args, { stdio: ['ignore', 'pipe', 'inherit'], ...opts }).toString()

console.log('[corpus] python generators')
sh('uv', ['run', '--quiet', '--with', 'pillow', 'python', join(QA, 'corpus/gen_docx.py'), dir('docx')])
sh('uv', ['run', '--quiet', '--with', 'openpyxl', '--with', 'pillow', 'python', join(QA, 'corpus/gen_xlsx.py'), dir('xlsx'), join(SRC, 'image.png')])
const video = join(CORPUS, 'src_video.mp4')
if (!existsSync(video)) {
  try {
    sh('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc=duration=1:size=160x90:rate=10', '-pix_fmt', 'yuv420p', video])
  } catch {
    /* no ffmpeg: no video slide */
  }
}
sh('uv', ['run', '--quiet', '--with', 'python-pptx', '--with', 'lxml', 'python', join(QA, 'corpus/gen_pptx.py'), dir('pptx'), join(SRC, 'image.png'), existsSync(video) ? video : '-'])

console.log('[corpus] pandoc')
const md = join(SRC, 'rich.md')
for (const [fmt, out, extra] of [
  ['docx', join(dir('docx'), 'pandoc_rich.docx'), ['--toc']],
  ['odt', join(dir('odt'), 'pandoc_rich.odt'), []],
  ['html', join(dir('html'), 'pandoc_rich.html'), ['--standalone', '--embed-resources', '--mathml']],
]) sh('pandoc', [md, '-f', 'markdown', '-t', fmt, '-o', out, ...extra], { cwd: SRC })
copyFileSync(md, join(dir('md'), 'rich.md'))
// GitHub-flavoured markdown as pandoc writes it from the Word kitchen sink.
writeFileSync(join(dir('md'), 'pandoc_from_docx.md'), sh('pandoc', [join(CORPUS, 'docx/docx_kitchen_sink.docx'), '-t', 'gfm']))
// Google-Docs-like export with a real picture; and the same page with an undecodable picture (robustness).
const gd = readFileSync(join(SRC, 'gdocs_export.html'), 'utf8')
const pngB64 = readFileSync(join(SRC, 'image.png')).toString('base64')
writeFileSync(join(dir('html'), 'gdocs_export.html'), gd.replace(/src="data:image\/png;base64,[^"]*"/, `src="data:image/png;base64,${pngB64}"`))
writeFileSync(join(dir('html'), 'broken_image.html'), gd)

console.log('[corpus] txt encodings')
const txt = readFileSync(join(SRC, 'plain_utf8.txt'), 'utf8')
writeFileSync(join(dir('txt'), 'plain_utf8.txt'), txt)
writeFileSync(join(dir('txt'), 'plain_utf8_bom.txt'), '\uFEFF' + txt)
writeFileSync(join(dir('txt'), 'plain_crlf.txt'), txt.replace(/\n/g, '\r\n'))
writeFileSync(join(dir('txt'), 'plain_utf16le.txt'), Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(txt.replace(/😀/g, ':)'), 'utf16le')]))
writeFileSync(join(dir('txt'), 'plain_cp1252.txt'), Buffer.from(txt.replace(/😀/g, ':)').replace(/€/g, '\x80'), 'latin1'))

console.log('[corpus] csv variants')
const rows = [
  ['Artikel', 'Preis', 'Menge', 'Datum', 'Notiz'],
  ['Äpfel', '1.234,56', '3', '24.12.2026', 'süß; "rot"'],
  ['Birnen', '2,50', '10', '01.01.2027', 'Zeile1\nZeile2'],
  ['Kirschen', '-0,75', '0', '15.03.2027', ''],
  ['Summe', '', '', '', 'Ende'],
]
const q = (v, sep) => (/["\n\r]/.test(v) || v.includes(sep) ? `"${v.replace(/"/g, '""')}"` : v)
const csv = (r, sep, nl = '\r\n') => r.map((l) => l.map((v) => q(v, sep)).join(sep)).join(nl) + nl
const en = rows.map((l, i) => (i === 0 ? l : [l[0], l[1].replace(/\./g, '').replace(',', '.'), l[2], l[3].split('.').reverse().join('-'), l[4]]))
writeFileSync(join(dir('csv'), 'de_semicolon_utf8bom.csv'), '\uFEFF' + csv(rows, ';'))
writeFileSync(join(dir('csv'), 'en_comma_utf8.csv'), csv(en, ',', '\n'))
writeFileSync(join(dir('csv'), 'de_semicolon_cp1252.csv'), Buffer.from(csv(rows, ';'), 'latin1'))
writeFileSync(join(dir('csv'), 'de_tab_utf16le.tsv'), Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(csv(rows, '\t'), 'utf16le')]))
writeFileSync(join(dir('csv'), 'de_pipe_utf8.csv'), csv(rows, '|', '\n'))
const wide = [Array.from({ length: 60 }, (_, i) => `K${i + 1}`), ...Array.from({ length: 3000 }, (_, r) => Array.from({ length: 60 }, (_, c) => String(r * 60 + c)))]
writeFileSync(join(dir('csv'), 'big_semicolon.csv'), csv(wide, ';'))

console.log('[corpus] LibreOffice derived files')
const conv = async (src, target, destDir, name) => {
  const out = (await loConvert([src], target)).get(src)?.[0]
  if (out) copyFileSync(out, join(dir(destDir), name))
  else console.warn('[corpus] LibreOffice failed', src, target)
}
await conv(join(SRC, 'lo_rich.fodt'), 'docx:MS Word 2007 XML', 'docx', 'lo_rich.docx')
await conv(join(SRC, 'lo_rich.fodt'), 'odt', 'odt', 'lo_rich.odt')
await conv(join(SRC, 'lo_rich.fodt'), 'html:XHTML Writer File:UTF8', 'html', 'lo_rich.html')
await conv(join(CORPUS, 'docx/docx_kitchen_sink.docx'), 'odt', 'odt', 'lo_from_word_kitchen_sink.odt')
await conv(join(CORPUS, 'docx/docx_kitchen_sink.docx'), 'docx:MS Word 2007 XML', 'docx', 'lo_resaved_kitchen_sink.docx')
await conv(join(SRC, 'lo_calc.fods'), 'xlsx:Calc MS Excel 2007 XML', 'xlsx', 'lo_calc.xlsx')
await conv(join(SRC, 'lo_calc.fods'), 'ods', 'ods', 'lo_calc.ods')
await conv(join(CORPUS, 'xlsx/xlsx_rich.xlsx'), 'ods', 'ods', 'lo_from_xlsx_rich.ods')
await conv(join(CORPUS, 'xlsx/xlsx_rich.xlsx'), 'xlsx:Calc MS Excel 2007 XML', 'xlsx', 'lo_resaved_rich.xlsx')
await conv(join(CORPUS, 'pptx/pptx_rich.pptx'), 'odp', 'odp', 'lo_from_pptx_rich.odp')
await conv(join(CORPUS, 'pptx/pptx_rich.pptx'), 'pptx:Impress MS PowerPoint 2007 XML', 'pptx', 'lo_resaved_rich.pptx')

console.log('[corpus] public fixtures')
const FIX = join(QA, 'fixtures')
if (existsSync(FIX)) for (const f of readdirSync(FIX)) {
  const ext = extname(f).slice(1).toLowerCase()
  if (['docx', 'odt', 'xlsx', 'ods', 'pptx', 'odp', 'csv'].includes(ext)) copyFileSync(join(FIX, f), join(dir(ext), 'public_' + f))
}

const FAMILY = { docx: 'docs', odt: 'docs', md: 'docs', html: 'docs', txt: 'docs', xlsx: 'sheets', ods: 'sheets', csv: 'sheets', pptx: 'slides', odp: 'slides' }
const origin = (f) =>
  f.startsWith('docx_') || f.startsWith('xlsx_') || f.startsWith('pptx_') ? 'generated (Word/Excel/PowerPoint-like)'
    : f.startsWith('lo_') ? 'LibreOffice 24.2' : f.startsWith('pandoc') ? 'pandoc' : f.startsWith('public_') ? 'public test corpus' : f.startsWith('gdocs') ? 'Google-Docs-like HTML' : 'hand-made'
const manifest = []
for (const fmt of Object.keys(FAMILY)) {
  const d = join(CORPUS, fmt)
  if (!existsSync(d)) continue
  for (const f of readdirSync(d).sort()) {
    const ext = extname(f).slice(1)
    manifest.push({ file: join(d, f), name: f, format: ext === 'tsv' ? 'csv' : ext, family: FAMILY[fmt], origin: origin(f), bytes: readFileSync(join(d, f)).length })
  }
}
writeFileSync(join(CORPUS, 'manifest.json'), JSON.stringify(manifest, null, 1))
console.log(`[corpus] ${manifest.length} files, ${(manifest.reduce((a, b) => a + b.bytes, 0) / 1e6).toFixed(1)} MB`)
