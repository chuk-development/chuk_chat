/*
 * Global setup: newest e2e build of office/app, a real office server and a
 * preview server, each on a random free port (services.mjs). PARITY_REUSE=1
 * uses the services a running `node services.mjs` wrote to services.json.
 * PARITY_NO_BUILD=1 skips the build (uses the last one).
 */
import fs from 'node:fs'
import path from 'node:path'

import { SCRATCH, start } from './services.mjs'

export default async function globalSetup() {
  const results = path.join(SCRATCH, 'results')
  if (!process.env.PARITY_KEEP_RESULTS) fs.rmSync(results, { recursive: true, force: true })
  fs.mkdirSync(results, { recursive: true })
  if (process.env.PARITY_REUSE) {
    const info = JSON.parse(fs.readFileSync(path.join(SCRATCH, 'services.json'), 'utf8'))
    process.env.PARITY_BASE = info.base
    process.env.PARITY_SERVER = info.server
    process.env.PARITY_DATA = info.data
    return async () => {}
  }
  const s = await start({ doBuild: !process.env.PARITY_NO_BUILD })
  process.env.PARITY_BASE = s.base
  process.env.PARITY_SERVER = s.server
  process.env.PARITY_DATA = s.data
  return async () => {
    await s.stop()
  }
}
