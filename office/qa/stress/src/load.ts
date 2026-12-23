/*
 * Load / soak: D documents × C clients for T minutes against one server
 * process. Clients live in W worker processes (bundled from loadWorker.ts),
 * so the client side does not share one thread. Measures update delivery
 * latency (p50/p95/p99 per minute and overall), server RSS and CPU, SQLite
 * size growth, snapshots (compaction), errors and integrity events.
 */
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { build } from 'esbuild'
import { createDocument } from '../../../packages/sync/src/index'
import { MANY_CLIENTS_ENV, OFFICE, ROOT, SCRATCH, ServerProc } from './server'

export interface LoadOptions {
  docs: number
  clients: number
  minutes: number
  workers?: number
  everyMs?: number
  textBytes?: number
  compactEvery?: number
  label?: string
  serverEnv?: Record<string, string>
}

export interface LoadResult {
  label: string
  docs: number
  clients: number
  minutes: number
  writes: number
  deliveries: number
  expectedDeliveries: number
  latencyMs: { p50: number; p95: number; p99: number; max: number; n: number }
  perMinute: { minute: number; p50: number; p95: number; deliveries: number; serverRssMB: number; serverCpuPct: number; dbMB: number; clientsRssMB: number }[]
  server: { rssStartMB: number; rssPeakMB: number; rssEndMB: number; cpuAvgPct: number; dbStartMB: number; dbEndMB: number; crashes: number; metrics: Record<string, number> }
  errors: Record<string, number>
  integrity: Record<string, number>
  snapshotsByClients: number
  rateLimited: number
  unequalDocs: number
  /** Time after the last write until every document was equal on all its clients. */
  settleMs: number
  /** createDocument calls that failed with a network error and were retried. */
  httpRetries: number
  workerFatal: string[]
}

const pct = (a: number[], p: number) => {
  if (!a.length) return 0
  const s = [...a].sort((x, y) => x - y)
  return s[Math.min(s.length - 1, Math.floor((p / 100) * s.length))]
}

let workerFile: Promise<string> | null = null
function bundleWorker(): Promise<string> {
  workerFile ??= (async () => {
    const out = path.join(SCRATCH, 'build', `load-worker-${process.pid}.mjs`)
    await build({
      entryPoints: [path.join(ROOT, 'src/loadWorker.ts')],
      bundle: true,
      platform: 'node',
      target: 'node22',
      format: 'esm',
      outfile: out,
      tsconfig: path.join(OFFICE, 'packages/sync/tsconfig.json'),
      alias: { yjs: path.join(OFFICE, 'packages/sync/node_modules/yjs/dist/yjs.mjs') },
      nodePaths: [path.join(ROOT, 'node_modules'), path.join(OFFICE, 'packages/sync/node_modules')],
      banner: { js: "import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);" },
      logLevel: 'silent',
    })
    return out
  })()
  return workerFile
}

