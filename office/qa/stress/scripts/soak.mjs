// Long runs: chaos (5 min per editor, 8-10 clients), fuzz (5x scale, 3000
// connections), soak (50 docs x 5 clients x 15 min), UI chaos (180 s per
// editor). Everything at nice 10. Results: _scratch/office/qa/stress/results.
import { spawnSync } from 'node:child_process'
const env = { ...process.env, STRESS_LONG: '1' }
const steps = [
  ['npx', ['vitest', 'run', 'test/chaos-slides.test.ts', 'test/chaos-sheets.test.ts', 'test/chaos-docs.test.ts']],
  ['npx', ['vitest', 'run', 'test/fuzz.test.ts']],
  ['npx', ['vitest', 'run', 'test/load.test.ts']],
  ['npx', ['playwright', 'test', '--config', 'ui/playwright.config.ts']],
]
let failed = 0
for (const [cmd, args] of steps) {
  console.log(`\n=== ${cmd} ${args.join(' ')}`)
  const r = spawnSync('nice', ['-n', '10', cmd, ...args], { stdio: 'inherit', env })
  if (r.status !== 0) failed++
}
process.exit(failed ? 1 : 0)
