# @office/crypto

Keys and cryptography for Chuk Office. Runs in browsers and in Node 22. It
uses `globalThis.crypto.subtle` (WebCrypto) for AES-GCM, SHA-256, HKDF and,
when the platform has it, Ed25519. It uses `@noble/curves` for Ed25519 as a
fallback and `hash-wasm` for Argon2id.

`src/bytes.ts` and `src/messages.ts` have no dependencies. The server imports
them to check signatures.

## Commands

```bash
npm install
npm test          # vitest, 45 tests
npm run typecheck
```

## API

| Function | What it does |
|---|---|
| `generateDocKey()` | New random AES-256-GCM key (extractable `CryptoKey`). |
| `exportDocKey(key)` / `importDocKey(k)` | base64url string (32 bytes) to and from `CryptoKey`. `importDocKey` also takes raw bytes or a `CryptoKey`. |
| `encrypt(key, bytes, aad)` / `decrypt(key, frame, aad)` | AES-256-GCM frame. `decrypt` throws `DecryptError` on a wrong key, wrong AAD or any changed byte. |
| `aadFor(kind, docId)` | The AAD string `@office/sync` uses: `office/<kind>/v1\|<docId>`. Kinds: `update`, `snapshot`, `awareness`, `version-meta`, `version-state`. |
| `deriveReadToken(docKey, docId)` | HKDF-SHA256 token that proves knowledge of the doc key to the server. The server keeps only `SHA-256(token)`. |
| `generateSigningKeys()` | Ed25519 pair: `{ signKey, verifyKey }`, both base64url (32 bytes each). |
| `sign` / `verify` | Ed25519 with `@noble/curves` (synchronous). |
| `signAsync` / `verifyAsync` | Same result. Use native WebCrypto Ed25519 when it exists (Node 22, Chrome 137+, Firefox 129+, Safari 17+), else noble. About 10 times faster. |
| `createMessage`, `updateMessage`, `snapshotMessage`, `versionMessage`, `passwordSetMessage`, `passwordDeleteMessage` | The exact bytes that are signed. Each starts with its own domain tag, so a signature for one purpose is never valid for another. |
| `wrapWithPassword({ docId, slot, password, payload })` | Argon2id wrap of `{ docKey, verifyKey, signKey? }`. Returns `{ salt, params, authHash, wrapped }` for the server. |
| `derivePasswordKeys(password, salt, params, docId, slot)` | `{ kek, authKey }`. The reader sends `authKey` to the server, and decrypts `wrapped` locally with `kek`. |
| `unwrapWithPassword({ docId, slot, kek, wrapped })` | Decrypts the payload. Throws `DecryptError` on a wrong password. |
| `parseArgon2Params(s)` | Parses `argon2id$v=19$m=…,t=…,p=…` and checks bounds. |
| `encodeShareFragment` / `decodeShareFragment` / `shareUrl` | Share link fragments (see below). |
| `exportKeyRecord` / `importKeyRecord` | JSON record `{ v, docId, docKey, signKey?, verifyKey }` for the user's E2E key store. |
| `sealKeyRecord(masterKey, rec)` / `openKeyRecord(masterKey, docId, sealed)` | AES-GCM seal of that record with a key-store key (AAD binds the doc id). |
| `newDocId()` | 16 random bytes, base64url (22 characters). |

### API additions (protocol 2, all additive)

| Function | What it does |
|---|---|
| `UnsupportedVersionError` (extends `DecryptError`), `SUPPORTED_FRAME_VERSIONS`, `envelopeVersion(frame)` | Envelope versioning: an unknown version byte is reported as such |
| `entryMessage(kind, docId, epoch, baseSeq, baseHash, bodyHash)`, `ENTRY_KIND` | Signed message of a log entry (update or version) |
| `snapshotMessageV2`, `versionRecord` / `decodeVersionRecord`, `metaMessage`, `blobPutMessage`, `blobGcMessage` + `blobKeepList`, `rotateMessage`, `checkpointMessage`, `docDeleteMessage` | The other protocol 2 signed messages (`messages.ts`, no dependencies, the server imports it) |
| `chainGenesisInput` / `chainLinkInput` / `chainEpochInput` (messages.ts), `chainGenesis` / `chainLink` / `chainEpochStart` / `chainFingerprint` | Hash chain over the log (see `@office/sync` README) |
| `sha256Sync`, `createSha256()` | Synchronous / incremental SHA-256 (@noble/hashes). `sha256` now hashes inputs up to 64 KiB synchronously (faster than a WebCrypto round trip) |
| `encryptBlob(docKey, docId, bytes, mime)` → `{ ref, ct }`, `decryptBlob(ref, docId, ct)` | Blob encryption. `ref = { id, key, mime, size }`, `id` = SHA-256 of the ciphertext |
| `encodeBlobRef` / `decodeBlobRef` / `isBlobRef` / `findBlobRefs` | Ref string `office-blob:1:<id>.<key>.<size>.<mime>` and a finder for refs inside HTML/JSON/text |
| `deriveAccountKeys(secret)` → `{ indexKey, idKey, boxSecret, boxPublic }` | All account keys from one secret (≥ 32 bytes) |
| `indexEntryId(keys, docId)`, `sealIndexEntry` / `openIndexEntry` | Encrypted account index entries under opaque ids |
| `sealToPublicKey(pub, bytes, context)` / `openSealed(keys, box, context)` | Sealed box (X25519 + HKDF + AES-GCM) for the account inbox |
| `sealKeyHistory` / `openKeyHistory`, `KeyEpoch` | Old doc keys, encrypted with the new doc key after a rotation |
| `aadFor` kinds `doc-meta`, `key-history` | New AAD kinds |

