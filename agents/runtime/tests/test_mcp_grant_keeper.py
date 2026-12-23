"""One grant keeper per account (CHAT-387).

The app forwards every sign-in, refresh token included, to whichever host runs
a task: the owner's PC and his cloud box both got Fastmail, both refreshed it,
and Fastmail revoked the sign-in. Now one host keeps the grants and every
other host asks it for access tokens (``GRANTS.broker``). Two stores stand for
two hosts here; the broker calls the keeper directly instead of over the
peer route.
"""

from __future__ import annotations

import time

from chuk_agents_runtime import mcp_client
from chuk_agents_runtime.mcp_client import MCPConnection, OAuthGrantStore, token_for_peer

import pytest
from test_mcp_grants_multiprocess import _KEY, _Family, _forwarded


@pytest.fixture
def family(monkeypatch):
    server = _Family()
    monkeypatch.setattr("httpx.post", server)
    return server


class _DirectBroker:
    """A follower's broker that calls the keeper's store in-process."""

    def __init__(self, keeper: OAuthGrantStore) -> None:
        self.keeper = keeper
        self.calls = 0

    def follower(self) -> bool:
        return True

    def token(self, config, *, force=False, seen_token=None):
        self.calls += 1
        return token_for_peer(config, force=force, seen_token=seen_token, grants=self.keeper)


def _hosts(tmp_path):
    keeper = OAuthGrantStore(tmp_path / "keeper" / "mcp-grants.json", key=_KEY)
    follower = OAuthGrantStore(tmp_path / "follower" / "mcp-grants.json", key=_KEY)
    follower.broker = _DirectBroker(keeper)
    return keeper, follower


def test_a_follower_gets_tokens_from_the_keeper_and_never_refreshes(family, tmp_path):
    keeper, follower = _hosts(tmp_path)
    # Both hosts get the same forwarded sign-in (the device's rt-1).
    on_keeper = MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=keeper)
    on_follower = MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=follower)

    assert on_follower._http_headers()["Authorization"] == "Bearer at-2"  # noqa: SLF001
    # The follower stored nothing: no refresh token on its disk, nothing due.
    assert follower.current(_forwarded("rt-1", "at-1")) is None
    assert follower.due(time.time() + 10 * mcp_client.KEEPALIVE_INTERVAL) == []
    assert follower.keep_alive(time.time() + 10 * mcp_client.KEEPALIVE_INTERVAL) == 0
    assert not (tmp_path / "follower" / "mcp-grants.json").exists()

    # The keeper's own session takes the keeper's state, no second refresh.
    assert on_keeper._http_headers()["Authorization"] == "Bearer at-2"  # noqa: SLF001
    assert family.ratchet == 2
    # A 401 on the follower: the keeper refreshes once, for everyone.
    assert on_follower.refresh_token(force=True, seen_token="at-2") == "at-3"
    assert on_keeper._http_headers()["Authorization"] == "Bearer at-3"  # noqa: SLF001
    # The keeper's keeper renews on schedule; the follower still follows.
    later = time.time() + mcp_client.KEEPALIVE_INTERVAL + 1
    assert keeper.keep_alive(later) == 1
    assert on_follower.refresh_token(force=True, seen_token="at-3") == "at-4"
    assert family.revoked is False


def test_a_live_token_is_served_without_a_refresh(family, tmp_path):
    keeper, follower = _hosts(tmp_path)
    MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=keeper).refresh_token(force=True)
    calls = family.calls
    conn = MCPConnection(_forwarded("rt-1", "stale", expired=True), grants=follower)
    assert conn._http_headers()["Authorization"] == "Bearer at-2"  # noqa: SLF001
    # Still live: the follower uses it without asking again.
    asked = follower.broker.calls
    assert conn._http_headers()["Authorization"] == "Bearer at-2"  # noqa: SLF001
    assert follower.broker.calls == asked
    assert family.calls == calls


