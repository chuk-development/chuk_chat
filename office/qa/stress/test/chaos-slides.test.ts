import { expect, it } from 'vitest'
import { runChaos, summary } from '../src/chaos'
import { seedFromEnv } from '../src/rng'
import { quick } from './env'

it('chaos slides', async () => {
  const q = quick()
  const res = await runChaos({ app: 'slides', seed: seedFromEnv('SEED_SLIDES', 1001), clients: q ? 6 : 10, durationMs: q ? 25_000 : 300_000, fixed: [{ at: 0.4, kind: 'revoke' }, { at: 0.65, kind: 'rotate' }] })
  console.log(summary(res))
  expect(res.failures).toEqual([])
})
