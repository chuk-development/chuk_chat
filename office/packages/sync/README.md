# @office/sync

End-to-end encrypted Yjs provider for Chuk Office. It talks to
`@office/server` over one WebSocket per document. Every Yjs update, snapshot,
version and awareness frame is encrypted with the document key
(`@office/crypto`, AES-256-GCM) before it leaves the device. Updates are
signed with the document sign key; without a sign key the client is
read-only. Works in browsers and in Node 22 (tests).

## Commands

```bash
npm install                 # also run `npm install` in ../crypto and ../../server
npm test                    # all: unit, integration, browser, load (about 30 s)
npm run test:unit
npm run test:integration    # real server on a random port, 2 to 5 clients
npm run load                # 20 clients, 2000 updates
npm run typecheck
```

The browser test uses the system Chrome, headless (`playwright-core`,
`channel: 'chrome'`, no browser download). Test data goes to
`_scratch/office/sync/data/`.

## API

```ts
import { createDocument, openDocument } from '@office/sync';

const { docId, keys } = await createDocument('https://office.chuk.chat');
const o = await openDocument({ serverUrl, docId, keys, user: { id, name, color } });
o.doc;            // Y.Doc
o.awareness;      // y-protocols Awareness; 'user' is set from `user`
o.status();       // 'connecting' | 'online' | 'offline' | 'synced'
o.onStatus(cb);   // returns unsubscribe
await o.versions.create('Entwurf 1');   // -> VersionInfo
await o.versions.list();                // newest first
await o.versions.load(id);              // standalone Y.Doc (preview)
await o.versions.restore(id);           // a new change; history stays
o.destroy();      // or: await o.close()
```

`openDocument` options: `offline` (default `true`: IndexedDB in browsers, an
in-memory store in Node), `store` (own `LocalStore`), `doc` (use this
`Y.Doc`), `compactEvery` (default 500), `sendDelay` (ms to merge local
updates, default 10), `verifySignatures` (default `true`), `connect`
(default `true`), `WebSocket` (own implementation).

Extras beyond the contract on the returned object: `readOnly`, `provider`
(`OfficeProvider`: `connect()`, `disconnect()`, `compact()`, `seq`,
`pendingCount`, `stats`), `whenSynced()`, `onError(cb)`, `close()`.

Status meaning: `connecting` = socket opening or first sync running;
`online` = connected, local changes not yet confirmed; `synced` = connected,
first sync done, nothing pending; `offline` = no socket (it retries with
backoff 250 ms to 10 s, and at once on the browser `online` event).

Share links and passwords:

| Function | What it does |
|---|---|
| `keysFromFragment(location.hash)` | `DocKeys` from `#k=…&s=…` / `#k=…&v=…`, or `{ password: slot }` for `#p=1` |
| `setPasswordLink({ serverUrl, docId, keys, password, slot?, edit? })` | Stores the wrapped keys. `edit: true` also wraps the sign key |
| `unlockPasswordLink({ serverUrl, docId, password, slot? })` | `DocKeys`; throws `WrongPasswordError`, or `SyncHttpError` 429 when locked |
| `removePasswordLink({ serverUrl, docId, keys, slot? })` | Deletes a slot |

Also exported: `OfficeProvider`, `MemoryStore`, `IndexedDbStore`,
`defaultStore`, `revertToVersionUpdate`, `docFromState`, `protocol`.

## How it works

- **Initial sync:** the client loads its local copy first (offline-first),
  then sends `HELLO(sinceSeq)` with the last server sequence number its copy
  contains. The server sends the snapshot (only if `sinceSeq` is older than
  it), then every log entry after it, then `SYNC_DONE`. The client checks each
  signature, decrypts, merges the entries with `Y.mergeUpdates` and applies
  them in one step.
- **Live:** each local update (merged over `sendDelay`) is encrypted, signed
  over `(docId, baseSeq, SHA-256(ciphertext))` and sent. The server gives it
  the next `seq`, stores it, relays it to the others and sends `ACK(seq)`.
  Frames from the server are handled strictly in order; frames that queue up
  during decryption are decrypted in parallel and applied together.
- **Offline:** local updates wait in a pending list (also stored locally) and
  are sent after the next `SYNC_DONE`. A lost ACK leads to a resend; Yjs
  ignores the duplicate content. If the server has fewer entries than the
  client (restored backup), the client pushes its full state back.
- **Local store:** plaintext Yjs updates, `lastSeq` and the merged pending
  changes in IndexedDB (`office-sync`, stores `updates` and `meta`), written
  every 100 ms in one transaction, compacted to one state after 200 records.
  View links store only what came from the server.
- **Compaction:** the client whose ACK has a `seq` that is a multiple of
  `compactEvery` uploads an encrypted snapshot of its state for that seq.
  The server drops the log up to there. One client per threshold, so there is
  no stampede. On `doc_too_large` the client also makes one snapshot and
  retries.
- **Versions:** a version is an encrypted metadata frame (label, time,
  author) plus an encrypted full Yjs state, signed. Restore builds the old
  state in a scratch doc, applies everything after it with a tracked origin,
  undoes that with a `Y.UndoManager`, and applies the result to the live doc
  with origin `{ kind: 'restore', versionId }`. That is a normal new change:
  other clients get it like any edit, and older versions stay.
