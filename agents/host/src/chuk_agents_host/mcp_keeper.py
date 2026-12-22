"""One grant keeper per account (CHAT-387).

An account can link several hosts (CHAT-177): a PC and a cloud box. The app
forwards every MCP sign-in, refresh token included, to whichever host runs a
task. Two hosts that both refresh one grant kill it: Fastmail rotates refresh
tokens and revokes the whole sign-in when an old one comes back. On the
owner's account that happened with the PC and the cloud box.

So one host per account keeps the grants: it stores and renews them
(:class:`chuk_agents_runtime.mcp_client.OAuthGrantStore`). Every other host
stores none and asks the keeper for an access token over the sealed peer
route (``mcp_token``), with the app open or not.

Who keeps: a cloud box when the account has one (it runs all day by design),
else the host with the smallest relay device id. Every host computes this from
the same facts (itself and the peers the app introduced, with their kind), so
all hosts agree without a vote. A keeper that is offline costs the other
hosts their connector calls for that time, never the grant: a follower never
refreshes by itself.
"""

from __future__ import annotations

from collections.abc import Callable
from typing import TYPE_CHECKING

from chuk_agents_runtime import mcp_client
from chuk_agents_runtime.mcp_client import HTTP, MCPServerConfig

from .peer_rpc import PeerRpcError

if TYPE_CHECKING:  # pragma: no cover
    from .peer_hub import PeerHub

#: The peer request: a follower asks the keeper for an access token.
KIND_MCP_TOKEN = "mcp_token"
#: How long a follower waits for the keeper (a refresh is one HTTP call).
TOKEN_TIMEOUT_SECONDS = 45.0
KIND_CLOUD = "cloud"

#: The ``oauth`` fields a follower sends to the keeper, and their size cap.
_OAUTH_FIELDS = (
    "token_endpoint",
    "client_id",
    "client_secret",
    "refresh_token",
    "expires_at",
    "resource",
    "scope",
    "issuer",
)
_MAX_FIELD = 8192


def _allowed_url(url: str) -> bool:
    """https, or http on this machine's loopback (tests, a local server)."""
    if url.startswith("https://"):
        return True
    return url.startswith(("http://127.0.0.1", "http://localhost", "http://[::1]"))


def elect(own_host_id: str, own_kind: str, peers: list[tuple[str, str]]) -> str:
    """The keeper among this host and ``peers`` (``(host_id, kind)`` each):
    a cloud box first, then the smallest host id."""
    hosts = [(own_host_id, own_kind), *peers]
    hosts = [(h, k) for h, k in hosts if h]
    return min(hosts, key=lambda hk: (hk[1] != KIND_CLOUD, hk[0]))[0]


class AccountGrantKeeper:
    """The :class:`mcp_client.GrantBroker` of one host."""

    def __init__(
        self,
        hub: PeerHub,
        *,
        own_host_id: str,
        own_kind: str,
        log: Callable[[str], None] | None = None,
    ) -> None:
        self._hub = hub
        self._own = own_host_id
        self._kind = own_kind
        self._log = log or (lambda _m: None)
        self._said: str | None = None

    # -- who keeps -------------------------------------------------------

    def keeper_id(self) -> str:
        peers = [(r.host_id, r.kind) for r in self._hub.store.all()]
        keeper = elect(self._own, self._kind, peers)
        if keeper != self._said:
            self._said = keeper
            if keeper == self._own:
                self._log("mcp keeper: this host keeps the account's connector sign-ins")
            else:
                self._log(
                    f"mcp keeper: {self._hub.peer_name(keeper)} keeps the account's connector "
                    "sign-ins; this host asks it for tokens"
                )
        return keeper

    def follower(self) -> bool:
        return self.keeper_id() != self._own

    # -- follower side ---------------------------------------------------

    def token(
        self,
        config: MCPServerConfig,
        *,
        force: bool = False,
        seen_token: str | None = None,
    ) -> tuple[str | None, str | None, str | None]:
        keeper = self.keeper_id()
        if keeper == self._own:
            return None, None, "keeper_is_self"
        args = {
            "name": str(config.name or "")[:200],
            "url": str(config.url or "")[:2048],
            "connector_id": str(config.connector_id or "")[:200] or None,
            "oauth": {
                k: str(v)[:_MAX_FIELD]
                for k, v in (config.oauth or {}).items()
                if k in _OAUTH_FIELDS and v
            },
            "force": bool(force),
            "seen_token": str(seen_token)[:_MAX_FIELD] if seen_token else None,
        }
        try:
            result = self._hub.rpc_call(keeper, KIND_MCP_TOKEN, args, timeout=TOKEN_TIMEOUT_SECONDS)
        except PeerRpcError as exc:
            code = "keeper_outdated" if exc.code == "unknown_kind" else exc.code
            return None, None, code
        token = result.get("access_token")
        if not isinstance(token, str) or not token:
            return None, None, "bad_answer"
        expires_at = result.get("expires_at")
        return token, expires_at if isinstance(expires_at, str) else None, None

    # -- keeper side -----------------------------------------------------

    def serve(self, peer: str, args: dict, _emit) -> dict:
        """The ``mcp_token`` request of a linked host. Never logs a token."""
        if self.follower():
            raise PeerRpcError("not_keeper", "this host does not keep the sign-ins")
        oauth_raw = args.get("oauth")
        if not isinstance(oauth_raw, dict):
            raise PeerRpcError("bad_request", "oauth missing")
        oauth = {
            k: str(v)[:_MAX_FIELD]
            for k, v in oauth_raw.items()
            if k in _OAUTH_FIELDS and isinstance(v, str) and v
        }
        name = args.get("name")
        url = args.get("url")
        if not isinstance(name, str) or not isinstance(url, str) or not _allowed_url(url):
            raise PeerRpcError("bad_request", "name or url")
        connector_id = args.get("connector_id")
        seen = args.get("seen_token")
        config = MCPServerConfig(
            name=name[:200],
            url=url[:2048],
            transport=HTTP,
            oauth=oauth,
            connector_id=connector_id if isinstance(connector_id, str) and connector_id else None,
        )
        token, expires_at, reason = mcp_client.token_for_peer(
            config,
            force=bool(args.get("force")),
            seen_token=seen if isinstance(seen, str) and seen else None,
        )
        if not token:
            self._log(
                f"mcp token for {self._hub.peer_name(peer)} refused: server={config.name} "
                f"reason={reason}"
            )
            raise PeerRpcError(reason or "refresh_failed", "no token")
        return {"access_token": token, "expires_at": expires_at}
