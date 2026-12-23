import fs from 'node:fs'
import path from 'node:path'

import { defineConfig } from '@playwright/test'

// Browser profiles and artifacts go to the scratch folder, not /tmp (a full tmpfs on this
// machine broke Chrome on 2026-12-23). Workers and browsers inherit TMPDIR.
const tmp = path.resolve(import.meta.dirname, '../../../_scratch/office/qa/parity/tmp')
fs.mkdirSync(tmp, { recursive: true })
process.env.TMPDIR = tmp

// Headless system Chrome only. At most 4 browser contexts at once (other agents test too):
// 4 workers, and the two-user probes keep their own count low (see probes/lib.ts).
export default defineConfig({
  testDir: './probes',
  globalSetup: './global-setup.ts',
  timeout: 45 * 60_000,
  expect: { timeout: 10_000 },
  fullyParallel: true,
  workers: Number(process.env.PARITY_WORKERS ?? 3),
  retries: 0,
  reporter: [['list'], ['./reporter.ts']],
  outputDir: '../../../_scratch/office/qa/parity/test-results',
  use: {
    channel: 'chrome',
    headless: true,
    viewport: { width: 1440, height: 900 },
    deviceScaleFactor: 1,
    locale: 'de-DE',
    timezoneId: 'Europe/Berlin',
    permissions: ['clipboard-read', 'clipboard-write'],
    actionTimeout: 20_000,
  },
})
