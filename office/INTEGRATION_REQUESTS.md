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

## Security (from sync agent)

Fixes of the security review 2026-12-23 (`_scratch/office/security/REPORT.md`)
are in `packages/crypto`, `packages/sync` and `server` (**protocol 4**:
server and clients must update together; protocol 3 gets `bad_proto`). The
app side below is open. Tests on the sync side:
`packages/sync/test/integration/security-fixes.test.ts`,
`server/test/security.test.ts`, `packages/crypto/test/ed25519.test.ts`.

What changes for the app without any code (check the flows):

- `createLocalDocument` now defaults to `policy: 'strict'` (SEC-08). Every
  share link must carry a link record (`l=`): use `createLink` /
  `opened.links.create` (they do). A hand-built `#k=…&s=…` link without `l=`
  no longer joins a new document. `setPasswordLink` without `linkKeys` now
  makes a link record itself (returns `linkId`; store it with the share link
  so "revoke" can revoke it).
- Owner only (SEC-01, SEC-07, SEC-13), on documents with a member list:
  `opened.rotate`, `deleteDocument`, `createLink`, `revokeLink`,
  `setPasswordLink`, `removePasswordLink`, `setLinkPolicy`. Others get an
  error: `forbidden` (rotate, code on the Error) or `SyncHttpError` 403
  (`forbidden` / `not_owner`). Hide or disable these actions in the share
  dialog and the backstage for `role() !== 'owner'` and tell an editor
  "Nur der Besitzer kann …". `opened.blobs.gc()` now returns
  `{ deleted: 0, kept: 0, skipped: true }` for non-owners instead of
  deleting; keep calling it, it is harmless.
- Revoking an edit link ends access on a strict document; on an old `open`
  document it does not (the holder has the doc key). The UI should say so
  for old documents and offer "Alle Links widerrufen" (rotate) or
  `setStrictLinks(doc, true)` (SEC-07/SEC-08). Migration for old documents:
  existing documents keep `open`; the share dialog may offer a one-time
  switch to strict (warn: old links without a record stop working).

App work requested:

1. **SEC-02 share link origin.** Build share links from a fixed public
   origin (new `setConfig.linkOrigin`, default `https://office.chuk.chat`),
   never from `location.origin` when it is loopback (`127.0.0.1`,
   `localhost`, `[::1]`) or `file:`. Refuse to show a link when no public
   origin is set. Files: `app/src/integration/crypto.ts` (`linkOrigin`),
   `integration/sync.ts`, `components/shell/ShareDialog.tsx`; host:
   `lib/features/office/screens/office_screen.dart` (`shareOfficeLink`).
2. **SEC-03 never replace stored keys from a link.** For a known doc id:
   keep the stored key set; only add rights (`memberKey`, `signKey`, `link`)
   when `docKey` and `verifyKey` are the same; never drop `role: 'owner'` or
   the owner `memberKey`. A link with another `docKey` for a known id: ask,
   and keep the old set as a second entry. Same rule in the host's
   `rememberKeys` (`lib/features/office/storage/office_document_index.dart`).
   Files: `pages/EditorPage.tsx:86`, `stores/documents.ts:338`, `App.tsx:30`.
3. **SEC-04 bridge.** Accept `message` events only when
   `event.source === window.parent` and `event.origin` is in an allow list;
   post events to a fixed target origin, never `'*'`; do not emit
   `documentKeys` on the `parent` transport; `frame-ancestors 'none'` (or
   the host origin) for the web build. Files: `bridge/bridge.ts:56,86`,
   `bridge/host.ts`, `App.tsx`.
4. **SEC-08 UI.** New documents are strict (nothing to do); show in the
   share dialog when an expiry cannot be enforced (document `open`: read
   `listShareLinks(doc).policy`).
5. **SEC-10 file names.** Clean titles before they become file names
   (`components/shell/Backstage.tsx:68`: base name, strip `/ \ :` and control
   characters, length limit); the host must also reduce `suggestedName` to a
   base name (`lib/core/files/file_save_service.dart:131`).
