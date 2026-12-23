# @office/sync

End-to-end encrypted Yjs provider for Chuk Office. It talks to
`@office/server` over one WebSocket per document. Every Yjs update, snapshot,
version, awareness frame, metadata record and blob is encrypted with keys the
server never sees (`@office/crypto`, AES-256-GCM). Writes are signed with the
document sign key; without a sign key the client is read-only. Every client
checks a signed hash chain over the whole history, so a server cannot drop,
reorder, replay, fork or rewrite history without being noticed (protocol 2,
see "History integrity"). Works in browsers and in Node 22 (tests).

## Commands

```bash
npm install                 # also run `npm install` in ../crypto and ../../server
npm test                    # all: unit, integration, browser, load (about 2 min)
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

const { docId, keys } = await createDocument('https://office.chuk.chat', {
  accessToken: () => supabase.auth.getSession().then((s) => s.data.session!.access_token), // when the server has accounts
  meta: { title: 'Angebot', type: 'docs', ownerName: 'Anna' },                            // optional, encrypted
});
const o = await openDocument({ serverUrl, docId, keys, user: { id, name, color } });
o.doc;            // Y.Doc
o.awareness;      // y-protocols Awareness; 'user' is set from `user`
o.status();       // 'connecting' | 'online' | 'offline' | 'synced'
o.onStatus(cb);   // returns unsubscribe
await o.versions.create('Entwurf 1');   // -> VersionInfo
await o.versions.list();                // newest first, checked against the version chain
await o.versions.load(id);              // standalone Y.Doc (preview)
await o.versions.restore(id);           // a new change; history stays
o.destroy();      // or: await o.close()
```

`openDocument` options: `offline` (default `true`: IndexedDB in browsers, an
in-memory store in Node), `store` (own `LocalStore`), `doc` (use this
`Y.Doc`), `compactEvery` (default 500), `sendDelay` (ms to merge local
updates, default 10), `verifySignatures` (default `true`), `connect`
(default `true`), `WebSocket` (own implementation). New in protocol 2:
`integrity` (`'halt'` default, or `'warn'`), `checkpoints` (default `true`),
`verifyBudget` (bytes kept to check snapshots, default 32 MiB).

Extras beyond the contract on the returned object: `readOnly`, `provider`
(`OfficeProvider`: `connect()`, `disconnect()`, `compact()`, `seq`,
`pendingCount`, `stats`, `keyEpoch`), `whenSynced()`, `onError(cb)`,
`close()`.

### API additions (protocol 2, all additive)

| Name | What it does |
|---|---|
| `createDocument(url, { accessToken?, meta? })` | Second argument is optional. `accessToken`: string or function (Supabase access token). `meta`: first encrypted metadata record |
| `o.meta.get()` / `o.meta.set(patch)` / `o.meta.onChange(cb)` | Encrypted, signed metadata record: `{ title, type, createdAt, updatedAt, ownerName, …extra }`. `set` needs the sign key; other clients get the change live |
| `getDocMeta({ serverUrl, docId, keys })` / `setDocMeta({ …, meta, rev?, epoch? })` | The same over HTTP without opening the document (for lists) |
| `o.putBlob(bytes, mime)` → `ref` | Encrypts and uploads an image or attachment; returns the ref string to put into the Y.Doc |
| `o.getBlob(ref)` → `Uint8Array` | Downloads and decrypts (cached, LRU 64 MiB) |
| `o.blobUrl(ref)` → `blob:` URL | Object URL for `<img src>`, cached until `close()` |
| `o.blobs` (`BlobClient`) | `put`, `get`, `url`, `has`, `revoke`, `gc(docOrRefs)`, `dispose` |
| `collectBlobRefs(doc)` | All blob refs in the visible content (text, attributes, map values, embeds) |
| `encodeBlobRef` / `decodeBlobRef` / `isBlobRef` / `findBlobRefs` | Ref helpers (re-exported from `@office/crypto`) |
| `o.integrity()` | `{ ok, halted, epoch, seq, head, fingerprint, events }` |
| `o.onIntegrity(cb)` | Every integrity event (`kind`, `severity: 'violation' \| 'warning'`, `seq`, `message`) |
| `o.rotate({ index?, members? })` / `rotateDocument(o, opts)` | Revoke by key rotation (see below). Returns `{ docId, epoch, keys, rotation, delivered, failed }` |
| `deleteDocument({ serverUrl, docId, keys, accessToken? })` | Deletes document, versions, blobs and links |
| `AccountIndex` | Encrypted per-account document list (see below) |
| `stateDigest(docOrState)` | Canonical 32-byte content digest (what snapshots sign) |
| `deriveAccountKeys`, `chainFingerprint` | Re-exported from `@office/crypto` |
| `StoreRecord`, `LocalState.chain` | Local stores may keep an optional `chain` field (opaque bytes). Stores that drop it still work |
| `VersionInfo.seq`, `VersionInfo.epoch` | New optional fields |
| `o.versions.rename(id, label)` | New name for a version, stored in the encrypted metadata record (`versionLabels`); `list()` applies it. The version itself is signed history and never changes |
| Browser events | `offline` drops the socket at once (status `offline`), `online` reconnects at once, `pagehide` removes the own presence at once, `pageshow` restores it |

