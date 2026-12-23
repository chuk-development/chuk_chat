/*
 * Targeted repro (found by the chaos run): the server commits a key rotation,
 * but the rotating client never sees the ACK (the connection drops in that
 * moment, or the tab dies). Where are the new keys then?
 */
import { expect, it } from 'vitest'
import WebSocket from 'ws'
import { MemoryStore, createLocalDocument, openDocument } from '../../../packages/sync/src/index'
import { MANY_CLIENTS_ENV, ServerProc } from '../src/server'

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

/** ws client that kills its socket (and drops everything) right after it sent a ROTATE frame. */
function dropAfterRotate(state: { armed: boolean; fired: boolean }) {
  return class extends WebSocket {
    send(data: unknown, ...rest: unknown[]) {
      const b = data as Uint8Array
      // ROTATE = 0x09; a large one comes as FRAG (0x7f) parts, the first holds the type byte after the header
      const isRotate = b[0] === 0x09 || (b[0] === 0x7f && state.armed && b.length > 1000)
      ;(WebSocket.prototype.send as (...a: unknown[]) => void).call(this, data, ...rest)
      if (state.armed && isRotate && !state.fired) {
        state.fired = true
        // the frame is on the wire; the answer never reaches the client
        this.removeAllListeners('message')
        ;(this as unknown as { onmessage: null }).onmessage = null
        setTimeout(() => this.terminate(), 200)
      }
    }
  }
}

it('rotation whose ACK is lost: do the owner keys still open the document?', async () => {
  const srv = new ServerProc('rotate-ack-loss', MANY_CLIENTS_ENV)
  await srv.start()
  try {
    const store = new MemoryStore()
    const state = { armed: false, fired: false }
    const { docId, keys } = await createLocalDocument({ serverUrl: srv.url, store, user: { id: 'anna', name: 'Anna' } })
    const o = await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#000' }, store, WebSocket: dropAfterRotate(state) as unknown as typeof globalThis.WebSocket })
    await o.whenSynced()
    o.doc.getText('t').insert(0, 'Vertrag v1')
    await sleep(500)
    state.armed = true
    let outcome: string
    try {
      const r = await Promise.race([o.rotate({}), sleep(60000).then(() => null)])
      outcome = r ? `resolved epoch ${r.epoch}` : 'no answer in 60 s'
    } catch (e) {
      outcome = `rejected: ${(e as { code?: string }).code ?? ''} ${(e as Error).message}`
    }
    expect(state.fired).toBe(true)
    // the owner (or anyone) tries again with the keys it has
    const again = await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#000' }, store: new MemoryStore(), WebSocket: WebSocket as unknown as typeof globalThis.WebSocket })
    const errs: string[] = []
    again.onError((e) => errs.push(e.code))
    await Promise.race([again.whenSynced(), sleep(8000)])
    const text = again.doc.getText('t').toString()
    console.log('ROTATE_ACK_LOSS ' + JSON.stringify({ outcome, reopenErrors: errs, reopenText: text, reopenStatus: again.status() }))
    await again.close()
    await o.close().catch(() => {})
    // the invariant we want: after a rotate() that did not resolve, the owner can still reach its document
    expect(text, `rotation committed on the server but the client lost the new keys (${outcome}; reopen errors ${errs.join(',')})`).toBe('Vertrag v1')
  } finally {
    await srv.close()
  }
}, 180_000)
