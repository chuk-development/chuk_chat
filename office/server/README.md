# @office/server

Blind relay and store for Chuk Office documents. Node 22, `ws`, SQLite
(`node:sqlite`, no native build). It keeps an ordered, hash-chained log of
encrypted Yjs updates per document, chunked encrypted snapshots, encrypted
named versions, encrypted metadata records, encrypted blobs (images,
attachments), password wraps, key epochs and, with accounts on, an encrypted
document index and an inbox per account. It relays encrypted presence
(awareness) and never stores it. It never gets plaintext, document keys,
sign keys or passwords.

Write access: every document has an Ed25519 verify key per key epoch,
registered when the document is made (or rotated), and (protocol 3) a member
list: member keys with a role (`owner`, `edit`, `comment`, `view`), signed by
the owner key. The server stores an update, a snapshot, a version, a
metadata record, a blob, a link record or a password wrap only with a valid
signature from the document sign key or from a member key whose role allows
it (updates: owner, edit, comment; everything else: owner, edit). It also
checks that each entry names the current chain (see
`office/packages/sync/README.md`, "History integrity"). It cannot check what
a commenter's update changes (it cannot read it); the clients do.

Join access (protocol 3): every join needs the read token. With the link
policy `strict` it also needs a credential: a link record (`l=` in the link:
not expired, not revoked) or a member key (signed `joinMessage`, ±5 min).
Sockets whose access ends (link revoked or expired, member removed, policy
switched to strict) are closed with 4003.

The wire protocol (version 3; a protocol 2 HELLO gets `bad_proto` and close
1002) is in `office/packages/sync/src/protocol.ts` (shared file) and
described in `office/packages/sync/README.md`.

## Commands

```bash
npm install
npm run dev        # tsx src/main.ts, port 8787, data in ./data
npm run build      # esbuild bundle -> dist/server.mjs
npm start          # node dist/server.mjs
npm test           # vitest, 19 server tests (the big integration suite is in packages/sync)
npm run typecheck
node dist/server.mjs backup /path/backup.sqlite   # consistent copy while the server runs
```

## Deploy (Docker, Dokploy)

Build from the `office/` folder (`server/Dockerfile.dockerignore` keeps the
context small):

```bash
cd office
docker build -f server/Dockerfile -t office-server .
docker run -p 8787:8787 -v office-data:/data office-server
docker compose -f server/docker-compose.yml up -d --build   # example with Traefik labels for Dokploy
```

The image runs as `node`, keeps everything in `/data` (volume), has a
`HEALTHCHECK` on `/health/ready` and stops on SIGTERM. Built and started on
the dev PC on 2026-12-23: `/health` and `/health/ready` answered, `docker
stop` ended it cleanly; `docker compose config` accepts the compose file. Not
deployed yet. Put the Supabase settings and `METRICS_TOKEN` into the Dokploy
environment, not into the file.

## Configuration (environment)

