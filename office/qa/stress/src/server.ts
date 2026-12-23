/*
 * A real @office/server as its own Node process: bundled fresh from
 * office/server/src (so every run tests the newest code), started on a
 * random free port with its own data folder, restartable on the same port,
 * killable with SIGKILL. Samples RSS and CPU from /proc.
 */
import { spawn, type ChildProcess } from 'node:child_process'
import fs from 'node:fs'
import net from 'node:net'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { build } from 'esbuild'

export const ROOT = path.resolve(fileURLToPath(new URL('.', import.meta.url)), '..')
export const OFFICE = path.resolve(ROOT, '../..')
export const SCRATCH = path.resolve(OFFICE, '../_scratch/office/qa/stress')
fs.mkdirSync(SCRATCH, { recursive: true })

let bundled: Promise<string> | null = null
/** esbuild bundle of office/server/src/main.ts into our scratch folder (once per process). */
export function bundleServer(): Promise<string> {
  bundled ??= (async () => {
    const out = path.join(SCRATCH, 'build', `server-${process.pid}.mjs`)
    await build({
      absWorkingDir: path.join(OFFICE, 'server'),
      entryPoints: ['src/main.ts'],
      bundle: true,
      platform: 'node',
      target: 'node22',
      format: 'esm',
      outfile: out,
      tsconfig: 'tsconfig.json',
      banner: { js: "import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);" },
      logLevel: 'silent',
    })
    return out
  })()
  return bundled
}

export function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const s = net.createServer()
    s.once('error', reject)
    s.listen(0, '127.0.0.1', () => {
      const port = (s.address() as net.AddressInfo).port
      s.close(() => resolve(port))
    })
  })
}

/** Limits raised for many test clients from one IP (like office/app/e2e/global-setup.ts). */
export const MANY_CLIENTS_ENV: Record<string, string> = {
  RATE_CREATE_PER_HOUR: '1000000',
  RATE_HTTP_PER_MIN: '1000000',
  RATE_MSG_PER_SEC: '1000000',
  RATE_MSG_BURST: '1000000',
  RATE_BYTES_PER_SEC: '1000000000',
  RATE_BYTES_BURST: '1000000000',
  MAX_CONN_PER_IP: '100000',
  HELLO_FAIL_PER_MIN: '100000',
  MAX_PRE_HELLO_PER_IP: '100000',
  PW_FAIL_PER_DOC_IP: '100000',
  PW_FAIL_PER_DOC: '100000',
}

export interface Sample {
  t: number
  rssMB: number
  cpuPct: number
}

let dirN = 0
export class ServerProc {
  port = 0
  proc: ChildProcess | null = null
  readonly dataDir: string
  /** Unexpected exits (crashes): code, signal, last log lines. */
  readonly crashes: { at: number; code: number | null; signal: string | null; tail: string }[] = []
  readonly samples: Sample[] = []
  readonly starts: number[] = []
  private logTail: string[] = []
  private expectExit = false
  private sampler: NodeJS.Timeout | null = null
  private lastCpu: { t: number; ticks: number } | null = null
  private logFile: fs.WriteStream

  constructor(
    readonly name: string,
    readonly env: Record<string, string> = {},
  ) {
    this.dataDir = path.join(SCRATCH, 'data', `${name}-${process.pid}-${Date.now()}-${dirN++}`)
    fs.mkdirSync(this.dataDir, { recursive: true })
    this.logFile = fs.createWriteStream(path.join(this.dataDir, 'server.log'), { flags: 'a' })
  }

  get url() {
    return `http://127.0.0.1:${this.port}`
  }
  get pid() {
    return this.proc?.pid ?? 0
  }
  get alive() {
    return !!this.proc && this.proc.exitCode === null && this.proc.signalCode === null
  }

