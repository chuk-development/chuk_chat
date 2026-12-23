/*
 * Protocol fuzzer for @office/server (its own process, fresh bundle).
 *
 * While the fuzzer runs, a canary document has two honest clients that keep
 * editing; after every phase the server must be alive, /health must answer,
 * the canary must still deliver an edit within a few seconds, RSS must stay
 * bounded, and HTTP answers must be 2xx/4xx (never 5xx, never a hang).
 *
 * Phases: random bytes, mutated valid frames (bit flips, truncation,
 * extension, varint bombs, type swaps), wrong field values, out-of-order
 * messages (before HELLO, HELLO twice, foreign proto, broken fragments),
 * replays of signed entries (same doc, other doc), oversized frames,
 * unfinished fragment sequences (memory), slow-loris sockets (HTTP and WS),
 * thousands of connections, and fuzzed JSON on every HTTP endpoint.
 */
import net from 'node:net'
import WebSocket from 'ws'
import { ENTRY_KIND, aadFor, deriveReadToken, encrypt, entryMessage, importDocKey, sha256, sign } from '@office/crypto'
import * as Y from 'yjs'
import { MemoryStore, createDocument, openDocument, type DocKeys, type OpenedDocument } from '../../../packages/sync/src/index'
import { FRAG, PROTOCOL_VERSION, Writer, decodeServer, encodeClient, isFragment, Reassembler, type ClientMsg, type ServerMsg } from '../../../packages/sync/src/protocol'
import { rng, type Rng } from './rng'
import { ServerProc } from './server'

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

export interface FuzzFinding {
  phase: string
  severity: 'critical' | 'high' | 'medium' | 'low' | 'info'
  what: string
  repro?: string
}

export interface PhaseResult {
  phase: string
  sent: number
  ms: number
  rssBeforeMB: number
  rssAfterMB: number
  rssPeakMB: number
  alive: boolean
  canaryMs: number | null
  closeCodes: Record<string, number>
  errorCodes: Record<string, number>
  http: Record<string, number>
}

export interface FuzzResult {
  seed: number
  phases: PhaseResult[]
  findings: FuzzFinding[]
  crashes: number
  serverLog: string
}

type Sock = { ws: WebSocket; msgs: ServerMsg[]; closed: { code: number; reason: string } | null; opened: Promise<boolean>; httpStatus?: number }

function sock(url: string): Sock {
  const ws = new WebSocket(url.replace(/^http/, 'ws') + '/v1/ws')
  ws.binaryType = 'arraybuffer'
  const s: Sock = { ws, msgs: [], closed: null, opened: Promise.resolve(false) }
  const frags = new Reassembler(1 << 28)
  s.opened = new Promise((res) => {
    ws.once('open', () => res(true))
    ws.once('error', () => res(false))
    ws.once('unexpected-response', (q, rs) => {
      s.httpStatus = rs.statusCode
      q.destroy()
      res(false)
    })
  })
  ws.on('message', (d: ArrayBuffer) => {
    let b: Uint8Array | null = new Uint8Array(d)
    try {
      if (isFragment(b)) b = frags.push(b)
      if (b) s.msgs.push(decodeServer(b))
    } catch {
      /* the fuzzer does not care about bad server frames here, but count them */
      s.msgs.push({ t: 'error', req: 0, code: 'client_decode_failed', message: '' } as ServerMsg)
    }
  })
  ws.on('close', (code, reason) => (s.closed = { code, reason: reason.toString() }))
  ws.on('error', () => {})
  return s
}

