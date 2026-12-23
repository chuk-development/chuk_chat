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

Protocol 3 (2026-12-23, 15:00): 46 of 46 passed against the working tree (real server, protocol 3; log `_scratch/office/sync/app-e2e.log`). Servers started from an older checkout or an old `dist/` (protocol 1 or 2) now give the error `bad_proto` and the status "offline" instead of hanging at "Verbinde …"; rebuild with `npm run build` in office/server.

## 8. Round 3 (app shell): functions the UI calls in `integration/sync.ts`

Written by the app shell (round 3, 2026-12-23). The app looks each name up
at run time (`src/integration/sharing.ts`, `offline.ts`), so a missing
function only shows "Folgt" in the UI and nothing breaks. Please export them
from `office/app/src/integration/sync.ts` with exactly these names and
shapes (or tell me other names here). Keys are the app's `StoredKeys`.

| Function | Shape | UI that uses it |
|---|---|---|
| `inviteMember` | `({ docId, keys, contact: { id, name, email?, publicKey? }, role: 'viewer' \| 'commenter' \| 'editor' }) => Promise<{ memberId: string; publicKey?: string }>` | Share dialog: "Einladen" (wraps the doc key for the contact's account key) |
| `setMemberRole` | `({ docId, keys, memberId, role }) => Promise<void>` | Share dialog: role select per person |
| `removeMember` | `({ docId, keys, memberId }) => Promise<{ keys?: StoredKeys }>` | Share dialog: "Zugriff entfernen" (rotation inside is fine; return new keys) |
| `listMembers` | `({ docId, keys }) => Promise<{ memberId, name, email?, role, publicKey?, addedAt }[]>` | Share dialog: list of members (else the local list) |
| `setLinkExpiry` | `({ docId, keys, slot, expiresAt: number \| null }) => Promise<void>` | Share dialog: expiry date of a password link, enforced by the server |
| `createKeyLink` | `({ docId, keys, role, expiresAt? }) => Promise<{ fragment: string; linkId: string }>` | Share dialog: a key link that can be revoked alone and can expire (per-link key wrap) |
| `revokeLink` | `({ docId, keys, linkId }) => Promise<void>` | Share dialog: revoke one key link without rotating the document |
| `commenterLinks` | `boolean` (constant) | Share dialog: role "Kann kommentieren" on links |
| `accountUsage` | `() => Promise<{ usedBytes: number; quotaBytes: number } \| null>` | Home sidebar: storage of the account (signed in) |
| `localDocStatus` | `(docIds: string[]) => Promise<Record<string, { local: boolean; pending: boolean }>>` | Home list: offline mark per document (today the app reads the `meta` store of the `office-sync` IndexedDB itself) |
| version list items | `authors?: { id, name, ai? }[]` (all writers since the version before), passed through by `mapVersion` | History pane: author avatars per version |

Until they land the app does: invites are kept in the local index as
"Einladung vorbereitet" (no key leaves the device); password-link expiry is
enforced by the owner's client (it deletes the slot when the date has
passed); a single key link is revoked by rotating the keys and making the
other key links again; storage shows the local browser use
(`navigator.storage.estimate`).

Flutter host (bridge): the share dialog takes contacts from a pluggable
source. A host command `setContacts { contacts: { id, name, email?, color?, publicKey? }[] }`
would feed it (the app registers the handler in `App.tsx` when the protocol
has it; until then contacts come from Settings > Kontakte and people seen in
shared documents).

## 8. Protocol 3 in the app (sync layer done, UI open)

Done in `@office/sync`, `@office/server` and `office/app/src/integration/{sync,crypto,auth}.ts`
(2026-12-23). What the shell still has to wire (files the sync agent may not touch):

- **New document offline:** `createDocument` in `integration/sync.ts` no
  longer needs the server (returns at once; `keys` now has `memberKey` and
  `role: 'owner'`). `OfflineError` is not thrown any more.
  `src/stores/documents.ts` may pass `ownerId` (the user id) to name the owner
  in the member list.
- **Share dialog** (`src/components/shell/ShareDialog.tsx`): use
  `createShareLink({ doc, role, expiresAt?, password?, user })` instead of
  `keyFragment` / `createPasswordLink` (gives role "Kann kommentieren",
  expiry and revoke of one link: `revokeShareLink({ doc, link })`; the
  returned `ShareLinkInfo` has `recordId`). `shareReadiness(docId)`,
  `onShareReadiness(cb)` and `SHARE_READINESS_TEXT` give the status of a
  document that is not on the server yet ("Nur auf diesem Gerät …"). Offer
  "Ältere Links ohne Ablauf sperren" = `setStrictLinks(doc, true)` (owner).
- **Invite by account:** `inviteAccount`, `listInvitations`,
  `acceptInvitation`, `declineInvitation`, `accountFingerprint(userId)` (show
  it and compare: the server hands out the keys), `ownFingerprint()`. They
  need `configureAccount({ secret })`: the bridge must get the account
  secret (≥ 32 bytes, the same on every device, e.g. HKDF of the chuk_chat
  user key) from the Flutter host.
- **Bridge `setConfig`:** setting `window.__chukOfficeServer` now moves open
  documents at run time (sync.ts follows the property); calling
  `setSyncConfig({ syncUrl })` directly is the clean way. The access token
  from `setAccessToken` is used for registrations automatically.
- **Read-only / comment mode:** `canWrite(keys)` is true for members with role
  `edit` (no sign key); `canComment(keys)` / `opened.canComment` for the
  comment role: editors in `mode: 'view'` plus comment UI.
- **History pane:** `VersionInfo.author` is now the signed author when there
  is one; `opened.versionAuthors(id)` lists who changed what since the
  version before.
- **Editors:** commit pending input on `visibilitychange` (see ARCHITECTURE,
  protocol 3 rules).

App (round 3, later the same day): the sync side shipped protocol 3 under its own
names; the app uses them now: `createShareLink`, `revokeShareLink`,
`shareReadiness` / `onShareReadiness`, `inviteAccount`, `hasAccount`,
`ownFingerprint`, and `versionAuthors` on the opened handle (history avatars).
Still open from the table above: `setMemberRole` / `removeMember` for invited
accounts, changing the expiry of an existing link record, `accountUsage`,
`localDocStatus` (the app reads the `office-sync` meta store meanwhile), and the
host command `setContacts` (Flutter bridge).
