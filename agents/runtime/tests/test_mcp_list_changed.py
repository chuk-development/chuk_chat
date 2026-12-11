"""CHAT-273: ``notifications/tools/list_changed`` lists the tools again.

A server that adds or removes tools says so with this notification. The
connection lists the tools again, keeps the new list, and calls ``on_listed``
(the tool cache) and ``on_tools_changed`` (the event a registry can follow).
"""

from __future__ import annotations

import asyncio
import sys
from types import SimpleNamespace

import mcp_types

from chuk_agents_runtime.mcp_client import (
    STDIO,
    MCPConnection,
    MCPServerConfig,
    is_tool_list_changed,
)


def _config() -> MCPServerConfig:
    return MCPServerConfig(name="fake", transport=STDIO, command=sys.executable, args=["-c", "pass"])


class _Session:
    def __init__(self, tools: list) -> None:
        self.tools = tools
        self.calls = 0

    async def list_tools(self):
        self.calls += 1
        return self.tools


def _tool(name: str):
    return SimpleNamespace(name=name, description=f"{name} tool", inputSchema={"type": "object"}, annotations=None)


def test_the_notification_is_recognised_in_every_shape():
    assert is_tool_list_changed({"method": "notifications/tools/list_changed"})
    assert is_tool_list_changed(mcp_types.ToolListChangedNotification())
    assert is_tool_list_changed(SimpleNamespace(root=mcp_types.ToolListChangedNotification()))
    assert not is_tool_list_changed({"method": "notifications/resources/list_changed"})
    assert not is_tool_list_changed(SimpleNamespace(method="notifications/progress"))


def test_list_changed_lists_again_and_tells_the_listeners():
    conn = MCPConnection(_config())
    session = _Session([_tool("a"), _tool("b")])
    conn._session = session
    listed: list[list[str]] = []
    changed: list[list[str]] = []
    conn.on_listed = lambda c: listed.append([t.name for t in c.tools])
    conn.on_tools_changed = lambda c: changed.append([t.name for t in c.tools])

    async def run() -> None:
        await conn._on_server_message(mcp_types.ToolListChangedNotification())
        assert conn._relist_task is not None
        await conn._relist_task

    asyncio.run(run())

    assert session.calls == 1
    assert [t.name for t in conn.tools] == ["a", "b"]
    assert listed == [["a", "b"]]
    assert changed == [["a", "b"]]


def test_other_messages_do_not_list():
    conn = MCPConnection(_config())
    session = _Session([_tool("a")])
    conn._session = session

    async def run() -> None:
        await conn._on_server_message({"method": "notifications/message"})

    asyncio.run(run())
    assert session.calls == 0
    assert conn._relist_task is None


def test_a_failed_listing_keeps_the_old_tools():
    conn = MCPConnection(_config())

    class _Broken:
        async def list_tools(self):
            raise RuntimeError("server went away")

    conn._session = _Broken()
    conn._tools = []
    conn.seed_tools([])
    called: list[str] = []
    conn.on_tools_changed = lambda c: called.append("x")

    async def run() -> None:
        await conn._on_server_message({"method": "notifications/tools/list_changed"})
        await conn._relist_task

    asyncio.run(run())
    assert called == []
