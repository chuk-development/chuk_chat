#!/usr/bin/env node
// One command for local work: the blind relay (office/server) on 8787 and the
// app (Vite) on 5180. Ctrl+C stops both. Data of the local server:
// _scratch/office/integration/dev-data (never the real data folder).
import { spawn } from 'node:child_process'
import net from 'node:net'
import path from 'node:path'

const here = path.dirname(new URL(import.meta.url).pathname)
const app = path.resolve(here, '..')
const server = process.env.OFFICE_SYNC_ROOT ? path.resolve(process.env.OFFICE_SYNC_ROOT, '../server') : path.resolve(app, '../server')
const data = process.env.OFFICE_DATA_DIR ? path.resolve(process.env.OFFICE_DATA_DIR) : path.resolve(app, '../../_scratch/office/integration/dev-data')
const free = (p) => new Promise((res) => {
  const s = net.createServer().once('error', () => res(false)).once('listening', () => s.close(() => res(true))).listen(p, '127.0.0.1')
})
let port = Number(process.env.OFFICE_SERVER_PORT ?? 8787)
if (!(await free(port))) {
  const want = port
  while (!(await free(++port)));
  console.log(`[dev:all] Port ${want} ist belegt, der Server nimmt ${port}.`)
}

const procs = []
function run(name, cmd, args, opts) {
  const p = spawn(cmd, args, { stdio: ['ignore', 'pipe', 'pipe'], ...opts })
  const tag = (s) => s.toString().split('\n').filter(Boolean).map((l) => `[${name}] ${l}`).join('\n') + '\n'
  p.stdout.on('data', (d) => process.stdout.write(tag(d)))
  p.stderr.on('data', (d) => process.stderr.write(tag(d)))
  p.on('exit', (code) => {
    console.log(`[${name}] beendet (${code})`)
    stop(code ?? 0)
  })
  procs.push(p)
  return p
}

let stopping = false
function stop(code = 0) {
  if (stopping) return
  stopping = true
  for (const p of procs) if (p.exitCode == null) p.kill('SIGTERM')
  setTimeout(() => process.exit(code), 500)
}
process.on('SIGINT', () => stop(0))
process.on('SIGTERM', () => stop(0))

run('server', 'npx', ['tsx', 'src/main.ts'], { cwd: server, env: { ...process.env, PORT: port, HOST: '127.0.0.1', DATA_DIR: data } })
run('app', 'npx', ['vite', '--port', '5180', '--strictPort'], { cwd: app, env: { ...process.env, VITE_OFFICE_SERVER: `ws://localhost:${port}` } })
console.log(`Chuk Office: http://localhost:5180  (Server ws://localhost:${port}, Daten ${data})`)