- **Awareness:** `y-protocols` awareness updates, encrypted, relayed by the
  server, never stored. The payload is opaque (`user`, `cursor`, anything the
  editor sets). A new peer makes the others resend their state. On disconnect
  the client removes the remote states; on close it sends its own removal.

## Protocol

One binary WebSocket frame = `[type: u8]` then fields. `uint` = unsigned
LEB128 varint, `bytes` = uint length + bytes, `str` = UTF-8 `bytes`.

| Dir | Type | Name | Fields |
|---|---|---|---|
| C→S | 0x01 | HELLO | proto, docId, readToken, sinceSeq |
| C→S | 0x02 | UPDATE | req, baseSeq, ct, sig |
| C→S | 0x03 | AWARENESS | ct |
| C→S | 0x04 | SNAPSHOT | req, uptoSeq, ct, sig |
| C→S | 0x05 | VERSION_CREATE | req, meta, state, sig |
| C→S | 0x06 | VERSION_LIST | req |
| C→S | 0x07 | VERSION_GET | req, id |
| S→C | 0x41 | WELCOME | headSeq, snapSeq, maxMessage, maxDoc, docBytes |
| S→C | 0x42 | SNAPSHOT_DATA | uptoSeq, ct, sig |
| S→C | 0x43 | UPDATES | n × (seq, baseSeq, ct, sig) — history batches (≤ 1 MiB) and live relay |
| S→C | 0x44 | SYNC_DONE | headSeq |
| S→C | 0x45 | ACK | req, seq |
| S→C | 0x46 | AWARENESS | ct |
| S→C | 0x47 | PEER_JOINED | — |
| S→C | 0x48 | VERSION_CREATED | req, id, createdAt |
| S→C | 0x49 | VERSION_LIST | req, n × (id, createdAt, size, meta) |
| S→C | 0x4A | VERSION_DATA | req, id, meta, state, sig |
| S→C | 0x4F | ERROR | req (0 = none), code, message |

Error codes: `bad_message`, `bad_proto`, `not_found` (also wrong read token;
socket closes with 4004), `bad_signature`, `duplicate`, `too_large`,
`doc_too_large`, `rate_limited`, `not_ready`, `conflict` (older snapshot),
`internal`. Every `ct` is an `@office/crypto` frame with AAD
`office/<kind>/v1|<docId>`. Protocol version: 1.

Threat model and server limits: `office/server/README.md`. Crypto
parameters: `office/packages/crypto/README.md`.

## Limits

- One change larger than the server frame limit (8 MiB minus overhead) is
  not sent; the client reports `too_large` and keeps it only locally.
- A snapshot must fit in one frame (8 MiB encrypted). Bigger documents
  cannot compact yet (open item: chunked snapshots).
- Version calls need a connection; offline they fail with `offline`.
- Read-only clients can still change their local `Y.Doc` (the editor should
  set `readOnly`); those changes are never sent and are gone after reload.

## Load test

`npm run load`: 20 clients in one Node process, one document, 100 random
text inserts each (2000 edits, 2 ms apart per client), one server on the
same machine. All 20 clients share the IP 127.0.0.1, so in the first run the
per-IP limit of 300 messages/s applied to all of them together. Measured on
the dev PC (16 cores, other load present), 2026-12-23, Node 22.23:

| | default limits (one IP) | per-IP limits raised |
|---|---|---|
| Edits | 2000 | 2000 |
| Log entries on the server | 1386 (rate-limited sends were merged on retry) | 2000 |
| Rate-limited retries | 635 | 0 |
| Snapshots made | 2 | 3 |
| Time to write all edits | 1.9 s | 2.6 s |
| Time until all 20 clients equal | 4.4 s | 5.4 s |
| Late joiner, full sync | 49 ms | 14 ms |
| Plain Yjs state | 60 KB | 61 KB |
| Encrypted doc bytes on server (snapshot + log) | 67 KB | 61 KB |
| SQLite file after checkpoint | 430 KB | 606 KB |
| Bytes sent by all clients | 343 KB | 389 KB |

All 20 clients decrypt and verify all entries of the others in the same
process (about 38 000 decrypt + verify steps), so the time is a worst case
for one machine. Raw numbers: `_scratch/office/sync/load-result.json`.

## Dependencies

| Package | License | Use |
|---|---|---|
| `yjs` | MIT | CRDT |
| `y-protocols` | MIT | Awareness |
| `lib0` | MIT | Used by yjs / y-protocols |
| `@office/crypto` (path alias) | — | Our crypto (deps: `@noble/curves` MIT, `hash-wasm` MIT) |
| `fake-indexeddb` (dev) | Apache-2.0 | IndexedDB in Node tests |
| `playwright-core` (dev) | Apache-2.0 | Browser test with system Chrome |
| `esbuild` (dev) | MIT | Bundles the browser test |
| `vitest` (dev) | MIT | Tests |
| `typescript` (dev) | Apache-2.0 | Type check |
| `@types/node` (dev) | MIT | Types |

Path aliases (`tsconfig.json`, `vitest.config.ts`): `@office/crypto` →
`../crypto/src/index.ts`, `@office/server` → `../../server/src/server.ts`
(tests only). The app must alias `@office/crypto` the same way.
