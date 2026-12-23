// Same faults as the editor runs, but no key rotation (so a rotation failure
// does not hide other problems). Member removal stays.
import { expect, it } from 'vitest'
import { runChaos, summary } from '../src/chaos'
import { seedFromEnv } from '../src/rng'
import { quick } from './env'

for (const [app, seed] of [['slides', 1101], ['sheets', 2102]] as const) {
  it(`chaos ${app} without rotation`, async () => {
    const q = quick()
    const res = await runChaos({ app, seed: seedFromEnv(`SEED_NR_${app.toUpperCase()}`, seed), clients: q ? 6 : 10, durationMs: q ? 25_000 : 300_000, fixed: [{ at: 0.5, kind: 'revoke' }], label: `${app}-norotate-${seed}` })
    console.log(summary(res))
    expect(res.failures).toEqual([])
  })
}
