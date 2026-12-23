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
npm test          # vitest, 22 tests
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

## Crypto choices and parameters

- **Document key:** AES-256-GCM, 32 random bytes per document.
- **Frame:** `[0x01][12-byte random IV][ciphertext + 16-byte tag]`. 29 bytes
  of overhead. With random 96-bit IVs, one key is safe for about 2^32 frames
  (NIST SP 800-38D). A document never comes near that.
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
- **Bounds:** a client refuses params from the server outside
  m 8 KiB to 1 GiB, t 1 to 20, p 1 to 8. A hostile server cannot freeze the
  client with a huge cost. `wrapWithPassword` refuses less than m 19 MiB / t 2
  unless `allowWeak` is set (tests only).
- **Password text:** NFKC-normalised before hashing.

## Share links

The key is in the URL fragment. Browsers do not send the fragment to the server.

| Link | Fragment |
|---|---|
| Edit | `#k=<docKey>&s=<signKey>` (the verify key is derived from `s`) |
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
- Revoking access means a new document: new doc key and new sign key. Old
  links keep working for the old document id until it is deleted.

## Dependencies

| Package | License | Use |
|---|---|---|
| `@noble/curves` | MIT | Ed25519 fallback |
| `@noble/hashes` | MIT | Used by `@noble/curves` |
| `hash-wasm` | MIT | Argon2id (WASM) |
| `vitest` (dev) | MIT | Tests |
| `typescript` (dev) | Apache-2.0 | Type check |
| `@types/node` (dev) | MIT | Types |