### API additions (protocol 3, all additive)

| Function | What it does |
|---|---|
| `ENTRY_KIND.roster` (2), `entryMessage` | Member list changes are log entries with their own domain tag `office/entry-roster/v1` |
| `roster.ts` (no dependencies, the server imports `@office/crypto/roster`): `encodeRoster` / `decodeRoster`, `rosterStep(state, rec, { docId, epoch })`, `rosterMembers`, `roleCan`, `MEMBER_ROLES`, `MemberRole` | The member list rules, shared by server and clients (see `@office/sync` README, "Members") |
| `ownerClaimMessage`, `rekeyMessage`, `joinMessage`, `linkRecordBody`, `linkPutMessage`, `linkRevokeMessage`, `linkPolicyMessage` (messages.ts) | Signed messages of protocol 3, each with its own domain |
| `encodeCredential` / `decodeCredential` | Join credential (HELLO `auth`, header `x-office-access`): link `{ id, secret }` or member `{ key, ts, sig }` |
| `encodeLinkToken` / `decodeLinkToken`, `LINK_ID_RE` | `<linkId>.<secret>` as it travels in a link (`l=`) |
| `ShareFragment` fields `memberKey` (`m=`), `role` (`r=`), `link` (`l=`) | Comment links carry a comment member key; older links decode unchanged |
| `sealRosterInfo` / `openRosterInfo`, AAD kind `roster-info` | Display names in the member list, AES-GCM with the doc key of the epoch, bound to doc, epoch and rev |
| `keyFingerprint(publicKey)` | "XXXX-XXXX-XXXX-XXXX" of a public key (box keys, member keys) to compare out of band |

## Crypto choices and parameters

- **Document key:** AES-256-GCM, 32 random bytes per document.
- **Frame:** `[0x01][12-byte random IV][ciphertext + 16-byte tag]`. 29 bytes
  of overhead. With random 96-bit IVs, one key is safe for about 2^32 frames
  (NIST SP 800-38D). A document never comes near that.
- **Envelope versions:** the first byte of every frame (and of every sealed
  box) is its version. `decrypt` opens the versions in
  `SUPPORTED_FRAME_VERSIONS` and throws `UnsupportedVersionError` for others,
  so a newer scheme can be added next to the old one. Signed messages carry
  their version in the domain tag (`office/entry-update/v2`); JSON payloads
  carry `v: 1`; share links may carry `x=1` (other values are refused).
- **Blobs:** per-blob key `HKDF(docKey, "office/blob-key/v1|docId|mime|SHA-256(plaintext)")`,
  IV `HKDF(blobKey, "office/blob-iv/v1")`, AAD `office/blob/v1|docId|mime`.
  Each key encrypts exactly one plaintext, so the fixed IV is safe, and the
  same bytes in the same document and key epoch give the same blob (stored
  once). The server can see that two uploads in one document are equal, not
  what they are. The blob key travels in the ref inside the encrypted Y.Doc,
  so blobs survive a key rotation unchanged.
- **Account keys:** `HKDF(secret, "office/account-index-key/v1")` (AES-GCM),
  `…-index-id/v1` (HMAC for entry ids), `…-box/v1` (X25519 secret). The app
  provides the secret (for example from the chuk_chat user key).
- **Sealed box:** X25519 with a fresh ephemeral key, HKDF info binds both
  public keys and a context string (the inbox uses `office/key-grant/v1|<sub>`).
- **Member keys (protocol 3):** each member's own Ed25519 key signs its
  writes; the owner key signs the member list; the document sign key only
  signs the owner claim once (and stays the "anyone with the edit link" key).
  A member key is a separate key pair, never derived from the doc key.
