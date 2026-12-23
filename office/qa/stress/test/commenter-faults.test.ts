/*
 * Targeted (found by the chaos run): comments of a commenter are acknowledged
 * by the server but dropped by the other clients ("a commenter changed
 * content we do not have"). One fault at a time, to find the trigger.
 */
import { expect, it } from 'vitest'
import WebSocket from 'ws'
import * as Y from 'yjs'
import { MemoryStore, createLocalDocument, openDocument, type DocKeys, type OpenedDocument } from '../../../packages/sync/src/index'
import { aadFor, decrypt, deriveReadToken, fromB64u, importDocKey, signAsync, verifyKeyFromSignKey } from '@office/crypto'
import { joinMessage } from '@office/crypto/messages'
import { encodeCredential } from '@office/crypto/roster'
import { PROTOCOL_VERSION, Reassembler, decodeServer, encodeClient, isFragment, type ServerMsg } from '../../../packages/sync/src/protocol'
import { Proxy } from '../src/proxy'
import { MANY_CLIENTS_ENV, ServerProc } from '../src/server'

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))
const WS = WebSocket as unknown as typeof globalThis.WebSocket

type Fault = 'none' | 'serverKill' | 'serverTerm' | 'commenterPause' | 'commenterOffline' | 'commenterRestart' | 'ownerEditsWhileCommenterOffline'

const QUICK = process.env.STRESS_LONG !== '1'
const LIST = QUICK ? ['none', 'ownerEditsWhileCommenterOffline', 'ownerEditsWhileCommenterOffline', 'ownerEditsWhileCommenterOffline'] : ['none', 'commenterOffline', 'ownerEditsWhileCommenterOffline', 'ownerEditsWhileCommenterOffline', 'ownerEditsWhileCommenterOffline', 'ownerEditsWhileCommenterOffline', 'ownerEditsWhileCommenterOffline', 'commenterPause', 'commenterRestart', 'serverTerm', 'serverKill']
for (const [i, fault] of ((process.env.COMMENTER_FAULTS?.split(',') ?? LIST) as Fault[]).entries()) {
  it(`commenter comments survive: ${fault} (#${i})`, async () => {
    const srv = new ServerProc(`commenter-${fault}`, MANY_CLIENTS_ENV)
    await srv.start()
    const pxC = new Proxy(() => srv.port)
    await pxC.listen()
    const open = (keys: DocKeys, store: MemoryStore, url = srv.url, name = 'x') => openDocument({ serverUrl: url, docId, keys, user: { id: name, name, color: '#000' }, store, WebSocket: WS })
    const ownerStore = new MemoryStore()
    const { docId, keys } = await createLocalDocument({ serverUrl: srv.url, store: ownerStore, user: { id: 'anna', name: 'Anna' } })
    const owner = await open(keys, ownerStore, srv.url, 'anna')
    await owner.whenSynced()
    const roles: string[] = []
    owner.onIntegrity((e) => roles.push(`${e.kind}: ${e.message}`))
    owner.doc.getText('t').insert(0, 'Text ')
    const link = await owner.links.create({ role: 'comment' })
    const cStore = new MemoryStore()
    let c: OpenedDocument = await open(link.keys, cStore, pxC.url, 'carl')
    await c.whenSynced()
    const cErr: string[] = []
    c.onError((e) => cErr.push(e.code))
    let n = 0
    const comment = () => {
      const m = new Y.Map<unknown>()
      c.doc.transact(() => {
        c.doc.getMap('comments').set(`c${n}`, m)
        m.set('text', `Kommentar ${n}`)
        m.set('replies', new Y.Array())
      })
      n++
    }
    let editing = true
    const ownerEdits = (async () => {
      while (editing) {
        owner.doc.getText('t').insert(owner.doc.getText('t').length, 'x')
        await sleep(30)
      }
    })()
    for (let i = 0; i < 5; i++) (comment(), await sleep(50))
    if (fault === 'serverKill' || fault === 'serverTerm') await srv.restart(fault === 'serverKill' ? 'SIGKILL' : 'SIGTERM', 500)
    if (fault === 'commenterPause') {
      pxC.set('pause')
      for (let i = 0; i < 5; i++) (comment(), await sleep(50))
      await sleep(3000)
      pxC.set('pass')
    }
    if (fault === 'commenterOffline' || fault === 'ownerEditsWhileCommenterOffline') {
      c.provider.disconnect()
      for (let i = 0; i < 5; i++) (comment(), await sleep(50))
      await sleep(fault === 'ownerEditsWhileCommenterOffline' ? 3000 : 500)
      c.provider.connect()
    }
    if (fault === 'commenterRestart') {
      for (let i = 0; i < 3; i++) comment()
      await c.close()
      c = await open(link.keys, cStore, pxC.url, 'carl')
    }
    for (let i = 0; i < 5; i++) (comment(), await sleep(50))
    editing = false
    await ownerEdits
    const ok = await (async () => {
      const t = Date.now()
      while (Date.now() - t < 30000) {
        if (owner.doc.getMap('comments').size === n && c.provider.pendingCount === 0) return true
        await sleep(100)
      }
      return false
    })()
    const late = await open({ docKey: keys.docKey, verifyKey: keys.verifyKey, memberKey: keys.memberKey, role: 'owner' }, new MemoryStore(), srv.url, 'late')
    await Promise.race([late.whenSynced(), sleep(15000)])
    const ids = (d: Y.Doc) => [...d.getMap('comments').keys()]
    const missing = ids(c.doc).filter((k) => !owner.doc.getMap('comments').has(k))
    const res = { fault, written: n, atOwner: owner.doc.getMap('comments').size, atCommenter: c.doc.getMap('comments').size, atLateJoiner: late.doc.getMap('comments').size, missingAtOwner: missing, lateIntegrity: late.integrity().events?.map?.((e: { kind: string; message: string }) => `${e.kind}: ${e.message}`).slice(0, 3), commenterPending: c.provider.pendingCount, commenterErrors: cErr, ownerIntegrity: roles.slice(0, 3), ownerRoleEvents: roles.length }
    console.log('COMMENTER ' + JSON.stringify(res))
    if (missing.length) console.log('COMMENTER_DIAG ' + JSON.stringify(await diagnose(srv.url, docId, keys, res.ownerIntegrity, owner.doc)))
    await late.close()
    await c.close()
    await owner.close()
    await pxC.close()
    await srv.close()
    expect(ok, JSON.stringify(res)).toBe(true)
  }, 240_000)
}

