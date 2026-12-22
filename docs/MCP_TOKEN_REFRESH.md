# MCP sign-ins: how the token refresh works (CHAT-385)

Owner request (2026-12-22): MCP connectors must not sign out after days.
The Sidekick host runs 24/7, so it keeps every sign-in alive by itself.

## The official way (MCP spec + OAuth 2.1)

MCP uses plain OAuth 2.1 for remote servers. The spec does not log anybody out
on a timer. A sign-in ends only when the provider refuses the refresh token.

1. The client signs in once in a browser (authorization code + PKCE) and asks
   for the scope `offline_access`, so it gets a refresh token.
2. The access token is short (Fastmail: about 1 h). Before it lapses, or on a
   `401 invalid_token`, the client sends `grant_type=refresh_token` to the
   token endpoint, with the same `resource` value as at sign-in.
3. The provider may rotate the refresh token (for public clients it must). The
   client stores the new refresh token at once, before it uses the new access
   token, and never sends the old one again.
4. Only `invalid_grant` (or `invalid_client`) means "sign in again". Network
   errors, 5xx and 429 mean "try again later".
5. There is no request parameter for a longer lifetime ("90 days"). The
   provider alone sets it.

Fastmail (checked 2026-12-22 at `api.fastmail.com`): rotating refresh tokens;
"the client MUST NOT try to use an old refresh token again; this will result
in the authorization being revoked"; one refresh token per device, never
shared. `offline_access` is in `scopes_supported`, but the MCP endpoint's
`WWW-Authenticate` names only `https://www.fastmail.com/dev/mcp`.

## How others do it

- **claude.ai / ChatGPT connectors:** the tokens live on their servers, and
  one server-side component refreshes them. There is one refresher per grant,
  so rotation never collides. Reported bugs are about a missing refresh after
  a 401, not about the design.
- **Claude Code CLI (and Cursor, Codex):** every running session reads the
  same credentials file and may refresh on its own. With many sessions at once
  and a provider that rotates refresh tokens, two sessions refresh the same
  token, the second one reuses an old token, and the provider revokes the
  sign-in. That is the "everything signs out" effect with many parallel
  sessions. Public bug reports: anthropics/claude-code#29718,
  anthropics/claude-ai-mcp#228, modelcontextprotocol/python-sdk#3250, Cursor
  forum "Missing refresh token logic for MCP OAuth".

The rule that follows: **exactly one refresher per grant**, and every other
user of the grant reads that refresher's current state.

## What chuk_chat does

- **Host (Agents build):** the host is the one refresher of every sign-in a
  device forwards. `GrantKeeper` renews each live grant 10 min before its
  access token lapses (Fastmail: about hourly) and at least every 6 h, with or
  without a run. Failures that are not a dead grant are retried with backoff.
  A dead grant sends one push "<Connector>: sign-in expired".
- **Several processes on one grant file:** re-read when the file changed,
  merge-on-write under `flock`, and one refresh at a time across processes
  (`mcp-grants.json.refresh.lock`). `agents-host run` refuses to start a
  second host on the same workspace (`host.lock`).
- **Devices with a host:** never refresh; they ask the host for the current
  token (`mcp_credentials`).
- **Devices without a host:** refresh themselves, but take the encrypted
  mirror's state first when another device moved the grant on, and never push
  a stale grant over a newer one.

Check: `agents-host status` (one line per sign-in, no tokens) and
`journalctl --user -u agents-manager | grep 'mcp grant'`.

## Several hosts: one grant keeper per account (CHAT-387)

An account can link several hosts (a PC and a cloud box, CHAT-177). The app
forwards every sign-in, refresh token included, to whichever host runs a task.
Two hosts that both refresh one grant kill it, and no file lock helps across
machines. So exactly one host per account keeps the grants
(`agents/host/src/chuk_agents_host/mcp_keeper.py`):

- **Who keeps:** a cloud box when the account has one (it runs all day),
  else the host with the smallest relay device id. Every host computes this
  from the same facts (itself and the peers the app introduced, with their
  kind), so all agree without a vote. `agents-host status` prints the keeper.
- **The keeper** stores and renews the grants as in CHAT-385.
- **Every other host** stores no refresh token and never calls a token
  endpoint. It asks the keeper over the sealed peer route (`mcp_token`) for an
  access token, with the app open or closed. The request carries the
  forwarded `oauth` block, so a keeper that has not seen a grant yet takes it
  (an unknown token of a known grant waits as an alternate, CHAT-78).
- **Keeper offline or on old code:** the other host's connector call fails
  (`mcp token from keeper failed: ... reason=peer_unreachable|keeper_outdated`
  in its journal). The grant survives; a follower never refreshes by itself.
- **Does the host have to run 24/7?** No. A refresh token keeps working while
  nobody uses it, up to the provider's idle limit (not published by Fastmail;
  the IETF draft for mail clients asks for at least 30 days). A keeper that
  was off for a week renews at its next start. The keeper renews ahead of
  expiry, so long runs never wait on a refresh.

## What killed the sign-ins before (2026-12-22 finding)

All five grants in `~/.local/share/chuk-agents/mcp-grants.json` were dead with
`invalid_grant`: Canva and Plane since 2026-10-29, Fastmail (first sign-in)
since 2026-10-31, Todoist since 2026-12-12, Fastmail (second sign-in) since
2026-12-16, last renewed 2026-11-19. The journal kept only two days, so the
exact trigger of each death is not provable. The code had a defect that fits:
every process that opened the grant file read it once and then trusted its
memory, and any write by it put all its (stale) records back on disk. A
second process on the file (a second host, an eval host, the e2e probe, which
handed the live Fastmail refresh token to its own executor) therefore made the
host reuse an old refresh token, and Fastmail revoked the sign-in. Test:
`agents/runtime/tests/test_mcp_grants_multiprocess.py` (three real processes
race on one grant: the old code lost the grant after one refresh; the new code
does 24 rotations with no revocation).

After the fix the dead sign-ins still need one new sign-in each in the app.

## Sources

- Fastmail OAuth: https://www.fastmail.com/for-developers/integrating-with-fastmail/
- Fastmail MCP: https://fastmail.com/blog/an-mcp-server-for-fastmail
- MCP SEP-2207 (refresh tokens): https://modelcontextprotocol.io/seps/2207-oidc-refresh-token-guidance
- Scalekit, token refresh for MCP: https://www.scalekit.com/blog/token-refresh-third-party-mcp-servers
- https://github.com/anthropics/claude-code/issues/29718
- https://github.com/anthropics/claude-ai-mcp/issues/228
- https://github.com/modelcontextprotocol/python-sdk/issues/3250
- https://forum.cursor.com/t/missing-refresh-token-logic-for-mcp-oauth/130765