`onError` codes added: `integrity` (a violation; sync stopped in `'halt'`
mode), `rotated` (keys changed: re-open with the new keys), `deleted`,
`bad_meta`, `quota_exceeded`.

Share links and passwords:

| Function | What it does |
|---|---|
| `keysFromFragment(location.hash)` | `DocKeys` from `#k=…&s=…` / `#k=…&v=…`, or `{ password: slot }` for `#p=1` |
| `setPasswordLink({ serverUrl, docId, keys, password, slot?, edit? })` | Stores the wrapped keys. `edit: true` also wraps the sign key |
| `unlockPasswordLink({ serverUrl, docId, password, slot? })` | `DocKeys`; throws `WrongPasswordError`, or `SyncHttpError` 429 when locked |
| `removePasswordLink({ serverUrl, docId, keys, slot? })` | Deletes a slot |

Also exported: `OfficeProvider`, `MemoryStore`, `IndexedDbStore`,
`defaultStore`, `revertToVersionUpdate`, `docFromState`, `protocol`,
`BlobClient`, `SyncHttpError`, `httpBase`.

## Images and attachments: how editors use the blob store

Editors must not put data URLs or file bytes into the Y.Doc any more. A
30 MB image inside the doc is in every update, snapshot and version.

1. On paste/insert: `const ref = await opened.putBlob(file, file.type)`.
2. Store only `ref` in the document, wherever the editor keeps the source
   (`<img src="office-blob:1:…">` attribute, a map value, a slide element's
   `src`). The ref is about 110 characters: blob id (SHA-256 of the
   ciphertext), the blob's own key, size and MIME type.
3. To show it: `img.src = await opened.blobUrl(ref)` (object URL, cached). For
   export (docx/pptx/PDF): `await opened.getBlob(ref)`.
4. Copying to another document: `getBlob` from the source, `putBlob` into the
   target (a ref is bound to its document).
5. Garbage collection: an editor (the app, for example when closing the
   document) calls `opened.blobs.gc(opened.doc)`. The server deletes blobs that
   are neither in the doc nor in any named version and that are older than
   `BLOB_GC_GRACE_MS` (default 24 h, so a blob a peer just uploaded is safe).

Read-only clients can `getBlob`/`blobUrl`, not `putBlob`. The same bytes in
the same document give the same ref (stored once).

## Account index (same document list on every device)

Needs a server with accounts (`SUPABASE_URL` or `SUPABASE_JWT_SECRET`).

```ts
import { AccountIndex } from '@office/sync';
const index = new AccountIndex({
  serverUrl,
  accessToken: () => currentSupabaseAccessToken(),
  secret, // >= 32 bytes, the same on all devices; e.g. HKDF of the chuk_chat user key
});
await index.publishBoxKey();                  // once per account: lets others send new keys after a rotation
await index.put({ docId, keys, title, type: 'docs', role: 'owner', addedAt: Date.now() });
const docs = await index.sync();              // pulls changes, applies key grants from the inbox
await index.remove(docId);
await index.get(docId);
```

