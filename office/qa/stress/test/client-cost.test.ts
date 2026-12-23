/*
 * CPU cost per update, measured in CPU time (not wall time), so it holds on
 * a throttled machine too: 1 document, 5 clients in this process, rounds of
 * 200 writes. Reports client CPU ms per delivered update and server CPU ms
 * per stored entry, per round, to see whether the cost grows with history.
 */
import fs from 'node:fs'
import { expect, it } from 'vitest'
import WebSocket from 'ws'
import { MemoryStore, createDocument, openDocument, type OpenedDocument } from '../../../packages/sync/src/index'
import { MANY_CLIENTS_ENV, SCRATCH, ServerProc } from '../src/server'

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))
const serverTicks = (pid: number) => {
  const s = fs.readFileSync(`/proc/${pid}/stat`, 'utf8')
  const f = s.slice(s.lastIndexOf(')') + 2).split(' ')
  return (Number(f[11]) + Number(f[12])) * 10 // ms
}

it('cpu per update stays flat as the history grows', async () => {
  const srv = new ServerProc('client-cost', MANY_CLIENTS_ENV)
  await srv.start()
  const { docId, keys } = await createDocument(srv.url)
  const cs: OpenedDocument[] = []
  for (let i = 0; i < 5; i++) cs.push(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: `u${i}`, name: `u${i}`, color: '#000' }, store: new MemoryStore(), WebSocket: WebSocket as unknown as typeof globalThis.WebSocket, compactEvery: 500 }))
  await Promise.all(cs.map((c) => c.whenSynced()))
  const rounds: { round: number; history: number; clientCpuMsPerDelivery: number; serverCpuMsPerEntry: number; wallMs: number }[] = []
  let total = 0
  for (let round = 0; round < Number(process.env.COST_ROUNDS ?? 5); round++) {
    const c0 = process.cpuUsage()
    const s0 = serverTicks(srv.pid)
    const t0 = Date.now()
    for (let k = 0; k < 200; k++) {
      const c = cs[k % 5]
      c.doc.getMap('m').set(`r${round}k${k}`, k)
      c.doc.getText('t').insert(c.doc.getText('t').length, 'abcdefghij')
      await sleep(5)
    }
    total += 200
    const ok = await (async () => {
      const t = Date.now()
      while (Date.now() - t < 300_000) {
        if (cs.every((c) => c.doc.getMap('m').size === total && c.provider.pendingCount === 0)) return true
        await sleep(50)
      }
      return false
    })()
    expect(ok).toBe(true)
    const cpu = process.cpuUsage(c0)
    rounds.push({ round, history: total, clientCpuMsPerDelivery: Math.round(((cpu.user + cpu.system) / 1000 / (200 * 4)) * 100) / 100, serverCpuMsPerEntry: Math.round(((serverTicks(srv.pid) - s0) / 200) * 100) / 100, wallMs: Date.now() - t0 })
    console.log('COST ' + JSON.stringify(rounds.at(-1)))
  }
  fs.mkdirSync(`${SCRATCH}/results`, { recursive: true })
  fs.writeFileSync(`${SCRATCH}/results/client-cost.json`, JSON.stringify(rounds, null, 2))
  await Promise.all(cs.map((c) => c.close()))
  await srv.close()
  // the last round may cost at most 3x the first (history grows 5x)
  expect(rounds.at(-1)!.clientCpuMsPerDelivery).toBeLessThan(rounds[0].clientCpuMsPerDelivery * 3 + 0.5)
}, 1_800_000)
