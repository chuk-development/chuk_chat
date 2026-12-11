"""CHAT-261: the host names ``thread_reads`` in ``host_route.capabilities``.

The app sends ``thread_reads_get`` / ``thread_read`` / ``thread_unread`` only
to a host that names it. An older host refused the frames as unknown types,
and the app showed that refusal as the open chat's error.
"""

from __future__ import annotations

from test_reprovision import _host

from chuk_agents_executor.protocol import THREAD_READS_CAPABILITY


def test_host_route_names_the_thread_reads_capability(tmp_path):
    host, party = _host(tmp_path, attached=True)
    host._on_agent_frame({"type": "agent_list"})
    routes = [f for f in party.frames if f.get("type") == "host_route"]
    assert routes and THREAD_READS_CAPABILITY in routes[-1]["capabilities"]
    assert THREAD_READS_CAPABILITY == "thread_reads"