/** Reads the log as a raw client, decrypts the dropped entry and lists what its structs refer to that the owner does not have. */
async function diagnose(url: string, docId: string, keys: DocKeys, integ: string[], ownerDoc: Y.Doc) {
  const seq = Number(/entry (\d+)/.exec(integ.join(' '))?.[1] ?? -1)
  const ws = new WebSocket(url.replace(/^http/, 'ws') + '/v1/ws')
  ws.binaryType = 'arraybuffer'
  const msgs: ServerMsg[] = []
  const fr = new Reassembler(1 << 28)
  ws.on('message', (d: ArrayBuffer) => {
    let b: Uint8Array | null = new Uint8Array(d)
    if (isFragment(b)) b = fr.push(b)
    if (b) msgs.push(decodeServer(b))
  })
  await new Promise((r) => ws.once('open', r))
  const ts = Date.now()
  const auth = encodeCredential({ kind: 'member', key: fromB64u(verifyKeyFromSignKey(keys.memberKey!)), ts, sig: await signAsync(keys.memberKey!, joinMessage(docId, ts)) } as never)
  ws.send(encodeClient({ t: 'hello', proto: PROTOCOL_VERSION, docId, readToken: await deriveReadToken(keys.docKey, docId), sinceSeq: 0, sinceHash: new Uint8Array(0), auth }))
  const t = Date.now()
  while (!msgs.some((m) => m.t === 'syncDone' || m.t === 'error') && Date.now() - t < 10000) await new Promise((r) => setTimeout(r, 20))
  ws.close()
  const key = await importDocKey(keys.docKey as string)
  const entries = msgs.flatMap((m) => (m.t === 'updates' ? m.entries : []))
  const e = entries.find((x) => x.seq === seq)
  if (!e) return { seq, note: 'entry not served to a raw token client', got: msgs.map((m) => m.t + ('code' in m ? ':' + (m as { code: string }).code : '')).slice(0, 8) }
  const u = await decrypt(key, e.body, aadFor('update', docId))
  const dec = Y.decodeUpdate(u)
  const sv = Y.decodeStateVector(Y.encodeStateVector(ownerDoc))
  const refs: string[] = []
  for (const s of dec.structs as unknown as { id: { client: number; clock: number }; length: number; origin?: { client: number; clock: number } | null; rightOrigin?: { client: number; clock: number } | null; parent?: unknown }[]) {
    const have = (id?: { client: number; clock: number } | null) => !id || (sv.get(id.client) ?? 0) > id.clock || dec.structs.some((x) => (x as unknown as { id: { client: number; clock: number } }).id.client === id.client)
    const own = `${s.id.client}:${s.id.clock}+${s.length}`
    const miss = [s.origin, s.rightOrigin, (s.parent as { client?: number; clock?: number } | undefined)?.client !== undefined ? (s.parent as { client: number; clock: number }) : null].filter((x) => x && !have(x)).map((x) => `${x!.client}:${x!.clock}`)
    const startGap = (sv.get(s.id.client) ?? 0) < s.id.clock && !dec.structs.some((x) => (x as unknown as { id: { client: number; clock: number } }).id.client === s.id.client && (x as unknown as { id: { clock: number } }).id.clock < s.id.clock) ? `clock gap: owner has ${s.id.client} up to ${sv.get(s.id.client) ?? 0}` : ''
    if (miss.length || startGap) refs.push(`${own} needs ${miss.join(',')} ${startGap}`)
  }
  const ds: string[] = []
  for (const [client, items] of dec.ds.clients) for (const it of items) if ((sv.get(client) ?? 0) < it.clock + it.len) ds.push(`delete ${client}:${it.clock}+${it.len} (owner has ${sv.get(client) ?? 0})`)
  const signers = entries.filter((x) => x.seq <= seq && x.seq > seq - 15).map((x) => `${x.seq}:${x.kind}:${Buffer.from(x.signer).toString('hex').slice(0, 6)}`)
  return { seq, structs: dec.structs.length, missingRefs: refs.slice(0, 10), deleteSetMissing: ds.slice(0, 10), recent: signers }
}
