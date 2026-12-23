import { expect, it } from 'vitest'
import { runFuzz } from '../src/fuzz'
import { seedFromEnv } from '../src/rng'
import { quick } from './env'

it('protocol fuzz', async () => {
  const q = quick()
  const res = await runFuzz({ seed: seedFromEnv('SEED_FUZZ', 4242), scale: q ? 0.3 : 5, connections: q ? 300 : 3000 })
  const fs = await import('node:fs')
  const { SCRATCH } = await import('../src/server')
  fs.mkdirSync(`${SCRATCH}/results`, { recursive: true })
  fs.writeFileSync(`${SCRATCH}/results/fuzz-${q ? 'quick' : 'long'}-${res.seed}.json`, JSON.stringify(res, null, 2))
  for (const p of res.phases) console.log(JSON.stringify(p))
  for (const f of res.findings) console.log('FINDING', JSON.stringify(f))
  expect(res.crashes).toBe(0)
  expect(res.findings.filter((f) => f.severity === 'critical' || f.severity === 'high')).toEqual([])
}, 1_800_000)
