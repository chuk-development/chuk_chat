/** Small seeded PRNG (mulberry32) so a failing run can be replayed with the same seed. */
export type Rng = {
  (): number
  int(n: number): number
  pick<T>(a: readonly T[]): T
  chance(p: number): boolean
  range(lo: number, hi: number): number
  seed: number
}

export function rng(seed: number): Rng {
  let s = seed >>> 0
  const f = (() => {
    s = (s + 0x6d2b79f5) >>> 0
    let t = s
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }) as Rng
  f.int = (n) => Math.floor(f() * n)
  f.pick = (a) => a[Math.floor(f() * a.length)]
  f.chance = (p) => f() < p
  f.range = (lo, hi) => lo + f() * (hi - lo)
  f.seed = seed
  return f
}

export function seedFromEnv(name: string, fallback?: number): number {
  const v = process.env[name] ?? process.env.STRESS_SEED
  if (v) return Number(v) >>> 0
  return fallback ?? (Math.random() * 2 ** 32) >>> 0
}
