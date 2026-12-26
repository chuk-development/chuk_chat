# Web search: free providers on the device, Brave as fallback

The `web_search` tool (`lib/features/tools/handlers/web_tools.dart`,
`executeWebSearch`) gets its hit list from one of three sources, in this order:

1. **Exa**, keyless MCP `https://mcp.exa.ai/mcp`, tool `web_search_exa`.
2. **Parallel**, keyless MCP `https://search.parallel.ai/mcp`, tool `web_search`.
3. **Brave**, through our server (`/v1/tools/brave/search` in `api_server`,
   paid key, stays on the server).

Steps 1 and 2 run **on the user's device**
(`lib/features/tools/handlers/keyless_web_search.dart`). Both providers limit
keyless use per client IP, so every user gets their own quota. Do not move
these calls to `api_server`: from one server IP all users share one quota and
get 429 at once.

The crawl of the top pages after the search does not change: the device reader
reads them first, and the server crawl ladder only gets the pages it cannot read.

## Rules

- **Brave-only arguments go to Brave.** `freshness`, `country`, `search_lang`,
  `ui_lang`, `safesearch`, `goggles_id`: the free providers have no such
  filters. Image and news search are Brave only.
- **A provider that refuses rests.** After 429 it rests for `Retry-After` (or
  10 min). After 403 it rests for 30 min, and after a timeout or other error
  for 2 min. A user over the limit thus waits for no provider on every search.
  The rest is kept in memory only and starts again with each app run.
- **No identity.** The requests carry `kBrowserUserAgent` only. They carry no
  account header, no product name and no client name. Parallel gets a random
  `session_id` per app run (its free tier counts per session).
- **Descriptions are one line**, cut to 1200 chars. The source chips
  (`web_search_sources.dart`) parse the result line by line, so a `1.` or a
  URL at the start of a line in page text would make a fake source.
- **Local server:** when the server URL is loopback (the API emulator in
  `docs/API_EMULATOR.md`, a dev `api_server`), the search stays on Brave, so
  emulator runs stay offline.
- **Web build:** skipped (`kIsWeb`), because CORS is not guaranteed. Web goes
  straight to Brave.
- **Tests** inject `keylessSearch:`. Use `noKeylessSearch` for Brave-only
  tests, or `http.runWithClient` would see calls to Exa.

## Limits (as of 2026-12-26)

Neither provider publishes numbers.

- **Exa:** a "free rate limit" per IP gives 429. Keyless needs a direct IPv4
  connection; IPv6 or a proxy gives 403. `mcp.exa.ai` has no AAAA record, so
  devices connect over IPv4 (on IPv6-only mobile networks through NAT64).
- **Parallel:** "lower rate limits" when anonymous, counted per `session_id`.
  It answers over IPv4 and IPv6.

From one home IP, 30 requests in 35 s gave no 429 from either provider.

## Why these two (measured 2026-12-26)

We sent 10 mixed queries (German and English: news, weather, local, code
error, stock, niche brand) to every keyless provider that opencode v2.5 ships.
Script and raw results: `_scratch/websearch_compare/` (local, gitignored).

| Provider | Hits | Text per hit | Median time | Note |
|---|---|---|---|---|
| Exa | 8 | ~1800 chars | 1.2 s | Most authoritative top hits (Bundeswahlleiterin, tagesschau, Verbraucherzentrale) |
| Parallel | 10 | ~1200 chars | 0.75 s | Fastest; weaker on news and stock queries |
| Firecrawl | 8 | ~640 chars | 3.9 s | Snippets only, slow |
| TinyFish | 10 | ~170 chars | 2.4 s | Snippets only |
| Tavily | 0 | – | – | 429 `ip_rate_limit_exceeded` from the first request |
| Brave (paid, reference) | 8 | ~1100 chars | 0.6 s | Still the cleanest list |

## Watch

- Exa and Parallel can tighten or end keyless access at any time. Then
  every search falls back to Brave and still works, but Brave costs rise.
- The query goes from the device straight to Exa or Parallel, not through
  our server. Their privacy terms apply to it.
