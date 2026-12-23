import { writeReport } from './reporter.ts'
import fs from 'node:fs'
import path from 'node:path'
const dir = path.resolve(import.meta.dirname, '../../../_scratch/office/qa/parity/results')
const rows = fs.readdirSync(dir).filter((f) => f.endsWith('.json')).sort().flatMap((f) => JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8')))
console.log(writeReport(rows, 'Merged from the full run of 2026-12-23 20:43 UTC and a partial re-run (docs text, AI view link); rows of tests whose re-run died (preview server gone) were rebuilt from the run log (recover.py).'))
