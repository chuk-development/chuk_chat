# MCP specification status (CHAT-273)

Status of the two MCP clients against the MCP specification, revision
**2026-07-28** (the newest revision on 2026-12-11). The previous revisions
are 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05.

- **App client** (Dart): `lib/features/connectors/mcp/`. It signs in to every connector
  (also for the Agents host), and it calls tools in the plain chuk_chat build.
- **Host client** (Python): `agents/runtime/src/chuk_agents_runtime/mcp_client.py`.
  It calls tools for Agents. It uses the official MCP SDK 2.3 through
  FastMCP 4 and Pydantic AI (`MCPToolset`).

Legend: **yes** = supported, **part** = partly supported, **no** = missing,
**n/a** = does not apply to this client.

## 1. The question: a logo on the consent screen without a registration

Yes, there is a standard. Two mechanisms carry the logo:

1. **Client ID Metadata Document (CIMD).** The `client_id` is an https URL.
   The authorization server reads the JSON document at that URL. The document
   gives `client_name`, `logo_uri`, `redirect_uris` and more. MCP 2026-07-28
   makes CIMD the preferred mechanism. Dynamic client registration (DCR) is
   now deprecated. The server advertises support with
   `client_id_metadata_document_supported: true`.
2. **DCR with `logo_uri`.** RFC 7591 client metadata has a `logo_uri` field.
   Before CHAT-273 the app did not send it. That is why Todoist showed a grey
   puzzle piece.

Survey of the catalogue (live, 2026-12-11, 55 servers):

| Server | CIMD | DCR | `iss` in response |
|---|---|---|---|
| Todoist | yes | yes (lists `logo_uri` in `client_metadata_supported`) | no |
| Notion, Linear, ClickUp, Fastmail, Superhuman, Sentry, Vercel, monday, Resend, Higgsfield, vidIQ, Wispr Flow, GoDaddy | yes | yes | yes |
| Canva, Airtable, Cal.com, Hugging Face, PostHog, fal, Whop, eToro | yes | yes | no |
| Stripe, Atlassian, Plane, Buffer, Dropbox, Zapier, GitLab, Webflow, PDF.net, Floot, Mobbin, Gamma, Motion, Square, PayPal, Supabase, Figma, Robinhood, Kensho, Webull, IBKR | no | yes | some |
| Box, Asana | no | no | no |
| Excalidraw, Browserbase, HeyGen, tldraw, SlidesGPT, CoinGecko, crypto.com, trivago, Kiwi | (open, no sign-in) | | |

GitHub (`github.com/login/oauth`) supports neither; it stays on our own
relay. If a provider shows the logo is its own choice: the CIMD draft lets it
cache, check or not show the logo.

## 2. What the app sends now

- Client metadata (CIMD document and DCR body): `client_name` "Chuk Chat",
  `client_uri`, `logo_uri` (`https://api.chuk.chat/oauth/logo.png`, 512 px,
  square), `policy_uri`, `tos_uri`, `software_id`, `redirect_uris`,
  `grant_types`, `response_types`, `token_endpoint_auth_method: none`,
  `application_type: native`. Source: `McpOAuth.clientMetadata`
  (`lib/features/connectors/mcp/mcp_oauth.dart:208`).
- CIMD documents are served by api_server `routers/oauth_client.py`:
  `/oauth/client-metadata.json` and `/oauth/client/{id}`. The app uses one
  URL per sign-in (`/oauth/client/<32 random characters>`). Reason: the host
  keys a grant by token endpoint and client id, and expects a new client id
  for each sign-in.
- Redirect URIs: every native build listens on
  `http://localhost:<free port>/mcp/callback` (`mcp_redirect_io.dart`). The
  document lists `http://localhost/mcp/callback`, `http://127.0.0.1/mcp/callback`
  and `http://[::1]/mcp/callback` without a port. RFC 8252 section 7.3,
  RFC 9700 section 4.1.3 and the CIMD draft (section 4.2) allow any port on a
  loopback redirect URI.
- Before the app uses CIMD it reads the document once. If the document is not
  served (not deployed, or `OAUTH_CIMD_ENABLED=0` on the api_server), the app
  uses DCR. That is the switch to turn CIMD off without a release.