Each entry is one AES-GCM record under an opaque id (HMAC of the doc id with
a key from `secret`). The server learns the number and size of entries, not
titles, keys or doc ids. Writes are optimistic (`ifRev`) and retried on a
concurrent change from another device.

### Clients without an account

Plain web use without a Supabase token works as before: `createDocument`
only needs a token when the server has accounts turned on (then it is
refused with 401 `auth_required`; the app should ask the user to sign in or
fall back to opening links only). Opening a link, password unlock, blobs and
metadata never need an account. Without an account there is no
`AccountIndex`: keep the local list of doc ids and keys on the device (as the
app does today in IndexedDB) and hand keys to other devices by link. Key
rotation still works; members without an account need the new link.

## Revoke access: key rotation without a new document id

```ts
const r = await opened.rotate({ index, members: [{ sub: memberAccountId, role: 'edit' }] });
// r.keys = new { docKey, signKey, verifyKey }; r.epoch = 1, 2, …
const again = await openDocument({ serverUrl, docId, keys: r.keys, user });
```

What happens: a new doc key and sign key (key epoch + 1); the current state
re-encrypted with the new key as the first snapshot of the new epoch;
password links deleted; the metadata record re-encrypted; the server swaps
read hash and verify key in one transaction and closes every open socket of
the document (code 4010, clients get the error `rotated`). Old key links and
password links get `not_found` from then on. The rotating user's own index
entry gets the new keys; every account in `members` gets them sealed to its
box key in its inbox, signed by the old sign key, and `index.sync()` on their
devices checks and applies them. Everyone else needs a new link. Versions and
blobs from before stay readable for current members: the new epoch carries
the old keys encrypted with the new key ("key history"). A rotation needs the
sign key and a synced connection; it is refused while another write is in
flight (the client retries).

## History integrity (protocol 2)

Every log entry is an update or a version record. The writer signs
`(kind, docId, epoch, baseSeq, baseHash, SHA-256(body))`, where `baseSeq` is
the newest position it has and `baseHash` is the chain hash there. The server
gives the entry the next `seq` and extends the chain:

```
h_0    = SHA-256("office/chain-genesis/v1", docId, verifyKey_0)
h_seq  = SHA-256("office/chain-link/v1", h_{seq-1}, seq, kind, baseSeq, baseHash, bodyHash, sig)
h_rot  = SHA-256("office/chain-epoch/v1", docId, epoch, verifyKey_e, h_head, startSeq)   (key rotation)
```

