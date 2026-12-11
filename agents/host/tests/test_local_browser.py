"""CHAT-278: the Playwright MCP entry for a host with no container."""

from __future__ import annotations

import os

from chuk_agents_host.local_browser import (
    LOCAL_BROWSER_ENV,
    PLAYWRIGHT_MCP_PACKAGE,
    local_browser_mcp_entry,
)

CHROME = "/home/agent/.cache/ms-playwright/chromium-1255/chrome-linux64/chrome"


def _which(found: dict[str, str]):
    return lambda name: found.get(name)


def test_box_with_node_and_playwright_chromium_gets_a_browser(tmp_path):
    entry = local_browser_mcp_entry(
        environ={},
        which=_which({"npx": str(tmp_path / "npx")}),
        find_chromium=lambda: CHROME,
    )
    assert entry is not None
    assert entry["name"] == "playwright"
    assert entry["command"] == str(tmp_path / "npx")
    args = entry["args"]
    assert args[:2] == ["-y", PLAYWRIGHT_MCP_PACKAGE]
    # No display on a box and nobody watching: headless, profile in memory.
    assert "--headless" in args and "--isolated" in args
    assert args[args.index("--executable-path") + 1] == CHROME
    assert "--no-webmcp" in args


def test_an_installed_server_is_preferred_over_npx():
    entry = local_browser_mcp_entry(
        environ={},
        which=_which({"playwright-mcp": "/usr/local/bin/playwright-mcp", "npx": "/usr/bin/npx"}),
        find_chromium=lambda: CHROME,
    )
    assert entry is not None
    assert entry["command"] == "/usr/local/bin/playwright-mcp"
    assert PLAYWRIGHT_MCP_PACKAGE not in entry["args"]


def test_a_global_install_next_to_npx_is_found_off_path(tmp_path):
    bindir = tmp_path / "node" / "bin"
    bindir.mkdir(parents=True)
    npx = bindir / "npx"
    server = bindir / "playwright-mcp"
    for f in (npx, server):
        f.write_text("#!/bin/sh\n")
        os.chmod(f, 0o755)
    entry = local_browser_mcp_entry(
        environ={}, which=_which({"npx": str(npx)}), find_chromium=lambda: CHROME
    )
    assert entry is not None
    assert entry["command"] == str(server)


def test_no_browser_without_chromium_or_node_or_when_off():
    both = _which({"npx": "/usr/bin/npx"})
    assert local_browser_mcp_entry(environ={}, which=both, find_chromium=lambda: None) is None
    assert (
        local_browser_mcp_entry(environ={}, which=_which({}), find_chromium=lambda: CHROME)
        is None
    )
    assert (
        local_browser_mcp_entry(
            environ={LOCAL_BROWSER_ENV: "off"}, which=both, find_chromium=lambda: CHROME
        )
        is None
    )


def test_a_broken_lookup_is_no_browser_not_a_crash():
    def boom():
        raise RuntimeError("x")

    assert local_browser_mcp_entry(environ={}, which=_which({"npx": "n"}), find_chromium=boom) is None


def test_the_entry_carries_the_tool_list_of_the_pinned_package():
    """CHAT-265: the executor seeds its tool cache with this list, so a run
    never waits for node to start."""
    from chuk_agents_host.local_browser import SEED_TOOLS_KEY, local_browser_tools

    tools = local_browser_tools()
    names = {t["name"] for t in tools}
    assert {"browser_navigate", "browser_snapshot", "browser_click"} <= names
    assert all(t["name"].startswith("browser_") for t in tools)
    entry = local_browser_mcp_entry(
        environ={},
        which=_which({"playwright-mcp": "/usr/local/bin/playwright-mcp"}),
        find_chromium=lambda: CHROME,
    )
    assert entry is not None and entry[SEED_TOOLS_KEY] == tools


def test_a_manifest_of_another_version_is_not_used(tmp_path):
    from chuk_agents_host.local_browser import local_browser_tools

    path = tmp_path / "tools.json"
    path.write_text(
        '{"package": "@playwright/mcp@0.0.1", "tools": [{"name": "browser_x"}]}',
        encoding="utf-8",
    )
    assert local_browser_tools(path) == []
    path.write_text("not json", encoding="utf-8")
    assert local_browser_tools(path) == []
    assert local_browser_tools(tmp_path / "missing.json") == []
