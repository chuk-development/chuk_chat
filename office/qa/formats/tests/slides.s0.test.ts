// Slides import/export matrix (pptx in Node; PDF/PNG in e2e/slides.spec.ts).
import { afterAll, describe, it } from 'vitest'
import { manifest, Recorder, writeOut } from './lib/record'
import { runSlidesFile, type SlidesArtifact } from './lib/slides'

const only = process.env.QA_ONLY ? new RegExp(process.env.QA_ONLY) : null
const files = manifest('slides').filter((m) => !only || only.test(m.name))
const rec = new Recorder('slides', 'node')
const artifacts: SlidesArtifact[] = []

describe('slides', () => {
  afterAll(() => {
    rec.save()
    writeOut('slides-artifacts.json', JSON.stringify(artifacts, null, 1))
  })
  for (const m of files) it(m.name, () => runSlidesFile(m, rec, artifacts))
})
