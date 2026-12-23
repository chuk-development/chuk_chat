/*
 * Load worker (own Node process, bundled by load.ts). Opens `docs` documents
 * (created by the parent) with `clients` real @office/sync clients each.
 * Every client writes a timestamped entry plus some text every `everyMs`;
 * every other client of that document records the delivery delay.
 * Reports to the parent over IPC every second.
 */
import WebSocket from 'ws'
import * as Y from 'yjs'
import { MemoryStore, openDocument, type DocKeys, type OpenedDocument } from '../../../packages/sync/src/index'

interface Job {
  url: string
  docs: { docId: string; keys: DocKeys }[]
  clients: number
  everyMs: number
  durationMs: number
  textBytes: number
  compactEvery: number
  worker: number
}

const job = JSON.parse(process.argv[2]) as Job
const lat: number[] = []
const counters = { writes: 0, deliveries: 0, errors: {} as Record<string, number>, integrity: {} as Record<string, number>, rateLimited: 0, snapshots: 0, reconnects: 0 }
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

async function main() {
  const all: { o: OpenedDocument; name: string }[] = []
  let k = 0
  for (const d of job.docs) {
    for (let c = 0; c < job.clients; c++) {
      const name = `w${job.worker}d${k}c${c}`
      const o = await openDocument({ serverUrl: job.url, docId: d.docId, keys: d.keys, user: { id: name, name, color: '#000' }, store: new MemoryStore(), WebSocket: WebSocket as unknown as typeof globalThis.WebSocket, compactEvery: job.compactEvery })
      o.onError((e) => (counters.errors[e.code] = (counters.errors[e.code] ?? 0) + 1))
      o.onIntegrity((e) => (counters.integrity[`${e.severity}:${e.kind}`] = (counters.integrity[`${e.severity}:${e.kind}`] ?? 0) + 1))
      o.onStatus((s) => s === 'connecting' && counters.reconnects++)
      const m = o.doc.getMap<number>('lat')
      m.observe((ev, tr) => {
        if (tr.local) return
        const now = Date.now()
        for (const key of ev.keysChanged) {
          const t = m.get(key)
          if (typeof t === 'number') {
            lat.push(now - t)
            counters.deliveries++
          }
        }
      })
      all.push({ o, name })
      await sleep(5)
    }
    k++
  }
  await Promise.race([Promise.all(all.map((x) => x.o.whenSynced())), sleep(60000)])
  process.send!({ t: 'ready', clients: all.length })
  const t0 = Date.now()
  const report = setInterval(() => {
    const s = all.reduce((a, x) => ({ rl: a.rl + x.o.provider.stats.rateLimited, sn: a.sn + x.o.provider.stats.snapshots }), { rl: 0, sn: 0 })
    counters.rateLimited = s.rl
    counters.snapshots = s.sn
    process.send!({ t: 'tick', lat: lat.splice(0), counters, rssMB: Math.round(process.memoryUsage().rss / 1048576) })
  }, 1000)
  const filler = 'x'.repeat(job.textBytes)
  await Promise.all(
    all.map(async (x, i) => {
      await sleep(Math.random() * job.everyMs)
      let n = 0
      while (Date.now() - t0 < job.durationMs) {
        x.o.doc.transact(() => {
          x.o.doc.getMap<number>('lat').set(`${i}:${n++}`, Date.now())
          const t = x.o.doc.getText('t')
          t.insert(Math.floor(Math.random() * (t.length + 1)), filler)
          if (t.length > 20000) t.delete(0, job.textBytes) // a steady state, so snapshots replace the log
        })
        counters.writes++
        await sleep(job.everyMs * (0.5 + Math.random()))
      }
    }),
  )
  // final: equal content per document (wait up to 120 s for the tail to arrive)
  const tEnd = Date.now()
  let unequal = 0
  let groups = new Map<string, string[]>()
  for (;;) {
    groups = new Map()
    for (const x of all) {
      const id = x.o.provider.docId
      const l = groups.get(id) ?? []
      l.push(Buffer.from(Y.encodeStateVector(x.o.doc)).toString('hex') + ':' + x.o.doc.getText('t').length)
      groups.set(id, l)
    }
    unequal = 0
    for (const l of groups.values()) if (l.some((v) => v !== l[0])) unequal++
    if (!unequal || Date.now() - tEnd > 120_000) break
    await sleep(500)
  }
  const settleMs = Date.now() - tEnd
  clearInterval(report)
  process.send!({ t: 'tick', lat: lat.splice(0), counters, rssMB: Math.round(process.memoryUsage().rss / 1048576) })
  process.send!({ t: 'done', unequal, docs: groups.size, settleMs })
  await Promise.all(all.map((x) => x.o.close().catch(() => {})))
  process.exit(0)
}
main().catch((e) => {
  process.send!({ t: 'fatal', message: String(e?.stack ?? e) })
  process.exit(1)
})
