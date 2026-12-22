# MCP Connectors

Remote MCP servers, connected from the app. A connector is a URL and a
sign-in — nothing is installed, so the same connector works on a phone and
on a laptop. Local (stdio) MCP servers are deliberately not supported.

## What happens when the reader taps Connect

1. `POST` an `initialize` request to the server URL (Streamable HTTP,
   offers spec revision `2025-11-25`). A server that refuses it with a
   2026-07-28 error is stateless: the app then calls `server/discover` and
   sends `_meta` and the `Mcp-*` headers on each request. Full status:
   `docs/MCP_SPEC_STATUS.md`.
2. A `401` carries `WWW-Authenticate`. Its `resource_metadata` URL leads to
   the protected resource metadata (RFC 9728), which names the
   authorization server.
3. The authorization server metadata is read from
   `/.well-known/oauth-authorization-server` or the OpenID equivalent
   (RFC 8414). Its `issuer` must be the issuer the resource metadata named.
4. The app gets a `client_id` with no setup per service. Where the server
   supports Client ID Metadata Documents, the `client_id` is
   `https://api.chuk.chat/oauth/client/<random>` (api_server
   `routers/oauth_client.py`; one URL per sign-in), and the server reads the
   name and the logo there. Otherwise the app registers itself (RFC 7591,
   `POST /register`) with the same metadata, `logo_uri` included. That logo is
   what the consent screen shows. **Nothing is pre-registered per service** —
   this is what makes "paste any MCP URL" work.
5. The browser opens the authorization URL with PKCE (S256) and the
   `resource` parameter (RFC 8707). A loopback listener on `127.0.0.1`
   catches the redirect (RFC 8252), so no custom URL scheme and no
   manifest entry is needed on any **native** platform — Android, iOS,
   Linux, Windows and macOS all take the same path. Web cannot open that
   port, which is why it is excluded (see "Feature flag" below).
6. The code is exchanged for tokens. `state` and `iss` are checked first.
7. `tools/list` is called, and every tool is registered with the ordinary
   `ToolExecutor` as `ToolType.mcp`.

The device lists the tools itself (`McpService.refreshTools`), right after
the connect, also when no Agents host is attached. Every turn first calls
`McpService.ensureTools`: it waits up to 8 s for any connector that has no
tools yet, so a connector signed in a moment ago is in the next turn of an
open, an old or a new chat (CHAT-272). A failed listing is retried after
one minute, not on every turn. The listing stores only the tools;
`checkedAt` and the error stay the host's verdict. A disconnect removes the
tools at once (the `connections` listener in `mcp_tool_bridge.dart`).

Tokens, refresh tokens and the registered client id live in
`FlutterSecureStorage`, keyed `mcp_secrets_<id>`. The connection itself
(name, URL, cached tool list) is plain SharedPreferences — it holds no
secret.

## Cost in the prompt

Zero until used. MCP tools register like every other tool, so they are
found through `find_tools` rather than listed in every prompt. A server
with forty tools costs nothing on a turn that does not need it.

## Tool names

`<server-id>_<tool>`, sanitized and capped at 64 characters, so two servers
that both offer `search` stay apart. `McpConnection.toolNameFor` is the
single definition; `McpService.resolve` maps a name back to its server.

## Files

| File | What |
|------|------|
| `lib/features/connectors/mcp/mcp_client.dart` | Streamable HTTP transport: initialize, tools/list, tools/call, SSE replies, session id |
| `lib/features/connectors/mcp/mcp_oauth.dart` | Discovery, dynamic registration, PKCE, token exchange and refresh |
| `lib/services/mcp/mcp_redirect*.dart` | The loopback listener that catches the browser redirect |
| `lib/features/connectors/mcp/mcp_service.dart` | Connect, disconnect, store, call |
| `lib/features/connectors/mcp/mcp_catalogue.dart` | The offered connectors and the registry search |
| `lib/features/connectors/mcp/mcp_tool_bridge.dart` | Registers connected tools with the executor |
| `lib/features/connectors/screens/mcp_connectors_page.dart` | The Connectors screen and one connector's detail |
| api_server `routers/mcp_github.py` | The GitHub relay: our session in, the user's GitHub token out |
| api_server `mcp_proxy.py` | Which headers may cross that hop, in each direction |

## What cannot be listed

A catalogue entry must support **dynamic client registration** (RFC 7591).
The app carries no client id, so a server whose authorization server has no
`registration_endpoint` cannot be connected the ordinary way. GitHub is the
known case: `api.githubcopilot.com` points at `github.com/login/oauth`,
which expects a pre-registered OAuth app.

`test/mcp/mcp_endpoints_live_test.dart` checks every catalogue entry against
the real server and fails on exactly this. It is skipped unless run with
`--dart-define=MCP_LIVE=true`.

