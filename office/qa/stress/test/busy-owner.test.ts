/*
 * Targeted repro (found by the chaos run): members.remove() and rotate() wait
 * for whenSynced() = "nothing pending". An owner who keeps typing on a link
 * with 100 ms round trip never reaches that state, so removing a member hangs
 * while the removed member can still write.
 */
import { expect, it } from 'vitest'
import WebSocket from 'ws'
import { generateSigningKeys } from '@office/crypto'
import { MemoryStore, createLocalDocument, openDocument } from '../../../packages/sync/src/index'
import { Proxy } from '../src/proxy'
import { MANY_CLIENTS_ENV, ServerProc } from '../src/server'

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

it('members.remove() finishes while the owner keeps typing (RTT 100 ms, a key every 40 ms)', async () => {
  const srv = new ServerProc('busy-owner', MANY_CLIENTS_ENV)
  await srv.start()
  const px = new Proxy(() => srv.port)
  await px.listen()
  try {
    const store = new MemoryStore()
    const { docId, keys } = await createLocalDocument({ serverUrl: px.url, store, user: { id: 'anna', name: 'Anna' } })
    const o = await openDocument({ serverUrl: px.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#000' }, store, WebSocket: WebSocket as unknown as typeof globalThis.WebSocket })
    await o.whenSynced()
    const eve = generateSigningKeys()
    await o.members.add({ key: eve.verifyKey, role: 'edit', id: 'eve', name: 'Eve' })
    px.delayMs = 50
    let typing = true
    const typer = (async () => {
      let n = 0
      while (typing) {
        o.doc.getText('t').insert(o.doc.getText('t').length, `k${n++} `)
        await sleep(40)
      }
    })()
    await sleep(1000)
    const t0 = Date.now()
    const rp = o.members.remove(eve.verifyKey).then(() => Date.now() - t0, (e) => `error ${(e as Error).message}`)
    const r = await Promise.race([rp.then(() => 'done'), sleep(20000).then(() => 'hang')])
    const removeMs = Date.now() - t0
    typing = false
    await typer
    const afterStop = r === 'hang' ? await Promise.race([rp, sleep(20000).then(() => -1)]) : null
    console.log('BUSY_OWNER ' + JSON.stringify({ whileTyping: r, removeMs, finishedAfterTypingStoppedMs: afterStop }))
    await o.close()
    expect(r, 'members.remove() did not finish within 20 s while the owner was typing').toBe('done')
  } finally {
    await px.close()
    await srv.close()
  }
}, 120_000)
