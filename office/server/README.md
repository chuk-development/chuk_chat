# @office/server

Blind relay and store for Chuk Office documents. Node 22, `ws`, SQLite
(`node:sqlite`, no native build). It keeps an ordered log of encrypted Yjs
updates per document, encrypted snapshots, encrypted named versions and
password wraps. It relays encrypted presence (awareness) and never stores it.
It never gets plaintext, document keys, sign keys or passwords.

Write access: every document has an Ed25519 verify key, registered when the
document is made. The server stores an update, a snapshot, a version or a
password wrap only with a valid signature from the sign key.

The wire protocol is in `office/packages/sync/src/protocol.ts` (shared file)
and described in `office/packages/sync/README.md`.

## Commands

```bash
npm install
npm run dev        # tsx src/main.ts, port 8787, data in ./data
npm run build      # esbuild bundle -> dist/server.mjs
npm start          # node dist/server.mjs
npm test           # vitest, 6 server tests (the big integration suite is in packages/sync)
npm run typecheck
```

Docker (build from the `office/` folder; `server/Dockerfile.dockerignore`
keeps the context small):

```bash
cd office
docker build -f server/Dockerfile -t office-server .
docker run -p 8787:8787 -v office-data:/data office-server
```

The image was built and started once on the dev PC (2026-12-23): `/health`
answered. Not deployed yet.

## Configuration (environment)

| Variable | Default | Meaning |
|---|---|---|
| `PORT` | `8787` | Listen port |
| `HOST` | `0.0.0.0` | Listen address |
| `DATA_DIR` | `./data` | Folder for `office.sqlite` (WAL mode) |
| `MAX_MESSAGE_BYTES` | 8 MiB | Largest WebSocket frame from a client; bigger frames close the socket (1009) |
| `MAX_DOC_BYTES` | 64 MiB | Snapshot + log of one document. More = `doc_too_large` (the client then makes a snapshot once) |
| `MAX_AWARENESS_BYTES` | 64 KiB | Largest awareness frame |
| `MAX_VERSIONS` | 500 | Named versions per document |
| `MAX_VERSION_BYTES` | 512 MiB | All versions of one document |
| `RATE_MSG_PER_SEC` / `RATE_MSG_BURST` | 300 / 1000 | WebSocket messages per IP (token bucket) |
| `RATE_BYTES_PER_SEC` / `RATE_BYTES_BURST` | 8 MiB / 32 MiB | WebSocket bytes per IP |
| `MAX_CONN_PER_IP` | 64 | Open sockets per IP |
| `RATE_HTTP_PER_MIN` | 120 | HTTP requests per IP (`/health` is not limited) |
| `RATE_CREATE_PER_HOUR` | 200 | New documents per IP |
| `PW_FAIL_PER_DOC_IP` | 5 | Wrong passwords per (doc, IP) per window |
| `PW_FAIL_PER_DOC` | 50 | Wrong passwords per doc (all IPs) per window |
| `PW_WINDOW_MS` | 15 min | Password lockout window |
| `HELLO_FAIL_PER_MIN` | 20 | Failed joins (unknown doc / wrong read token) per IP, then the IP is refused for the minute |
| `TRUST_PROXY` | off | Take the IP from the first `X-Forwarded-For` entry. Set it only behind our own proxy (Traefik on dps) |
| `CORS_ORIGIN` | `*` | No cookies are used, so `*` is safe |
| `PING_MS` | 30000 | Ping interval; a socket without pong is closed |

Rate limits live in memory and reset on restart.

## HTTP endpoints

All bodies are JSON; binary fields are base64url.

| Method and path | Body | Answer |
|---|---|---|
| `GET /health` | | `{ ok, service, version, protocol }` |
| `POST /v1/docs` | `{ docId, verifyKey, readHash, sig }` | 201. `sig` = Ed25519 over `createMessage(docId, readHash)`. 409 if the id exists |
| `GET /v1/docs/:id/passwords/:slot` | | `{ salt, params }` or 404 |
| `POST /v1/docs/:id/passwords/:slot/unlock` | `{ auth }` | `{ wrapped }`, 403 `wrong_password`, 429 `{ retryAfterMs }` |
| `PUT /v1/docs/:id/passwords/:slot` | `{ salt, params, authHash, wrapped, sig }` | Signed by the sign key. Max 16 slots |
| `DELETE /v1/docs/:id/passwords/:slot` | `{ ts, sig }` | Signed; `ts` within 5 minutes |

WebSocket: `GET /v1/ws` (one socket per open document). Binary frames only.

## Storage

Tables: `docs` (id, verify key, SHA-256 of the read token, head seq, snapshot
seq + ciphertext + signature, byte counts), `updates` (doc, seq, base seq,
ciphertext, signature, SHA-256 of the ciphertext; unique per doc + hash, so a
replayed frame is refused), `versions` (encrypted meta + encrypted state +
signature), `wraps` (salt, params, SHA-256 of the auth key, wrapped payload).

Compaction: a client sends an encrypted snapshot for `uptoSeq`; the server
deletes all log entries with `seq <= uptoSeq`. SQLite reuses the freed pages;
the file does not shrink by itself (`VACUUM` when needed).

## Threat model

The server and anyone who reads its disk or its traffic (behind TLS) is the
attacker we hide content from.

**The server sees:** document ids; which IP opens which document and when;
the size and timing of every update, snapshot, version and awareness frame
(so it sees roughly when and how much someone types); how many people are in
a document at the same time; that a password link exists, its slot name and
its Argon2 cost; the public verify key; signatures; the count of wrong
password tries.

**The server never sees:** document content, titles, version labels, user
names, colors, cursors and selections (all inside AES-GCM), the doc key, the
sign key, passwords, the Argon2 output and the key-wrapping key. Share link
keys are in the URL fragment, which browsers do not send.

**What the server can do if it is hostile:**

- Drop, delay or hold back updates (it cannot change or add content: clients
  check the Ed25519 signature of every entry and the AES-GCM tag). It can
  replay an old entry in a new position; Yjs ignores updates it has already
  applied, so that changes nothing.
- Guess passwords of password links offline (it has salt, params, auth hash
  and the wrap). Each guess costs one Argon2id with 64 MiB. Use long
  passwords for sensitive documents.
- Tell people apart by IP and timing.

**What someone with only a view key can do:** read, and send presence.
Their updates have no valid signature, and the server refuses them
(`bad_signature`). A view key plus a hostile server could add content only
for clients that skip the signature check (`verifySignatures: false`).

**What someone with only a document id can do:** nothing useful. A join needs
the read token, which comes from the doc key. Password info (salt, params) is
public per id; unlocking needs the right password, and tries are limited.

**Not covered yet:** no user accounts on this server. Anyone can create
documents, limited per IP only. Before going live, put an account check
(Supabase JWT from chuk_chat) in front of `POST /v1/docs`, or a quota per
account.

## Dependencies

| Package | License | Use |
|---|---|---|
| `ws` | MIT | WebSocket server |
| `esbuild` (dev) | MIT | Bundle for Docker |
| `tsx` (dev) | MIT | `npm run dev` |
| `vitest` (dev) | MIT | Tests |
| `typescript` (dev) | Apache-2.0 | Type check |
| `@types/node`, `@types/ws` (dev) | MIT | Types |

Shared source (bundled): `packages/crypto/src/{bytes,messages}.ts`,
`packages/sync/src/protocol.ts`.