| Variable | Default | Meaning |
|---|---|---|
| `PORT` | `8787` | Listen port |
| `HOST` | `0.0.0.0` | Listen address |
| `DATA_DIR` | `./data` | `office.sqlite` (WAL) and `blobs/` |
| `MAX_MESSAGE_BYTES` | 8 MiB | Largest WebSocket frame from a client; bigger frames close the socket (1009). Larger messages come as fragments |
| `FRAG_BYTES` | 1 MiB | Fragment size the server uses for large messages |
| `MAX_ENTRY_BYTES` | 64 MiB | One log entry (encrypted update) after reassembly |
| `MAX_SNAPSHOT_BYTES` | 128 MiB | One snapshot after reassembly |
| `MAX_DOC_BYTES` | 256 MiB | Snapshot + log of one document. More = `doc_too_large` (the client then makes a snapshot once) |
| `MAX_AWARENESS_BYTES` | 64 KiB | Largest awareness frame |
| `MAX_VERSIONS` | 500 | Named versions per document |
| `MAX_VERSION_BYTES` | 1 GiB | All versions of one document |
| `MAX_BLOB_BYTES` | 50 MiB | One blob |
| `MAX_DOC_BLOB_BYTES` | 1 GiB | All blobs of one document |
| `BLOB_GC_GRACE_MS` | 24 h | A blob younger than this is never collected |
| `CHAIN_KEEP` | 0 (all) | Entry headers kept below the snapshot for chain proofs; 0 = keep all (about 200 bytes per entry) |
| `RATE_MSG_PER_SEC` / `RATE_MSG_BURST` | 300 / 1000 | WebSocket messages per IP (token bucket) |
| `RATE_BYTES_PER_SEC` / `RATE_BYTES_BURST` | 8 MiB / 64 MiB | WebSocket bytes per IP |
| `MAX_CONN_PER_IP` | 64 | Open sockets per IP |
| `RATE_HTTP_PER_MIN` | 600 | HTTP requests per IP (`/health*` and `/metrics` are not limited) |
| `RATE_CREATE_PER_HOUR` | 200 | New documents per IP |
| `PW_FAIL_PER_DOC_IP` | 5 | Free wrong passwords per (doc, IP); then exponential backoff (SEC-14) |
| `PW_BACKOFF_MS` / `PW_BACKOFF_MAX_MS` | 30 s / 1 h | First wait after the free tries, doubling per failure, capped |
| `PW_FAIL_PER_DOC` | 50 | Wrong passwords per doc (all IPs) per window; above it every try of that doc waits `PW_DOC_DELAY_MS` (no lock for everybody) |
| `PW_DOC_DELAY_MS` | 1000 | That delay |
| `PW_WINDOW_MS` | 15 min | Window of the per-doc counter; a quiet (doc, IP) is forgotten after this plus its current wait |
| `HELLO_FAIL_PER_MIN` | 20 | Failed joins / wrong read tokens per IP, then the IP is refused for the minute |
| `HELLO_TIMEOUT_MS` | 10 s | A socket without a valid HELLO in this time is closed (1008) (SEC-06) |
| `PRE_HELLO_MAX_BYTES` | 4096 | Largest frame before HELLO; fragments before HELLO close the socket |
| `MAX_PRE_HELLO_PER_IP` | 16 | Sockets per IP that have not joined yet |
| `MAX_FRAGMENT_BYTES` | 512 MiB | All open fragment sequences of all sockets together; a part above it is refused (`server busy`) |
| `FRAGMENT_IDLE_MS` | 30 s | An open fragment sequence without a new part is dropped |
| `TRUST_PROXY_HOPS` | 0 (off) | Proxies in front that append to `X-Forwarded-For`; the client IP is the entry that many places from the right (SEC-05). dps: `1` |
| `TRUSTED_PROXIES` | — | Comma list of proxy addresses/CIDRs; when set, `X-Forwarded-For` is walked from the right, skipping these. Wins over `TRUST_PROXY_HOPS` |
| `TRUST_CLOUDFLARE` | off | When the address found is a Cloudflare edge, take `CF-Connecting-IP`. dps: `1` |
| `CLOUDFLARE_IPS` | published list (2026-12) | Comma list overriding the built-in Cloudflare ranges (refresh from cloudflare.com/ips) |
| `IPV6_PREFIX` | 64 | IPv6 clients are limited per prefix (one host owns a /64) |
| `TRUST_PROXY` | off | Legacy. Used to take the first (client-chosen) entry; now the same as `TRUST_PROXY_HOPS=1` |
| `INBOX_PER_SENDER_HOUR` | 60 | Inbox messages one account may send per hour (SEC-11) |
| `INBOX_PER_PAIR_DAY` | 20 | Per (sender, receiver) per day |
| `INBOX_PER_SENDER_CAP` | 20 | Messages of one sender waiting in one inbox |
| `CORS_ORIGIN` | `*` | No cookies are used, so `*` is safe; set the app origin in production |
| `PING_MS` | 30000 | Ping interval; a socket without pong is closed |
| `SUPABASE_URL` | — | Turns accounts on. Keys from `<url>/auth/v1/.well-known/jwks.json` (ES256, RS256, EdDSA); issuer `<url>/auth/v1` |
| `SUPABASE_JWT_SECRET` | — | Turns accounts on with the legacy HS256 secret |
| `JWKS_URL` / `JWT_ISSUER` | derived | Overrides |
| `JWT_AUDIENCE` | `authenticated` | Expected `aud` |
| `QUOTA_DOCS` | 1000 | Documents per account |
| `QUOTA_BYTES` | 5 GiB | Bytes per account: log, snapshots, versions and blobs of all owned documents |
| `QUOTA_INDEX_ENTRIES` | 10000 | Entries in the account's document index |
| `LOG_LEVEL` | `info` | `debug`, `info`, `warn`, `error`, `silent` |
| `METRICS_TOKEN` | — | Bearer token for `/metrics`. Unset = `/metrics` answers 404 (SEC-21); the compose file refuses to start without it |
| `METRICS_OPEN` | off | Serve `/metrics` without a token (private networks only) |
| `MAINTENANCE_MS` | 10 min | Checkpoint, incremental vacuum, saving the rate-limit buckets |