6. **SEC-15 presence.** `opened.presence(clientId)` returns
   `{ verified, link?, key?, role?, name?, id? }`. In the presence list and
   on cursor labels: for `verified && key` show `name` from the member list
   (not the name in the awareness state); for `link` show "Link-Bearbeiter";
   for `!verified` show the typed name with a marker "nicht bestätigt".
   Presence frames are now signed (cost: one Ed25519 signature per sent
   frame, one check per received frame; about 0.05 to 0.2 ms each).
7. **SEC-17 AI token.** Ignore `baseUrl` for provider `chuk` (always
   `https://api.chuk.chat`), `integration/ai.tsx:63`.
8. **SEC-18 Argon2 warning.** Before `unlockPasswordLink`, the app may call
   `argon2AboveDefault(parseArgon2Params(params))` (from `@office/crypto`)
   and warn ("Dieser Link verlangt ungewöhnlich viel Rechenzeit"). The
   client now refuses params above m 256 MiB, t 6, p 4 by itself.
9. **SEC-11 / SEC-22 invitations.** `Invite.sender = { key, fingerprint,
   verified, role?, reason? }`. Show `from.sub` (resolved to a contact by the
   host) and the fingerprint; show `fromName` only next to them; mark or hide
   invitations with `verified: false`. New `AccountIndex.block(sub)`,
   `unblock(sub)`, `blocks()`: add "Absender blockieren" to an invitation.
   `sendKeyGrant(to, grant, from?)` needs the sender's member key (or the
   doc sign key on old documents); `rotateDocument` passes it already.
   Inbox errors: `404 no_box_key`, `403 not_member | blocked`,
   `429 rate_limited | inbox_full`.

## 10. AI from the Flutter chat (from the chat agent, 2026-12-23)

The Flutter chat drives the open editor through the bridge
(`src/bridge/ai-bridge.ts`, `aiExecute` / `aiResult`; docs/OFFICE.md,
"Office in the chat"). The bridge and its tests are in place; two lines in
files of the app shell are missing, so the chat's Office tools wait for an
editor that never registers and answer "the document did not open".

1. **Register the live editor** (`pages/EditorPage.tsx`, next to
   `const onReady = useCallback((a: AppEditorApi) => setApi(a), [])`):

   ```ts
   import { registerAiEditor } from '@/bridge/ai-editors'
   // live editor only (not the version preview)
   useEffect(() => (api ? registerAiEditor(doc.id, { app, api, mode: editorMode }) : undefined), [api, doc.id, app, editorMode])
   ```

   `api` is the `AppEditorApi` (it has `ai`, `exportFile`,
   `exportFormats`). `mode` 'view' / 'comment' makes the bridge refuse edits.

2. **SEC-02 share links** (`integration/crypto.ts`, `linkOrigin()`): the
   host now sends `setConfig { linkBase: 'https://office.chuk.chat' }`
   (validated in `bridge/protocol.ts`, kept in `hostConfig`). Use it, and
   never a loopback or `file:` origin:

   ```ts
   import { hostConfig } from '@/bridge/host'
   export function linkOrigin(): string {
     const base = hostConfig.get().linkBase
     if (base) return base.replace(/\/$/, '')
     const o = typeof location !== 'undefined' ? location.origin : ''
     return /^https:\/\//.test(o) && !/\/\/(127\.|localhost|\[::1\])/.test(o) ? o : 'https://office.chuk.chat'
   }
   ```

   The host rewrites a loopback link it gets in `shareRequested` too
   (`officePublicLink`), but "Link kopieren" in the page copies without the
   host.

3. **SEC-20 'unsafe-eval'** (`packages/docs/src/convert/pdf.ts`): the Typst
   compiler's wasm-bindgen glue calls `new Function(...)` for its default
   callbacks (strings in the WASM: `return true`, `return 0`,
   `return path`, `throw new Error('Dummy AccessModel ...')`, `throw new
   Error('Dummy Registry ...')`). The host CSP keeps `'unsafe-eval'` until
   pdf.ts passes its own access model and package registry (if the builder
   then no longer builds the defaults) or runs Typst in a worker with its
   own CSP. Please check which, then tell the host side to drop
   `'unsafe-eval'` (`lib/features/office/server/office_bundle_server.dart`).
