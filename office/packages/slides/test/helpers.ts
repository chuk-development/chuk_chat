import * as Y from 'yjs'

import { SlidesModel } from '../src/model/deck'

export function newDeck(opts: Parameters<SlidesModel['init']>[0] = {}) {
  const doc = new Y.Doc()
  const model = new SlidesModel(doc)
  model.init(opts)
  return { doc, model }
}

/** Two docs that exchange every update at once (like the demo page). */
export function linkedPair() {
  const a = new Y.Doc()
  const b = new Y.Doc()
  a.on('update', (u: Uint8Array, origin: unknown) => origin !== 'remote' && Y.applyUpdate(b, u, 'remote'))
  b.on('update', (u: Uint8Array, origin: unknown) => origin !== 'remote' && Y.applyUpdate(a, u, 'remote'))
  return { a, b }
}

export function sync(...docs: Y.Doc[]) {
  for (const x of docs) for (const y of docs) if (x !== y) Y.applyUpdate(y, Y.encodeStateAsUpdate(x, Y.encodeStateVector(y)))
}