- **Link secret:** 32 random bytes per link; the server keeps SHA-256 of it.
- **Separate keys for separate jobs:** AES doc key (encryption), Ed25519 sign
  key (signatures), X25519 box key (key transport), HKDF subkeys for read
  token, password KEK/auth, blobs and account data. No key pair is used for
  both encryption and signing, and nothing signs a secret (the two misuses the
  CCS 2026 paper found in Proton Docs).
- **AAD:** `office/<kind>/v1|<docId>`. A frame cannot be moved to another
  document or used as another kind (for example an awareness frame as an
  update).
- **Read token:** `HKDF-SHA256(docKey, info="office/read-token/v1|<docId>")`.
- **Signatures:** Ed25519 (RFC 8032). Signed messages are length-prefixed
  fields after a domain tag. Update: `(docId, baseSeq, SHA-256(ciphertext))`.
- **Password wrap:** Argon2id v1.3, **m = 64 MiB, t = 3, p = 1**, 32-byte
  output, 16-byte random salt. That is above the OWASP minimum (19 MiB, t=2)
  and uses the RFC 9106 memory size. Measured: about 250 ms per derivation in
  Node on the dev PC, estimated (not measured) 0.5 to 1.5 s on a mid-range phone. From the Argon2
  output, HKDF makes two keys: `kek` (AES-GCM, wraps the payload) and
  `authKey`. The server stores `SHA-256(authKey)` and releases the wrapped
  payload only to a client that shows `authKey`. So an outside attacker can
  only guess online, and the server limits the tries. The server itself can
  still guess offline, at the cost of one Argon2id per guess (see the threat
  model in `office/server/README.md`).
- **Bounds (SEC-18):** a client refuses params from the server outside
  m 8 KiB to 256 MiB, t 1 to 6, p 1 to 4 (the server refuses such slots
  too). A hostile server cannot freeze a phone with a huge cost.
  `argon2AboveDefault(p)` is true above the default (64 MiB, t 3, p 1): show
  a warning before running such params. `wrapWithPassword` refuses less than m 19 MiB / t 2
  unless `allowWeak` is set (tests only).
- **Password text:** NFKC-normalised before hashing.

## Strict Ed25519 (SEC-23)

`ed25519.ts` (no dependencies, BigInt; the server imports it by relative
path) holds the rules every verifier applies before the library: signature
64 bytes, key 32 bytes, S < L, canonical R encoding, key canonical and in
the prime-order subgroup (`isStrictPublicKey`, cached; small-order and
mixed-order keys are refused). `verify` (noble, RFC 8032 mode, plus a
torsion check of R because noble checks the cofactored equation),
`verifyAsync` (WebCrypto, cofactorless) and the server (node:crypto,
cofactorless) then accept exactly the same signatures. Test vectors with the
edge cases (S + L, the 8 small-order keys, non-canonical key and R, a key
with a torsion part, R with a torsion part): `test/ed25519-vectors.ts`,
checked in `test/ed25519.test.ts` and `office/server/test/security.test.ts`.

Protocol 4 messages (`messages.ts`, `SIG_DOMAIN_V4`): `awarenessMessage`
(signed presence), `inboxSendMessage` (inbox sender proof), `inviteMessage`
(the inviter signs whom it invites). Key rotation and delete reuse
`rotateMessage` / `docDeleteMessage`, signed a second time by the owner key.
`roleCan.manage` (roster.ts): who may rotate, delete, manage links,
password slots and blob GC (the owner).

## Share links

The key is in the URL fragment. Browsers do not send the fragment to the server.

| Link | Fragment |
|---|---|
| Edit | `#k=<docKey>&s=<signKey>` (the verify key is derived from `s`) |
| Edit, with a link record | `#k=…&s=…&l=<id>.<secret>` |
| Comment | `#k=<docKey>&v=<verifyKey>&m=<commentKey>&r=comment&l=<id>.<secret>` |
| View | `#k=<docKey>&v=<verifyKey>` |
| Password, default slot | `#p=1` |
| Password, named slot | `#p=1&w=<slot>` |

The view link carries `v`, so a reader can check the signature of every entry
it gets from the server. Without it, a server and someone with only the view
key together could add content. `decodeShareFragment` rejects a link where
`s` and `v` do not match.

## Limits

- `importDocKey` needs exactly 32 bytes. `deriveReadToken` needs an
  extractable key or the raw string.
- Revoking access no longer needs a new document: `@office/sync` rotates the
  doc key and sign key under the same document id (key epochs). Old links
  stop working at once.

## Dependencies

| Package | License | Use |
|---|---|---|
| `@noble/curves` | MIT | Ed25519 fallback |
| `@noble/hashes` | MIT | Used by `@noble/curves` |
| `hash-wasm` | MIT | Argon2id (WASM) |
| `vitest` (dev) | MIT | Tests |
| `typescript` (dev) | Apache-2.0 | Type check |
| `@types/node` (dev) | MIT | Types |
