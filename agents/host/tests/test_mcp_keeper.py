"""One grant keeper per account, over the peer route (CHAT-387)."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import pytest

from chuk_agents_runtime import mcp_client
from chuk_agents_runtime.mcp_client import HTTP, MCPConnection, MCPServerConfig, OAuthGrantStore

from chuk_agents_host.mcp_keeper import KIND_MCP_TOKEN, AccountGrantKeeper, elect
from chuk_agents_host.peer_rpc import PeerRpcError

PC = "11111111-1111-4111-8111-111111111111"
CLOUD = "99999999-9999-4999-8999-999999999999"
LAPTOP = "00000000-0000-4000-8000-000000000000"


def test_a_cloud_box_keeps_else_the_smallest_id():
    assert elect(PC, "pc", [(CLOUD, "cloud")]) == CLOUD
    assert elect(CLOUD, "cloud", [(PC, "pc")]) == CLOUD
    assert elect(PC, "pc", [(LAPTOP, "pc")]) == LAPTOP
    assert elect(PC, "pc", []) == PC
    # Every host computes the same answer from its own point of view.
    assert elect(LAPTOP, "pc", [(PC, "pc"), (CLOUD, "cloud")]) == elect(
        CLOUD, "cloud", [(PC, "pc"), (LAPTOP, "pc")]
    )


class _Family:
    """Fastmail-like: rotation, and a reused token revokes everything."""

    def __init__(self):
        self.ratchet = 1
        self.revoked = False
        self.calls = 0

    def __call__(self, url, *, data=None, **_kw):
        self.calls += 1
        server = self

        class R:
            def __init__(self, status, payload):
                self.status_code, self._p = status, payload

            def json(self):
                return self._p

        if self.revoked or (data or {}).get("refresh_token") != f"rt-{self.ratchet}":
            server.revoked = True
            return R(400, {"error": "invalid_grant"})
        self.ratchet += 1
        return R(200, {"access_token": f"at-{self.ratchet}", "refresh_token": f"rt-{self.ratchet}", "expires_in": 3600})


@dataclass
class _Rec:
    host_id: str
    kind: str
    name: str = "Peer"


class _Hub:
    def __init__(self, peers):
        self._peers = peers
        self.other: AccountGrantKeeper | None = None

    class _Store:
        def __init__(self, peers):
            self._peers = peers

        def all(self):
            return self._peers

    @property
    def store(self):
        return self._Store(self._peers)

    def peer_name(self, host_id):
        return host_id[:8]

    def rpc_call(self, host_id, kind, args, **_kw):
        assert kind == KIND_MCP_TOKEN
        if self.other is None:
            raise PeerRpcError("peer_unreachable", "")
        return self.other.serve(PC, args, None)


def _fastmail(rt: str, *, expired: bool = True) -> MCPServerConfig:
    when = datetime.now(UTC) + timedelta(hours=-1 if expired else 1)
    return MCPServerConfig(
        name="Fastmail",
        transport=HTTP,
        url="https://api.fastmail.example/mcp",
        auth_token="at-device",
        oauth={
            "token_endpoint": "https://api.fastmail.example/oauth/refresh",
            "client_id": "https://api.chuk.chat/oauth/client/x",
            "refresh_token": rt,
            "expires_at": when.isoformat(),
        },
    )


@pytest.fixture
def family(monkeypatch):
    f = _Family()
    monkeypatch.setattr("httpx.post", f)
    yield f
    mcp_client.GRANTS.broker = None


def test_the_pc_follows_the_cloud_box_and_the_grant_survives(family, tmp_path, monkeypatch):
    cloud_store = OAuthGrantStore(tmp_path / "cloud" / "mcp-grants.json")
    pc_store = OAuthGrantStore(tmp_path / "pc" / "mcp-grants.json")
    cloud_hub = _Hub([_Rec(PC, "pc")])
    pc_hub = _Hub([_Rec(CLOUD, "cloud")])
    cloud = AccountGrantKeeper(cloud_hub, own_host_id=CLOUD, own_kind="cloud")
    pc = AccountGrantKeeper(pc_hub, own_host_id=PC, own_kind="pc")
    pc_hub.other = cloud
    cloud_store.broker = cloud
    pc_store.broker = pc
    # token_for_peer uses the process-wide store; on the cloud box that is the cloud's.
    monkeypatch.setattr(mcp_client, "GRANTS", cloud_store)

    assert cloud.follower() is False
    assert pc.follower() is True

    # The app forwarded the same sign-in to both computers.
    on_cloud = MCPConnection(_fastmail("rt-1"), grants=cloud_store)
    on_pc = MCPConnection(_fastmail("rt-1"), grants=pc_store)
    assert on_pc._http_headers()["Authorization"] == "Bearer at-2"  # noqa: SLF001
    assert on_cloud._http_headers()["Authorization"] == "Bearer at-2"  # noqa: SLF001
    assert on_pc.refresh_token(force=True, seen_token="at-2") == "at-3"
    assert cloud_store.keep_alive(__import__("time").time() + mcp_client.KEEPALIVE_INTERVAL + 1) == 1
    assert on_pc.refresh_token(force=True, seen_token="at-3") == "at-4"
    assert pc_store.current(_fastmail("rt-1")) is None  # the PC keeps nothing
    assert family.revoked is False


def test_an_offline_or_outdated_keeper_kills_nothing(family, tmp_path):
    pc_store = OAuthGrantStore(tmp_path / "pc" / "mcp-grants.json")
    hub = _Hub([_Rec(CLOUD, "cloud")])
    pc = AccountGrantKeeper(hub, own_host_id=PC, own_kind="pc")
    pc_store.broker = pc
    conn = MCPConnection(_fastmail("rt-1"), grants=pc_store)
    assert conn.refresh_token(force=True) is None
    assert pc.token(_fastmail("rt-1"))[2] == "peer_unreachable"

    def outdated(*_a, **_k):
        raise PeerRpcError("unknown_kind", "")

    hub.rpc_call = outdated
    assert pc.token(_fastmail("rt-1"))[2] == "keeper_outdated"
    assert family.calls == 0


def test_a_follower_refuses_to_serve_and_bad_requests_are_refused(family):
    pc = AccountGrantKeeper(_Hub([_Rec(CLOUD, "cloud")]), own_host_id=PC, own_kind="pc")
    with pytest.raises(PeerRpcError) as exc:
        pc.serve(CLOUD, {"oauth": {}, "name": "x", "url": "https://x"}, None)
    assert exc.value.code == "not_keeper"
    cloud = AccountGrantKeeper(_Hub([_Rec(PC, "pc")]), own_host_id=CLOUD, own_kind="cloud")
    with pytest.raises(PeerRpcError):
        cloud.serve(PC, {"oauth": "x", "name": "x", "url": "https://x"}, None)
    with pytest.raises(PeerRpcError):
        cloud.serve(PC, {"oauth": {"refresh_token": "a"}, "name": "x", "url": "file:///etc/passwd"}, None)
