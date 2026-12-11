"""A stdio MCP server that starts as slowly as node + ``playwright-mcp``.

CHAT-265: the host-side browser server needs ~4 s before it answers
``initialize``. This stand-in sleeps ``FAKE_MCP_START_DELAY`` seconds (default
3) before it serves, and has one ``browser_navigate`` tool.
"""

from __future__ import annotations

import os
import time

from mcp.server import MCPServer


def main() -> None:
    time.sleep(float(os.environ.get("FAKE_MCP_START_DELAY", "3")))
    server = MCPServer("fake-browser", version="1.0.0")

    @server.tool(description="Go to a URL.")
    def browser_navigate(url: str) -> str:
        return f"navigated to {url}"

    server.run(transport="stdio")


if __name__ == "__main__":
    main()
