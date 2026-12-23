import { expect, it } from 'vitest'
import { installDom } from '../src/dom'
import { runChaos, summary } from '../src/chaos'
import { seedFromEnv } from '../src/rng'
import { quick } from './env'

it('chaos docs', async () => {
  await installDom()
  const q = quick()
  const res = await runChaos({ app: 'docs', seed: seedFromEnv('SEED_DOCS', 3003), clients: q ? 5 : 8, durationMs: q ? 25_000 : 300_000, fixed: [{ at: 0.4, kind: 'revoke' }, { at: 0.65, kind: 'rotate' }], opMs: 300 })
  console.log(summary(res))
  expect(res.failures).toEqual([])
}, 1_800_000)