def test_a_dead_grant_says_so_and_an_unreachable_keeper_kills_nothing(family, tmp_path):
    keeper, follower = _hosts(tmp_path)
    family.revoked = True
    conn = MCPConnection(_forwarded("rt-1", "at-1", expired=True), grants=follower)
    assert conn.refresh_token(force=True) is None
    assert token_for_peer(_forwarded("rt-1", "x"), grants=keeper)[2] == "signin_expired"

    class _Down:
        def follower(self):
            return True

        def token(self, *_a, **_k):
            raise TimeoutError("peer_unreachable")

    lonely = OAuthGrantStore()
    lonely.broker = _Down()
    family.revoked = False
    calls = family.calls
    conn = MCPConnection(_forwarded("rt-9", "at-9", expired=True), grants=lonely)
    assert conn.refresh_token(force=True) is None
    # No token request reached the provider from the follower.
    assert family.calls == calls


def test_a_keeper_refuses_to_serve_when_it_follows_itself(family, tmp_path):
    _keeper, follower = _hosts(tmp_path)
    assert token_for_peer(_forwarded("rt-1", "at-1"), grants=follower)[2] == "not_keeper"


class _TwoSignIns:
    """A provider with one revoked sign-in (client ``old``) and one live
    sign-in (client ``new``) of the same account: each sign-in registers a
    new client."""

    def __init__(self) -> None:
        self.ratchet = 1
        self.calls: list[str] = []

    def __call__(self, url, *, data=None, **_kwargs):
        client = (data or {}).get("client_id")
        self.calls.append(client)

        class _Response:
            def __init__(self, status, payload):
                self.status_code = status
                self._payload = payload

            def json(self):
                return self._payload

        if client != "new" or data.get("refresh_token") != f"new-rt-{self.ratchet}":
            return _Response(400, {"error": "invalid_grant"})
        self.ratchet += 1
        return _Response(
            200,
            {
                "access_token": f"new-at-{self.ratchet}",
                "refresh_token": f"new-rt-{self.ratchet}",
                "expires_in": 3600,
            },
        )


def _sign_in(client: str, refresh_token: str, *, url: str = "https://api.fastmail.example/mcp/"):
    config = _forwarded(refresh_token, "", expired=True)
    config.url = url
    config.oauth = dict(config.oauth, client_id=client)
    return config


@pytest.fixture
def two(monkeypatch):
    server = _TwoSignIns()
    monkeypatch.setattr("httpx.post", server)
    return server


def test_a_stale_list_uses_the_newer_sign_in_with_no_notice(two, tmp_path):
    keeper, follower = _hosts(tmp_path)
    notices: list[dict] = []
    keeper.dead_listeners.append(notices.append)
    # The user signed in again: the keeper holds the new sign-in.
    assert MCPConnection(_sign_in("new", "new-rt-1"), grants=keeper).refresh_token(force=True) == "new-at-2"

    # An automation on the follower still names the old, revoked sign-in.
    stale = MCPConnection(_sign_in("old", "old-rt", url="https://API.fastmail.example/mcp"), grants=follower)
    token = stale.refresh_token(force=True)
    assert token in {"new-at-2", "new-at-3"}
    # The old grant was tried once and is now known dead; no "sign in again".
    assert two.calls.count("old") == 1
    assert notices == []
    # A 401 later: the keeper renews the new grant, the old one is not asked again.
    assert stale.refresh_token(force=True, seen_token=token) is not None
    assert two.calls.count("old") == 1


def test_the_keepers_own_stale_session_moves_to_the_newer_sign_in(two, tmp_path):
    keeper = OAuthGrantStore(tmp_path / "mcp-grants.json", key=_KEY)
    MCPConnection(_sign_in("new", "new-rt-1"), grants=keeper).refresh_token(force=True)
    conn = MCPConnection(_sign_in("old", "old-rt"), grants=keeper)
    # The new grant's live access token: no second refresh.
    assert conn.refresh_token(force=True) == "new-at-2"
    assert conn.config.oauth["client_id"] == "new"
    assert two.calls == ["new", "old"]


def test_no_successor_on_another_server_or_when_the_grant_lives(two, tmp_path):
    keeper = OAuthGrantStore(tmp_path / "mcp-grants.json", key=_KEY)
    notices: list[dict] = []
    keeper.dead_listeners.append(notices.append)
    MCPConnection(_sign_in("new", "new-rt-1"), grants=keeper).refresh_token(force=True)
    other = MCPConnection(_sign_in("old", "old-rt", url="https://other.example/mcp"), grants=keeper)
    assert other.refresh_token(force=True) is None
    assert len(notices) == 1
    # A live grant never hands over to another one.
    assert keeper.successor(_sign_in("new", "new-rt-2")) is None