## 3. Status table

### Base protocol and lifecycle

| Feature | App client | Host client | Where / note |
|---|---|---|---|
| JSON-RPC 2.0 messages | yes | yes (SDK) | `mcp_client.dart` `_requestOnce` |
| Handshake (`initialize`, legacy) offers 2025-11-25 | yes | yes (SDK) | `mcp_client.dart:429`. Was 2025-06-18 |
| Refuse an unknown negotiated version | yes | yes (SDK) | `mcp_client.dart:456` |
| Stateless modern era (2026-07-28): `_meta` protocol version, client info, client capabilities on each request | yes | yes (SDK `mode="auto"`) | `mcp_client.dart:688` |
| `server/discover` | yes | yes (SDK) | `mcp_client.dart:487` |
| Era detection (modern error on `initialize` = modern server) | yes | yes (SDK probe) | `McpClient.modernErrorIn`, `mcp_client.dart:966`. The app starts legacy and falls forward; the SDK probes modern first |
| `UnsupportedProtocolVersionError` (-32022) retry | yes | yes | `_discover` |
| `resultType` (missing = complete) | yes | yes | `mcp_client.dart:943` |
| Multi round-trip requests (`input_required`) | part | part | App: the call fails with a clear text. Host: SDK handles it only for features we do not offer |
| Server `instructions` as untrusted data | yes | yes | `wrapMcpInstructions`, `frame_instructions` |
| Cancellation | yes | yes | Legacy: `notifications/cancelled`. Modern: the closed stream cancels (`mcp_client.dart:575`) |
| Progress notifications | no | no | Read and dropped (`_readSseReply`). Not needed for a chat answer |
| `ping` | n/a | n/a | Removed in 2026-07-28 |
| Tasks extension (`io.modelcontextprotocol/tasks`) | no | part (SDK) | Plan: not needed now |
| OpenTelemetry `_meta` keys | no | no | Plan: only with server-side tracing |

### Transport (Streamable HTTP)

| Feature | App client | Host client | Where / note |
|---|---|---|---|
| POST, JSON or SSE answer | yes | yes | `_exchange`, `_readSseReply` |
| `MCP-Protocol-Version` header | yes | yes | `_headers` |
| `Mcp-Method`, `Mcp-Name` headers (modern) | yes | yes (SDK) | `McpClient.modernRequestHeaders`, `mcp_client.dart:671` |
| `x-mcp-header` to `Mcp-Param-*`, base64 sentinel, reject invalid tool | yes | yes (SDK) | `mcpParamHeaders`, `encodeMcpHeaderValue` (`mcp_client.dart:239`, `:254`) |
| Session id (legacy) and new session on 404 | yes | yes | `_reconnect` (`mcp_client.dart:762`) |
| No session id on modern servers | yes | yes | `_headers` |
| GET stream / `subscriptions/listen` | no | part | App: no change events on device. Host: legacy `list_changed` handled (below) |
| `Last-Event-ID` resumability | no | no | Removed in 2026-07-28 |
| HTTP+SSE transport (2024-11-05) | no | yes | Deprecated. App: no. Host: `"transport": "sse"` |
| stdio | n/a | yes | Host only |

### Authorization

