// Docs import/export matrix, shard 0 of 3 (shards run in parallel forks).
import { afterAll, describe, it } from 'vitest'
import { manifest, Recorder, shardOf } from './lib/record'
import { runDocsFile, saveArtifacts, type DocsArtifact } from './lib/docs'

const only = process.env.QA_ONLY ? new RegExp(process.env.QA_ONLY) : null
const files = manifest('docs').filter((m) => shardOf(m.name, 3) === 0 && (!only || only.test(m.name)))
const rec = new Recorder('docs', 'shard0')
const artifacts: DocsArtifact[] = []

describe('docs shard 0', () => {
  afterAll(() => {
    rec.save()
    saveArtifacts('s0', artifacts)
  })
  for (const m of files) it(m.name, () => runDocsFile(m, rec, artifacts))
  if (!files.length) it('no files', () => {})
})
