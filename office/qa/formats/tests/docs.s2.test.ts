// Docs import/export matrix, shard 2 of 3 (shards run in parallel forks).
import { afterAll, describe, it } from 'vitest'
import { manifest, Recorder, shardOf } from './lib/record'
import { runDocsFile, saveArtifacts, type DocsArtifact } from './lib/docs'

const only = process.env.QA_ONLY ? new RegExp(process.env.QA_ONLY) : null
const files = manifest('docs').filter((m) => shardOf(m.name, 3) === 2 && (!only || only.test(m.name)))
const rec = new Recorder('docs', 'shard2')
const artifacts: DocsArtifact[] = []

describe('docs shard 2', () => {
  afterAll(() => {
    rec.save()
    saveArtifacts('s2', artifacts)
  })
  for (const m of files) it(m.name, () => runDocsFile(m, rec, artifacts))
  if (!files.length) it('no files', () => {})
})