Each client recomputes the chain over everything it gets and checks:
positions are contiguous (`gap`, `reorder`); every entry's signed `baseHash`
equals its own chain at `baseSeq` (`chain_break`); no entry repeats
(`replay`); the head the server reports at the end of a sync is the one it
sent (`head_mismatch`); the server's chain at the client's last position on
reconnect is the client's (`fork`). Snapshots sign `(uptoSeq, chainHash,
versionHead, digest, ctHash)`: a client that comes back after compaction gets
the headers of the compacted entries (`CHAIN_PROOF`) and links its chain
through them to the snapshot. Versions form their own chain (`prev` = hash of
the previous version record) and every version is also a log entry, so the
version list is checked against the chain (`version_chain`). Clients put a
signed checkpoint `{ e, s, h, g }` into their awareness state under the key
`__chain` (editors can ignore that field); a peer whose signed chain hash at
the same position differs proves a fork. `o.integrity().fingerprint` (for
example `K3QF-9ZTA-M2XH-PW7C`) lets two people compare the head out of band.

Snapshot content is bound to the history by a canonical digest
(`stateDigest`: state vector plus visible content of all shared types). The
uploader signs it. Every online member that saw the history up to the
snapshot compares it with its own state (`squash`); every client that loads
a snapshot compares it with the content (`snapshot_digest`). To be able to do
this while it keeps editing, a client keeps the verified state at the last
snapshot plus the plaintext entries after it (`verifyBudget`).

On a violation the provider stops (`integrity: 'halt'`): it disconnects, does
not reconnect, keeps local edits locally and reports `onError('integrity')`
and `onIntegrity`. `'warn'` only reports. Warnings never stop: `rollback`,
`forged_entry` (an entry with a bad signature; dropped), `unlinked`,
`fork_reported` (an unsigned checkpoint from a view-only peer),
`meta_rollback`.

### Threat model

Attacker classes from "Data-strophy" (Li, Song, Tang, Yung, Zhang, ACM CCS
2026, eprint 2026/1994), which broke Proton Docs/Sheets:

| Attack (paper) | Who | Our answer | Covered |
|---|---|---|---|
| History rewriting via squash (§4.1): one writer compacts and changes or drops content, leaving no trace | malicious member | Snapshots sign a content digest and the chain position. Members who saw the history check the digest (`squash`); loaders check content against the digest (`snapshot_digest`); entry headers stay on the server so returning clients link through compaction | Yes, if at least one honest member who saw the history is online when the snapshot is made or loads it later with its own state. A member's tampered snapshot that nobody witnessed is trusted by new joiners (see open risks) |
| Context manipulation, editing mode (§4.2.1): forward a victim's signed update from doc 1 into doc 2 | malicious member + server | Signature covers `docId` and epoch; AES-GCM AAD binds `docId` and kind; each doc has its own keys | Yes (test: injected foreign entry is not applied) |
| Context manipulation, suggesting/comment mode (§4.2.2) | malicious member | Comments and suggestions live inside the Y.Doc, so they are covered by the same signed, doc-bound entries. No separate comment messages exist | Yes |
| Censorship (§4.3): server drops chosen updates (and their dependants) for some users | malicious server | Contiguous seq + signed `baseHash` + `head_mismatch` + signed checkpoints in presence + fork check on reconnect | Detected when the hidden entry is in the stream, the head is reported honestly, a later entry depends on it, a peer's checkpoint arrives, or the victim reconnects to the honest history. A server that hides the newest entries and lies about the head is caught at the next write or checkpoint |
| Fork (two groups see two histories) | malicious server | Fork consistency: once forked, any entry, snapshot, checkpoint or reconnect that crosses the fork is a violation | Yes, as soon as information crosses the fork; a server that separates the groups in everything (updates and presence) for ever is only caught by comparing `fingerprint` out of band |
| Replay of old entries | server or anyone with a captured frame | Server refuses a known body hash (kept for ever in the header table); clients refuse repeats (`replay`) | Yes |
| Rollback (restore an old copy) | server, or a restored backup | Client with newer state reports `rollback` and pushes its state back | For clients that had the newer state; others cannot know |
| Same key pair for encryption and signing; signature on a secret (§4.4) | — | Separate keys: AES doc key, Ed25519 sign key, X25519 box key, HKDF-derived subkeys. Nothing signs a secret | Yes |
| Document name leakage (§4.4) | server | Titles, type, times, owner name in the encrypted metadata record; index entries encrypted under opaque ids; no e-mail invitations through the server | Yes |

What the server still sees: document ids, sizes and timing of everything,
IPs, which account owns which document (when created with a token), number
and size of index entries, inbox traffic between accounts (who sends keys to
whom), blob count and sizes, the public verify keys. Server-side view and
limits: `office/server/README.md`.

## Protocol 2

One binary WebSocket frame = `[type: u8]` then fields. `uint` = unsigned
LEB128 varint, `bytes` = uint length + bytes, `str` = UTF-8 `bytes`. A frame
larger than the frame limit is sent as `FRAG` frames (0x7F: id, index,
count, data) in both directions; the receiver puts them together first. So
there is no size limit from the WebSocket frame: entries up to
`MAX_ENTRY_BYTES` (64 MiB) and snapshots up to `MAX_SNAPSHOT_BYTES`
(128 MiB) by default.

| Dir | Type | Name | Fields |
|---|---|---|---|
| C→S | 0x01 | HELLO | proto (2), docId, readToken, sinceSeq, sinceHash |
| C→S | 0x02 | UPDATE | req, baseSeq, baseHash, ct, sig |
| C→S | 0x03 | AWARENESS | ct |
| C→S | 0x04 | SNAPSHOT | req, uptoSeq, chainHash, versionHead, digest, ct, sig |
| C→S | 0x05 | VERSION_CREATE | req, baseSeq, baseHash, record, meta, state, sig, n × blobId |
| C→S | 0x06 | VERSION_LIST | req |
| C→S | 0x07 | VERSION_GET | req, id |
| C→S | 0x08 | META_SET | req, rev, ct, sig |
| C→S | 0x09 | ROTATE | req, newEpoch, startSeq, prevHead, newVerifyKey, newReadHash, keyHistory, sigOld, sigNew, versionHead, digest, snapshot, snapshotSig, metaRev, metaCt, metaSig |
| S→C | 0x41 | WELCOME | proto, headSeq, snapSeq, maxMessage, maxDoc, docBytes, maxEntry, maxSnapshot, fragSize, epoch, epochSeq, headHash, sinceHash, versionHead |
| S→C | 0x42 | SNAPSHOT_DATA | epoch, uptoSeq, chainHash, versionHead, digest, ct, sig |
| S→C | 0x43 | UPDATES | n × (seq, kind, baseSeq, baseHash, body, sig) |
| S→C | 0x44 | SYNC_DONE | headSeq, headHash |
| S→C | 0x45 | ACK | req, seq |
| S→C | 0x46 | AWARENESS | ct |
| S→C | 0x47 | PEER_JOINED | — |
| S→C | 0x48 | VERSION_CREATED | req, id, seq, createdAt |
| S→C | 0x49 | VERSION_LIST | req, n × (id, createdAt, size, seq, epoch, baseSeq, baseHash, record, meta, sig) |
| S→C | 0x4A | VERSION_DATA | req, version fields, state |
| S→C | 0x4B | EPOCH | epoch, startSeq, prevHead, verifyKey, prevVerifyKey, readHash, keyHistory, sigOld, sigNew |
| S→C | 0x4C | CHAIN_PROOF | n × (seq, kind, baseSeq, baseHash, bodyHash, sig) |
| S→C | 0x4D | SNAPSHOT_NOTICE | epoch, uptoSeq, chainHash, versionHead, digest, ctHash, sig |
| S→C | 0x4E | META | rev, epoch, ct, sig |
| S→C | 0x4F | ERROR | req (0 = none), code, message |
| both | 0x7F | FRAG | id, index, count, data |

Join order: WELCOME, EPOCH records, CHAIN_PROOF (only for a client behind the
snapshot), SNAPSHOT_DATA, UPDATES, META, SYNC_DONE.

Error codes: `bad_message`, `bad_proto`, `not_found` (also wrong read token;
socket closes with 4004), `bad_signature`, `duplicate`, `too_large`,
`doc_too_large`, `quota_exceeded`, `rate_limited`, `not_ready`, `conflict`,
`chain_mismatch` (base hash is not the server's chain), `stale_base` (base
before the current key epoch), `rotated` (socket closes with 4010),
`internal`. Close codes: 4004 not found, 4010 rotated, 4011 deleted, 1012
server restart (reconnect).

Versions in every envelope: every encrypted frame starts with its version
byte (0x01 = AES-256-GCM), every signed message starts with a versioned
domain tag (`office/entry-update/v2` …), HELLO carries the protocol version,
JSON payloads (metadata, version meta, index entries, grants) carry `v: 1`,
share links accept `x=1` and refuse other versions. AAD:
`office/<kind>/v1|<docId>` (`update`, `snapshot`, `awareness`,
`version-meta`, `version-state`; `doc-meta` and `key-history` add `|epoch`).

## Limits

- One change larger than `MAX_ENTRY_BYTES` (64 MiB) is not sent; the client
  reports `too_large` and keeps it only locally.
- Version calls, metadata writes and rotation need a connection; offline they
  fail with `offline`.
- Read-only clients can still change their local `Y.Doc` (the editor should
  set `readOnly`); those changes are never sent and are gone after reload.
- Snapshot checks need the history in memory: above `verifyBudget` (32 MiB)
  a client stops checking snapshots against its own history until the next
  snapshot it loads (`stats.snapshotsUnverified`). Loaders always check the
  digest.
- Compaction waits until the client has no unconfirmed local change, or uses
  the verified base; so the uploaded state is exactly the log up to `uptoSeq`.

## Load test

`npm run load`: 20 clients in one Node process, one document, 100 random
text inserts each (2000 edits, 2 ms apart per client), one server on the
same machine, protocol 2 (chain verification, checkpoints and snapshot
checks on). Measured on the dev PC (16 cores, shared: load average about 12
from other jobs), 2026-12-23, Node 22.23:

| | default limits (one IP) | per-IP limits raised |
|---|---|---|
| Edits | 2000 | 2000 |
| Log entries on the server | 1259 (rate-limited sends merged on retry) | 2000 |
| Rate-limited retries | 761 | 0 |
| Snapshots made | 2 | 3 |
| Time to write all edits | 1.4 s | 1.6 s |
| Time until all 20 clients equal | 4.7 s | 4.5 s |
| Late joiner, full sync | 65 ms | 27 ms |
| Plain Yjs state | 61 KB | 61 KB |
| Encrypted doc bytes on server (snapshot + log) | 62 KB | 61 KB |
| SQLite file | 651 KB | 983 KB |

The machine was shared with other jobs, so the times swing a lot. Paired
runs of the protocol 1 code (git HEAD, copied to
`_scratch/office/sync/baseline/`) and protocol 2, one after the other,
"per-IP limits raised", time until all 20 clients are equal:

| Host load average | Protocol 1 | Protocol 2 |
|---|---|---|
| about 12 | 8.4 s, 7.9 s | 5.3 s, 7.1 s, 4.5 s |
| about 20 (spike) | 29.9 s, 43.6 s | 28.5 s, 55.2 s |

So protocol 2 is in the same range; the profile shows the chain checks cost
about 10 to 15 % CPU per entry (AES-GCM decrypt and SQLite writes dominate).
A late joiner takes 30 to 400 ms (it checks every signature, the chain and
the snapshot digest). All 20 clients and the server share one Node thread,
so these are worst cases. Under this load a snapshot ACK can wait longer than
the 30 s request timeout behind queued updates; the server still stores the
snapshot, only the client counter `snapshotsMade` misses it. Raw numbers:
`_scratch/office/sync/load-result.json`.

30 MB document (`test/integration/large.test.ts`, two runs): one 30 MB
change goes up as 31 fragments in 2.8 to 5.6 s and reaches the second client
in 3.6 to 6.8 s; the snapshot (31 chunks of 1 MiB in SQLite) takes 2.6 to
4.5 s; a new client loads and checks it (signature, chain, digest) in 2.4 to
2.9 s.

## Dependencies

| Package | License | Use |
|---|---|---|
| `yjs` | MIT | CRDT |
| `y-protocols` | MIT | Awareness |
| `lib0` | MIT | Used by yjs / y-protocols |
| `@office/crypto` (path alias) | — | Our crypto (deps: `@noble/curves` MIT, `@noble/hashes` MIT, `hash-wasm` MIT) |
| `fake-indexeddb` (dev) | Apache-2.0 | IndexedDB in Node tests |
| `playwright-core` (dev) | Apache-2.0 | Browser test with system Chrome |
| `esbuild` (dev) | MIT | Bundles the browser test |
| `vitest` (dev) | MIT | Tests |
| `typescript` (dev) | Apache-2.0 | Type check |
| `@types/node` (dev) | MIT | Types |

Path aliases (`tsconfig.json`, `vitest.config.ts`): `@office/crypto` →
`../crypto/src/index.ts`, `@office/server` → `../../server/src/server.ts`
(tests only). The app must alias `@office/crypto` the same way.
