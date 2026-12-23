/*
 * Targeted repro (found by the docs chaos run): a write request (here a
 * member list change) is stored by the server, but its ACK reaches the
 * client only after the client's request timeout (30 s). The client then
 * misses its own log entry and stops with a false "gap" integrity violation.
 */
import { expect, it } from 'vitest'
import WebSocket from 'ws'
import { generateSigningKeys } from '@office/crypto'
import { MemoryStore, createLocalDocument, openDocument } from '../../../packages/sync/src/index'
import { Proxy } from '../src/proxy'
import { MANY_CLIENTS_ENV, ServerProc } from '../src/server'
import { quick } from './env'

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))
const WS = WebSocket as unknown as typeof globalThis.WebSocket

// passes (the client reconnects and resyncs); 60 s, so only in the long runs
it.skipIf(quick())('a late ACK after a stalled link (30 s) does not halt the writer', async () => {
  const srv = new ServerProc('late-ack', { ...MANY_CLIENTS_ENV, PING_MS: '120000' })
  await srv.start()
  const px = new Proxy(() => srv.port)
  await px.listen()
  try {
    const store = new MemoryStore()
    const { docId, keys } = await createLocalDocument({ serverUrl: px.url, store, user: { id: 'anna', name: 'Anna' } })
    const owner = await openDocument({ serverUrl: px.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#000' }, store, WebSocket: WS })
    await owner.whenSynced()
    const events: string[] = []
    owner.onIntegrity((e) => events.push(`${e.severity}:${e.kind}: ${e.message}`))
    const errors: string[] = []
    owner.onError((e) => errors.push(e.code))
    const link = await owner.links.create({ role: 'edit' })
    const other = await openDocument({ serverUrl: srv.url, docId, keys: link.keys, user: { id: 'b', name: 'B', color: '#000' }, store: new MemoryStore(), WebSocket: WS })
    await other.whenSynced()
    // the member list change goes out, the server stores it, then the link stalls (bytes held, as in a dead Wi-Fi)
    const m = generateSigningKeys()
    const add = owner.members.add({ key: m.verifyKey, role: 'edit', name: 'Mia' }).then(() => 'ok', (e) => `rejected ${(e as { code?: string }).code}`)
    await sleep(300)
    px.set('pause')
    await sleep(1000)
    other.doc.getText('t').insert(0, 'von B waehrend der Pause')
    await sleep(33_000) // past the 30 s request timeout
    px.set('pass')
    const addResult = await add
    await sleep(3000)
    other.doc.getText('t').insert(0, 'noch eins ')
    await sleep(3000)
    const res = { addResult, integrity: events, errors, halted: owner.integrity().halted, ownerText: owner.doc.getText('t').toString(), membersAtOwner: owner.members.list().length }
    console.log('LATE_ACK ' + JSON.stringify(res))
    await other.close()
    await owner.close()
    expect(res.halted, JSON.stringify(res)).toBe(false)
    expect(events.filter((e) => e.startsWith('violation'))).toEqual([])
  } finally {
    await px.close()
    await srv.close()
  }
}, 180_000)

it('a late ACK on a live socket (slow client: the ACK waits in the incoming queue past the timeout)', async () => {
  const srv = new ServerProc('late-ack-2', MANY_CLIENTS_ENV)
  await srv.start()
  const px = new Proxy(() => srv.port)
  await px.listen()
  try {
    const store = new MemoryStore()
    const { docId, keys } = await createLocalDocument({ serverUrl: px.url, store, user: { id: 'anna', name: 'Anna' } })
    const owner = await openDocument({ serverUrl: px.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#000' }, store, WebSocket: WS })
    await owner.whenSynced()
    const events: string[] = []
    owner.onIntegrity((e) => events.push(`${e.severity}:${e.kind}: ${e.message}`))
    const link = await owner.links.create({ role: 'edit' })
    const other = await openDocument({ serverUrl: srv.url, docId, keys: link.keys, user: { id: 'b', name: 'B', color: '#000' }, store: new MemoryStore(), WebSocket: WS })
    await other.whenSynced()
    // same effect as a client that is too busy to read its socket for 30 s: the ACK comes after the timer
    ;(owner.provider as unknown as { o: { requestTimeout: number } }).o.requestTimeout = 100
    px.delayMs = 150
    const m = generateSigningKeys()
    const add = await owner.members.add({ key: m.verifyKey, role: 'edit', name: 'Mia' }).then(() => 'ok', (e) => `rejected ${(e as { code?: string }).code}`)
    await sleep(1000)
    ;(owner.provider as unknown as { o: { requestTimeout: number } }).o.requestTimeout = 30000
    px.delayMs = 0
    other.doc.getText('t').insert(0, 'danach ')
    await sleep(3000)
    const res = { add, integrity: events, halted: owner.integrity().halted, ownerText: owner.doc.getText('t').toString() }
    console.log('LATE_ACK_2 ' + JSON.stringify(res))
    await other.close()
    await owner.close()
    expect(res.halted, JSON.stringify(res)).toBe(false)
  } finally {
    await px.close()
    await srv.close()
  }
}, 180_000)
