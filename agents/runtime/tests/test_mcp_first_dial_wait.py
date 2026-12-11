"""CHAT-257: a never-seen MCP server holds a task's start only up to a budget.

A first "hi" on a new cloud computer waited 2.6 s in the ``mcp_ready`` phase
for two forwarded connectors the tool cache had never seen. A server that hangs
would have cost its full connect budget (20 s + 5 s). Now the never-seen
servers share one short wait (``AGENTS_MCP_FIRST_DIAL_WAIT``, default 1.5 s);
one still dialing after it goes on in the background, like a server whose last
handshake failed, and its tools join the next start.
"""

from __future__ import annotations

import asyncio
import time

import pytest

from chuk_agents_runtime import mcp_client
from chuk_agents_runtime.mcp_client import (
    HTTP,
    MCPConnection,
    MCPManager,
    MCPServerConfig,
    MCPToolCache,
    MCPToolInfo,
    first_dial_wait,
    register_mcp_tools,
    tool_name,
)
from chuk_agents_runtime.registry import ToolRegistry


def _config(name: str) -> MCPServerConfig:
    return MCPServerConfig(
        name=name, transport=HTTP, url=f"https://{name}.example/mcp", connect_timeout=5.0
    )


class _Session:
    def __init__(self, name: str) -> None:
        self.client = self
        self.name = name

    async def call_tool(self, tool, arguments, timeout=None, raise_on_error=False):
        return {"server": self.name, "tool": tool}


def _timed(delays: dict[str, float], *, fail: set[str] = frozenset()):
    class _Timed(MCPConnection):
        async def _session_task(self) -> None:
            self._loop = asyncio.get_running_loop()
            self._stop = asyncio.Event()
            await asyncio.sleep(delays[self.config.name])
            if self.config.name in fail:
                self._error = "HTTPStatusError: 401"
                return
            self._tools = [MCPToolInfo(name="go", description="go", schema={"type": "object"})]
            self._session = _Session(self.config.name)
            self._error = None
            self._connected_once = True
            # Cache first, then ready: a test that waits for ready may read
            # the cache at once.
            if self.on_listed is not None:
                self.on_listed(self)
            self._ready.set()
            await self._stop.wait()

    return _Timed


def _manager(tmp_path, delays, *, fail=frozenset()) -> MCPManager:
    cls = _timed(delays, fail=fail)
    return MCPManager(
        [_config(n) for n in delays],
        connection_factory=lambda c: cls(c),
        tool_cache=MCPToolCache(tmp_path / "mcp-tools.json"),
    )


def test_default_and_env_values(monkeypatch):
    monkeypatch.delenv(mcp_client.FIRST_DIAL_WAIT_ENV, raising=False)
    assert first_dial_wait() == mcp_client.FIRST_DIAL_WAIT
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "0.25")
    assert first_dial_wait() == 0.25
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "0")
    assert first_dial_wait() == 0.0
    for off in ("off", "-1", "none"):
        monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, off)
        assert first_dial_wait() is None
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "nonsense")
    assert first_dial_wait() == mcp_client.FIRST_DIAL_WAIT


def test_slow_new_server_does_not_hold_the_start(tmp_path, monkeypatch):
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "0.3")
    manager = _manager(tmp_path, {"fast": 0.05, "slow": 3.0})
    try:
        started = time.monotonic()
        status = manager.start()
        elapsed = time.monotonic() - started
        assert elapsed < 1.5, elapsed
        assert status == {"fast": True, "slow": False}
        # Still dialing, not a failure: no error recorded, the stand-in is
        # offered so a call can wait for it.
        assert not manager.errors
        registry = ToolRegistry()
        names = register_mcp_tools(registry, manager)
        assert tool_name("fast", "go") in names
        assert tool_name("slow", "sign_in_required") in names
    finally:
        manager.close()


def test_background_server_joins_the_next_start(tmp_path, monkeypatch):
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "0.1")
    manager = _manager(tmp_path, {"late": 0.4})
    try:
        assert manager.start() == {"late": False}
        manager.connections["late"].await_start(5.0)
        assert manager.start() == {"late": True}
        # And a new manager (next session, host restart) knows its tools at once.
        other = _manager(tmp_path, {"late": 3.0})
        try:
            started = time.monotonic()
            assert other.start() == {"late": True}
            assert time.monotonic() - started < 1.0
        finally:
            other.close()
    finally:
        manager.close()


def test_new_server_that_fails_fast_is_recorded(tmp_path, monkeypatch):
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "2")
    manager = _manager(tmp_path, {"broken": 0.05}, fail={"broken"})
    try:
        started = time.monotonic()
        assert manager.start() == {"broken": False}
        assert time.monotonic() - started < 1.5
        assert any(e.startswith("broken:") for e in manager.errors)
        # The failure mark keeps the next start from waiting at all.
        assert MCPToolCache(tmp_path / "mcp-tools.json").failed(_config("broken"))
    finally:
        manager.close()


@pytest.mark.parametrize("value", ["off", "-1"])
def test_off_waits_for_every_new_server(tmp_path, monkeypatch, value):
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, value)
    manager = _manager(tmp_path, {"slowish": 0.5})
    try:
        assert manager.start() == {"slowish": True}
    finally:
        manager.close()


def test_probe_start_still_waits_for_everything(tmp_path, monkeypatch):
    """``lazy=False`` (the app's probe) reports what the servers answer now."""
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "0")
    manager = _manager(tmp_path, {"a": 0.3})
    try:
        assert manager.start(lazy=False) == {"a": True}
    finally:
        manager.close()


def test_a_stdio_server_keeps_its_full_wait(tmp_path, monkeypatch):
    """A local process is not a remote dial: it is waited for as before."""
    monkeypatch.setenv(mcp_client.FIRST_DIAL_WAIT_ENV, "0.05")
    cls = _timed({"local": 0.4})
    config = MCPServerConfig(name="local", transport=mcp_client.STDIO, command="true")
    manager = MCPManager(
        [config],
        connection_factory=lambda c: cls(c),
        tool_cache=MCPToolCache(tmp_path / "mcp-tools.json"),
    )
    try:
        assert manager.start() == {"local": True}
    finally:
        manager.close()
