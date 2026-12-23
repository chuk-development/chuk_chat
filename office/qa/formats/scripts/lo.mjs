// LibreOffice headless and poppler helpers, shared by the scripts and the tests.
// Conversions are cached by the sha256 of the input (LibreOffice is slow: a
// chart-heavy pptx takes minutes), so a re-run only converts what changed.
import { execFileSync, spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { basename, dirname, extname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
export const QA = resolve(here, '..')
export const REPO = resolve(QA, '../../..')
export const OFFICE = resolve(QA, '../..')
export const SCRATCH = join(REPO, '_scratch/office/qa/formats')
export const CORPUS = join(SCRATCH, 'corpus')
export const OUT = join(SCRATCH, 'out')
export const RESULTS = join(SCRATCH, 'results')
export const CACHE = join(SCRATCH, 'lo-cache')

/** CSV of every sheet, raw (not "as shown") values, UTF-8, comma. */
export const CSV_ALL = 'csv:Text - txt - csv (StarCalc):44,34,76,1,,0,false,true,false,false,false,-1'

function loEnv() {
  const env = { ...process.env }
  delete env.DISPLAY
  delete env.WAYLAND_DISPLAY
  return env
}

export function sha(file) {
  return createHash('sha256').update(readFileSync(file)).digest('hex').slice(0, 20)
}

const TARGET_EXT = (t) => (t.startsWith('csv') ? 'csv' : t.split(':')[0])

/**
 * Convert many files with one soffice call per target. Returns a map
 * input -> output file(s) (csv of all sheets: one file per sheet, in sheet order).
 * target: 'pdf' | 'docx' | 'odt' | 'xlsx' | 'ods' | 'pptx' | 'odp' | 'txt:Text' | CSV_ALL | 'html' ...
 */
export async function loConvert(files, target, { timeoutMs = 900000, parallel = 4 } = {}) {
  const ext = TARGET_EXT(target)
  const tkey = createHash('sha1').update(target).digest('hex').slice(0, 8)
  const result = new Map()
  const todo = []
  const seen = new Set()
  for (const f of files) {
    const dir = join(CACHE, `${sha(f)}-${tkey}`)
    const stem = basename(f, extname(f))
    if (existsSync(join(dir, 'done'))) {
      result.set(f, readdirSync(dir).filter((x) => x !== 'done').map((x) => join(dir, x)))
    } else if (!seen.has(dir)) {
      seen.add(dir)
      todo.push({ f, dir, stem })
    }
  }
  if (todo.length) {
    const work = join(SCRATCH, 'lo-work', `${process.pid}-${Date.now()}`)
    const inDir = join(work, 'in')
    const outDir = join(work, 'out')
    mkdirSync(inDir, { recursive: true })
    mkdirSync(outDir, { recursive: true })
    // Unique input names (two inputs may share a basename).
    const names = todo.map((t, i) => {
      const n = `${i}__${t.stem}${extname(t.f)}`
      copyFileSync(t.f, join(inDir, n))
      return n
    })
    // Chunks of 6 files per soffice call, several soffice processes (one profile each) at once.
    const chunks = []
    for (let i = 0; i < names.length; i += 6) chunks.push(names.slice(i, i + 6))
    const run = (chunk, slot) =>
      new Promise((res) => {
        const profile = join(SCRATCH, 'lo-profiles', `${process.pid}-${slot}`)
        mkdirSync(profile, { recursive: true })
        const p = spawn('soffice', [`-env:UserInstallation=file://${profile}`, '--headless', '--norestore', '--nologo', '--convert-to', target, '--outdir', outDir, ...chunk.map((n) => join(inDir, n))], { env: loEnv(), stdio: 'ignore', cwd: inDir })
        const timer = setTimeout(() => p.kill('SIGKILL'), timeoutMs)
        p.on('exit', () => (clearTimeout(timer), res()))
        p.on('error', () => (clearTimeout(timer), res()))
      })
    let next = 0
    await Promise.all(Array.from({ length: Math.min(parallel, chunks.length) }, async (_, slot) => {
      while (next < chunks.length) await run(chunks[next++], slot)
    }))
    const produced = readdirSync(outDir)
    todo.forEach((t, i) => {
      const prefix = names[i].slice(0, -extname(names[i]).length)
      const mine = produced.filter((p) => p === `${prefix}.${ext}` || (ext === 'csv' && p.startsWith(prefix + '-') && p.endsWith('.csv')))
      mkdirSync(t.dir, { recursive: true })
      for (const p of mine) {
        const sheet = p.startsWith(prefix + '-') ? p.slice(prefix.length + 1) : `out.${ext}`
        renameSync(join(outDir, p), join(t.dir, sheet))
      }
      writeFileSync(join(t.dir, 'done'), mine.length ? 'ok' : 'failed')
    })
  }
  for (const f of files) {
    if (result.has(f)) continue
    const dir = join(CACHE, `${sha(f)}-${tkey}`)
    result.set(f, existsSync(dir) ? readdirSync(dir).filter((x) => x !== 'done').map((x) => join(dir, x)) : [])
  }
  return result
}

/** Sheet names of csv outputs (file name after the stem). */
export function csvSheetName(file) {
  const b = basename(file, '.csv')
  return b === 'out' || b === '' ? null : b
}

export function pdfPages(pdf) {
  try {
    return Number(/Pages:\s+(\d+)/.exec(execFileSync('pdfinfo', [pdf]).toString())?.[1] ?? 0)
  } catch {
    return 0
  }
}

export function pdfText(pdf, layout = false) {
  try {
    return execFileSync('pdftotext', [...(layout ? ['-layout'] : []), '-enc', 'UTF-8', pdf, '-']).toString()
  } catch {
    return ''
  }
}

/** Fonts of a PDF: [{ name, type, emb }] */
export function pdfFonts(pdf) {
  try {
    const lines = execFileSync('pdffonts', [pdf]).toString().split('\n').slice(2).filter(Boolean)
    return lines.map((l) => {
      const parts = l.trim().split(/\s+/)
      // name type [encoding] emb sub uni object ID
      const emb = parts[parts.length - 5]
      return { name: parts[0], type: parts[1], emb: emb === 'yes' }
    })
  } catch {
    return []
  }
}

/** Render PDF pages to PNG (returns the files). */
export function pdfToPngs(pdf, outPrefix, { dpi = 50, first, last } = {}) {
  mkdirSync(dirname(outPrefix), { recursive: true })
  const args = ['-png', '-r', String(dpi)]
  if (first) args.push('-f', String(first))
  if (last) args.push('-l', String(last))
  execFileSync('pdftoppm', [...args, pdf, outPrefix])
  const dir = dirname(outPrefix)
  const stem = basename(outPrefix)
  return readdirSync(dir).filter((f) => f.startsWith(stem + '-') && f.endsWith('.png')).sort().map((f) => join(dir, f))
}
