# Integration requests (app → sync, crypto, server)

Written by the app integration (office/app). Each item says what the app
does today as a stopgap, so nothing blocks. Remove an item when it is done.

## 1. Name an existing version (done)

Done in @office/sync (2026-12-23): `opened.versions.rename(id, label)`. The name lives in the encrypted, signed metadata record (`meta.versionLabels`); `versions.list()` applies it for everyone. The app can drop its `officeVersions` map.

App (2026-12-23): uses `versions.rename` when present; the map stays only for labels written before and for the auto-version summaries.

## 2. Go offline at once on the browser `offline` event (done)

Done: the provider closes the socket on `offline` (status `offline` at once) and reconnects on `online`. The app can drop its own handlers (calling them too does no harm).

App (2026-12-23): own handlers removed.

## 3. Remove own presence when the page goes away (done)

Done on the client: `pagehide` sets the local awareness state to null at once, `pageshow` restores it (bfcache). A server "peer left" frame is not possible: the server cannot map a socket to an awareness client id (presence is encrypted).

App (2026-12-23): own `pagehide` handler removed.

## 4. Document title and type for share-link users

A person who opens a link has no title until the document syncs. Stopgap:
the app writes `{ app, title }` into the Y.Doc (`map "officeMeta"`) and adds
`&a=<docs|sheets|slides>` to the link fragment. Protocol 2 has the encrypted
meta record (`opened.meta`, `getDocMeta`): when it is stable, the app moves
title and type there and reads it before opening the editor.

Sync note (2026-12-23): `opened.meta` and `getDocMeta` are stable in protocol 2. `getDocMeta` needs only the keys from the link (it sends the read token), so it works before the editor opens. Unknown fragment params such as `&a=` are ignored by `keysFromFragment`.

App (2026-12-23, done): `createDocument` writes `{ title, type, ownerName }`; a link or password opens reads it with `getDocMeta` before the editor opens; a rename updates it (`opened.meta.set`) and other people's lists follow `meta.onChange`. The Y.Doc map and `&a=` stay as fallback for documents made before.

## 5. Account index (encrypted file list) and key rotation

The home list is a local IndexedDB index of doc ids and keys (this browser
only). `AccountIndex` and `rotateDocument` are in protocol 2. The app will:
put every created/opened document into the account index (when the Flutter
host gives an access token), and offer "Alle Links widerrufen" through
`opened.rotate()`. Needed from sync: a short note in the README on how a
client without an account (plain web, no token) should behave (local index
only, as today).

Sync note (2026-12-23): written in `packages/sync/README.md`, "Clients without an account". Short: without a token there is no `AccountIndex`; keep the local IndexedDB list; `createDocument` needs a token only when the server has accounts on (401 `auth_required`).

## 6. Test hook for "server refuses unsigned writes" (done)

Kept for protocol 2: `packages/sync/test/integration/security.test.ts` sends raw UPDATE frames with no signature, a foreign key and a signature for another document (all `bad_signature`) and a replay (`duplicate`); `chain.test.ts` adds the hostile-server cases.

## 7. Protocol change while the app tests ran (done)

Done: `npm run test:e2e` in office/app against the working tree (protocol 2, real server): 24 of 24 passed (2026-12-23, log in `_scratch/office/sync/app-e2e.log`).