Accounts are off unless `SUPABASE_URL`, `SUPABASE_JWT_SECRET` or `JWKS_URL`
is set (tests and self-hosting run without). With accounts on, creating a
document needs a valid access token; opening by link (read token), password
unlock and blob downloads stay anonymous. Tokens with role `anon` or
`service_role` are refused; the algorithm comes from the key (no `none`, no
HS256 with a public key). The JWKS is cached for 10 minutes and fetched again
on an unknown `kid`, at most every 30 s.

## HTTP endpoints

All bodies are JSON (binary fields base64url) unless noted. `read` = header
`x-office-read: <base64url read token>`, plus `x-office-access: <base64url
credential>` when the document's link policy is `strict` (then every write
needs it too). `editor` = signed by the document sign key or by a member key
with role owner or edit (`signer` / `x-office-signer` = its public key). `token` = `Authorization: Bearer
<Supabase access token>`.

| Method and path | Auth | Body / answer |
|---|---|---|
| `GET /health` | — | `{ ok, service, version, protocol, accounts }` (503 while shutting down) |
| `GET /health/ready` | — | `{ ok }` after `SELECT 1` (Docker healthcheck) |
| `GET /metrics` | `METRICS_TOKEN` | Prometheus text, counts only |
| `POST /v1/docs` | token (accounts on) | `{ docId, verifyKey, readHash, sig, roster?: { body, sig }, meta?: { rev, ct, sig, signer? }, policy? }` → 201; the same registration again → 200 `{ existing: true }` (idempotent: documents made offline); another key for the id → 409. `roster` becomes log entry 1 (owner claim + owner signature checked), `meta` the first metadata record, all in one transaction. 403 `quota_exceeded` |
| `DELETE /v1/docs/:id` | sign key (+ owner token) | `{ ts, sig }` over `docDeleteMessage` |
| `GET /v1/docs/:id/meta` | read | `{ rev, epoch, ct, sig, signer }` (`ct: null` = no record) |
| `PUT /v1/docs/:id/meta` | editor | `{ rev, ct, sig, signer? }`; `rev` must grow (409 otherwise); max 64 KiB |
| `GET /v1/docs/:id/roster` | read | `{ epoch, entries: [{ seq, epoch, baseSeq, baseHash, body, sig, signer }] }` (member list changes) |
| `GET /v1/docs/:id/links` | read | `{ policy, links: [{ id, role, expiresAt, revoked, createdAt }] }` (no secrets) |
| `PUT /v1/docs/:id/links/:linkId` | editor | `{ secretHash, role: view\|comment\|edit, expiresAt \| null, signer?, sig }` over `linkPutMessage`; max 200 per document; a revoked id stays revoked (409) |
| `DELETE /v1/docs/:id/links/:linkId` | editor | `{ ts, signer?, sig }` over `linkRevokeMessage`; closes its sockets |
| `PUT /v1/docs/:id/policy` | owner key (doc sign key without member list) | `{ policy: open\|strict, ts, signer?, sig }` over `linkPolicyMessage` |
| `PUT /v1/docs/:id/blobs/:blobId` | editor | raw bytes, header `x-office-sig` = sig over `blobPutMessage(docId, blobId, size)`, `x-office-signer` = member key (optional); `blobId` must be SHA-256 of the body. 201, 200 if it exists, 413 too large |
| `GET` / `HEAD /v1/docs/:id/blobs/:blobId` | read | raw bytes |
| `POST /v1/docs/:id/blobs/gc` | editor | `{ ts, keep: [blobId], sig, signer? }` → `{ deleted, kept }`; keeps blobs named in `keep`, in any version, or younger than the grace time |
| `GET /v1/docs/:id/passwords/:slot` | — | `{ salt, params }` or 404 |
| `POST /v1/docs/:id/passwords/:slot/unlock` | — | `{ auth }` → `{ wrapped }`, 403 `wrong_password`, 429 `{ retryAfterMs }` |
| `PUT /v1/docs/:id/passwords/:slot` | editor | `{ salt, params, authHash, wrapped, sig, signer? }`. Max 16 slots |
| `DELETE /v1/docs/:id/passwords/:slot` | editor | `{ ts, sig, signer? }`; `ts` within 5 minutes |
| `GET /v1/account` | token | `{ sub, docs, bytes, indexEntries, quota, boxKey }` |
| `GET /v1/account/index?since=rev` | token | `{ rev, entries: [{ id, rev, ct \| null }] }` (null = deleted) |
| `PUT /v1/account/index/:entryId` | token | `{ ct, ifRev? }` → `{ id, rev }`; 409 when `ifRev` is stale; max 16 KiB |
| `DELETE /v1/account/index/:entryId` | token | tombstone → `{ id, rev }` |
| `PUT /v1/account/box-key` | token | `{ publicKey }` (X25519, 32 bytes) |
| `GET /v1/accounts/:sub/box-key` | token | `{ publicKey }` |
| `POST /v1/accounts/:sub/inbox` | token | `{ ct }` (sealed box) → `{ id }`; max 1000 waiting per account |
| `GET /v1/account/inbox`, `DELETE /v1/account/inbox/:id` | token | own messages |