A server that cannot be listed here can still be reached through a
first-party connector, below — which is what GitHub now is.

## First-party connectors

`firstPartyConnectors()` in `mcp_catalogue.dart` lists the servers our own
API server fronts. They differ from the catalogue in two ways: their
address follows whichever API server the build talks to, so it is not a
constant; and they need no browser sign-in, because the reader is signed in
to us already. `McpConnection.auth` records which of the two a connection
is, and `McpService` reads the app's Supabase session token fresh on every
call — it rotates, so a stored copy would be stale within the hour.

**GitHub** is the one that exists today, at `/v1/mcp/github`:

1. The reader connects GitHub once under Settings → GitHub.
   That is the device flow (RFC 8628) that was already there for `git` and
   `gh` inside the sandbox; the token is encrypted and stored server-side.
2. The Connectors screen offers GitHub like any other connector. Connect
   sends `initialize` to our API server with the app's session token.
3. `routers/mcp_github.py` on the API server relays the MCP conversation to
   `api.githubcopilot.com/mcp/` and puts the user's GitHub token on it.
   Session id, protocol version and SSE replies pass through; our own
   `Authorization` header, cookies and forwarding headers do not.
4. Not connected yet → **403** with a sentence saying so, and a rejected
   GitHub token → 403 as well. Never 401: the client reads a 401 on an MCP
   endpoint as "this needs OAuth" and would start a discovery against an
   authorization server that is ours, not GitHub's.

The GitHub token never reaches the device — the same property the sandbox
injection relies on. One token, two consumers.

> **Legacy path.** This server-side token model is being retired. Under
> `COWORK_SELF_HOSTED_PIVOT.md` the server becomes zero-knowledge: credentials
> stay on the client (as the ordinary MCP OAuth connectors already do) and are
> forwarded to a user-hosted backend, never held server-side. Keep this working
> until that backend ships; do not build new server-side credential consumers.

## Chukdoo (built-in connector, not MCP)

The first row of the list ("Built in", or under "Connected" once paired) is
the user's Chukdoo account (tasks, calendars and events, notes, habits). It
is not an MCP server: it uses the vendored `vendor/chukdoo_core` package
(source of truth: `chukdoo/packages/chukdoo_core`, see its
`docs/AI_ACCESS.md`) and talks to the chukdoo Supabase project directly.

- **Pairing.** Connect opens a pairing request (`PairingClient.start`,
  device kind `chuk_chat`, name `Chuk Chat`) and shows the code
  `XXXXX-XXXXX`. The user types it in Chukdoo -> Settings -> AI access ->
  Pair a device and approves. The app polls (`waitForApproval`) and gets a
  device token plus the chukdoo data key, sealed to this app. Cancel or
  leaving the page stops the polling at once (`_CancellableClient`).
- **Storage.** The credentials are the connector. Local copy: secure
  storage, key `chukdoo_connector_v1_<user id>`. Cloud copy: table
  `chukdoo_connectors` (one row per user, AES-256-GCM envelope made with the
  chuk_chat key, migration `20261102000000_chukdoo_connectors.sql`). Both
  hold a `ChukdooRecord`: the credentials or a tombstone
  (`disconnected` / `revoked`) with `updated_at`. On every pull the newer
  record wins, so a connect or a disconnect on one install reaches all of
  them. Pulls run when `ToolCallHandler` starts and on the chat sync tick
  (throttled to once a minute).
- **Tools.** `ToolType.chukdoo`, names `chukdoo_<tool>` (`chukdoo_list_todos`,
  ...), registered by `lib/features/connectors/chukdoo/chukdoo_tool_bridge.dart` from the
  connector state and routed in `ToolExecutor.execute`. The hard deletes
  (`delete_todo`, `delete_note`, `delete_event`, `delete_habit`) are held back
  until the tool loop has a per-call approval step (`isOfferedChukdooTool`,
  bead chuk_chat-e4a7); `update_note` is offered without `content` (which
  replaces the whole body), `append` stays. `find_tools` finds
  them by English and German tags (todo, aufgaben, termin, notiz, ...). Read-
  only tools may run in parallel; Chukdoo results do not trigger the
  `[VERIFY]` pass. The prompt lists "Chukdoo" with the connected servers.
- **Disconnect** calls `device_unpair` (best effort), then writes a
  `disconnected` tombstone locally and to the cloud.
- **Revoked device.** A tool call rejected with the device-token error
  (`code 28000` / `invalid device token`; a bare gateway 401 does not count,
  so do not switch to `isUnauthorized`) first re-reads the cloud copy: a
  newer pairing there is adopted instead. Otherwise it writes a `revoked`
  tombstone: the tools go away, the
  model is told to ask the user to connect again, and the page shows
  "Chukdoo access was removed in the Chukdoo app".
