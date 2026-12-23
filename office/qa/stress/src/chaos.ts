/*
 * Chaos collaboration run: one real server process, N real @office/sync
 * clients (each behind its own TCP proxy), the real editor models, random
 * operations and random faults, all driven by one seed.
 *
 * Roles: c0 owner (member list owner), c1 edit link (document sign key),
 * c2 commenter (comment link with its own key), victim (an edit member that
 * the owner removes in the middle), the rest edit members with own keys.
 *
 * Faults: partition (pause = held bytes, cut = reset), offline
 * (provider.disconnect), client restart (close + reopen from its store),
 * server restart (SIGTERM or SIGKILL, on the same port and data), snapshot
 * compaction, version create / restore, key rotation, member removal.
 *
 * Invariants (checked at the end, after healing):
 *   - every honest client has the same content (model view and stateDigest)
 *   - no acknowledged ledger entry is missing (an append-only map
 *     `qaLedger`, one key per op; restore removals are accounted for)
 *   - no entry the removed member wrote after its removal is anywhere
 *   - no integrity violation on an honest client
 *   - the server never exited by itself; RSS stays below a bound
 *   - a fresh client (new store) loads the same content
 */
import fs from 'node:fs'
import path from 'node:path'
import WebSocket from 'ws'
import * as Y from 'yjs'
import { generateSigningKeys } from '@office/crypto'
import { MemoryStore, createLocalDocument, openDocument, stateDigest, type DocKeys, type OpenedDocument } from '../../../packages/sync/src/index'
import { APPS, type AppName, type ModelClient } from './apps'
import { Proxy } from './proxy'
import { rng, type Rng } from './rng'
import { MANY_CLIENTS_ENV, SCRATCH, ServerProc } from './server'

export type Role = 'owner' | 'edit' | 'link' | 'comment' | 'victim'

export interface ChaosOptions {
  app: AppName
  seed: number
  clients: number
  durationMs: number
  /** Mean pause between two ops of one client (ms). */
  opMs?: number
  /** Probabilities per second of run time. */
  rates?: Partial<Record<FaultKind, number>>
  /** Fixed faults at fractions of the run (0..1), on top of the random ones. */
  fixed?: { at: number; kind: FaultKind }[]
  compactEvery?: number
  serverEnv?: Record<string, string>
  convergeTimeoutMs?: number
  label?: string
}

export type FaultKind = 'pause' | 'cut' | 'offline' | 'clientRestart' | 'serverRestart' | 'serverKill' | 'compact' | 'version' | 'restore' | 'rotate' | 'revoke'

const DEFAULT_RATES: Record<FaultKind, number> = {
  pause: 0.25,
  cut: 0.15,
  offline: 0.15,
  clientRestart: 0.06,
  serverRestart: 0.02,
  serverKill: 0.02,
  compact: 0.08,
  version: 0.06,
  restore: 0.02,
  rotate: 0,
  revoke: 0,
}

const LEDGER = 'qaLedger'
const LEDGER_ORIGIN = { kind: 'qa-ledger' }

interface Client {
  i: number
  name: string
  role: Role
  keys: DocKeys
  store: MemoryStore
  proxy: Proxy
  opened: OpenedDocument | null
  model: ModelClient | null
  written: string[]
  /** Provider generation and pending id of each write (ack tracking). */
  pids: { gen: number; pid: number }[]
  gen: number
  acked: number
  /** Index in `written` at which this member was removed (victim). */
  removedAt: number | null
  offline: boolean
  reopening: boolean
  epoch: number
  errors: Record<string, number>
  integrity: { kind: string; severity: string; message: string }[]
  ops: Record<string, number>
  opN: number
}