WebSocket: `GET /v1/ws` (one socket per open document). Binary frames only.

## Storage

SQLite (`PRAGMA user_version = 3`, WAL, `auto_vacuum = INCREMENTAL`;
schema 2 is migrated in place: new columns `signer` on `log` and `versions`,
`meta_signer`, `snap_signer`, `owner_key`, `roster_rev`, `link_policy` on
`docs`, new tables `members` (current member keys and roles), `rosters`
(every member list change, kept for ever) and `links` (link records: SHA-256
of the secret, role, expiry, revoked)):
`docs` (keys of the current epoch, head and chain hash, snapshot header,
version head, byte counters, owner, metadata record), `log` (one row per
entry: header with hashes and signature kept for ever, body dropped by
compaction; unique body hash per document, so a replayed entry is refused
even after compaction), `snap_chunks` (snapshot in 1 MiB chunks), `epochs`
(signed key rotation records with the encrypted key history), `versions` +
`version_blobs`, `wraps`, `blobs` (id, size, time; the bytes are files in
`DATA_DIR/blobs/<docId>/<blobId>`, written to a temp file, fsynced, renamed),
`accounts` (usage counters, box key), `index_entries`, `inbox`, `limits`
(rate limits). A data dir of the first prototype (schema 1) is moved aside as
`office.sqlite.v1-<time>.bak`.

Maintenance every `MAINTENANCE_MS`: WAL checkpoint, `PRAGMA
incremental_vacuum` when more than 256 pages are free, saving the token
buckets. Rate-limit windows (password tries, failed joins, creations) are
written through on every hit, so a restart does not reset them.

## Operations

- **Logs:** one JSON object per line (`ts`, `level`, `event`, fields) on
  stdout, warnings and errors on stderr. No content, keys, titles or tokens;
  documents appear as an 8-character id prefix, IPs as a salted 10-character
  hash (the salt changes on every start).
- **Metrics:** `/metrics`, counters and gauges only (connections, rooms,
  documents, bytes, entries, snapshots, versions, blobs, rate-limited, auth
  failures, bad signatures, chain rejects, quota rejects, rotations, errors).
