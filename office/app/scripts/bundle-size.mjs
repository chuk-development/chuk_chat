#!/usr/bin/env node
// Sizes of the production build (`npm run build` first, it writes
// dist/.vite/manifest.json): what the start page loads, and what each editor
// adds when its first document opens (its chunk and the static imports not
// already loaded at start). WASM files load on first use of their feature.
import fs from 'node:fs'
import path from 'node:path'
import zlib from 'node:zlib'

const dist = path.resolve(process.argv[2] ?? 'dist')
const manifest = JSON.parse(fs.readFileSync(path.join(dist, '.vite/manifest.json'), 'utf8'))
const size = (f) => fs.statSync(path.join(dist, f)).size
const gz = (f) => zlib.gzipSync(fs.readFileSync(path.join(dist, f)), { level: 9 }).length
const kb = (n) => (n >= 1024 * 1024 ? `${(n / 1024 / 1024).toFixed(1)} MB` : `${Math.round(n / 1024)} KB`)

function closure(key, seen = new Set()) {
  const e = manifest[key]
  if (!e || seen.has(key)) return seen
  seen.add(key)
  for (const i of e.imports ?? []) closure(i, seen)
  return seen
}
const files = (keys) => {
  const out = new Set()
  for (const k of keys) {
    const e = manifest[k]
    out.add(e.file)
    for (const c of e.css ?? []) out.add(c)
  }
  return [...out]
}
const entry = Object.keys(manifest).find((k) => manifest[k].isEntry)
const start = closure(entry)
const startFiles = files(start)
const part = (src) => files([...closure(src)].filter((k) => !start.has(k)))
const asset = (re) => Object.values(manifest).map((e) => e.file).filter((f) => re.test(f))
const uniq = (l) => [...new Set(l)]
const rows = [
  ['Start (Startseite, Shell, Sync, Krypto)', startFiles],
  ['Dokument-Editor (TipTap, docx, Markdown)', part('src/integration/docs.tsx')],
  ['Tabellen-Editor (Grid, ExcelJS, Diagramme)', part('src/integration/sheets.tsx')],
  ['Präsentations-Editor (Quill, pptx)', part('src/integration/slides.tsx')],
  ['KI-Bereich (@office/ai)', part('src/integration/ai.tsx')],
  ['IronCalc WASM (erste Tabelle)', uniq(asset(/wasm_bg.*\.wasm$/))],
  ['Rechen-Worker (erste Tabelle)', uniq(fs.readdirSync(path.join(dist, 'assets')).filter((f) => /^calc\.worker.*\.js$/.test(f)).map((f) => `assets/${f}`))],
  ['Typst WASM (erster PDF-Export eines Dokuments)', uniq(asset(/typst_ts_web_compiler.*\.wasm$/))],
  ['pandoc WASM (erster odt-Import/-Export)', uniq(asset(/pandoc.*\.wasm$/))],
]
console.log('| Teil | Dateien | Größe | gzip |')
console.log('|---|---|---|---|')
for (const [name, list] of rows) console.log(`| ${name} | ${list.length} | ${kb(list.reduce((n, f) => n + size(f), 0))} | ${kb(list.reduce((n, f) => n + gz(f), 0))} |`)
