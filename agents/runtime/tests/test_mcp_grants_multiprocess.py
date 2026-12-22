"""One grant file, two processes (CHAT-385).

Fastmail rotates refresh tokens, and a reused old refresh token revokes the
whole authorization ("the client MUST NOT try to use an old refresh token
again; this will result in the authorization being revoked"). Before CHAT-385
each process that opened ``mcp-grants.json`` (the host, a second host started
by mistake, an eval host, ``scripts/agents_e2e_probe.py``) read the file once
and then trusted its memory. The first process that refreshed moved the grant
on; the second one later spent its stale copy, and Fastmail revoked the grant.
Every grant on the owner's host was dead that way by 2026-12-16.

Two :class:`OAuthGrantStore` objects on one path stand for two processes here.
The fake token endpoint revokes the family on reuse, like Fastmail.
"""

from __future__ import annotations

import time
from datetime import UTC, datetime, timedelta

import pytest

from chuk_agents_runtime import mcp_client
from chuk_agents_runtime.mcp_client import HTTP, MCPConnection, MCPServerConfig, OAuthGrantStore

_KEY = bytes(range(32))


class _Family:
    """A token endpoint like Fastmail's: each refresh rotates; a reused old
    refresh token revokes every token of the authorization."""

    def __init__(self) -> None:
        self.ratchet = 1
        self.revoked = False
        self.calls = 0

    @property
    def refresh_token(self) -> str:
        return f"rt-{self.ratchet}"

    def __call__(self, url, *, data=None, **_kwargs):
        self.calls += 1

        class _Response:
            def __init__(self, status, payload):
                self.status_code = status
                self._payload = payload

            def json(self):
                return self._payload

        sent = (data or {}).get("refresh_token")
        if self.revoked or sent != self.refresh_token:
            self.revoked = True
            return _Response(400, {"error": "invalid_grant"})
        self.ratchet += 1
        return _Response(
            200,
            {
                "access_token": f"at-{self.ratchet}",
                "refresh_token": self.refresh_token,
                "expires_in": 3600,
            },
        )


@pytest.fixture
def family(monkeypatch):
    server = _Family()
    monkeypatch.setattr("httpx.post", server)
    return server


def _forwarded(refresh_token: str, access_token: str, *, expired: bool = False) -> MCPServerConfig:
    delta = timedelta(hours=-1 if expired else 1)
    return MCPServerConfig(
        name="Fastmail",
        transport=HTTP,
        url="https://api.fastmail.example/mcp",
        auth_token=access_token,
        oauth={
            "token_endpoint": "https://api.fastmail.example/oauth/refresh",
            "client_id": "961641ae",
            "refresh_token": refresh_token,
            "expires_at": (datetime.now(UTC) + delta).isoformat(),
            "scope": "offline_access mcp",
        },
    )


def _two_processes(tmp_path):
    path = tmp_path / "mcp-grants.json"
    return OAuthGrantStore(path, key=_KEY), OAuthGrantStore(path, key=_KEY)


def test_a_refresh_in_another_process_is_seen_before_the_next_refresh(family, tmp_path):
    host, other = _two_processes(tmp_path)
    a = MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=host)
    b = MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=other)

    assert a.refresh_token(force=True) == "at-2"
    # The other process still holds rt-1 in memory. It must read the file and
    # take rt-2, not spend rt-1 (which would revoke the grant).
    assert b.refresh_token(force=True) == "at-3"
    assert family.revoked is False
    # And the first process takes the second one's rotation in turn.
    assert a.refresh_token(force=True) == "at-4"
    assert family.revoked is False


def test_the_keeper_of_another_process_renews_from_the_file(family, tmp_path):
    host, other = _two_processes(tmp_path)
    MCPConnection(_forwarded("rt-1", "at-1"), grants=host)
    MCPConnection(_forwarded("rt-1", "at-1"), grants=other)
    session = MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=host)
    assert session.refresh_token(force=True) == "at-2"

    later = time.time() + mcp_client.KEEPALIVE_INTERVAL + 1
    assert other.keep_alive(later) == 1
    assert family.revoked is False
    assert family.ratchet == 3
    # The host process takes the keeper's refresh token at its next request.
    # Access tokens never go to disk, so it mints its own from rt-3, once.
    assert session._http_headers()["Authorization"] == "Bearer at-4"  # noqa: SLF001
    assert session.config.oauth["refresh_token"] == "rt-4"
    assert family.revoked is False


def test_a_write_in_one_process_never_rolls_back_a_rotation_of_the_other(family, tmp_path):
    """A write of one grant (or of another grant) must not put a stale copy of
    a grant back on disk that the other process has moved on since."""
    host, other = _two_processes(tmp_path)
    MCPConnection(_forwarded("rt-1", "at-1"), grants=host)
    MCPConnection(_forwarded("rt-1", "at-1"), grants=other)
    assert MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=host).refresh_token(force=True) == "at-2"

    # The other process writes something else: a second grant.
    plane = MCPServerConfig(
        name="Plane",
        transport=HTTP,
        url="https://mcp.plane.example/mcp",
        auth_token="p-at",
        oauth={"token_endpoint": "https://plane.example/token", "client_id": "x", "refresh_token": "p-rt"},
    )
    MCPConnection(plane, grants=other)

    restarted = OAuthGrantStore(tmp_path / "mcp-grants.json", key=_KEY)
    record = restarted.current(_forwarded("rt-1", "at-1"))
    assert record is not None and record["refresh_token"] == "rt-2"
    assert restarted.current(plane) is not None