export async function runLoad(o: LoadOptions): Promise<LoadResult> {
  const label = o.label ?? `load-${o.docs}x${o.clients}-${o.minutes}m`
  const W = o.workers ?? Math.min(5, o.docs)
  const durationMs = o.minutes * 60_000
  const everyMs = o.everyMs ?? 2000
  const srv = new ServerProc(label, { ...MANY_CLIENTS_ENV, ...(o.serverEnv ?? {}) })
  await srv.start()
  const file = await bundleWorker()
  const docs: { docId: string; keys: unknown }[] = []
  let httpRetries = 0
  for (let i = 0; i < o.docs; i++) {
    for (let a = 0; ; a++) {
      try {
        docs.push(await createDocument(srv.url))
        break
      } catch (e) {
        // seen under load: "fetch failed / other side closed" (keep-alive race); registration is idempotent, try again
        if (a >= 4) throw e
        httpRetries++
        await new Promise((r) => setTimeout(r, 500))
      }
    }
  }
  const dbStart = srv.diskBytes()
  const rssStart = srv.sample()?.rssMB ?? 0

  const lat: number[] = []
  let minuteLat: number[] = []
  const errors: Record<string, number> = {}
  const integrity: Record<string, number> = {}
  const workerCounters = new Map<number, { writes: number; deliveries: number; rateLimited: number; snapshots: number; errors: Record<string, number>; integrity: Record<string, number> }>()
  const workerRss = new Map<number, number>()
  const fatal: string[] = []
  let unequal = 0
  let settle = 0
  let ready = 0
  const procs = Array.from({ length: W }, (_, w) => {
    const mine = docs.filter((_, i) => i % W === w)
    const job = { url: srv.url, docs: mine, clients: o.clients, everyMs, durationMs, textBytes: o.textBytes ?? 40, compactEvery: o.compactEvery ?? 200, worker: w }
    const p = spawn(process.execPath, ['--max-old-space-size=3072', file, JSON.stringify(job)], { stdio: ['ignore', 'inherit', 'inherit', 'ipc'] })
    p.on('message', (m: { t: string; lat?: number[]; counters?: never; rssMB?: number; unequal?: number; message?: string; settleMs?: number }) => {
      if (m.t === 'ready') ready++
      if (m.t === 'tick') {
        for (const x of m.lat!) {
          lat.push(x)
          minuteLat.push(x)
        }
        workerCounters.set(w, m.counters!)
        workerRss.set(w, m.rssMB!)
      }
      if (m.t === 'done') {
        unequal += m.unequal!
        settle = Math.max(settle, (m as { settleMs?: number }).settleMs ?? 0)
      }
      if (m.t === 'fatal') fatal.push(m.message!)
    })
    return new Promise<void>((res) => p.on('exit', () => res()))
  })

  const perMinute: LoadResult['perMinute'] = []
  const t0 = Date.now()
  let lastMinute = 0
  const minuteTimer = setInterval(() => {
    const m = Math.floor((Date.now() - t0) / 60_000)
    if (m <= lastMinute) return
    lastMinute = m
    const s = srv.sample()
    const cpu = srv.samples.slice(-60).reduce((a, x) => a + x.cpuPct, 0) / Math.max(1, Math.min(60, srv.samples.length))
    perMinute.push({ minute: m, p50: pct(minuteLat, 50), p95: pct(minuteLat, 95), deliveries: minuteLat.length, serverRssMB: s?.rssMB ?? 0, serverCpuPct: Math.round(cpu), dbMB: Math.round(srv.diskBytes() / 104857.6) / 10, clientsRssMB: [...workerRss.values()].reduce((a, b) => a + b, 0) })
    minuteLat = []
    if (process.env.STRESS_VERBOSE) process.stderr.write(`[${label}] ${JSON.stringify(perMinute.at(-1))}\n`)
  }, 2000)
  await Promise.all(procs)
  clearInterval(minuteTimer)
  if (minuteLat.length) {
    const s = srv.sample()
    perMinute.push({ minute: lastMinute + 1, p50: pct(minuteLat, 50), p95: pct(minuteLat, 95), deliveries: minuteLat.length, serverRssMB: s?.rssMB ?? 0, serverCpuPct: 0, dbMB: Math.round(srv.diskBytes() / 104857.6) / 10, clientsRssMB: [...workerRss.values()].reduce((a, b) => a + b, 0) })
  }

  let writes = 0, deliveries = 0, snapshots = 0, rateLimited = 0
  for (const c of workerCounters.values()) {
    writes += c.writes
    deliveries += c.deliveries
    snapshots += c.snapshots
    rateLimited += c.rateLimited
    for (const [k, v] of Object.entries(c.errors)) errors[k] = (errors[k] ?? 0) + v
    for (const [k, v] of Object.entries(c.integrity)) integrity[k] = (integrity[k] ?? 0) + v
  }
  let metrics: Record<string, number> = {}
  try {
    metrics = await srv.metrics()
  } catch {
    /* ignore */
  }
  const end = srv.sample()
  const res: LoadResult = {
    label,
    docs: o.docs,
    clients: o.clients,
    minutes: o.minutes,
    writes,
    deliveries,
    expectedDeliveries: writes * (o.clients - 1),
    latencyMs: { p50: pct(lat, 50), p95: pct(lat, 95), p99: pct(lat, 99), max: lat.reduce((a, b) => Math.max(a, b), 0), n: lat.length },
    perMinute,
    server: {
      rssStartMB: rssStart,
      rssPeakMB: srv.peakRss(),
      rssEndMB: end?.rssMB ?? 0,
      cpuAvgPct: Math.round(srv.samples.reduce((a, x) => a + x.cpuPct, 0) / Math.max(1, srv.samples.length)),
      dbStartMB: Math.round(dbStart / 104857.6) / 10,
      dbEndMB: Math.round(srv.diskBytes() / 104857.6) / 10,
      crashes: srv.crashes.length,
      metrics,
    },
    errors,
    integrity,
    snapshotsByClients: snapshots,
    rateLimited,
    unequalDocs: unequal,
    settleMs: settle,
    httpRetries,
    workerFatal: fatal,
  }
  void ready
  await srv.close()
  fs.mkdirSync(path.join(SCRATCH, 'results'), { recursive: true })
  fs.writeFileSync(path.join(SCRATCH, 'results', `${label}.json`), JSON.stringify(res, null, 2))
  return res
}
