"""CHAT-278: a host with no container still gives the agent a browser.

The Cloud Computer box runs ``--sandbox local``. Before this, the executor
offered ``mcp__playwright__browser_*`` only on the docker browser image, so the
agent on the box had no browser tools at all.
"""

from __future__ import annotations

import os

from chuk_agents_runtime import MockModelClient
from chuk_agents_sandbox import LocalEnvironment
from chuk_agents_executor import Executor, loopback_pair

from wiring import paired_channel

LOCAL_ENTRY = {
    "name": "playwright",
    "command": "/usr/bin/npx",
    "args": ["-y", "@playwright/mcp@0.0.85", "--headless", "--isolated"],
}


class _FakeCli:
    binary = "docker"


class _FakeDockerEnv:
    def __init__(self) -> None:
        self._cli = _FakeCli()
        self._user = "agents"
        self.container_id = "cid-abc123"

    def run_bash(self, cmd, *, timeout=120, internal=False):  # noqa: ANN001
        return None

    def cleanup(self) -> None:
        pass


def _executor(tmp_path, env, **kwargs) -> Executor:
    channel = paired_channel()
    _c, executor_ep = loopback_pair()
    return Executor(
        name="worker",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=env,
        db_path=str(tmp_path / "state.db"),
        model_factory=lambda: MockModelClient(["done"]),
        **kwargs,
    )


def test_local_sandbox_gets_the_host_side_playwright_server(tmp_path):
    ws = tmp_path / "ws"
    ws.mkdir()
    ex = _executor(
        tmp_path,
        LocalEnvironment(workdir=str(ws)),
        workspace=str(ws),
        local_browser_mcp=LOCAL_ENTRY,
    )
    entry = ex._browser_mcp_entry()
    assert entry is not None
    # Same server name, so the tools are mcp__playwright__browser_*.
    assert entry["name"] == "playwright"
    assert entry["command"] == "/usr/bin/npx"
    assert entry["args"][:4] == LOCAL_ENTRY["args"]
    # Screenshots land in the agent's workspace, where it can send them.
    assert entry["args"][-2:] == ["--output-dir", os.path.join(str(ws), "browser-output")]
    # The configured entry itself is not changed by a call.
    assert "--output-dir" not in LOCAL_ENTRY["args"]


def test_local_sandbox_without_an_entry_still_has_none(tmp_path):
    ws = tmp_path / "ws"
    ws.mkdir()
    ex = _executor(tmp_path, LocalEnvironment(workdir=str(ws)))
    assert ex._browser_mcp_entry() is None


def test_the_image_browser_wins_over_the_local_one(tmp_path):
    ex = _executor(
        tmp_path, _FakeDockerEnv(), browser_mcp=True, local_browser_mcp=LOCAL_ENTRY
    )
    entry = ex._browser_mcp_entry()
    assert entry is not None
    assert entry["command"] == "docker"
    assert entry["args"][-1] == "agents-browser-mcp"