def test_a_plain_store_without_a_file_still_works(family):
    store = OAuthGrantStore()
    conn = MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=store)
    assert conn.refresh_token(force=True) == "at-2"
    assert conn.refresh_token(force=True) == "at-3"
    assert family.revoked is False


# -- real processes -----------------------------------------------------------

_WORKER = r"""
import sys
from datetime import UTC, datetime, timedelta
from chuk_agents_runtime.mcp_client import HTTP, MCPConnection, MCPServerConfig, OAuthGrantStore
path, endpoint, rounds = sys.argv[1], sys.argv[2], int(sys.argv[3])
store = OAuthGrantStore(path, key=bytes(range(32)))
config = MCPServerConfig(
    name="Fastmail", transport=HTTP, url="https://api.fastmail.example/mcp", auth_token="at-1",
    oauth={"token_endpoint": endpoint, "client_id": "961641ae", "refresh_token": "rt-1",
           "expires_at": (datetime.now(UTC) - timedelta(hours=1)).isoformat()})
conn = MCPConnection(config, grants=store)
ok = sum(1 for _ in range(rounds) if conn.refresh_token(force=True))
print(ok)
"""


def test_two_real_processes_refresh_one_grant_without_killing_it(tmp_path):
    import http.server
    import subprocess
    import sys
    import threading as _threading

    family = _Family()

    class _Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):  # noqa: N802
            from urllib.parse import parse_qs

            length = int(self.headers.get("content-length") or 0)
            form = {k: v[0] for k, v in parse_qs(self.rfile.read(length).decode()).items()}
            with lock:
                response = family(self.path, data=form)
            body = __import__("json").dumps(response.json()).encode()
            self.send_response(response.status_code)
            self.send_header("content-type", "application/json")
            self.send_header("content-length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_args):
            pass

    lock = _threading.Lock()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    _threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        endpoint = f"http://127.0.0.1:{server.server_address[1]}/oauth/refresh"
        path = tmp_path / "mcp-grants.json"
        # The first process adopts the grant before the race starts.
        OAuthGrantStore(path, key=_KEY).sync(
            MCPServerConfig(
                name="Fastmail", transport=HTTP, url="https://api.fastmail.example/mcp",
                auth_token="at-1",
                oauth={"token_endpoint": endpoint, "client_id": "961641ae", "refresh_token": "rt-1"},
            )
        )
        rounds = 8
        procs = [
            subprocess.Popen(
                [sys.executable, "-c", _WORKER, str(path), endpoint, str(rounds)],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            )
            for _ in range(3)
        ]
        results = [p.communicate(timeout=120) for p in procs]
        for (out, err), p in zip(results, procs):
            assert p.returncode == 0, err
            assert out.strip() == str(rounds), err
        assert family.revoked is False
        assert family.ratchet == 1 + 3 * rounds
    finally:
        server.shutdown()


# -- the keeper (CHAT-385) ----------------------------------------------------


def _record(**fields) -> dict:
    base = {"refresh_token": "rt", "token_endpoint": "https://x/token", "current": "h"}
    base.update(fields)
    return base


def test_the_keeper_renews_shortly_before_the_access_token_lapses():
    now = time.time()
    soon = (datetime.fromtimestamp(now, UTC) + timedelta(minutes=5)).isoformat()
    later = (datetime.fromtimestamp(now, UTC) + timedelta(minutes=50)).isoformat()
    due = mcp_client._keeper_due  # noqa: SLF001
    assert due(_record(expires_at=soon, refreshed_at=now - 3600), now) is True
    assert due(_record(expires_at=later, refreshed_at=now - 600), now) is False
    # Just renewed: not again within the minimum gap, even with a short token.
    assert due(_record(expires_at=soon, refreshed_at=now - 60), now) is False
    # No expiry known: the long interval only.
    assert due(_record(refreshed_at=now - 3600), now) is False
    assert due(_record(refreshed_at=now - mcp_client.KEEPALIVE_INTERVAL - 1), now) is True
    # A dead grant is never renewed.
    assert due(_record(expires_at=soon, refreshed_at=0, dead="h"), now) is False


def test_a_failed_renewal_backs_off_and_is_kept_for_status(monkeypatch, tmp_path):
    store = OAuthGrantStore(tmp_path / "mcp-grants.json", key=_KEY)
    MCPConnection(_forwarded("rt-1", "at-1"), grants=store)
    calls: list[int] = []

    def flaky(block):
        calls.append(1)
        return None, block, "transport"

    start = time.time() + mcp_client.KEEPALIVE_INTERVAL + 1
    assert store.keep_alive(start, refresh=flaky) == 0
    health = store.health()
    assert health[0]["state"] == "failing" and health[0]["reason"] == "transport"
    assert health[0]["failures"] == 1
    assert "rt-1" not in repr(health) and "at-1" not in repr(health)
    # Within the backoff: no second request.
    assert store.keep_alive(time.time() + 60, refresh=flaky) == 0
    assert len(calls) == 1
    # After it: tried again, and a success clears the failure.
    def good(block):
        return "at-2", {**block, "refresh_token": "rt-2"}, None

    assert store.keep_alive(time.time() + mcp_client.KEEPALIVE_RETRY + 1, refresh=good) == 1
    assert store.health()[0]["state"] == "ok"
    assert store.health()[0]["failures"] == 0