export async function runFuzz(o: { seed: number; scale?: number; connections?: number }): Promise<FuzzResult> {
  const r = rng(o.seed)
  const scale = o.scale ?? 1
  const findings: FuzzFinding[] = []
  const phases: PhaseResult[] = []
  // Default limits except connections per IP (all fuzz sockets come from 127.0.0.1) and message rate.
  const srv = new ServerProc('fuzz', { MAX_CONN_PER_IP: '100000', RATE_MSG_PER_SEC: '100000', RATE_MSG_BURST: '100000', HELLO_FAIL_PER_MIN: '1000000', RATE_HTTP_PER_MIN: '1000000', PING_MS: '10000' })
  await srv.start()
  const url = srv.url

  // canary document with two honest clients
  const can = await createDocument(url)
  const mkc = (i: number) => openDocument({ serverUrl: url, docId: can.docId, keys: can.keys, user: { id: `k${i}`, name: `k${i}`, color: '#000' }, store: new MemoryStore(), WebSocket: WebSocket as unknown as typeof globalThis.WebSocket })
  let ca: OpenedDocument = await mkc(1)
  let cb: OpenedDocument = await mkc(2)
  await Promise.all([ca.whenSynced(), cb.whenSynced()])
  let canaryN = 0
  async function canary(): Promise<number | null> {
    if (!srv.alive) return null
    const key = `k${canaryN++}`
    const t = Date.now()
    ca.doc.getMap('m').set(key, t)
    for (;;) {
      if (cb.doc.getMap('m').has(key)) return Date.now() - t
      if (Date.now() - t > 15000) return null
      await sleep(10)
    }
  }

  // a fuzz target document whose keys the fuzzer knows (so it can join and send signed entries)
  const tgt = await createDocument(url)
  const other = await createDocument(url)
  const readToken = await deriveReadToken(tgt.keys.docKey, tgt.docId)
  const hello = (extra: Partial<Extract<ClientMsg, { t: 'hello' }>> = {}): Uint8Array => encodeClient({ t: 'hello', proto: PROTOCOL_VERSION, docId: tgt.docId, readToken, sinceSeq: 0, sinceHash: new Uint8Array(0), ...extra })

  async function joined(): Promise<Sock> {
    const s = sock(url)
    await s.opened
    s.ws.send(hello())
    const t = Date.now()
    while (!s.msgs.some((m) => m.t === 'syncDone') && !s.closed && Date.now() - t < 5000) await sleep(5)
    return s
  }
  async function signedUpdate(keys: DocKeys & { signKey: string; docKey: string }, docId: string, head: { seq: number; hash: Uint8Array }, req = 1) {
    const d = new Y.Doc()
    d.getText('t').insert(0, `fuzz ${r.int(1e9)}`)
    const ct = await encrypt(await importDocKey(keys.docKey), Y.encodeStateAsUpdate(d), aadFor('update', docId))
    const sig = sign(keys.signKey, entryMessage(ENTRY_KIND.update, docId, 0, head.seq, head.hash, await sha256(ct)))
    return { t: 'update', req, baseSeq: head.seq, baseHash: head.hash, ct, sig } as ClientMsg
  }
  const headOf = (s: Sock) => {
    const d = s.msgs.find((m) => m.t === 'syncDone') as Extract<ServerMsg, { t: 'syncDone' }> | undefined
    return { seq: d?.headSeq ?? 0, hash: d?.headHash ?? new Uint8Array(32) }
  }

  const randBytes = (n: number) => {
    const b = new Uint8Array(n)
    for (let i = 0; i < n; i++) b[i] = r.int(256)
    return b
  }
  const rb = (lo: number, hi: number) => randBytes(lo + r.int(hi - lo + 1))

  /** A structurally valid client message of a random type with random content. */
  function validMsg(): ClientMsg {
    const req = r.chance(0.1) ? Number.MAX_SAFE_INTEGER : r.int(1000)
    const seq = r.pick([0, 1, r.int(100), Number.MAX_SAFE_INTEGER, 2 ** 31])
    switch (r.int(11)) {
      case 0:
        return { t: 'hello', proto: r.pick([PROTOCOL_VERSION, 2, 0, 999, Number.MAX_SAFE_INTEGER]), docId: r.pick([tgt.docId, '', 'x'.repeat(r.int(5000)), '../../etc/passwd', tgt.docId + '\u0000']), readToken: r.chance(0.5) ? readToken : rb(0, 64), sinceSeq: seq, sinceHash: rb(0, 40), auth: r.chance(0.5) ? rb(0, 200) : new Uint8Array(0) }
      case 1:
        return { t: 'update', req, baseSeq: seq, baseHash: rb(0, 40), ct: rb(0, 2000), sig: rb(0, 80), signer: r.chance(0.5) ? rb(0, 40) : undefined }
      case 2:
        return { t: 'awareness', ct: rb(0, 3000) }
      case 3:
        return { t: 'snapshot', req, uptoSeq: seq, chainHash: rb(0, 40), versionHead: rb(0, 40), digest: rb(0, 40), ct: rb(0, 3000), sig: rb(0, 80) }
      case 4:
        return { t: 'versionCreate', req, baseSeq: seq, baseHash: rb(0, 40), record: rb(0, 400), meta: rb(0, 400), state: rb(0, 2000), sig: rb(0, 80), blobs: Array.from({ length: r.int(5) }, () => r.pick(['a'.repeat(64), '', '../x', 'z'.repeat(2000)])) }
      case 5:
        return { t: 'versionList', req }
      case 6:
        return { t: 'versionGet', req, id: r.pick(['', 'x', 'a'.repeat(3000), '1; DROP TABLE log']) }
      case 7:
        return { t: 'metaSet', req, rev: seq, ct: rb(0, 70000), sig: rb(0, 80) }
      case 8:
        return { t: 'roster', req, baseSeq: seq, baseHash: rb(0, 40), body: r.chance(0.5) ? new TextEncoder().encode(JSON.stringify({ v: 1, op: r.pick(['set', 'rekey', 'x']), rev: r.int(5), owner: 'AAAA', members: [{ k: 'AAAA', r: 'owner' }] })) : rb(0, 500), sig: rb(0, 80), signer: rb(0, 40) }
      case 9:
        return { t: 'headersGet', req, from: seq, to: r.pick([seq, Number.MAX_SAFE_INTEGER, 0]) }
      default:
        return { t: 'rotate', req, newEpoch: seq, startSeq: seq, prevHead: rb(0, 40), newVerifyKey: rb(0, 40), newReadHash: rb(0, 40), keyHistory: rb(0, 500), sigOld: rb(0, 80), sigNew: rb(0, 80), versionHead: rb(0, 40), digest: rb(0, 40), snapshot: rb(0, 3000), snapshotSig: rb(0, 80), metaRev: r.int(3), metaCt: rb(0, 100), metaSig: rb(0, 80), authSigner: rb(0, 40), authSig: rb(0, 80) } as ClientMsg
    }
  }
  function mutate(b: Uint8Array): Uint8Array {
    const c = new Uint8Array(b)
    switch (r.int(7)) {
      case 0: // bit flips
        for (let i = 0; i < 1 + r.int(8); i++) if (c.length) c[r.int(c.length)] ^= 1 << r.int(8)
        return c
      case 1: // truncate
        return c.subarray(0, r.int(c.length + 1))
      case 2: // extend
        return new Uint8Array([...c, ...randBytes(1 + r.int(50))])
      case 3: {
        // varint bomb at a random field
        const at = 1 + r.int(Math.max(1, c.length - 1))
        return new Uint8Array([...c.subarray(0, at), ...Array(9 + r.int(4)).fill(0xff), 0x7f, ...c.subarray(at)])
      }
      case 4: // huge length prefix
        return new Uint8Array([c[0] ?? 1, 0xff, 0xff, 0xff, 0xff, 0x0f, ...c.subarray(1)])
      case 5: // swap type byte
        c[0] = r.pick([0x00, 0x0c, 0x41, 0x7e, 0x7f, 0xff, r.int(256)])
        return c
      default: // splice two messages
        return new Uint8Array([...c, ...encodeClient(validMsg())])
    }
  }

  const phase = async (name: string, f: (p: PhaseResult) => Promise<void>) => {
    const s0 = srv.sample()
    const t = Date.now()
    const p: PhaseResult = { phase: name, sent: 0, ms: 0, rssBeforeMB: s0?.rssMB ?? 0, rssAfterMB: 0, rssPeakMB: 0, alive: true, canaryMs: null, closeCodes: {}, errorCodes: {}, http: {} }
    let peak = s0?.rssMB ?? 0
    const sampler = setInterval(() => {
      const s = srv.sample()
      if (s) peak = Math.max(peak, s.rssMB)
    }, 250)
    try {
      await f(p)
    } catch (e) {
      findings.push({ phase: name, severity: 'info', what: `fuzzer itself threw: ${(e as Error).message}` })
    }
    clearInterval(sampler)
    await sleep(300)
    p.ms = Date.now() - t
    p.alive = srv.alive
    if (srv.alive) {
      try {
        const h = await fetch(`${url}/health`, { signal: AbortSignal.timeout(5000) })
        if (!h.ok) findings.push({ phase: name, severity: 'high', what: `/health answered ${h.status} after the phase` })
      } catch (e) {
        findings.push({ phase: name, severity: 'high', what: `/health did not answer after the phase: ${(e as Error).message}` })
      }
    }
    p.canaryMs = await canary()
    const s1 = srv.sample()
    p.rssAfterMB = s1?.rssMB ?? 0
    p.rssPeakMB = Math.max(peak, p.rssAfterMB)
    phases.push(p)
    if (!p.alive) {
      findings.push({ phase: name, severity: 'critical', what: `server process died: ${srv.crashes.at(-1)?.tail.slice(-600) ?? ''}`, repro: `seed ${o.seed}, phase ${name}` })
      await srv.start()
      await reopenCanary()
    } else if (p.canaryMs === null) {
      findings.push({ phase: name, severity: 'high', what: 'canary document did not deliver an edit within 15 s after the phase (other documents affected)', repro: `seed ${o.seed}, phase ${name}` })
      await reopenCanary()
    }
  }
  async function reopenCanary() {
    await ca.close().catch(() => {})
    await cb.close().catch(() => {})
    ca = await mkc(1)
    cb = await mkc(2)
    await Promise.race([Promise.all([ca.whenSynced(), cb.whenSynced()]), sleep(15000)])
  }
  const tally = (p: PhaseResult, socks: Sock[]) => {
    for (const s of socks) {
      if (s.closed) p.closeCodes[s.closed.code] = (p.closeCodes[s.closed.code] ?? 0) + 1
      for (const m of s.msgs) if (m.t === 'error') p.errorCodes[m.code] = (p.errorCodes[m.code] ?? 0) + 1
      if (s.msgs.some((m) => m.t === 'error' && m.code === 'internal')) findings.push({ phase: p.phase, severity: 'medium', what: 'server answered "internal" (an unhandled exception in a handler) to a fuzzed frame' })
      s.ws.terminate()
    }
  }

  // 1. random bytes, before HELLO
  await phase('random-bytes-pre-hello', async (p) => {
    const socks: Sock[] = []
    for (let k = 0; k < 20 * scale; k++) {
      const s = sock(url)
      socks.push(s)
      if (!(await s.opened)) continue
      for (let i = 0; i < 50; i++) {
        s.ws.send(rb(0, 300))
        p.sent++
      }
    }
    await sleep(500)
    tally(p, socks)
  })

  // 2. mutated valid frames, before and after HELLO
  for (const after of [false, true]) {
    await phase(`mutated-frames-${after ? 'post' : 'pre'}-hello`, async (p) => {
      const socks: Sock[] = []
      for (let k = 0; k < 20 * scale; k++) {
        const s = after ? await joined() : sock(url)
        socks.push(s)
        if (!after && !(await s.opened)) continue
        for (let i = 0; i < 60; i++) {
          if (s.ws.readyState !== WebSocket.OPEN) break
          const m = encodeClient(validMsg())
          s.ws.send(r.chance(0.3) ? m : mutate(m))
          p.sent++
        }
        // a text frame now and then
        if (r.chance(0.2) && s.ws.readyState === WebSocket.OPEN) s.ws.send('{"t":"hello"}')
      }
      await sleep(800)
      tally(p, socks)
    })
  }

  // 3. ordering: before HELLO, HELLO twice, foreign protocol, fragment games
  await phase('ordering-and-fragments', async (p) => {
    const socks: Sock[] = []
    const frag = (id: number, index: number, count: number, data: Uint8Array) => new Writer(data.length + 32).u8(FRAG).uint(id).uint(index).uint(count).bytes(data).done()
    for (let k = 0; k < 10 * scale; k++) {
      const s = sock(url)
      socks.push(s)
      if (!(await s.opened)) continue
      s.ws.send(encodeClient({ t: 'versionList', req: 1 }))
      s.ws.send(hello())
      s.ws.send(hello())
      s.ws.send(hello({ proto: 2 }))
      const big = encodeClient(validMsg())
      // out-of-order fragments, wrong counts, a gap, a repeat, then a complete but garbage message
      s.ws.send(frag(1, 1, 3, big))
      s.ws.send(frag(2, 0, 3, big))
      s.ws.send(frag(2, 2, 3, big))
      s.ws.send(frag(3, 0, 1, big))
      s.ws.send(frag(4, 0, 2_000_000, big))
      s.ws.send(frag(5, 0, 2, randBytes(100)))
      s.ws.send(frag(5, 1, 2, randBytes(100)))
      s.ws.send(frag(6, 0, 2, big.subarray(0, 5)))
      s.ws.send(frag(6, 1, 2, big.subarray(5)))
      p.sent += 13
    }
    await sleep(800)
    tally(p, socks)
  })

  // 4. replays of signed entries
  await phase('replay', async (p) => {
    const s = await joined()
    const up = await signedUpdate(tgt.keys, tgt.docId, headOf(s), 7)
    s.ws.send(encodeClient(up))
    await sleep(300)
    const ack = s.msgs.find((m) => m.t === 'ack' && m.req === 7)
    if (!ack) findings.push({ phase: 'replay', severity: 'info', what: `a valid signed update got no ACK: ${JSON.stringify(s.msgs.filter((m) => m.t === 'error'))}` })
    // replay on the same socket, on a new socket, on another doc
    s.ws.send(encodeClient({ ...(up as object), req: 8 } as ClientMsg))
    const s2 = await joined()
    s2.ws.send(encodeClient({ ...(up as object), req: 9 } as ClientMsg))
    const s3 = sock(url)
    await s3.opened
    s3.ws.send(encodeClient({ t: 'hello', proto: PROTOCOL_VERSION, docId: other.docId, readToken: await deriveReadToken(other.keys.docKey, other.docId), sinceSeq: 0, sinceHash: new Uint8Array(0) }))
    await sleep(300)
    s3.ws.send(encodeClient({ ...(up as object), req: 10 } as ClientMsg))
    // re-signed with the right chain base but replayed body: the body hash is unique per document
    const h2 = headOf(await joined())
    s2.ws.send(encodeClient({ ...(up as object), req: 11, baseSeq: h2.seq + 1, baseHash: h2.hash } as ClientMsg))
    p.sent += 5
    await sleep(800)
    const code = (x: Sock, req: number) => (x.msgs.find((m) => (m.t === 'error' || m.t === 'ack') && (m as { req: number }).req === req) as { t: string; code?: string } | undefined)
    const res = { same: code(s, 8), newSock: code(s2, 9), otherDoc: code(s3, 10), badBase: code(s2, 11) }
    for (const [k, v] of Object.entries(res)) if (v?.t === 'ack') findings.push({ phase: 'replay', severity: 'high', what: `replayed signed update accepted (${k})`, repro: `seed ${o.seed}` })
    p.errorCodes = Object.fromEntries(Object.entries(res).map(([k, v]) => [k, v ? (v.code ?? v.t) : 'none'])) as never
    tally(p, [s, s2, s3])
  })

  // 5. oversized frames and awareness
  await phase('oversized', async (p) => {
    const s = await joined()
    s.ws.send(encodeClient({ t: 'awareness', ct: randBytes(70 * 1024) }))
    s.ws.send(encodeClient({ t: 'metaSet', req: 3, rev: 99, ct: randBytes(80 * 1024), sig: randBytes(64) }))
    await sleep(300)
    const s2 = await joined()
    try {
      s2.ws.send(new Uint8Array(9 * 1024 * 1024)) // > MAX_MESSAGE_BYTES 8 MiB
    } catch {
      /* ignore */
    }
    p.sent += 3
    await sleep(1500)
    if (!s2.closed) findings.push({ phase: 'oversized', severity: 'low', what: 'a 9 MiB frame (limit 8 MiB) did not close the socket' })
    tally(p, [s, s2])
  })

  // 6. unfinished fragment sequences without HELLO (memory; SEC-06)
  await phase('unfinished-fragments-memory', async (p) => {
    const socks: Sock[] = []
    const part = randBytes(1024 * 1024 - 64)
    const frag = (id: number, index: number, count: number) => new Writer(part.length + 32).u8(FRAG).uint(id).uint(index).uint(count).bytes(part).done()
    for (let k = 0; k < Math.max(2, 4 * scale); k++) {
      const s = sock(url)
      socks.push(s)
      if (!(await s.opened)) continue
      for (let i = 0; i < 40; i++) {
        if (s.ws.readyState !== WebSocket.OPEN) break
        s.ws.send(frag(1, i, 1_000_000))
        p.sent++
        if (i % 8 === 7) await sleep(20)
      }
    }
    await sleep(1500)
    const sNow = srv.sample()
    const grew = (sNow?.rssMB ?? 0) - p.rssBeforeMB
    if (grew > 100) findings.push({ phase: p.phase, severity: 'medium', what: `${socks.length} anonymous sockets (no HELLO) made the server hold about ${Math.round(grew)} MB of unfinished fragments (SEC-06 still open)`, repro: `seed ${o.seed}: FRAG id=1 index 0..39 count=1000000, 1 MiB parts, never HELLO` })
    tally(p, socks)
  })

  // 7. slow-loris: raw TCP sockets that send an upgrade request byte by byte, and silent WS sockets
  await phase('slow-loris', async (p) => {
    const n = 200 * scale
    const tcp: net.Socket[] = []
    const req = `GET /v1/ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: ${Buffer.from(randBytes(16)).toString('base64')}\r\n`
    for (let k = 0; k < n; k++) {
      const c = net.connect(srv.port, '127.0.0.1')
      c.on('error', () => {})
      tcp.push(c)
    }
    const silent: Sock[] = []
    for (let k = 0; k < 100 * scale; k++) silent.push(sock(url))
    for (let i = 0; i < 12; i++) {
      for (const c of tcp) if (!c.destroyed) c.write(req[i])
      p.sent += tcp.length
      await sleep(250)
    }
    // other documents must still work while these hang
    const mid = await canary()
    if (mid === null || mid > 5000) findings.push({ phase: p.phase, severity: 'high', what: `canary delayed ${mid} ms while ${n} slow-loris sockets were open` })
    const open = tcp.filter((c) => !c.destroyed).length
    p.closeCodes = { tcpStillOpenAfter3s: open, silentWsOpen: silent.filter((s) => !s.closed).length } as never
    for (const c of tcp) c.destroy()
    tally(p, silent)
  })

  // 8. thousands of connections (joined to the target document) + memory
  await phase('many-connections', async (p) => {
    const n = o.connections ?? 1000 * scale
    const socks: Sock[] = []
    for (let k = 0; k < n; k++) {
      const s = sock(url)
      socks.push(s)
      void s.opened.then((ok) => ok && s.ws.send(hello()))
      if (k % 100 === 99) await sleep(50)
    }
    await Promise.all(socks.map((s) => s.opened))
    await sleep(2000)
    p.sent = n
    const joinedN = socks.filter((s) => s.msgs.some((m) => m.t === 'syncDone')).length
    const openedN = (await Promise.all(socks.map((s) => s.opened))).filter(Boolean).length
    const errs: Record<string, number> = {}
    for (const s of socks) for (const m of s.msgs) if (m.t === 'error') errs[m.code] = (errs[m.code] ?? 0) + 1
    for (const s of socks) if (s.httpStatus) errs[`http_${s.httpStatus}`] = (errs[`http_${s.httpStatus}`] ?? 0) + 1
    const closed: Record<string, number> = {}
    for (const s of socks) if (s.closed) closed[`${s.closed.code}:${s.closed.reason}`] = (closed[`${s.closed.code}:${s.closed.reason}`] ?? 0) + 1
    if (joinedN < n * 0.9) findings.push({ phase: p.phase, severity: 'info', what: `${n} sockets to one document from one IP: ${openedN} opened, ${joinedN} joined; errors ${JSON.stringify(errs)}, closes ${JSON.stringify(closed)}` })
    // one awareness frame to the full room
    const t = Date.now()
    socks[0].ws.send(encodeClient({ t: 'awareness', ct: randBytes(200) }))
    let got = 0
    while (Date.now() - t < 5000) {
      got = socks.filter((s) => s.msgs.some((m) => m.t === 'awareness')).length
      if (got >= joinedN - 1) break
      await sleep(20)
    }
    p.http = { joined: joinedN, awarenessFanoutMs: Date.now() - t, awarenessReceived: got } as never
    const mid = await canary()
    if (mid === null || mid > 5000) findings.push({ phase: p.phase, severity: 'medium', what: `canary delayed ${mid} ms with ${n} open connections` })
    tally(p, socks)
  })

  // 9. HTTP endpoints with fuzzed JSON
  await phase('http-json', async (p) => {
    const id = tgt.docId
    const bad = () =>
      r.pick<unknown>([
        null, 1, 'x', [], {}, { docId: 1 }, { rev: -1, ct: '!!!', sig: '' }, { a: 'x'.repeat(200000) },
        JSON.parse('{"__proto__":{"polluted":1}}'), { ct: 'AAAA', rev: Number.MAX_SAFE_INTEGER, sig: 'A'.repeat(86) },
        { keep: Array(5000).fill('a'.repeat(64)), ts: Date.now(), sig: 'x' }, deep(r.int(1500)),
        { docId: id, verifyKey: 'A'.repeat(43), readHash: 'A'.repeat(43), sig: 'A'.repeat(86) },
        { policy: 'strict', ts: Date.now(), sig: 'A'.repeat(86) }, { secretHash: 'x', role: 'owner', expiresAt: 'tomorrow', sig: 'x' },
        { auth: 'A'.repeat(43) }, { salt: 1, params: { m: 1e12, t: 1e9 }, authHash: 'x', wrapped: 'x', sig: 'x' },
      ])
    const endpoints: [string, string][] = [
      ['POST', '/v1/docs'], ['DELETE', `/v1/docs/${id}`], ['GET', `/v1/docs/${id}/meta`], ['PUT', `/v1/docs/${id}/meta`], ['GET', `/v1/docs/${id}/roster`],
      ['GET', `/v1/docs/${id}/links`], ['PUT', `/v1/docs/${id}/links/abc`], ['DELETE', `/v1/docs/${id}/links/abc`], ['PUT', `/v1/docs/${id}/policy`],
      ['PUT', `/v1/docs/${id}/blobs/${'a'.repeat(43)}`], ['GET', `/v1/docs/${id}/blobs/${'a'.repeat(43)}`], ['POST', `/v1/docs/${id}/blobs/gc`],
      ['GET', `/v1/docs/${id}/passwords/1`], ['POST', `/v1/docs/${id}/passwords/1/unlock`], ['PUT', `/v1/docs/${id}/passwords/1`], ['DELETE', `/v1/docs/${id}/passwords/1`],
      ['GET', '/v1/account'], ['GET', '/v1/account/index?since=-1'], ['PUT', '/v1/account/index/x'], ['POST', '/v1/accounts/x/inbox'],
      ['GET', `/v1/docs/${'x'.repeat(3000)}/meta`], ['GET', '/v1/docs/..%2F..%2Fetc/meta'], ['PATCH', '/v1/docs'], ['OPTIONS', '/v1/docs'], ['GET', '/metrics'], ['GET', '/nope'],
    ]
    const read = Buffer.from(readToken).toString('base64url')
    for (let i = 0; i < 600 * scale; i++) {
      const [m, path] = r.pick(endpoints)
      const body = r.chance(0.15) ? r.pick(['{', 'null', '[]', '\u0000\u0001', 'x'.repeat(2_000_000), '{"a":' + '['.repeat(100000), '{"a":'.repeat(60000) + '1' + '}'.repeat(60000)]) : JSON.stringify(bad())
      const headers: Record<string, string> = { 'content-type': r.pick(['application/json', 'text/plain', 'application/octet-stream']) }
      if (r.chance(0.6)) headers['x-office-read'] = r.chance(0.7) ? read : 'garbage!'
      if (r.chance(0.2)) headers['x-office-sig'] = 'A'.repeat(86)
      if (r.chance(0.2)) headers.authorization = 'Bearer ' + r.pick(['x', 'a.b.c', 'eyJhbGciOiJub25lIn0.e30.'])
      try {
        const res = await fetch(url + path, { method: m, headers, body: m === 'GET' || m === 'HEAD' ? undefined : body, signal: AbortSignal.timeout(10000) })
        await res.arrayBuffer()
        p.http[res.status] = (p.http[res.status] ?? 0) + 1
        if (res.status === 501) p.http['501_accounts_off'] = (p.http['501_accounts_off'] ?? 0) + 1
        if (res.status >= 500 && res.status !== 503 && res.status !== 501) findings.push({ phase: p.phase, severity: 'medium', what: `${m} ${path.slice(0, 80)} answered ${res.status}`, repro: `body ${body.slice(0, 120)}` })
      } catch (e) {
        p.http['fetch_error'] = (p.http['fetch_error'] ?? 0) + 1
        if (!srv.alive) break
        void e
      }
      p.sent++
    }
  })

  await ca.close().catch(() => {})
  await cb.close().catch(() => {})
  const crashes = srv.crashes.length
  const serverLog = srv.dataDir + '/server.log'
  await srv.close()
  // de-duplicate findings
  const seen = new Set<string>()
  return { seed: o.seed, phases, findings: findings.filter((f) => (seen.has(f.phase + f.what) ? false : (seen.add(f.phase + f.what), true))), crashes, serverLog }
}

function deep(n: number): unknown {
  let x: unknown = 1
  for (let i = 0; i < n; i++) x = { a: x }
  return x
}
export type { Rng }
