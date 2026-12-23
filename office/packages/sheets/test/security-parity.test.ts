// The shared security module is copied into docs, sheets and slides (no shared package).
// This test keeps the three copies identical.
import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..')
const FILES = ['url', 'limits', 'zip', 'image', 'svg', 'index']
const PKGS = ['docs', 'sheets', 'slides']

describe('security module parity', () => {
  for (const f of FILES) {
    it(`src/security/${f}.ts is the same in ${PKGS.join(', ')}`, () => {
      const texts = PKGS.map((p) => readFileSync(join(ROOT, p, 'src', 'security', `${f}.ts`), 'utf8'))
      for (const t of texts) expect(t).toBe(texts[0])
    })
  }
  it('the malicious payloads are the same', () => {
    const texts = PKGS.map((p) => readFileSync(join(ROOT, p, 'test', 'fixtures', 'malicious', 'payloads.mjs'), 'utf8'))
    for (const t of texts) expect(t).toBe(texts[0])
  })
})