- **Sign-out** drops the local copy; the cloud copy brings it back on the
  next sign-in. A password change seals the cloud copy again with the new
  key (`PasswordChangeService`).
- **Config.** `CHUKDOO_SUPABASE_URL` and `CHUKDOO_SUPABASE_ANON_KEY` (chukdoo's
  own project URL and anon key): `--dart-define` (run.sh, build.sh,
  scripts/build-release.sh, CI from the GitHub secrets of the same names), `lib/app/config/web_env.dart` (Dockerfile.web build args), or the
  desktop `.env`. Either value empty = the row is hidden
  (`lib/features/connectors/chukdoo/chukdoo_config.dart`).
- **Tests.** `test/features/connectors/chukdoo/chukdoo_connector_test.dart`,
  `test/features/connectors/screens/chukdoo_connector_page_test.dart`.
- **Pairing fails with "Could not reach Chukdoo" / DNS errors / HTTP 521?**
  The chukdoo Supabase project (ref `lmgbdpefnannvkcdkdup`, free plan) is
  paused after inactivity; on 2026-11-02 it was `INACTIVE` and its host did
  not resolve. Check `GET https://api.supabase.com/v1/projects/<ref>` and
  restore with `POST .../v1/projects/<ref>/restore` (same token and
  User-Agent as in `docs/DATABASE.md`), then wait for `ACTIVE_HEALTHY`
  (a few minutes).

## Adding a connector to the catalogue

Add an entry to `kMcpCatalogue` with an `id`, a name, the endpoint and a
category from `kMcpCategories`.

When adding or editing an MCP server catalogue entry, set its `iconUrl`
explicitly to the real verified logo. Do not rely on the auto favicon
fallback, which mis-resolves service subdomains: `mcp.mail.superhuman.com`
gave Superhuman a Play-Store icon, and `ai.todoist.net` gave Todoist none. A
reliable choice is `https://www.google.com/s2/favicons?domain=<brand.com>&sz=128`.
Check the icon actually loads before you commit.

Anything not in the catalogue is still reachable: search queries the
official registry at `registry.modelcontextprotocol.io`, and "Add by URL"
needs no entry at all.

## Feature flag

`FEATURE_MCP`, default **on**. Web is excluded in the settings entry: a web
page cannot open a loopback port, so connecting there would fail halfway
through. Supporting web needs a redirect page on our own origin.

## Debugging a connector the Agents host cannot use

The host dials every forwarded connector itself (`agents/runtime/.../mcp_client.py`)
and reports the result in the `mcp_tools` frame, with `error` and a structural
`error_kind` (`auth` / `network` / `other`, docs/WIRE_CONTRACT.md). The app shows
`auth` as "Sign-in expired" / "Anmeldung abgelaufen", `network` as "Server not
answering" / "Server antwortet nicht".

The host logs one line per failed dial and per refused token refresh, never a
token:

```bash
journalctl --user -u agents-manager --since -10min | grep -E 'mcp dial|mcp token refresh'
# mcp dial failed: server=Fastmail host=api.fastmail.com kind=auth error=...
# mcp token refresh refused: endpoint=api.fastmail.com status=400 error=invalid_grant
```

`invalid_grant` means the provider revoked the refresh token: only a new sign-in
helps. Reconnect on the detail page always runs the browser sign-in
(`McpService.connect(forceSignIn: true)`); before 2026-10-29 it reused the stored
record whenever it held a refresh token, so it could never fix a dead grant.
The app sends `mcp_probe` when the Connectors page opens and when it reconnects to
the host, so a host restart (`systemctl --user restart agents-manager`) is enough
to get fresh log lines. `_scratch/grants_meta.py` (run with
`agents/host/.venv/bin/python`) prints the metadata of the sealed
`~/.local/share/chuk-agents/mcp-grants.json` without any token.

## Who renews a sign-in (bead chuk_chat-meoz)

In the Agents build the **host is the one side that refreshes** a forwarded
OAuth sign-in. Two refreshers of one grant kill it when the provider rotates
refresh tokens (Fastmail: each refresh makes the old refresh token AND the old
access token invalid; the second refresher gets `invalid_grant`).

- `McpStore.forwardPayloads` never refreshes. It forwards the bearer as it is,
  with the `oauth` block. (Until 2026-10-29 it refreshed a lapsed bearer on every
  task start and probe, while the host refreshed the same grant: that was the
  second refresher.)
- `McpService._clientFor` (a chuk_chat chat in the Agents build) does not
  refresh while a host is paired. It sends a probe and waits for the host's
  `mcp_credentials` frame. The host sends one whenever its tokens differ from
  the forwarded ones (`_queue_newer_mcp_credentials`), rotated or not.