- **Shutdown:** SIGTERM/SIGINT: stop accepting, `/health` turns 503, every
  socket gets close code 1012 (clients reconnect with backoff), the rate
  limits are saved, the WAL is checkpointed, the database closes. Hard exit
  after 15 s.
- **Backup:** `node server.mjs backup <file>` (or `docker exec <c> node
  /app/server.mjs backup /data/backup-$(date +%F).sqlite`) makes a consistent
  copy with `VACUUM INTO` while the server runs. Copy that file and the
  `blobs/` folder (rsync; blob files never change) to the Storage Box.
  Everything in both is ciphertext. Restoring an old backup is a rollback as
  far as clients are concerned: clients with newer state report `rollback`
  and push their state back; history after the backup is lost for clients
  that did not have it.
- **Disk:** the file does not shrink by itself after big deletions until the
  next maintenance run (incremental vacuum).

## Threat model (server side)

The server and anyone who reads its disk or its traffic (behind TLS) is the
attacker we hide content from. The client-side integrity checks and the
coverage of the attacks from the CCS 2026 paper on Proton Docs are in
`office/packages/sync/README.md`, "Threat model".

**The server sees:** document ids; which IP opens which document and when;
the size and timing of every update, snapshot, version, blob, metadata record
and awareness frame; how many people are in a document; the public verify
keys and signatures; that a password link exists, its slot name and its
Argon2 cost; the count of wrong password tries. With accounts: which account
created (owns) which document, its storage use, the number and size of its
index entries (not which documents they are), its X25519 box key, and which
account sent an inbox message to which account (after a key rotation).

**The server never sees:** document content, titles and all metadata,
version labels, user names, colors, cursors, blob contents and MIME types,
the doc key, the sign key, passwords, the Argon2 output, the account secret,
index entry contents. Share link keys are in the URL fragment, which browsers
do not send.

**What the server can do if it is hostile:** hold back or drop data
(detected by clients, see the sync README), refuse service, guess passwords
of password links offline (one Argon2id with 64 MiB per guess), tell people
apart by IP and timing, substitute a box key of an account (an attacker could
then receive new doc keys after a rotation meant for that account; see open
risks), hand old ciphertext to someone whose access was revoked (that person
had the old keys anyway; content after the rotation stays secret).

**What someone with only a view key can do:** read, send presence and
unsigned checkpoints (reported as warnings only), download blobs. Their
writes have no valid signature and are refused.

**Protocol 3, what the server now also sees:** the member list in plain
(public keys and roles; names are encrypted), which member key signed which
entry, link records (role, expiry, revoked, creation time; not the secret),
the link policy, and how each socket joined (read token only, which link,
which member key). **What it can do with it:** refuse or close access (it
could always refuse service); it cannot add a member (owner signature), cannot
sign as a member, and cannot make a commenter's text change count (clients
check). It could show a new joiner an older member list after compaction
(signed by the owner, so only one that existed); clients that saw a newer
one report `roster_rollback`.

**What someone with only a document id can do:** nothing useful. A join, a
metadata read and a blob download need the read token, which comes from the
doc key. Password info (salt, params) is public per id; unlocking needs the
right password, and tries are limited (also across restarts).

## Dependencies

| Package | License | Use |
|---|---|---|
| `ws` | MIT | WebSocket server |
| `esbuild` (dev) | MIT | Bundle for Docker |
| `tsx` (dev) | MIT | `npm run dev` |
| `vitest` (dev) | MIT | Tests |
| `typescript` (dev) | Apache-2.0 | Type check |
| `@types/node`, `@types/ws` (dev) | MIT | Types |

JWT verification uses `node:crypto` only (no JWT library). Shared source
(bundled): `packages/crypto/src/{bytes,messages}.ts`,
`packages/sync/src/protocol.ts`.

## Security fixes of 2026-12-23 (protocol 4)

Review: `_scratch/office/security/REPORT.md`. Tests: `test/security.test.ts`
here, `office/packages/sync/test/integration/security-fixes.test.ts`.

