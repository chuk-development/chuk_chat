// npm test: corpus -> import/export tests (Vitest) -> browser exports
// (Playwright, headless system Chrome) -> LibreOffice comparison -> MATRIX.md.
// Options: --corpus-only, --no-corpus (reuse the corpus), --strict (exit 1
// when a check failed), QA_ONLY=<regex> limits the files.
import { spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, renameSync } from 'node:fs'
import { join } from 'node:path'
import { CORPUS, QA, RESULTS, SCRATCH } from './lo.mjs'

const args = new Set(process.argv.slice(2))
const env = { ...process.env, DISPLAY: '', WAYLAND_DISPLAY: '', VITE_CONFIG_NATIVE_IGNORE_WARNING: 'true' }
const step = (name, cmd, argv) => {
  console.log(`\n=== ${name}`)
  const t = Date.now()
  const r = spawnSync(cmd, argv, { cwd: QA, env, stdio: 'inherit' })
  console.log(`=== ${name}: exit ${r.status} (${Math.round((Date.now() - t) / 1000)} s)`)
  return r.status
}

if (!args.has('--no-corpus') || !existsSync(join(CORPUS, 'manifest.json'))) {
  if (step('corpus', 'node', ['scripts/corpus.mjs']) !== 0) {
    console.error('corpus failed: stop')
    process.exit(2)
  }
}
if (args.has('--corpus-only')) process.exit(0)

// Old results of a previous run would mix with this one.
mkdirSync(RESULTS, { recursive: true })
const old = join(SCRATCH, 'results-previous')
mkdirSync(old, { recursive: true })
for (const f of readdirSync(RESULTS)) renameSync(join(RESULTS, f), join(old, f))

const unit = step('import/export (vitest: docs, sheets, slides)', 'npx', ['vitest', 'run', '--project', 'docs', '--project', 'sheets', '--project', 'slides'])
const e2e = step('browser exports (playwright)', 'npx', ['playwright', 'test'])
const cmp = step('LibreOffice comparison (vitest: compare)', 'npx', ['vitest', 'run', '--project', 'compare'])
step('matrix', 'node', ['scripts/matrix.mjs'])

const harness = [unit, e2e, cmp].some((s) => s !== 0)
if (harness) console.log('\nA harness step exited non-zero (see above); MATRIX.md has what ran.')
if (args.has('--strict')) {
  const { readFileSync } = await import('node:fs')
  const failed = readdirSync(RESULTS).flatMap((f) => JSON.parse(readFileSync(join(RESULTS, f), 'utf8'))).filter((c) => c.status === 'fail').length
  process.exit(failed || harness ? 1 : 0)
}
process.exit(0)
