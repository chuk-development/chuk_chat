// Soft checks: every check is recorded (pass / partial / fail) with expected
// and actual values and the steps to reproduce it. Checks never throw, so one
// broken feature does not hide the others. scripts/matrix.mjs turns the
// records into MATRIX.md.
import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'

export const REPO = resolve(__dirname, '../../../../..')
export const QA = resolve(__dirname, '../..')
export const PKG = resolve(QA, '../../packages')
export const SCRATCH = join(REPO, '_scratch/office/qa/formats')
export const CORPUS = join(SCRATCH, 'corpus')
export const OUT = join(SCRATCH, 'out')
export const RESULTS = join(SCRATCH, 'results')

export type Status = 'pass' | 'partial' | 'fail' | 'na'
export type Stage = 'import' | 'export' | 'roundtrip'

export interface Check {
  family: 'docs' | 'sheets' | 'slides'
  /** File format the row of the matrix belongs to (import: source format, export: target format). */
  format: string
  feature: string
  stage: Stage
  status: Status
  file: string
  /** Steps to reproduce, e.g. "import docx_table_merges.docx -> export docx -> import". */
  step: string
  expected?: string
  actual?: string
  note?: string
  /** 1 (cosmetic) .. 5 (data loss / crash on common files). */
  impact?: number
}

export interface Manifest { file: string; name: string; format: string; family: 'docs' | 'sheets' | 'slides'; origin: string; bytes: number }

export function manifest(family: string): Manifest[] {
  const f = join(CORPUS, 'manifest.json')
  if (!existsSync(f)) throw new Error('corpus missing: run `npm run corpus` first')
  return (JSON.parse(readFileSync(f, 'utf8')) as Manifest[]).filter((m) => m.family === family)
}

const short = (v: unknown) => {
  const s = typeof v === 'string' ? v : JSON.stringify(v)
  return s === undefined ? 'undefined' : s.length > 300 ? s.slice(0, 297) + '...' : s
}

export class Recorder {
  checks: Check[] = []
  constructor(readonly family: Check['family'], readonly phase: string) {}

  add(c: Omit<Check, 'family'>) {
    this.checks.push({ family: this.family, ...c, expected: c.expected === undefined ? undefined : short(c.expected), actual: c.actual === undefined ? undefined : short(c.actual) })
  }

  /** A scoped helper for one file and stage. */
  for(file: string, format: string, stage: Stage, step: string) {
    const name = basename(file)
    const r = this
    const base = { file: name, format, stage, step }
    return {
      ok(feature: string, cond: boolean | 'partial', expected?: unknown, actual?: unknown, o: { impact?: number; note?: string } = {}) {
        r.add({ ...base, feature, status: cond === 'partial' ? 'partial' : cond ? 'pass' : 'fail', expected: expected === undefined ? undefined : short(expected), actual: actual === undefined ? undefined : short(actual), ...o })
        return cond === true
      },
      eq(feature: string, actual: unknown, expected: unknown, o: { impact?: number; note?: string } = {}) {
        const pass = JSON.stringify(actual) === JSON.stringify(expected)
        r.add({ ...base, feature, status: pass ? 'pass' : 'fail', expected: short(expected), actual: short(actual), ...o })
        return pass
      },
      /** Fraction of expected items found: 1 = pass, >= min = partial, else fail. */
      share(feature: string, found: number, total: number, o: { impact?: number; note?: string; min?: number; missing?: unknown } = {}) {
        const f = total ? found / total : 1
        const status: Status = f >= 1 ? 'pass' : f >= (o.min ?? 0.5) ? 'partial' : 'fail'
        r.add({ ...base, feature, status, expected: `${total} of ${total}`, actual: `${found} of ${total}` + (o.missing !== undefined && f < 1 ? `; missing ${short(o.missing)}` : ''), impact: o.impact, note: o.note })
        return status === 'pass'
      },
      na(feature: string, note: string) {
        r.add({ ...base, feature, status: 'na', note })
      },
      fail(feature: string, actual: unknown, o: { impact?: number; note?: string; expected?: unknown } = {}) {
        r.add({ ...base, feature, status: 'fail', actual: short(actual), expected: o.expected === undefined ? undefined : short(o.expected), impact: o.impact, note: o.note })
      },
    }
  }

  /** Writes the results; checks of files not in this run (QA_ONLY) are kept from the last run. */
  save() {
    mkdirSync(RESULTS, { recursive: true })
    const f = join(RESULTS, `${this.family}-${this.phase}.json`)
    const mine = new Set(this.checks.map((c) => c.file))
    const old: Check[] = existsSync(f) ? (JSON.parse(readFileSync(f, 'utf8')) as Check[]).filter((c) => !mine.has(c.file)) : []
    writeFileSync(f, JSON.stringify([...old, ...this.checks], null, 1))
  }
}

export const normText = (s: string) =>
  s
    .normalize('NFC')
    .replace(/[\u00a0\u2007\u202f\t]/g, ' ')
    .replace(/[\u200b-\u200f\u2060\ufeff\u00ad]/g, '')
    .replace(/[„“”«»]/g, '"')
    .replace(/[‚‘’]/g, "'")
    .replace(/\s+/g, ' ')
    .trim()

/** Words that appear in a but not in b (bag of words, order ignored). */
export function missingWords(a: string, b: string) {
  const bag = new Map<string, number>()
  const words = (s: string) => normText(s).toLowerCase().split(/[\s.,;:!?()[\]{}"'|/\\*_#=<>+-]+/).filter((w) => w.length > 1)
  for (const w of words(b)) bag.set(w, (bag.get(w) ?? 0) + 1)
  const out: string[] = []
  for (const w of words(a)) {
    const n = bag.get(w) ?? 0
    if (n > 0) bag.set(w, n - 1)
    else out.push(w)
  }
  return { missing: out, total: words(a).length }
}

/** Stable shard of a file (by name), so adding a corpus file does not move the others. */
export function shardOf(name: string, n: number) {
  let h = 0
  for (const ch of name) h = (h * 31 + ch.charCodeAt(0)) >>> 0
  return h % n
}

export function ab(b: Uint8Array | Buffer): ArrayBuffer {
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer
}

export function writeOut(rel: string, data: Uint8Array | string) {
  const p = join(OUT, rel)
  mkdirSync(join(p, '..'), { recursive: true })
  writeFileSync(p, data)
  return p
}