- **Owner-only operations (SEC-01, SEC-07, SEC-13).** On a document with a
  member list, key rotation (ROTATE `authSigner`/`authSig` over the same
  `rotateMessage`), DELETE, link records (PUT/DELETE), password slots
  (PUT/DELETE), the link policy and blob GC need the owner key
  (`roleCan.manage`). The document sign key (an edit link) only writes
  content and adds blobs. Documents without a member list keep the old
  sign-key rules. The owner signature of a rotation is stored
  (`epochs.auth_signer/auth_sig`) and sent in EPOCH; clients refuse a
  rotation of a member-list document without it.
- **Client address (SEC-05).** See `TRUST_PROXY_HOPS`, `TRUSTED_PROXIES`,
  `TRUST_CLOUDFLARE` above. The first `X-Forwarded-For` entry is never used.
  dps (Cloudflare -> Traefik -> container): Traefik appends the address it
  sees, which is a Cloudflare edge; `TRUST_PROXY_HOPS=1` picks it and
  `TRUST_CLOUDFLARE=1` swaps it for `CF-Connecting-IP`. Checked read-only on dps
  (2026-12-23, `/etc/dokploy/traefik/traefik.yml`): the entry points have no
  `forwardedHeaders.trustedIPs`, so Traefik drops any incoming
  `X-Forwarded-For` and sends only its peer address (the Cloudflare edge, or
  the client when the DNS record is not proxied). Both cases give the right
  client with the settings above; a forged `CF-Connecting-IP` from a
  non-Cloudflare peer is ignored. Should Traefik ever trust Cloudflare's
  headers, keep `TRUST_PROXY_HOPS=1`: the right-most entry is still the one
  Traefik appended. IPv6 is limited per /64.
- **Before HELLO (SEC-06).** One small frame, no fragments, 10 s timeout,
  16 such sockets per IP. After HELLO the reassembly limit depends on the
  role (view: 1 MiB); all sockets share `MAX_FRAGMENT_BYTES`; stalled
  sequences are dropped. Gauge `office_fragment_bytes`.
- **Inbox (SEC-11, SEC-22).** POST `/v1/accounts/:sub/inbox` needs `{ ct,
  docId, ts, signer?, sig }`: the receiver must have a box key; `sig` over
  `inboxSendMessage(docId, sub, SHA-256(ct), ts)` by a member key with
  owner/edit role (doc sign key only on a document without a member list).
  Limits per sender per hour, per pair per day, per sender in one inbox.
  The receiver blocks a sender: `PUT/DELETE /v1/account/blocks/:sub`, `GET
  /v1/account/blocks` (blocking deletes the waiting messages). Inbox rows
  carry `docId` and `fromKey` (the checked member key). Box-key lookups of
  unknown ids no longer create account rows.
- **Password unlock (SEC-14).** Exponential backoff per (doc, IP); the
  per-doc counter only adds `PW_DOC_DELAY_MS`. The server can still guess
  passwords offline (it has salt, params and `SHA-256(authKey)`): one
  Argon2id per guess, so only long passwords protect against the server.
- **Argon2 bounds (SEC-18).** Slots above m 256 MiB, t 6, p 4 are refused
  (the same bounds the clients apply).
- **Ed25519 (SEC-23).** Every signature check runs the rules of
  `office/packages/crypto/src/ed25519.ts` first (S < L, canonical R,
  prime-order key) and then node:crypto. Clients apply the same rules, so
  all verifiers accept the same set. Weak keys are refused at registration
  (`bad_key`) and as member keys.
- **Operations (SEC-21).** See `METRICS_TOKEN`. A failed JWKS fetch is not
  retried for 30 s (no request amplification against Supabase). Still open:
  pinning the `node:22-alpine` digest in the Dockerfile (needs a registry
  lookup) and an `iss` check for HS256 tokens (set `JWT_ISSUER`; without
  `SUPABASE_URL` there is no issuer to expect).

Migration: schema 4 adds columns in place (`epochs.auth_*`,
`inbox.doc_id/from_key`, table `blocks`). Protocol 3 clients get `bad_proto`
and must update (the app bundles the sync package). A document whose member
list existed when it was rotated by a protocol 3 client has an epoch record
without the owner signature: new clients refuse it (`epoch`). Only test
documents of 2026-12-23 can be affected: open them with `integrity: 'warn'`
and copy the content into a new document.
