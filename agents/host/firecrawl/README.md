# Firecrawl Local for Sidekicks

The Agents host runs `web_fetch` on the user's PC or VPS.
The network permission still gates
the entire tool. The Flutter app ships neither the scraper nor a browser.

Ordinary HTML, feeds, JSON, image lists and source searches use the host's
existing HTTP client. On an enabled host, an empty script-based page can get
a second read through [Firecrawl Local](https://github.com/firecrawl/firecrawl/blob/main/apps/local/README.md).
The tool can also request `render=true` to read dynamic text or
`render=false` to keep just the direct read. This fetches one page. Search
and interactive browsing remain separate tools.

## Enable on a Linux host

Run these commands as the account running `agents-manager`, on a host with
Docker Compose v2+, curl, OpenSSL and unprivileged user namespaces for
Chromium's sandbox. Keep the token and the configuration outside agent
workspaces. Use a Docker or bwrap sandbox for agents.

```bash
cd agents/host/firecrawl
./service.sh check
./service.sh up
```

The check creates a private directory under `~/.config/chuk-agents/firecrawl`,
generates a local token, verifies a pinned [Playwright seccomp profile](https://playwright.dev/docs/docker)
and validates Compose. Startup builds the
[pinned AGPL-3.0 Rust binary](https://crates.io/crates/firecrawl-local/0.1.1)
from source and waits for the authenticated health check. The first build
can take several minutes. Only the renderer container includes Chromium.
Do not disable its sandbox if the host lacks user namespaces.

Set this line in `~/.config/chuk-agents/host.env` and restart the host with
`systemctl --user restart agents-manager.service`.

```ini
AGENTS_FIRECRAWL_DIR=~/.config/chuk-agents/firecrawl
```

For a custom port, set `AGENTS_FIRECRAWL_PORT` both when running the script
and in the host environment. The default endpoint is
`http://127.0.0.1:13002/v2/scrape`. It accepts a bearer token. No credential
is passed in a tool argument. To verify the setup, ask the Sidekick to call
`web_fetch` with `url="https://example.com/"` and `render=true`. The result
should include `"renderer": "firecrawl-local"`.

To disable, remove the host setting, restart the service, then run
`./service.sh down`. The private configuration remains on disk.

## Cost and network boundaries

Local scrapes consume server CPU, memory and bandwidth. The container runs
with `FIRECRAWL_CLOUD=off`, public-only target checks and a memory limit of
3 GiB. Keep private networks and cloud metadata inaccessible through the
host's egress policy as well. The runtime validates public DNS answers and
HTTP redirects before rendering, checks the reported destination and limits
the process to two simultaneous renders. A 429 pauses further reads for
that host using Retry-After or a one-minute default. A refusal, challenge or
rate limit never triggers a provider change.

The optional [paid provider](https://www.firecrawl.dev/pricing) receives
only an explicitly listed public HTTPS URL when the host cannot establish
the local connection. A read timeout or service error cannot trigger this.
The provider receives the URL and sends its own request to the site.
[Cache storage](https://docs.firecrawl.dev/api-reference/endpoint/scrape)
is disabled for that call. Only allow public addresses you intend to share.

To opt in, create a private `cloud.toml` in the same directory as `token`,
owned by the service account with mode 600. Replace the sample values.
Queries, fragments, nonstandard ports and wildcards are excluded.

```toml
api_key = "fc-REPLACE"
allow_urls = ["https://example.com/"]
```

Remove `cloud.toml` to stop paid fallback immediately.
