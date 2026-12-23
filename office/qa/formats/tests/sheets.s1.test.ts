// Sheets import/export matrix, shard 1 of 2.
import { afterAll, beforeAll, describe, it } from 'vitest'
import { manifest, Recorder, shardOf } from './lib/record'
import { loReference, runSheetsFile, warmUp, type SheetsArtifact } from './lib/sheets'
import { writeOut } from './lib/record'

const only = process.env.QA_ONLY ? new RegExp(process.env.QA_ONLY) : null
const files = manifest('sheets').filter((m) => shardOf(m.name, 2) === 1 && (!only || only.test(m.name)))
const rec = new Recorder('sheets', 'shard1')
const artifacts: SheetsArtifact[] = []
let lo = new Map<string, string[]>()

describe('sheets shard 1', () => {
  beforeAll(async () => {
    lo = await loReference(files.filter((m) => m.format !== 'csv').map((m) => m.file))
    await warmUp()
  })
  afterAll(() => {
    rec.save()
    writeOut('sheets-artifacts-s1.json', JSON.stringify(artifacts, null, 1))
  })
  for (const m of files) it(m.name, () => runSheetsFile(m, rec, artifacts, lo), /big/.test(m.name) ? 2400000 : 600000)
  if (!files.length) it('no files', () => {})
})