| Feature | App client | Host client | Where / note |
|---|---|---|---|
| 401 + `WWW-Authenticate` `resource_metadata` | yes | n/a | `resourceMetadataUrl`; host gets tokens from the app |
| Protected resource metadata (RFC 9728): header, then path, then root | yes | n/a | `resourceMetadataCandidates`, `mcp_oauth.dart:305` |
| Authorization server metadata order (OAuth insert, OpenID insert, OpenID append) | yes | n/a | `authServerMetadataCandidates`, `mcp_oauth.dart:332`. Order fixed in CHAT-273 |
| Issuer check of the metadata (RFC 8414 3.3) | yes | n/a | `_validatedMetadata`, `mcp_oauth.dart:377`. New. One trailing `/` accepted; same-site issuer followed once (GoDaddy); origin fallback (2025-03-26) not checked |
| Client ID Metadata Documents | yes | n/a | `register`, `clientIdMetadataDocument` (`mcp_oauth.dart:515`, `:535`). New |
| DCR with full metadata, `application_type: native` | yes | n/a | `clientMetadata` (`:208`); retry with the old body on 400 (`:588`) |
| Pre-registration (static client id) | part | n/a | GitHub uses our relay; no UI to type a client id. Plan: add one if a needed server has no CIMD and no DCR (Box, Asana) |
| Credentials bound to the issuer | yes | yes | Each sign-in registers anew; record keeps `issuer` and token endpoint |
| PKCE S256 | yes | n/a | `mcp_oauth.dart:709` |
| `resource` (RFC 8707) in authorization and token requests | yes | yes | `canonicalResource` (`:256`); host refresh sends it |
| `iss` check (RFC 9207), refuse missing `iss` when promised | yes | n/a | `exchange`, `mcp_oauth.dart:745`. Missing-`iss` rule is new |
| `state` check | yes | n/a | `exchange` |
| Scope selection | part | n/a | Deliberate deviation: challenge scopes plus resource metadata scopes (spec: challenge only). Reason: no step-up on the host yet, so a narrow first grant would fail later calls |
| `offline_access` when the server lists it | yes | n/a | `_withOfflineAccess` (`:243`) |
| Token refresh | yes | yes | `refresh` (`:777`); host `refresh_token` (`mcp_client.py:2084`) with grant store |
| 403 `insufficient_scope` recognised | yes | no | `McpInsufficientScope` (`mcp_client.dart:108`, raised at `:877`) |
| Step-up sign-in (union of scopes) | part | no | `McpOAuth.stepUpScopes` (`:295`) exists; the connect flow does not use it yet. Plan below |
| Bearer token only in the header, never in the URL | yes | yes | API-key connectors put the user's own key on the URL by design |

### Server features

| Feature | App client | Host client | Where / note |
|---|---|---|---|
| `tools/list` with pagination | yes | yes | `listTools` (`mcp_client.dart:538`) |
| Tool calls: text, image, audio, resource, resource link | yes | yes | `callTool` (`:580`) |
| `structuredContent` | part | yes | App: used when no text block. Host: passed as `structured` |
| `outputSchema` | no | part | Pydantic AI can pass it to the model; not used |
| Tool `title` | part | no | Parsed (`McpTool.title`); not shown in the UI |
| Tool `icons`, server `icons` | part | no | Server icon read on `initialize`; tool icons not read |
| Tool annotations (read-only, destructive) | no | yes | Host: `_annotations` (`mcp_client.py:2302`) for parallel calls |
| `notifications/tools/list_changed` | no | yes | Host: `_on_server_message` (`mcp_client.py:1986`) lists again, calls `on_listed` and `on_tools_changed`. New |
| Caching (`ttlMs`, `cacheScope`) | no | part (SDK) | Plan: honour `ttlMs` in the host tool cache |
| Resources, templates, subscriptions | no | no | Not used by the chat |
| Prompts | no | no | Not used by the chat |
| Completion | no | no | Not used |
| Logging | no | no | Deprecated in 2026-07-28 |

### Client features

| Feature | App client | Host client | Note |
|---|---|---|---|
| Roots | no | no | Deprecated in 2026-07-28 |
| Sampling | no | no | Deprecated in 2026-07-28 |
| Elicitation (form and URL mode) | no | no | Plan below |

### Registry

The app searches the public MCP registry (`mcp_catalogue.dart`) and offers
only servers that the publishing domain hosts. See `docs/MCP_CONNECTORS.md`.

## 4. Plan (open items, in order)

1. **Deploy api_server first**, then ship the app. Without the route the app
   uses DCR (safe), so the order is not critical.
2. **Step-up sign-in.** When a call gets `McpInsufficientScope`, run the
   sign-in again with `McpOAuth.stepUpScopes(previous, challenge)`. This
   needs a change in `McpService.connect` and a message from the host.
3. **Registry follow-up for `on_tools_changed`** (CHAT-272): update the
   registry from the host event, and on the app from the host's tools frame.
4. **Elicitation URL mode** (`input_required` with a URL): open the URL in
   the in-app browser, then send the request again.
5. **Tool titles and icons in the connector detail page.**
6. **`ttlMs`** in the host tool cache.