export interface ChaosResult {
  app: AppName
  seed: number
  label: string
  clients: number
  durationMs: number
  ok: boolean
  failures: string[]
  warnings: string[]
  converged: boolean
  convergeMs: number
  ops: number
  opsByKind: Record<string, number>
  faults: Record<string, number>
  errorsByRole: Record<string, Record<string, number>>
  integrityByRole: Record<string, Record<string, number>>
  ledger: { written: number; acked: number; finalKeys: number; removedByRestore: number; missingAcked: number; missingUnacked: number; victimAfterRemoval: number; victimLeaked: number }
  server: { crashes: number; restarts: number; peakRssMB: number; endRssMB: number; peakCpuPct: number; diskBytes: number; headSeq?: number; snapSeq?: number; metrics?: Record<string, number> }
  clientRssMB: { start: number; end: number }
  lateJoinerOk: boolean
  eventLog: string
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))
async function waitFor(cond: () => boolean, ms: number): Promise<boolean> {
  const t0 = Date.now()
  while (!cond()) {
    if (Date.now() - t0 > ms) return false
    await sleep(25)
  }
  return true
}

export async function runChaos(o: ChaosOptions): Promise<ChaosResult> {
  const r = rng(o.seed)
  const app = APPS[o.app]
  const rates = { ...DEFAULT_RATES, ...(o.rates ?? {}) }
  const label = o.label ?? `${o.app}-${o.seed}`
  const log: string[] = []
  const t0 = Date.now()
  const ev = (s: string) => {
    const line = `${String(Date.now() - t0).padStart(7)} ${s}`
    log.push(line)
    if (process.env.STRESS_VERBOSE) fs.appendFileSync(path.join(SCRATCH, 'run', `live-${label}.log`), line + '\n')
  }
  const failures: string[] = []
  const warnings: string[] = []
  const faults: Record<string, number> = {}
  const clientRss0 = process.memoryUsage().rss

  const srv = new ServerProc(`chaos-${label}`, { ...MANY_CLIENTS_ENV, ...(o.serverEnv ?? {}) })
  await srv.start()
  ev(`server up port ${srv.port} pid ${srv.pid}`)

  // ---- owner creates the document (offline-first path), registers, inits the model
  const ownerProxy = new Proxy(() => srv.port)
  await ownerProxy.listen()
  const ownerStore = new MemoryStore()
  const created = await createLocalDocument({ serverUrl: ownerProxy.url, store: ownerStore, user: { id: 'c0', name: 'c0' }, meta: { title: `chaos ${label}`, type: o.app, ownerName: 'c0' } })
  ev(`registering (state ${await Promise.race([created.registered, sleep(15000).then(() => 'timeout')])})`)
  const docId = created.docId
  let epochKeys: DocKeys = created.keys // current owner keys
  ev(`doc ${docId.slice(0, 8)} created`)

  const clients: Client[] = []
  const mk = (i: number, role: Role, keys: DocKeys, proxy: Proxy, store = new MemoryStore()): Client => ({
    i, name: `c${i}`, role, keys, store, proxy, opened: null, model: null, written: [], pids: [], gen: 0, acked: 0, removedAt: null, offline: false, reopening: false, epoch: 0, errors: {}, integrity: [], ops: {}, opN: 0,
  })
  const owner = mk(0, 'owner', created.keys, ownerProxy, ownerStore)
  clients.push(owner)

  const honest = () => clients.filter((c) => c.role !== 'victim' || c.removedAt === null)
  const memberSecrets = new Map<number, string>() // client index -> member sign key
  let linkCred: string | undefined

  async function open(c: Client) {
    const opened = await openDocument({
      serverUrl: c.proxy.url,
      docId,
      keys: c.keys,
      user: { id: c.name, name: c.name, color: '#336699' },
      store: c.store,
      WebSocket: WebSocket as unknown as typeof globalThis.WebSocket,
      compactEvery: o.compactEvery ?? 60,
    })
    c.opened = opened
    c.gen++
    opened.onError((e) => {
      c.errors[e.code] = (c.errors[e.code] ?? 0) + 1
      if (e.code === 'rotated' || e.code === 'not_found') void onKeysGone(c, e.code)
      if ((e.code === 'forbidden' || e.code === 'access_revoked') && c.role === 'link' && currentEpoch > 0) void newLinkFor(c, e.code)
    })
    opened.onIntegrity((e) => {
      c.integrity.push({ kind: e.kind, severity: e.severity, message: String(e.message).slice(0, 160) })
      ev(`${c.name} integrity ${e.severity} ${e.kind}: ${String(e.message).slice(0, 100)}`)
    })
    ev(`${c.name} attach ${o.app} model`)
    c.model = await app.attach(opened.doc, { id: c.name, name: c.name, color: '#336699' }, { commenter: c.role === 'comment' })
    if (c.offline) opened.provider.disconnect()
  }

  async function close(c: Client) {
    const op = c.opened
    c.opened = null
    try {
      c.model?.destroy()
    } catch {
      /* ignore */
    }
    c.model = null
    if (op) await op.close().catch(() => {})
  }

  // keys the harness hands a member after a rotation (out of band, like the index inbox)
  function keysFor(c: Client, k: DocKeys): DocKeys {
    switch (c.role) {
      case 'owner':
        return { ...k }
      case 'link':
        return { docKey: k.docKey, signKey: k.signKey, verifyKey: k.verifyKey, ...(linkCred ? { link: linkCred } : {}) }
      default:
        return { docKey: k.docKey, verifyKey: k.verifyKey, memberKey: memberSecrets.get(c.i), role: c.role === 'comment' ? 'comment' : 'edit' }
    }
  }
  let currentEpoch = 0
  let newLinks = 0
  async function newLinkFor(c: Client, code: string) {
    if (c.reopening || !owner.opened || newLinks > 10) return
    c.reopening = true
    try {
      newLinks++
      const l = await owner.opened.links.create({ role: 'edit', label: 'qa new edit link' })
      linkCred = l.keys.link
      ev(`${c.name} ${code} after rotation: owner sent a new edit link`)
      await close(c)
      c.keys = l.keys
      c.epoch = currentEpoch
      await open(c)
    } catch (e) {
      ev(`${c.name} new link failed: ${(e as Error).message}`)
    } finally {
      c.reopening = false
    }
  }
  async function onKeysGone(c: Client, code: string) {
    if (c.reopening) return
    if (c.role === 'victim' && c.removedAt !== null) return // a removed member gets no new keys
    if (c.epoch >= currentEpoch) {
      if (code === 'not_found') ev(`${c.name} not_found at epoch ${c.epoch} (no newer keys)`)
      return
    }
    c.reopening = true
    try {
      ev(`${c.name} ${code}: reopen with keys of epoch ${currentEpoch}`)
      await close(c)
      c.keys = keysFor(c, epochKeys)
      c.epoch = currentEpoch
      await open(c)
    } finally {
      c.reopening = false
    }
  }

  await app.init(new Y.Doc()) // warm module imports
  await open(owner)
  await app.init(owner.opened!.doc)
  ev('owner opened')
  await Promise.race([owner.opened!.whenSynced(), sleep(30000)])
  ev(`owner status ${owner.opened!.status()}`)

  // ---- other clients
  for (let i = 1; i < o.clients; i++) {
    const proxy = new Proxy(() => srv.port)
    await proxy.listen()
    let role: Role = 'edit'
    if (i === 1) role = 'link'
    else if (i === 2 && o.clients >= 4) role = 'comment'
    else if (i === o.clients - 1 && o.clients >= 5) role = 'victim'
    let keys: DocKeys
    if (role === 'link') {
      // an edit link with its own record (the default link policy is 'strict')
      const l = await owner.opened!.links.create({ role: 'edit', label: 'qa edit link' })
      keys = l.keys
      linkCred = l.keys.link
    }
    else if (role === 'comment') {
      const l = await owner.opened!.links.create({ role: 'comment', label: 'qa comment' })
      keys = l.keys
      memberSecrets.set(i, l.keys.memberKey!)
    } else {
      const m = generateSigningKeys()
      await owner.opened!.members.add({ key: m.verifyKey, role: 'edit', id: `c${i}`, name: `c${i}` })
      memberSecrets.set(i, m.signKey)
      keys = { docKey: epochKeys.docKey, verifyKey: epochKeys.verifyKey, memberKey: m.signKey, role: 'edit' }
    }
    const c = mk(i, role, keys, proxy)
    clients.push(c)
    await open(c)
    ev(`${c.name} (${role}) opened`)
  }
  await Promise.all(clients.map((c) => Promise.race([c.opened!.whenSynced(), sleep(20000)])))
  ev(`${clients.length} clients synced: ${clients.map((c) => `${c.name}=${c.role}`).join(' ')}`)

  // ---- op loops
  let running = true
  let stopRandom = false
  const removedByRestore = new Set<string>()
  const ledgerKeys = (c: Client) => (c.opened ? [...c.opened.doc.getMap(LEDGER).keys()] : [])
  const writeLedger = (c: Client, key: string) => c.opened!.doc.transact(() => c.opened!.doc.getMap(LEDGER).set(key, c.i), LEDGER_ORIGIN)
  const crng = clients.map((c) => rng((o.seed ^ (c.i * 0x9e3779b1)) >>> 0))
  const opMs = o.opMs ?? 60
  let totalOps = 0
  const opsByKind: Record<string, number> = {}

  // ack bookkeeping: nothing pending = every earlier write reached the server (sampled every 15 ms)
  // A write is acknowledged when the provider no longer has its pending update
  // (the server ACKed it; permanent drops show up as errors).
  const ackTimer = setInterval(() => {
    for (const c of clients) {
      const op = c.opened
      if (!op || c.reopening) continue
      const pend = (op.provider as unknown as { pending: { id: number }[] }).pending
      const minPid = pend.length ? Math.min(...pend.map((p) => p.id)) : Infinity
      while (c.acked < c.written.length) {
        const w = c.pids[c.acked]
        const done = w.gen < c.gen ? pend.length === 0 && op.status() !== 'offline' && op.status() !== 'connecting' : w.pid < minPid
        if (!done) break
        c.acked++
      }
    }
  }, 15)
  const loops = clients.map(async (c) => {
    const cr = crng[c.i]
    while (running) {
      await sleep(cr.range(opMs * 0.3, opMs * 1.7))
      const op = c.opened
      if (!op || !c.model || c.reopening) continue
      try {
        if (c.role === 'comment') {
          const id = c.model.comment(cr, `${c.name}#${c.opN++}`)
          if (id) {
            c.written.push(id)
            c.pids.push({ gen: c.gen, pid: (op.provider as unknown as { nextPendingId: number }).nextPendingId - 1 })
            opsByKind['comment(commenter)'] = (opsByKind['comment(commenter)'] ?? 0) + 1
            totalOps++
          }
          continue
        }
        const name = c.model.op(cr)
        if (!name) continue
        opsByKind[name.replace(/:.*/, '')] = (opsByKind[name.replace(/:.*/, '')] ?? 0) + 1
        if (name.startsWith('error') || name.startsWith('table-error')) {
          c.ops[name] = (c.ops[name] ?? 0) + 1
          continue
        }
        const key = `${c.name}#${c.opN++}`
        writeLedger(c, key)
        c.written.push(key)
        c.pids.push({ gen: c.gen, pid: (op.provider as unknown as { nextPendingId: number }).nextPendingId - 1 })
        totalOps++
      } catch (e) {
        const k = `throw:${(e as Error).message.slice(0, 60)}`
        c.ops[k] = (c.ops[k] ?? 0) + 1
      }
    }
  })

  // ---- fault schedule (from the seed)
  const tRun = Date.now() - t0 // setup time; faults are planned from here
  const schedule: { at: number; kind: FaultKind }[] = []
  for (let s = 1; s < o.durationMs / 1000; s++) for (const k of Object.keys(rates) as FaultKind[]) if (r.chance(rates[k])) schedule.push({ at: tRun + s * 1000 + r.int(1000), kind: k })
  for (const f of o.fixed ?? []) schedule.push({ at: tRun + Math.round(f.at * o.durationMs), kind: f.kind })
  schedule.sort((a, b) => a.at - b.at)

  const timers = new Set<NodeJS.Timeout>()
  const later = (ms: number, f: () => void | Promise<void>) => {
    const t = setTimeout(() => {
      timers.delete(t)
      void f()
    }, ms)
    timers.add(t)
  }
  const pickClient = (pred: (c: Client) => boolean = () => true) => {
    const l = clients.filter((c) => pred(c) && !c.reopening)
    return l.length ? r.pick(l) : null
  }
  const writers = (c: Client) => c.role === 'owner' || c.role === 'edit' || c.role === 'link'

  /** Every await in a fault has a time limit; a hang is a finding. */
  async function within<T>(what: string, p: Promise<T>, ms = 60000): Promise<T | 'timeout'> {
    const res = await Promise.race([p, sleep(ms).then(() => 'timeout' as const)])
    if (res === 'timeout') {
      ev(`TIMEOUT ${what} (${ms} ms)`)
      warnings.push(`hang: ${what} did not finish within ${ms} ms`)
    }
    return res
  }
  async function fault(kind: FaultKind) {
    faults[kind] = (faults[kind] ?? 0) + 1
    ev(`fault ${kind}`)
    switch (kind) {
      case 'pause':
      case 'cut': {
        const c = pickClient()
        if (!c) return
        const ms = 500 + r.int(6000)
        c.proxy.set(kind)
        ev(`${c.name} link ${kind} ${ms}ms`)
        later(ms, () => {
          c.proxy.set('pass')
          ev(`${c.name} link healed`)
        })
        return
      }
      case 'offline': {
        const c = pickClient((x) => !x.offline)
        if (!c || !c.opened) return
        const ms = 1000 + r.int(8000)
        c.offline = true
        c.opened.provider.disconnect()
        ev(`${c.name} offline ${ms}ms`)
        later(ms, () => {
          c.offline = false
          c.opened?.provider.connect()
          ev(`${c.name} online`)
        })
        return
      }
      case 'clientRestart': {
        const c = pickClient()
        if (!c || !c.opened) return
        c.reopening = true
        ev(`${c.name} restart`)
        await within(`${c.name} close()`, close(c))
        await sleep(r.int(1500))
        await within(`${c.name} open()`, open(c))
        c.reopening = false
        return
      }
      case 'serverRestart':
      case 'serverKill': {
        const down = 200 + r.int(2500)
        ev(`server ${kind === 'serverKill' ? 'SIGKILL' : 'SIGTERM'} down ${down}ms`)
        await within('server restart', srv.restart(kind === 'serverKill' ? 'SIGKILL' : 'SIGTERM', down), 60000)
        ev(`server back pid ${srv.pid}`)
        return
      }
      case 'compact': {
        const c = pickClient((x) => writers(x) && !!x.opened)
        if (!c) return
        const ok = await Promise.race([c.opened!.provider.compact(), sleep(15000).then(() => 'timeout')]).catch((e) => `error ${(e as Error).message}`)
        ev(`${c.name} compact -> ${ok}`)
        return
      }
      case 'version': {
        const c = pickClient((x) => writers(x) && !!x.opened && !x.offline && x.proxy.mode === 'pass')
        if (!c) return
        const v = await Promise.race([c.opened!.versions.create(`v ${Date.now() - t0}`), sleep(15000).then(() => null)]).catch((e) => `error ${(e as Error).message}`)
        ev(`${c.name} version -> ${typeof v === 'object' && v ? v.id.slice(0, 8) : v}`)
        return
      }
      case 'restore': {
        const c = pickClient((x) => writers(x) && !!x.opened && !x.offline && x.proxy.mode === 'pass')
        if (!c) return
        try {
          const list = await within(`${c.name} versions.list()`, c.opened!.versions.list())
          if (list === 'timeout' || !list.length) return
          const v = r.pick(list)
          const before = new Set(ledgerKeys(c))
          if ((await within(`${c.name} versions.restore()`, c.opened!.versions.restore(v.id))) === 'timeout') return
          const after = new Set(ledgerKeys(c))
          let n = 0
          for (const k of before) if (!after.has(k)) (removedByRestore.add(k), n++)
          ev(`${c.name} restore ${v.id.slice(0, 8)} removed ${n} ledger keys`)
        } catch (e) {
          ev(`${c.name} restore error ${(e as Error).message}`)
        }
        return
      }
      case 'rotate': {
        if (!owner.opened || owner.reopening) return
        owner.proxy.set('pass')
        owner.reopening = true
        ev(`owner rotate start (epoch ${currentEpoch})`)
        try {
          const tr = Date.now()
          const rp = owner.opened.rotate({})
          let res = await Promise.race([rp.catch((e) => ({ error: e as Error })), sleep(90000).then(() => null)])
          if (!res) {
            ev('owner rotate: no answer in 90 s, waiting longer')
            res = await Promise.race([rp.catch((e) => ({ error: e as Error })), sleep(120000).then(() => null)])
          }
          if (!res || 'error' in res) {
            const why = !res ? 'no answer in 210 s' : `${(res.error as { code?: string }).code ?? ''} ${res.error.message}`
            ev(`owner rotate failed after ${Date.now() - tr} ms: ${why}`)
            failures.push(`rotate() failed (${why}) after ${Date.now() - tr} ms; the document is locked for all clients if the server committed it (see test/rotate-ack-loss.test.ts)`)
            return
          }
          ev(`owner rotate answered after ${Date.now() - tr} ms`)
          epochKeys = { ...owner.keys, ...res.keys }
          currentEpoch = res.epoch
          ev(`rotated to epoch ${res.epoch}`)
          await within('owner close() after rotate', close(owner))
          owner.keys = epochKeys
          owner.epoch = currentEpoch
          await within('owner open() after rotate', open(owner))
          // clients that already saw 'rotated' before the new keys existed
          for (const c of clients) if (c !== owner && c.opened && c.epoch < currentEpoch && (c.errors.rotated || c.errors.not_found)) void onKeysGone(c, 'rotated')
        } catch (e) {
          ev(`rotate error ${(e as Error).message}`)
          warnings.push(`rotate failed: ${(e as Error).message}`)
        } finally {
          owner.reopening = false
        }
        return
      }
      case 'revoke': {
        const v = clients.find((c) => c.role === 'victim' && c.removedAt === null)
        if (!v || !owner.opened) return
        const key = v.opened?.provider.memberList.find((m: { self?: boolean }) => m.self)?.key
        if (!key) return
        try {
          const tr = Date.now()
          const rp = owner.opened.members.remove(key)
          if ((await within('owner members.remove()', rp)) === 'timeout') {
            // it may still go through: count the victim as removed from the moment it does
            void rp.then(() => {
              v.removedAt = v.written.length
              ev(`${v.name} removed (late, after ${Date.now() - tr} ms) at write #${v.removedAt}`)
            }, (e) => ev(`late revoke error ${(e as Error).message}`))
            return
          }
          v.removedAt = v.written.length
          ev(`${v.name} removed from members at write #${v.removedAt} (acked ${v.acked})`)
        } catch (e) {
          ev(`revoke error ${(e as Error).message}`)
        }
        return
      }
    }
  }

  const faultLoop = (async () => {
    for (const f of schedule) {
      const wait = f.at - (Date.now() - t0)
      const fixed = (o.fixed ?? []).some((x) => x.kind === f.kind)
      if (stopRandom && !fixed) continue
      if (wait > 0 && !stopRandom) await sleep(wait)
      if (!running) break
      try {
        await fault(f.kind)
      } catch (e) {
        ev(`fault ${f.kind} threw ${(e as Error).message}`)
        warnings.push(`fault ${f.kind} threw ${(e as Error).message}`)
      }
    }
  })()

  await sleep(o.durationMs)
  stopRandom = true // remaining random faults are dropped, remaining fixed ones (revoke, rotate) still run
  await faultLoop
  running = false
  await Promise.all(loops)
  clearInterval(ackTimer)
  for (const t of timers) clearTimeout(t)
  timers.clear()

  // ---- heal
  ev('heal')
  if (!srv.alive) await srv.start()
  for (const c of clients) {
    c.proxy.set('pass')
    c.offline = false
    c.opened?.provider.connect()
  }
  await waitFor(() => clients.every((c) => !c.reopening), 30000)
  // a client whose keys went away while it was offline: give it the current keys
  for (const c of honest()) if (c.epoch < currentEpoch) await onKeysGone(c, 'rotated')

  const tc = Date.now()
  const good = () => honest().filter((c) => c.opened && !c.opened.integrity().halted)
  const views = () => good().map((c) => c.model!.view())
  const converged = await waitFor(() => {
    const g = good()
    if (g.some((c) => c.opened!.provider.pendingCount > 0 || c.opened!.status() !== 'synced')) return false
    const vs = views()
    const ds = g.map((c) => Buffer.from(stateDigest(c.opened!.doc)).toString('hex'))
    return vs.every((v) => v === vs[0]) && ds.every((d) => d === ds[0])
  }, o.convergeTimeoutMs ?? 90_000)
  const convergeMs = Date.now() - tc
  ev(`converged=${converged} after ${convergeMs}ms`)
  for (const c of honest()) if (!c.opened || c.opened.integrity().halted) failures.push(`${c.name} (${c.role}) halted or closed at the end: ${JSON.stringify(c.opened?.integrity().events?.slice?.(-2) ?? null)}`)
  if (!converged) {
    const g = good()
    const detail = g.map((c) => `${c.name}:${c.role} status=${c.opened!.status()} pending=${c.opened!.provider.pendingCount} seq=${c.opened!.provider.seq} viewLen=${c.model!.view().length} digest=${Buffer.from(stateDigest(c.opened!.doc)).toString('hex').slice(0, 10)}`)
    failures.push(`no convergence within ${o.convergeTimeoutMs ?? 90000} ms: ${detail.join('; ')}`)
    const dump = path.join(SCRATCH, 'failures', `${label}-views`)
    fs.mkdirSync(dump, { recursive: true })
    for (const c of g) fs.writeFileSync(path.join(dump, `${c.name}.txt`), c.model!.view())
  }

  // ---- ledger
  const ref = good()[0]
  const final = new Set(ref ? ledgerKeys(ref) : [])
  let written = 0, acked = 0, missingAcked = 0, missingUnacked = 0, victimAfter = 0, victimLeaked = 0
  const missingSamples: string[] = []
  for (const c of clients) {
    written += c.written.length
    if (c.role === 'victim' && c.removedAt !== null) {
      for (let k = 0; k < c.written.length; k++) {
        const key = c.written[k]
        if (k < Math.min(c.acked, c.removedAt) && !final.has(key) && !removedByRestore.has(key)) missingAcked++
        if (k >= c.removedAt) {
          victimAfter++
          if (final.has(key)) victimLeaked++
        }
      }
      continue
    }
    acked += c.acked
    const present = c.role === 'comment' ? new Set(ref?.model?.commentIds() ?? []) : final
    for (let k = 0; k < c.written.length; k++) {
      const key = c.written[k]
      if (present.has(key) || removedByRestore.has(key)) continue
      if (c.role === 'comment' && ref && final.size >= 0) {
        // a comment thread can also be gone by a restore of a version without it
        if (removedByRestore.size) continue
      }
      if (k < c.acked) missingAcked++
      else missingUnacked++
      if (missingSamples.length < 10) missingSamples.push(`${key}${k < c.acked ? ' (acked)' : ''}`)
    }
  }
  if (!converged) {
    // without convergence the reference copy may lag: report the numbers, the convergence failure says the rest
    if (missingAcked || missingUnacked) warnings.push(`ledger (not converged, reference ${ref?.name}): ${missingAcked} acked and ${missingUnacked} unacked entries missing (e.g. ${missingSamples.join(', ')})`)
    missingAcked = 0
    missingUnacked = 0
  }
  if (missingAcked) failures.push(`lost acknowledged edits: ${missingAcked} (e.g. ${missingSamples.join(', ')})`)
  if (missingUnacked) failures.push(`lost unacknowledged edits of honest, live clients: ${missingUnacked} (e.g. ${missingSamples.join(', ')})`)
  if (victimLeaked) failures.push(`removed member: ${victimLeaked} of ${victimAfter} edits written after removal are in the document`)

  // ---- integrity and errors
  const errorsByRole: Record<string, Record<string, number>> = {}
  const integrityByRole: Record<string, Record<string, number>> = {}
  for (const c of clients) {
    const k = `${c.name}:${c.role}`
    errorsByRole[k] = c.errors
    integrityByRole[k] = {}
    for (const e of c.integrity) integrityByRole[k][`${e.severity}:${e.kind}`] = (integrityByRole[k][`${e.severity}:${e.kind}`] ?? 0) + 1
    if (c.role === 'victim') continue
    const viol = c.integrity.filter((e) => e.severity === 'violation')
    if (viol.length) failures.push(`${c.name} (${c.role}) integrity violation(s) for honest behaviour: ${viol.slice(0, 3).map((e) => `${e.kind}: ${e.message}`).join(' | ')}`)
    for (const code of Object.keys(c.errors)) if (!['rotated', 'not_found', 'handshake_timeout', 'rate_limited', 'read_only'].includes(code)) warnings.push(`${c.name} (${c.role}) error ${code} ×${c.errors[code]}`)
  }

  // ---- late joiner with a fresh store
  let lateJoinerOk = false
  if (ref) {
    const lateProxy = new Proxy(() => srv.port)
    await lateProxy.listen()
    let lateKeys: DocKeys = { docKey: epochKeys.docKey, verifyKey: epochKeys.verifyKey }
    try {
      lateKeys = (await owner.opened!.links.create({ role: 'view', label: 'qa late joiner' })).keys
    } catch (e) {
      warnings.push(`view link for the late joiner failed: ${(e as Error).message}`)
    }
    const late = mk(99, 'edit', lateKeys, lateProxy)
    late.role = 'edit'
    try {
      await open(late)
      await Promise.race([late.opened!.whenSynced(), sleep(30000)])
      lateJoinerOk = await waitFor(() => late.model!.view() === ref.model!.view(), 15000)
      if (!lateJoinerOk) failures.push('late joiner (fresh store) does not see the converged content')
      const viol = late.integrity.filter((e) => e.severity === 'violation')
      if (viol.length) failures.push(`late joiner integrity violation: ${viol.map((e) => `${e.kind}: ${e.message}`).join(' | ')}`)
    } catch (e) {
      failures.push(`late joiner failed: ${(e as Error).message}`)
    }
    await close(late)
    await lateProxy.close()
  }

  // ---- server
  let metrics: Record<string, number> | undefined
  try {
    metrics = await srv.metrics()
  } catch {
    /* metrics off */
  }
  const endSample = srv.sample()
  if (srv.crashes.length) failures.push(`server crashed ${srv.crashes.length}×: ${srv.crashes.map((c) => `code=${c.code} signal=${c.signal} ${c.tail.slice(-400)}`).join(' || ')}`)
  const peak = srv.peakRss()
  if (peak > 1024) failures.push(`server RSS peak ${peak} MB > 1024 MB`)

  for (const c of clients) await close(c)
  for (const c of clients) await c.proxy.close()
  const diskBytes = srv.diskBytes()
  await srv.close()

  const res: ChaosResult = {
    app: o.app,
    seed: o.seed,
    label,
    clients: o.clients,
    durationMs: o.durationMs,
    ok: failures.length === 0,
    failures,
    warnings: [...new Set(warnings)],
    converged,
    convergeMs,
    ops: totalOps,
    opsByKind,
    faults,
    errorsByRole,
    integrityByRole,
    ledger: { written, acked, finalKeys: final.size, removedByRestore: removedByRestore.size, missingAcked, missingUnacked, victimAfterRemoval: victimAfter, victimLeaked },
    server: { crashes: srv.crashes.length, restarts: srv.starts.length - 1, peakRssMB: peak, endRssMB: endSample?.rssMB ?? 0, peakCpuPct: srv.samples.reduce((m, s) => Math.max(m, s.cpuPct), 0), diskBytes, metrics },
    clientRssMB: { start: Math.round(clientRss0 / 1048576), end: Math.round(process.memoryUsage().rss / 1048576) },
    lateJoinerOk,
    eventLog: path.join(SCRATCH, 'logs', `chaos-${label}.log`),
  }
  fs.mkdirSync(path.join(SCRATCH, 'logs'), { recursive: true })
  fs.writeFileSync(res.eventLog, log.join('\n') + '\n')
  fs.mkdirSync(path.join(SCRATCH, 'results'), { recursive: true })
  fs.writeFileSync(path.join(SCRATCH, 'results', `chaos-${label}.json`), JSON.stringify({ ...res, serverData: srv.dataDir }, null, 2))
  return res
}

export function summary(x: ChaosResult): string {
  return `${x.label}: ok=${x.ok} ops=${x.ops} converged=${x.converged} (${x.convergeMs} ms) faults=${JSON.stringify(x.faults)} ledger=${JSON.stringify(x.ledger)} server=${JSON.stringify({ ...x.server, metrics: undefined })}${x.failures.length ? '\n  FAIL ' + x.failures.join('\n  FAIL ') : ''}${x.warnings.length ? '\n  warn ' + x.warnings.join('\n  warn ') : ''}`
}