  async start(): Promise<void> {
    const file = await bundleServer()
    if (!this.port) this.port = await freePort()
    this.expectExit = false
    const proc = spawn(process.execPath, ['--disable-warning=ExperimentalWarning', '--max-old-space-size=2048', file], {
      env: { PATH: process.env.PATH ?? '', HOME: process.env.HOME ?? '', PORT: String(this.port), HOST: '127.0.0.1', DATA_DIR: this.dataDir, LOG_LEVEL: 'warn', ...this.env },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    this.proc = proc
    // no orphan servers when a test runner kills this worker
    const reap = () => proc.kill('SIGKILL')
    process.once('exit', reap)
    proc.once('exit', () => process.off('exit', reap))
    const onData = (b: Buffer) => {
      this.logFile.write(b)
      for (const line of b.toString().split('\n')) if (line) this.logTail.push(line)
      if (this.logTail.length > 40) this.logTail.splice(0, this.logTail.length - 40)
    }
    proc.stdout!.on('data', onData)
    proc.stderr!.on('data', onData)
    proc.on('exit', (code, signal) => {
      if (!this.expectExit) this.crashes.push({ at: Date.now(), code, signal, tail: this.logTail.slice(-15).join('\n') })
    })
    const until = Date.now() + 30_000
    for (;;) {
      try {
        const r = await fetch(`${this.url}/health`)
        if (r.ok) break
      } catch {
        /* not up yet */
      }
      if (proc.exitCode !== null) throw new Error(`server exited (${proc.exitCode}): ${this.logTail.join('\n')}`)
      if (Date.now() > until) throw new Error('server did not start')
      await new Promise((r) => setTimeout(r, 50))
    }
    this.starts.push(Date.now())
    this.lastCpu = null
    if (!this.sampler) {
      this.sampler = setInterval(() => this.sample(), 1000)
      this.sampler.unref()
    }
  }

  /** Graceful (SIGTERM) or hard (SIGKILL) stop. */
  async stop(signal: 'SIGTERM' | 'SIGKILL' = 'SIGTERM'): Promise<void> {
    const p = this.proc
    if (!p || p.exitCode !== null || p.signalCode !== null) return
    this.expectExit = true
    const exited = new Promise<void>((r) => p.once('exit', () => r()))
    p.kill(signal)
    const t = setTimeout(() => p.kill('SIGKILL'), 20_000)
    await exited
    clearTimeout(t)
  }

  async restart(signal: 'SIGTERM' | 'SIGKILL' = 'SIGTERM', downMs = 0): Promise<void> {
    await this.stop(signal)
    if (downMs) await new Promise((r) => setTimeout(r, downMs))
    await this.start()
  }

  async close(): Promise<void> {
    if (this.sampler) clearInterval(this.sampler)
    this.sampler = null
    await this.stop('SIGTERM')
    this.logFile.end()
  }

  /** Current RSS (MB) and CPU since the last sample (% of one core). */
  sample(): Sample | null {
    const pid = this.pid
    if (!pid || !this.alive) return null
    try {
      const status = fs.readFileSync(`/proc/${pid}/status`, 'utf8')
      const rssKb = Number(/VmRSS:\s+(\d+)/.exec(status)?.[1] ?? 0)
      const stat = fs.readFileSync(`/proc/${pid}/stat`, 'utf8')
      const f = stat.slice(stat.lastIndexOf(')') + 2).split(' ')
      const ticks = Number(f[11]) + Number(f[12])
      const now = Date.now()
      let cpuPct = 0
      if (this.lastCpu) cpuPct = ((ticks - this.lastCpu.ticks) / 100 / ((now - this.lastCpu.t) / 1000)) * 100
      this.lastCpu = { t: now, ticks }
      const s = { t: now, rssMB: Math.round(rssKb / 102.4) / 10, cpuPct: Number.isFinite(cpuPct) ? Math.round(cpuPct) : 0 }
      this.samples.push(s)
      return s
    } catch {
      return null
    }
  }

  /** SQLite file + WAL + blobs in bytes. */
  diskBytes(): number {
    let n = 0
    const walk = (d: string) => {
      for (const f of fs.readdirSync(d, { withFileTypes: true })) {
        const p = path.join(d, f.name)
        if (f.isDirectory()) walk(p)
        else if (!f.name.endsWith('.log')) n += fs.statSync(p).size
      }
    }
    walk(this.dataDir)
    return n
  }

  async metrics(): Promise<Record<string, number>> {
    const r = await fetch(`${this.url}/metrics`)
    const out: Record<string, number> = {}
    for (const line of (await r.text()).split('\n')) {
      const m = /^([a-z_]+)(?:\{[^}]*\})?\s+([\d.e+-]+)$/.exec(line)
      if (m) out[m[1]] = (out[m[1]] ?? 0) + Number(m[2])
    }
    return out
  }

  tail(): string {
    return this.logTail.join('\n')
  }

  peakRss(): number {
    return this.samples.reduce((m, s) => Math.max(m, s.rssMB), 0)
  }
}