- Host: one `OAuthGrantStore` per process (`mcp-grants.json`, sealed, written
  with fsync + rename before the new token is used). `GrantKeeper` (tick 5 min)
  renews every live grant 10 min before its access token lapses (Fastmail:
  about once an hour), and at least every 6 h. A renewal that fails without a
  dead grant (network, 5xx, 429) is retried with backoff (5 min, doubling, at
  most 1 h) and kept on the grant as `failures` / `last_error`.
- **One grant file, many processes (CHAT-385).** Every process on the file
  (a second host, an eval host, `scripts/agents_e2e_probe.py`) reads the file
  again when its stamp changed, and writes by merge under `flock`
  (`mcp-grants.json.lock`): a write never puts a stale copy of a grant back.
  A refresh holds `mcp-grants.json.refresh.lock` from reading the refresh
  token to writing the rotated one, so no process spends a token another one
  has spent. Before, each process trusted its memory: the second one reused an
  old refresh token, and Fastmail revoked the whole sign-in. On 2026-12-22
  every grant on the owner's host was dead that way.
- `agents-host run` holds `<workspace>/host.lock`: a second host on the same
  workspace refuses to start.
- `agents-host status` lists every sign-in the host keeps (state, last
  renewal, access token expiry; never a token). The journal has one line per
  renewal (`mcp grant renewed: server=… expires_in=…`), per failed renewal and
  per dead grant.
- Devices without a host (a build without `FEATURE_AGENTS`) refresh
  themselves and share the grant through the encrypted mirror. Before a
  refresh a device takes the mirror's state when another device has moved the
  grant on (same client, other refresh token, later expiry), and a mirror push
  never writes a stale grant over a newer one (`McpService.newerGrantState`).
- **A refresh token the grant never had is an alternate, not a replacement**
  (CHAT-78). While the host's own token is alive, an unknown token a device
  forwards waits in `alternates` (at most 4). When the provider refuses the
  current token, the alternates are tried, newest first; only when all are
  refused is the grant dead. Before, an unknown token replaced the host's on
  sight ("device wins"). An old copy from another device (or from a build
  that still refreshed on the device) then killed the grant at the next
  refresh: Canva and Plane died that way on 2026-10-29 15:11 (adopted and
  refused in the same second), Fastmail on 2026-10-31 09:36, two hours after
  the host took a device token at 07:30. A dead grant never healed by itself,
  which read as "the sign-in expires after a week".
- Still a second refresher: a build without `FEATURE_AGENTS` (a GitHub
  release, the web app) refreshes its own copy and rotates the grant under
  the host. The alternate rule lets the host survive that once the Agents app
  forwards the rotated token; until then the next host refresh tries its own
  token, then the alternates.
- `invalid_grant` / `invalid_client` marks the grant dead: no more refresh
  requests for that token (it used to try ~4 times per dial), `error_kind: auth`,
  and ONE push "<Connector>: sign-in expired" (`notify_connector_expired`,
  kind `mcp_signin_expired`, `session_key` `mcp-connector:<id>`). The tap opens
  the connector and starts the browser sign-in (`reconnectOnOpen`).
  A new sign-in cannot be automatic: OAuth consent needs the person in a browser.
- Sign out: the device deletes its record and queues the sign-in in a
  persisted outbox (`mcp_pending_signouts_v1`); every probe carries the outbox
  as `mcp_signed_out` until the host answers with `signed_out_ack`. The host
  forgets exactly that grant (idempotent), also when it was offline at the
  time of the sign-out.
  Never by omission from `mcp_servers` (a second device with an older list must
  not wipe grants the first one holds).
- `mcp_tools` entries carry `client_id`; the app ignores an entry of a sign-in
  it has replaced (a frame in flight across a Reconnect).
- Every sign-in registers a new client as `McpOAuth.clientName` ("Chuk Chat").
  A stored client registered under another name ("Agents") signs in again on
  the next connect.

## Fake server for tests and manual runs

`agents/runtime/tests/fake_mcp_oauth.py`: local MCP + OAuth server (stdlib
Python), rotating refresh tokens, short access tokens, auto-consent, admin
switches `POST /admin/revoke`, `POST /admin/expire`, `GET /admin/state`.

```bash
python3 agents/runtime/tests/fake_mcp_oauth.py --port 8765 --access-ttl 120
# then "Add by URL": http://127.0.0.1:8765/mcp
```

Tests against it: `agents/runtime/tests/test_mcp_oauth_e2e.py`,
`agents/executor/tests/test_mcp_oauth_probe_e2e.py`,
`test/services/mcp/mcp_fake_server_e2e_test.dart` (real HTTP, a fake host).
A headless app run can follow its sign-in with
`--dart-define=MCP_TEST_AUTO_BROWSER=true` (loopback http URLs only).

Trap: `scripts/e2e_stack.sh` fails with "can't read supabase/config.toml" when
`CDPATH` is set in the shell (`cd` then prints the path twice). Run it as
`CDPATH= scripts/e2e_stack.sh up`.
