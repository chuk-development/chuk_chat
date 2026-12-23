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
registered when the document is made (or rotated). The server stores an
update, a snapshot, a version, a metadata record, a blob or a password wrap
only with a valid signature from the sign key. It also checks that each
update names the current chain (see `office/packages/sync/README.md`,
"History integrity").

The wire protocol (version 2) is in `office/packages/sync/src/protocol.ts`
(shared file) and described in `office/packages/sync/README.md`.

## Commands

```bash
npm install
npm run dev        # tsx src/main.ts, port 8787, data in ./data
npm run build      # esbuild bundle -> dist/server.mjs
npm start          # node dist/server.mjs
npm test           # vitest, 18 server tests (the big integration suite is in packages/sync)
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
| `PW_FAIL_PER_DOC_IP` | 5 | Wrong passwords per (doc, IP) per window |
| `PW_FAIL_PER_DOC` | 50 | Wrong passwords per doc (all IPs) per window |
| `PW_WINDOW_MS` | 15 min | Password lockout window |
| `HELLO_FAIL_PER_MIN` | 20 | Failed joins / wrong read tokens per IP, then the IP is refused for the minute |
| `TRUST_PROXY` | off | Take the IP from the first `X-Forwarded-For` entry. Only behind our own proxy (Traefik on dps) |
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
| `METRICS_TOKEN` | — | Bearer token for `/metrics` (unset = open) |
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
`x-office-read: <base64url read token>`. `token` = `Authorization: Bearer
<Supabase access token>`.

| Method and path | Auth | Body / answer |
|---|---|---|
| `GET /health` | — | `{ ok, service, version, protocol, accounts }` (503 while shutting down) |
| `GET /health/ready` | — | `{ ok }` after `SELECT 1` (Docker healthcheck) |
| `GET /metrics` | `METRICS_TOKEN` | Prometheus text, counts only |
| `POST /v1/docs` | token (accounts on) | `{ docId, verifyKey, readHash, sig }` → 201. 403 `quota_exceeded`, 409 exists |
| `DELETE /v1/docs/:id` | sign key (+ owner token) | `{ ts, sig }` over `docDeleteMessage` |
| `GET /v1/docs/:id/meta` | read | `{ rev, epoch, ct, sig }` (`ct: null` = no record) |
| `PUT /v1/docs/:id/meta` | sign key | `{ rev, ct, sig }`; `rev` must grow (409 otherwise); max 64 KiB |
| `PUT /v1/docs/:id/blobs/:blobId` | sign key | raw bytes, header `x-office-sig` = sig over `blobPutMessage(docId, blobId, size)`; `blobId` must be SHA-256 of the body. 201, 200 if it exists, 413 too large |
| `GET` / `HEAD /v1/docs/:id/blobs/:blobId` | read | raw bytes |
| `POST /v1/docs/:id/blobs/gc` | sign key | `{ ts, keep: [blobId], sig }` → `{ deleted, kept }`; keeps blobs named in `keep`, in any version, or younger than the grace time |
| `GET /v1/docs/:id/passwords/:slot` | — | `{ salt, params }` or 404 |
| `POST /v1/docs/:id/passwords/:slot/unlock` | — | `{ auth }` → `{ wrapped }`, 403 `wrong_password`, 429 `{ retryAfterMs }` |
| `PUT /v1/docs/:id/passwords/:slot` | sign key | `{ salt, params, authHash, wrapped, sig }`. Max 16 slots |
| `DELETE /v1/docs/:id/passwords/:slot` | sign key | `{ ts, sig }`; `ts` within 5 minutes |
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

SQLite (`PRAGMA user_version = 2`, WAL, `auto_vacuum = INCREMENTAL`):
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
