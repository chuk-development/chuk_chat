/*
 * Starts what the probes need, each on a random free port:
 *  - an e2e-mode build of office/app (test hooks on) in _scratch/office/qa/parity/dist,
 *  - a real @office/server with its own data folder,
 *  - vite preview serving that build.
 * Used by global-setup.ts and by `node services.mjs` (keeps running, for probe work).
 */
import { spawn, spawnSync } from 'node:child_process'
import fs from 'node:fs'
import net from 'node:net'
import path from 'node:path'

const HERE = import.meta.dirname
export const ROOT = path.resolve(HERE, '../../..')
export const APP = path.resolve(HERE, '../../app')
export const SERVER = path.resolve(HERE, '../../server')
export const SCRATCH = path.join(ROOT, '_scratch/office/qa/parity')
export const DIST = path.join(SCRATCH, 'dist')

export const freePort = () =>
  new Promise((resolve, reject) => {
    const s = net.createServer()
    s.once('error', reject)
    s.listen(0, '127.0.0.1', () => {
      const port = s.address().port
      s.close(() => resolve(port))
    })
  })

async function waitHttp(url, proc, what, ms = 60_000) {
  const until = Date.now() + ms
  for (;;) {
    try {
      const r = await fetch(url)
      if (r.ok) return
    } catch {
      /* not up yet */
    }
    if (proc.exitCode != null) throw new Error(`${what} exited (${proc.exitCode})`)
    if (Date.now() > until) throw new Error(`${what} did not start`)
    await new Promise((r) => setTimeout(r, 250))
  }
}

/** Build the newest app in e2e mode. Retries once (another agent may be mid-edit). */
export function build() {
  for (let attempt = 1; attempt <= 3; attempt++) {
    const r = spawnSync('npx', ['vite', 'build', '--mode', 'e2e', '--outDir', DIST, '--emptyOutDir', '--bypass-lock'], { cwd: APP, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
    fs.mkdirSync(SCRATCH, { recursive: true })
    fs.writeFileSync(path.join(SCRATCH, 'build.log'), (r.stdout ?? '') + (r.stderr ?? ''))
    if (r.status === 0) return
    console.log(`[parity] build failed (attempt ${attempt}), see ${SCRATCH}/build.log`)
    spawnSync('sleep', ['20'])
  }
  throw new Error('app build failed 3 times')
}

export async function start({ doBuild = true, write = false } = {}) {
  if (doBuild || !fs.existsSync(path.join(DIST, 'index.html'))) build()
  const procs = []
  const sport = await freePort()
  const data = path.join(SCRATCH, 'data', String(Date.now()))
  fs.mkdirSync(data, { recursive: true })
  const env = {
    ...process.env,
    PORT: String(sport),
    HOST: '127.0.0.1',
    DATA_DIR: data,
    LOG_LEVEL: 'warn',
    RATE_CREATE_PER_HOUR: '100000',
    RATE_HTTP_PER_MIN: '100000',
    RATE_MSG_PER_SEC: '100000',
    RATE_MSG_BURST: '100000',
    MAX_CONN_PER_IP: '10000',
    HELLO_FAIL_PER_MIN: '10000',
    PW_FAIL_PER_DOC_IP: '1000',
    PW_FAIL_PER_DOC: '1000',
  }
  const srv = spawn(path.join(SERVER, 'node_modules/.bin/tsx'), ['src/main.ts'], { cwd: SERVER, env, stdio: ['ignore', 'pipe', 'pipe'] })
  const log = fs.createWriteStream(path.join(data, 'server.log'))
  srv.stdout.pipe(log)
  srv.stderr.pipe(log)
  procs.push(srv)
  await waitHttp(`http://127.0.0.1:${sport}/health`, srv, 'office server', 180_000)

  const aport = await freePort()
  const prev = spawn(path.join(APP, 'node_modules/.bin/vite'), ['preview', '--outDir', DIST, '--host', '127.0.0.1', '--port', String(aport), '--strictPort', '--bypass-lock'], { cwd: APP, stdio: ['ignore', 'pipe', 'pipe'] })
  const plog = fs.createWriteStream(path.join(data, 'preview.log'))
  prev.stdout.pipe(plog)
  prev.stderr.pipe(plog)
  procs.push(prev)
  await waitHttp(`http://127.0.0.1:${aport}/`, prev, 'vite preview', 180_000)

  const info = { base: `http://127.0.0.1:${aport}`, server: `ws://127.0.0.1:${sport}`, data }
  if (write) fs.writeFileSync(path.join(SCRATCH, 'services.json'), JSON.stringify(info, null, 2))
  const stop = async () => {
    for (const p of procs) p.kill('SIGTERM')
    await new Promise((r) => setTimeout(r, 300))
  }
  return { ...info, stop }
}

if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(import.meta.filename)) {
  const s = await start({ doBuild: !process.env.PARITY_NO_BUILD, write: true })
  console.log(JSON.stringify({ base: s.base, server: s.server, data: s.data }))
  const bye = () => void s.stop().then(() => process.exit(0))
  process.on('SIGINT', bye)
  process.on('SIGTERM', bye)
  setInterval(() => {}, 1 << 30)
}
