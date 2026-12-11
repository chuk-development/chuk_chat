"""The browser of a host without a container (CHAT-278).

The watchable browser (§9.1) is the Playwright MCP server INSIDE the browser
image, so a host on the ``local`` sandbox had no ``browser_*`` tools at all.
That is every Cloud Computer box: it runs ``agents-host run --sandbox local``
and has no docker. The agent then told the user it "has no screen" and could
only fetch pages over HTTP, although the box has Node and a Playwright Chromium
(``chuk-box-agent-tools`` installs both).

:func:`local_browser_mcp_entry` builds the same server for such a host: the
official ``@playwright/mcp`` on this machine, headless (there is no display and
nobody watches it), with a profile in memory per connection (``--isolated``),
so two sessions never fight over one profile lock. The server name stays
``playwright``, so the tool names are the same ones the prompt and the app
already know (``mcp__playwright__browser_*``).

``AGENTS_LOCAL_BROWSER`` = ``auto`` (default) | ``off``. ``auto`` offers the
server only when a Chromium and a way to start the server are both here.

**No wait before a run (CHAT-265).** Node plus ``playwright-mcp`` take ~4 s to
answer ``initialize``. A stdio server the tool cache has never seen is waited
for in full, so the first run of every box (and of every new agent: the
``--output-dir`` is part of the cache key) spent ~4.4 s in "mcp" before the
first model call. The entry therefore carries ``seed_tools``: the tool list of
the pinned package, shipped in ``data/playwright_mcp_tools.json``. The
executor puts it into the tool cache when the cache has nothing for this
server, so the tools are offered at once and the process starts in the
background; the first ``browser_*`` call waits for the handshake if it is
still running. The real list replaces the seed after the first handshake.
"""

from __future__ import annotations

import json
import os
import shutil
from collections.abc import Callable, Mapping
from pathlib import Path

#: Same pin as ``agents/sandbox/docker/Dockerfile.browser``.
PLAYWRIGHT_MCP_VERSION = "0.0.85"
PLAYWRIGHT_MCP_PACKAGE = f"@playwright/mcp@{PLAYWRIGHT_MCP_VERSION}"
#: The binary ``npm install -g @playwright/mcp`` puts next to ``npx``.
PLAYWRIGHT_MCP_BINARY = "playwright-mcp"
LOCAL_BROWSER_ENV = "AGENTS_LOCAL_BROWSER"
SERVER_NAME = "playwright"

_OFF = {"0", "off", "false", "no", "never"}

#: The tool list of :data:`PLAYWRIGHT_MCP_PACKAGE` (see the module docs).
TOOLS_MANIFEST = Path(__file__).parent / "data" / "playwright_mcp_tools.json"
#: The key of the entry that carries the manifest to the executor. The
#: executor takes it out before the entry becomes a server config.
SEED_TOOLS_KEY = "seed_tools"


def local_browser_tools(path: Path | None = None) -> list[dict]:
    """The bundled tool list of the pinned ``@playwright/mcp``, or ``[]``.

    ``[]`` when the file is missing, broken, or written for another version
    than :data:`PLAYWRIGHT_MCP_PACKAGE`: a wrong list is worse than a waited
    handshake, because the model would see tools the server does not have.
    Never raises."""
    try:
        doc = json.loads((path or TOOLS_MANIFEST).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    if not isinstance(doc, dict) or doc.get("package") != PLAYWRIGHT_MCP_PACKAGE:
        return []
    tools = doc.get("tools")
    if not isinstance(tools, list):
        return []
    return [
        t for t in tools if isinstance(t, dict) and isinstance(t.get("name"), str) and t["name"]
    ]


def _default_find_chromium() -> str | None:
    try:
        from chuk_agents_runtime.browser import find_chromium
    except Exception:  # noqa: BLE001 — no runtime, no browser
        return None
    return find_chromium()


def _server_command(which: Callable[[str], str | None]) -> list[str] | None:
    """How to start the server: an installed ``playwright-mcp`` first (no
    registry call on every start), else ``npx`` with the pinned package."""
    installed = which(PLAYWRIGHT_MCP_BINARY)
    if installed:
        return [installed]
    npx = which("npx")
    if not npx:
        return None
    # A global install lands next to npx (``~/.local/node/bin`` on a box),
    # which is not always on PATH.
    sibling = os.path.join(os.path.dirname(os.path.realpath(npx)), PLAYWRIGHT_MCP_BINARY)
    if os.access(sibling, os.X_OK):
        return [sibling]
    return [npx, "-y", PLAYWRIGHT_MCP_PACKAGE]


def local_browser_mcp_entry(
    *,
    environ: Mapping[str, str] | None = None,
    which: Callable[[str], str | None] = shutil.which,
    find_chromium: Callable[[], str | None] = _default_find_chromium,
) -> dict | None:
    """The MCP server entry for a browser on this machine, or ``None``.

    ``None`` when switched off, when no Chromium is installed, or when neither
    ``playwright-mcp`` nor ``npx`` is on PATH. Never raises.
    """
    env = os.environ if environ is None else environ
    if (env.get(LOCAL_BROWSER_ENV, "") or "").strip().lower() in _OFF:
        return None
    try:
        chromium = find_chromium()
        command = _server_command(which)
    except Exception:  # noqa: BLE001 — a broken lookup means no browser, not a crash
        return None
    if not chromium or not command:
        return None
    entry: dict = {
        "name": SERVER_NAME,
        "command": command[0],
        "args": [
            *command[1:],
            "--headless",
            "--isolated",
            "--executable-path",
            chromium,
            # Playwright's own default; said out loud, because a box has no
            # user namespaces for Chromium's sandbox (AppArmor on 24.04).
            "--no-sandbox",
            # Pages must not add their own tools to the agent's list (see
            # browser-mcp.sh): a prompt injection path.
            "--no-webmcp",
        ],
    }
    seed = local_browser_tools()
    if seed:
        entry[SEED_TOOLS_KEY] = seed
    return entry


__all__ = [
    "LOCAL_BROWSER_ENV",
    "SEED_TOOLS_KEY",
    "local_browser_tools",
    "PLAYWRIGHT_MCP_PACKAGE",
    "PLAYWRIGHT_MCP_VERSION",
    "local_browser_mcp_entry",
]
