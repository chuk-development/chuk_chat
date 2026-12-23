import { expect, it } from 'vitest'
import { runChaos, summary } from '../src/chaos'
import { seedFromEnv } from '../src/rng'
import { quick } from './env'

it('chaos sheets', async () => {
  const q = quick()
  const res = await runChaos({ app: 'sheets', seed: seedFromEnv('SEED_SHEETS', 2002), clients: q ? 6 : 10, durationMs: q ? 25_000 : 300_000, fixed: [{ at: 0.4, kind: 'revoke' }, { at: 0.65, kind: 'rotate' }] })
  console.log(summary(res))
  expect(res.failures).toEqual([])
})
