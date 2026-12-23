/*
 * Starts a real @office/server on a random free port with its own data
 * folder for the whole run. Tests point the app at it with
 * window.__chukOfficeServer (helpers.ts). Teardown stops it.
 */
import { spawn, type ChildProcess } from 'node:child_process'
import fs from 'node:fs'
import net from 'node:net'
import path from 'node:path'

const freePort = () =>
  new Promise<number>((resolve, reject) => {
    const s = net.createServer()
    s.once('error', reject)
    s.listen(0, '127.0.0.1', () => {
      const port = (s.address() as net.AddressInfo).port
      s.close(() => resolve(port))
    })
  })

export default async function globalSetup() {
  const port = await freePort()
  const data = path.resolve(import.meta.dirname, `../../../_scratch/office/integration/e2e-data/${Date.now()}`)
  fs.mkdirSync(data, { recursive: true })
  // OFFICE_SYNC_ROOT (see vite.config.ts): its sibling "server" folder is used too.
  const serverDir = process.env.OFFICE_SYNC_ROOT ? path.resolve(process.env.OFFICE_SYNC_ROOT, '../server') : path.resolve(import.meta.dirname, '../../server')
  const env = {
    ...process.env,
    PORT: String(port),
    HOST: '127.0.0.1',
    DATA_DIR: data,
    LOG_LEVEL: 'warn',
    // Many browser contexts from one IP: raise the per-IP limits for the test run.
    RATE_CREATE_PER_HOUR: '100000',
    RATE_HTTP_PER_MIN: '100000',
    RATE_MSG_PER_SEC: '100000',
    RATE_MSG_BURST: '100000',
    MAX_CONN_PER_IP: '10000',
    HELLO_FAIL_PER_MIN: '10000',
    PW_FAIL_PER_DOC_IP: '1000',
    PW_FAIL_PER_DOC: '1000',
  }
  const proc: ChildProcess = spawn(path.join(serverDir, 'node_modules/.bin/tsx'), ['src/main.ts'], { cwd: serverDir, env, stdio: ['ignore', 'pipe', 'pipe'] })
  const log = fs.createWriteStream(path.join(data, 'server.log'))
  proc.stdout?.pipe(log)
  proc.stderr?.pipe(log)
  const until = Date.now() + 180_000
  for (;;) {
    try {
      const r = await fetch(`http://127.0.0.1:${port}/health`)
      if (r.ok) break
    } catch {
      /* not up yet */
    }
    if (proc.exitCode != null) throw new Error(`office server exited (${proc.exitCode}), see ${data}/server.log`)
    if (Date.now() > until) throw new Error('office server did not start')
    await new Promise((r) => setTimeout(r, 200))
  }
  process.env.OFFICE_E2E_SERVER = `ws://127.0.0.1:${port}`
  process.env.OFFICE_E2E_DATA = data
  return async () => {
    proc.kill('SIGTERM')
    await new Promise((r) => setTimeout(r, 300))
  }
}
