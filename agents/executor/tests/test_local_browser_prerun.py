"""CHAT-265: the host-side browser server never delays a run.

Since CHAT-278 a host without docker starts ``@playwright/mcp`` itself. The
tool cache did not know it on a new box, so ``MCPManager.start`` waited for
the whole node start: ``mcp 4379`` ms before the first model call. Now the
entry carries the pinned package's tool list, the executor seeds the cache
with it, the tools are offered at once and the process starts in the
background. The first ``browser_*`` call still works: it waits for the
handshake.
"""

from __future__ import annotations

import json
import re
import sys
import time
from pathlib import Path

from chuk_agents_runtime import MockModelClient, tool_call_response
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import ControllerSession, Executor, loopback_pair
from chuk_agents_executor.executor import MCP_TOOLS_CACHE_FILE
from chuk_agents_executor.protocol import task_payload

from wiring import paired_channel

SLOW = str(Path(__file__).parent / "fake_slow_browser_mcp.py")
NAVIGATE = {
    "name": "browser_navigate",
    "description": "Go to a URL.",
    "schema": {
        "type": "object",
        "properties": {"url": {"type": "string"}},
        "required": ["url"],
    },
    "annotations": {},
}


def _entry(seed: list[dict] | None) -> dict:
    entry = {"name": "playwright", "command": sys.executable, "args": [SLOW]}
    if seed is not None:
        entry["seed_tools"] = seed
    return entry


def _pair(tmp_path, factory, **kwargs):
    workspace = tmp_path / "ws"
    workspace.mkdir(exist_ok=True)
    channel = paired_channel()
    controller_ep, executor_ep = loopback_pair()
    executor = Executor(
        name="ex",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        workspace=str(workspace),
        db_path=str(tmp_path / "state.db"),
        model_factory=factory,
        **kwargs,
    )
    controller = ControllerSession(
        endpoint=controller_ep,
        sealer=channel.controller.sealer,
        opener=channel.controller.opener,
    )
    return executor, controller


def _mcp_ms(timing: str) -> int:
    match = re.search(r"mcp (\d+)", timing)
    assert match, timing
    return int(match.group(1))


def _run(tmp_path, factory, seed, prompt, thread):
    finished: list[dict] = []
    executor, controller = _pair(
        tmp_path, factory, local_browser_mcp=_entry(seed), on_run_finished=finished.append
    )
    executor.start()
    try:
        request_id = controller.send_payload(task_payload(prompt, thread))
        events = controller.collect(request_id, timeout=60.0)
        deadline = time.monotonic() + 5
        while not finished and time.monotonic() < deadline:
            time.sleep(0.01)
    finally:
        executor.stop()
    assert events[-1]["type"] == "done", events[-1]
    assert finished, "no run summary"
    return events, finished[0]["timing"]


def test_a_new_box_does_not_wait_for_the_browser_server(tmp_path):
    """Cold tool cache (a new box): pre-run "mcp" stays near zero, and the
    model's first browser call still reaches the server."""
    factory = lambda: MockModelClient(  # noqa: E731
        [
            tool_call_response(
                ("mcp__playwright__browser_navigate", {"url": "https://example.com"})
            ),
            "done",
        ]
    )
    events, timing = _run(tmp_path, factory, [NAVIGATE], "open example.com", "t-1")
    assert _mcp_ms(timing) < 100, timing
    tool_events = [e for e in events if e.get("type") == "tool"]
    assert any("navigated to https://example.com" in json.dumps(e) for e in tool_events), tool_events
    # The server's own list replaced the seed in the cache.
    stored = json.loads((tmp_path / MCP_TOOLS_CACHE_FILE).read_text(encoding="utf-8"))
    names = [t["name"] for rows in stored.values() if isinstance(rows, list) for t in rows]
    assert names == ["browser_navigate"]


def test_a_run_that_does_not_browse_pays_nothing(tmp_path):
    events, timing = _run(
        tmp_path, lambda: MockModelClient(["hello"]), [NAVIGATE], "hi", "t-2"
    )
    assert _mcp_ms(timing) < 100, timing


def test_without_a_seed_the_first_run_still_waits(tmp_path):
    """The control: what the box did before (the slow start is real)."""
    events, timing = _run(
        tmp_path, lambda: MockModelClient(["hello"]), None, "hi", "t-3"
    )
    assert _mcp_ms(timing) >= 1000, timing


def test_the_seed_does_not_override_a_known_list(tmp_path):
    executor, _controller = _pair(
        tmp_path, lambda: MockModelClient(["x"]), local_browser_mcp=_entry([NAVIGATE])
    )
    entry = executor._browser_mcp_entry("t-4")
    assert "seed_tools" not in entry  # not part of the server config
    other = dict(NAVIGATE, name="browser_known")
    manager = executor._session_mcp_manager("t-4", [entry])
    executor._mcp_tool_cache.put(
        manager.configs[0],
        [
            __import__("chuk_agents_runtime").MCPToolInfo(
                name=other["name"], description="", schema=other["schema"]
            )
        ],
    )
    executor._seed_local_browser_tools(manager)
    assert [t.name for t in executor._mcp_tool_cache.get(manager.configs[0])] == ["browser_known"]
    executor._close_mcp_managers()
