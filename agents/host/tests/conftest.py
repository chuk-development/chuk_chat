"""Keep the user-browser broker of every test off the real runtime directory.

``Host.start`` and the executor start the broker
(``chuk_agents_executor.user_browser``); without this a test run would bind the
sockets a running Agents host uses.
"""

import os
import tempfile

_SOCKETS = tempfile.mkdtemp(prefix="agents-browser-test-")
os.environ.setdefault("AGENTS_BRIDGE_SOCKET", os.path.join(_SOCKETS, "browser-bridge.sock"))
os.environ.setdefault("AGENTS_BROWSER_BROKER_SOCKET", os.path.join(_SOCKETS, "browser-broker.sock"))

# No real desktop toast from a test. A test host runs real runs on the
# owner's PC, and each finished run showed a "Your agent" toast with the app
# logo next to the real agents' toasts (CHAT-382). Forced, not setdefault: a
# shell that exported the variable for a real host must not leak into tests.
# The tests of the notifier itself set or clear it with monkeypatch.
os.environ["AGENTS_DESKTOP_NOTIFY"] = "0"

import pytest as _pytest


@_pytest.fixture(autouse=True)
def _fresh_mcp_grants():
    """Each test starts with an empty process-wide OAuth grant store, and no
    test writes the grant file of a real host (bead chuk_chat-mj2o)."""
    from chuk_agents_runtime import mcp_client

    mcp_client.GRANTS.reset()
    yield
    mcp_client.GRANTS.reset()


@_pytest.fixture(autouse=True)
def _private_git_state(tmp_path_factory, monkeypatch):
    """The host state of workspace git (private git dirs, rewind ledgers) of
    every test goes to a temp dir, never to the real host state."""
    monkeypatch.setenv("AGENTS_GIT_STATE_DIR", str(tmp_path_factory.mktemp("git-state")))
    # Oversized tool results (``tool_spill``) too.
    monkeypatch.setenv("AGENTS_TOOL_SPILL_DIR", str(tmp_path_factory.mktemp("tool-spill")))
