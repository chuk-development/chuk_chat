"""The cloud pipe — the host as an ``executor`` on ``api.chuk.chat``.

The production transport
(docs/notes/implemented/2026-09-09-plan-cloud-pairing-transport.md). It
dials ``wss://api.chuk.chat/v2/relay/ws`` and carries **exactly** the messages
the blind loopback relay has always carried, one per ``cowork_relay`` frame:

    host -> {"type":"auth","role":"executor","device_id":"<uuid4>", ...}
    relay-> {"type":"auth_ok"}                       (or auth_error + close 1008)
    host -> {"req_id":"<hex>","type":"cowork_relay","payload":"<json string>"}
    relay-> {"req_id":...,"type":"cowork_relay","payload":"<json string>", ...}

``payload`` is the opaque blob the relay promises never to read. Here it is the
UTF-8 JSON of one party-protocol message (``join`` / ``pairing`` / ``frame`` —
:mod:`chuk_agents_host.protocol`), byte-identical to what goes over the loopback
relay. The §15 ceremony and the ``agents_frame`` seal are unchanged; only the
pipe is new, so a malicious relay still cannot MITM.

**Two credentials, in this order, once each.**

1. *First pairing.* The host has no account and must not need one, so it
   authenticates with nothing: ``{"type":"auth","role":"executor",
   "pairing_channel":"<256-bit url-safe id>","device_id":"<uuid4>"}``. The relay
   parks that socket on the pairing channel, where it can reach nobody until a
   logged-in app claims the channel. The channel id is the bearer capability —
   it is generated from a CSPRNG, it rides in the QR, and it is **never logged**.
2. *Ever after.* §15 step 7 hands the host the account token in the first sealed
   frame. It is persisted (:mod:`chuk_agents_host.account_store`) and every later
   connect is the ordinary authenticated handshake,
   ``{"type":"auth","token":"<supabase jwt>","role":"executor","device_id":...}``.
   The unauthenticated path runs **once per host, ever**: a stored token always
   wins over a pairing channel.

**Three.** A paired host whose account token died (GoTrue refused the refresh
token) has no credential the relay accepts, and no app can reach it to hand it
a new one. So it parks again, on a *heal channel* derived from the channel key
the paired app also holds (:mod:`chuk_agents_host.host_credential`). The paired
app claims that channel with its own account and re-provisions the host over
the sealed channel. The wire is the first-pairing door, unchanged; only the
meaning differs, so a heal channel that expires is simply dialled again.

**The parked lifecycle.** A socket authenticated with a pairing channel is
*parked*: until a logged-in account claims that channel the relay lets it send
**only** ``{"type":"ping"}`` and refuses anything else with
``{"type":"error","code":"pairing_unclaimed"}``. So a parked link queues its
outbound party messages instead of spending them — the executor ``join`` hello is
the only one that can be waiting — and flushes them the moment the relay pushes
``{"type":"cowork_pair_bound"}``. That frame is the GO signal: from then on the
socket is an ordinary executor.

A channel nobody claims dies after five minutes:
``{"type":"cowork_pair_expired"}`` and ``close(1008)``. That is not a network
error and redialling the same channel would only be refused again, so it is
reported up to the host, which mints a **fresh** pairing channel and a fresh code
and prints them. A user who walked away comes back to a new code, not a dead
terminal.

**Controller presence.** The loopback relay sees both sockets and reports a
controller joining or leaving. The cloud relay tells an executor no such thing —
it is blind and it is the app's peer, not its supervisor. So presence is derived
from the traffic that is visible: the app's own ``join`` payload (the same first
message it sends on the loopback relay) means *attached*, and a
``controller_offline`` error for a frame we just sent means *gone*.

**Frame cap.** The relay refuses a frame over 1 MB with a correlatable
``cowork_error``. The executor splits a large payload into ``fragment`` frames
before it seals them (docs/WIRE_CONTRACT.md, "Fragments"), so no executor frame
gets near the cap. A too-large frame from elsewhere is reported, never silently
dropped.
"""

from __future__ import annotations

import base64
import json
import os
import secrets
import socket
import threading
import time
import uuid
from typing import Any, Callable, Iterator
from urllib.parse import urlsplit

from websockets.exceptions import ConnectionClosed
from websockets.sync.client import connect as ws_connect

from .protocol import ROLE_CONTROLLER, ROLE_EXECUTOR, TYPE_JOIN, join_message
from .relay import EVENT_JOIN, EVENT_LEAVE
from .relay_ledger import (
    DECISION_DELIVERED,
    DECISION_HANDSHAKE,
    DECISION_MAIL_FETCH,
    InboundFrameLog,
    REASON_MALFORMED,
    REASON_NOT_ENABLED,
    REASON_REJECTED,
    REASON_UNKNOWN_TYPE,
)
from .transport import ControllerEvent, PartyLink, decode_message

#: Where the relay lives when nothing says otherwise. A self-hosted backend is
#: pointed at with ``--relay-url`` (and rides in the pairing URI's ``r=``), so a
#: rebuild is never needed to move the deployment.
DEFAULT_RELAY_BASE_URL = "wss://api.chuk.chat"

#: The relay endpoint's path on that base. Owned by the API server's
#: ``routers/agents/agents_ws.py``.
RELAY_WS_PATH = "/v2/relay/ws"

#: Frame types the relay speaks (its side of the wire contract).
TYPE_AUTH = "auth"
TYPE_AUTH_OK = "auth_ok"
TYPE_AUTH_ERROR = "auth_error"
TYPE_AGENTS_RELAY = "cowork_relay"
TYPE_AGENTS_ERROR = "cowork_error"
TYPE_ERROR = "error"
TYPE_EXECUTOR_STATUS = "executor_status"
#: An authenticated account claimed the pairing channel. The GO signal: the
#: parked socket becomes an ordinary executor and queued frames may go out.
TYPE_PAIR_BOUND = "cowork_pair_bound"
#: Nobody claimed the channel in time. Followed by close(1008).
TYPE_PAIR_EXPIRED = "cowork_pair_expired"
#: New mail for the agent (docs/AGENT_MAIL.md §5.2, §6.1, §7):
#: ``{"type": "agent_mail", "event": "new", "message_id": "<uuid>"}``. It
#: carries no content; it only tells the host to fetch.
TYPE_AGENT_MAIL = "agent_mail"
#: An inbound webhook call (docs/WIRE_CONTRACT.md, "Inbound webhooks";
#: api_server ``routers/cowork/cowork_webhooks.py``): ``{"type":
#: "webhook_event", "v": 1, "event_id", "webhook_id", "webhook_id_hash",
#: "agent_id", "device_id", "received_at", "method", "headers", "body",
#: "body_encoding", "body_size"}``. A top-level control frame like
#: ``agent_mail``, not sealed: the server saw the call anyway. Every host of
#: the user (or the one named by ``device_id``) gets it; the row's host acts.
TYPE_WEBHOOK_EVENT = "webhook_event"
#: A frame from another host of the same account (CHAT-177,
#: api_server docs/COWORK_RELAY.md, "Host to host frames"): ``{"type":
#: "peer", "from_device_id", "body"}``. The body is sealed with the pair key
#: of the two hosts (:mod:`chuk_agents_host.peer_channel`); the relay sets
#: ``from_device_id`` from the sender's socket.
TYPE_PEER = "peer"
#: The relay's refusals of a ``peer`` frame, answered to the sender.
PEER_ERROR_CODES = frozenset(
    {"peer_unreachable", "invalid_target", "invalid_body", "rate_limited", "payload_too_large"}
)
#: Ledger words of a webhook frame. ``webhook`` = handed to the automations
#: (``outcome`` says queued / filtered); a drop names why.
DECISION_WEBHOOK = "webhook"
REASON_UNKNOWN_WEBHOOK = "unknown_webhook"
REASON_TOO_LARGE = "too_large"
#: A ``webhook_event`` larger than this (the raw frame text) is dropped
#: before it is parsed further: 256 KB body as base64 plus headers.
MAX_WEBHOOK_FRAME_CHARS = 400 * 1024

#: The error code the relay answers with when the executor sends a frame and no
#: controller of that user is attached anywhere. Our one honest "the app left".
CODE_CONTROLLER_OFFLINE = "controller_offline"

#: The refusal a parked socket earns by sending anything but a ping. Seeing it is
#: a bug in this client, not a condition to handle — so it is logged loudly.
CODE_PAIRING_UNCLAIMED = "pairing_unclaimed"

#: How long before the code dies to say so. One minute is enough to re-run the
#: command, and not so early that the warning is noise.
EXPIRY_WARNING_LEAD_SECONDS = 60.0

#: How long sent data may stay unacknowledged before the kernel drops the
#: socket (``TCP_USER_TIMEOUT``). The websocket keepalive (ping every 20 s,
#: 20 s for the pong) finds a silent link only while nothing else is being
#: sent: a send that blocks on a dead path holds the library's send lock, so
#: the keepalive cannot run, and the link stays "open" until TCP gives up on
#: its own, about 15 minutes on Linux (Plane CHAT-33). The same budget as the
#: keepalive, so neither one is cut short.
TCP_USER_TIMEOUT_SECONDS = 40.0

#: Which IP family the relay socket uses (CHAT-265). The Cloud Computer box
#: (Contabo) lost its IPv6 path to Cloudflare for ~30 s about every 10 min
#: while IPv4 to the same edge lost nothing: ping -6 to 2a06:98c1:3121::2
#: dropped 29 packets in one 34 s window on 2026-12-11 22:45, ping -4 none,
#: and the relay socket (over IPv6, the system's preferred family) died in
#: that window with "keepalive ping timeout". 118 such drops in 24 h. A long
#: lived socket gains nothing from IPv6, so the relay is dialled over IPv4
#: first and IPv6 only when IPv4 does not connect.
#:
#: ``auto`` (default): IPv4 first, then IPv6. ``ipv4`` / ``ipv6``: that family
#: only. ``system``: the order ``getaddrinfo`` gives (the old behaviour).
RELAY_IP_ENV = "AGENTS_RELAY_IP"
RELAY_IP_AUTO = "auto"
RELAY_IP_V4 = "ipv4"
RELAY_IP_V6 = "ipv6"
RELAY_IP_SYSTEM = "system"
#: The longest one address may take to accept the TCP connect before the next
#: address is tried. A black-holed family must not eat the whole open budget.
RELAY_CONNECT_ATTEMPT_SECONDS = 5.0
#: How long a close may wait for the relay's close frame. The library default
#: (10 s) is added to every keepalive timeout on a dead path ("timed out while
#: closing connection"), so the redial started 10 s late.
RELAY_CLOSE_TIMEOUT_SECONDS = 2.0
_PROXY_ENVS = ("https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY", "wss_proxy", "WSS_PROXY")

#: Bytes of CSPRNG entropy behind a pairing channel id. 32 bytes = 256 bits,
#: url-safe base64 (43 chars, no padding). It is a bearer capability: whoever
#: holds it can talk to a host that is waiting to pair, so it is treated as key
#: material — never logged, never derived from anything guessable.
PAIRING_CHANNEL_BYTES = 32


class CloudRelayError(RuntimeError):
    """The relay refused the handshake, or the pipe could not be opened."""


class RelayAuthRejected(CloudRelayError):
    """The relay refused the account token this host offered.

    Carries the token that was refused so the caller can refresh exactly that
    one and redial at once. Without it a host with an aged-out token offers the
    same dead JWT on every backoff tick, forever: no controller can attach, and
    a controller is the other way a fresh token could arrive (bead cowork-fm8w).
    """

    def __init__(self, detail: str, *, token: str) -> None:
        super().__init__(f"relay refused the handshake: {detail}")
        self.detail = detail
        self.token = token


class PairingChannelExpired(CloudRelayError):
    """The pairing channel went unclaimed and the relay dropped it.

    Its own type because the answer is different from every other failure: the
    same channel must never be redialled, a new one must be minted first.
    """


def new_pairing_channel() -> str:
    """Mint a fresh pairing channel id: 256 CSPRNG bits, url-safe.

    Url-safe because it rides in a ``cowork://`` URI and a QR code; 256 bits
    because it is the only thing standing between a stranger and a host that is
    waiting to pair, and it is never rate-limited by a password prompt.
    """
    return base64.urlsafe_b64encode(secrets.token_bytes(PAIRING_CHANNEL_BYTES)).decode(
        "ascii"
    ).rstrip("=")


def relay_ws_url(base_url: str) -> str:
    """The full websocket URL for a relay base (``wss://api.chuk.chat``).

    ``http(s)://`` is accepted and upgraded, so a base copied out of a browser
    works; a base that already names the endpoint path is passed through.
    """
    base = (base_url or DEFAULT_RELAY_BASE_URL).strip().rstrip("/")
    if base.startswith("https://"):
        base = "wss://" + base[len("https://") :]
    elif base.startswith("http://"):
        base = "ws://" + base[len("http://") :]
    elif not base.startswith(("ws://", "wss://")):
        base = "wss://" + base
    if base.endswith(RELAY_WS_PATH):
        return base
    return base + RELAY_WS_PATH


def auth_frame(
    *,
    device_id: str,
    token: str | None = None,
    pairing_channel: str | None = None,
    role: str = ROLE_EXECUTOR,
) -> dict[str, Any]:
    """The handshake frame — a token when the host has an account, otherwise the
    pairing channel. Never both: an account token means pairing is over."""
    frame: dict[str, Any] = {"type": TYPE_AUTH, "role": role, "device_id": device_id}
    if token:
        frame["token"] = token
    elif pairing_channel:
        frame["pairing_channel"] = pairing_channel
    else:
        raise CloudRelayError(
            "no credential: the host has neither an account token nor a pairing "
            "channel, so it cannot open the relay"
        )
    return frame


def wrap_payload(message: dict[str, Any], req_id: str | None = None) -> dict[str, Any]:
    """Put one party message inside a ``cowork_relay`` frame.

    The executor sends no ``target_device_id``: its replies fan out to the
    controllers of its own account (or, while pairing, of the claimed channel).
    """
    return {
        "req_id": req_id or uuid.uuid4().hex,
        "type": TYPE_AGENTS_RELAY,
        "payload": json.dumps(message, separators=(",", ":")),
    }


def unwrap_payload(frame: dict[str, Any]) -> dict[str, Any] | None:
    """Take the party message back out of a ``cowork_relay`` frame.

    A JSON string is what this host sends and what it expects. A JSON object is
    accepted too: the payload is opaque to the relay either way, and being lenient
    on receive costs nothing while the app's side of the pipe is still landing.
    """
    return decode_message(frame.get("payload"))


def _close_quietly(ws: Any) -> None:
    """Close a socket that has already failed us. A close that fails is not news."""
    try:
        ws.close()
    except Exception:  # noqa: BLE001 - closing a dead socket is not an error
        pass


def _bound_unacked_sends(ws: Any, seconds: float) -> None:
    """Set ``TCP_USER_TIMEOUT`` on the socket under ``ws``, where the platform
    has it (Linux). Then a send that stalls on a dead path fails, the socket
    closes and the party redials. Elsewhere this does nothing."""
    option = getattr(socket, "TCP_USER_TIMEOUT", None)
    sock = getattr(ws, "socket", None)
    if option is None or sock is None or seconds <= 0:
        return
    try:
        sock.setsockopt(socket.IPPROTO_TCP, option, int(seconds * 1000))
    except (OSError, AttributeError, TypeError, ValueError):
        pass


def relay_ip_mode(environ: dict[str, str] | None = None) -> str:
    """The :data:`RELAY_IP_ENV` setting; an unknown value means ``auto``."""
    env = os.environ if environ is None else environ
    raw = (env.get(RELAY_IP_ENV) or "").strip().lower()
    aliases = {"4": RELAY_IP_V4, "v4": RELAY_IP_V4, "6": RELAY_IP_V6, "v6": RELAY_IP_V6}
    raw = aliases.get(raw, raw)
    if raw in (RELAY_IP_V4, RELAY_IP_V6, RELAY_IP_SYSTEM):
        return raw
    return RELAY_IP_AUTO


def order_addresses(infos: list, mode: str) -> list:
    """``getaddrinfo`` results in dial order for ``mode`` (see
    :data:`RELAY_IP_ENV`). The order inside one family is kept."""
    v4 = [i for i in infos if i[0] == socket.AF_INET]
    v6 = [i for i in infos if i[0] == socket.AF_INET6]
    if mode == RELAY_IP_V4:
        return v4
    if mode == RELAY_IP_V6:
        return v6
    if mode == RELAY_IP_SYSTEM:
        return list(infos)
    rest = [i for i in infos if i[0] not in (socket.AF_INET, socket.AF_INET6)]
    return v4 + v6 + rest


def open_relay_socket(
    url: str,
    *,
    timeout: float,
    mode: str | None = None,
    getaddrinfo: Callable[..., list] = socket.getaddrinfo,
    make_socket: Callable[..., Any] = socket.socket,
    clock: Callable[[], float] = time.monotonic,
) -> tuple[Any, str] | None:
    """A connected TCP socket to the relay in the family order of ``mode``,
    with the family it used (``"ipv4"`` / ``"ipv6"``), or ``None`` to let the
    websocket library dial by itself (``system`` mode, or a proxy is set).

    Every address gets at most :data:`RELAY_CONNECT_ATTEMPT_SECONDS`; all of
    them together at most ``timeout``. Raises ``OSError`` (the last one) when
    no address connects, like ``socket.create_connection``.
    """
    mode = mode or relay_ip_mode()
    if mode == RELAY_IP_SYSTEM or any(os.environ.get(k) for k in _PROXY_ENVS):
        return None
    parts = urlsplit(url)
    host = parts.hostname
    if not host:
        return None
    port = parts.port or (443 if parts.scheme == "wss" else 80)
    infos = order_addresses(getaddrinfo(host, port, type=socket.SOCK_STREAM), mode)
    if not infos:
        raise OSError(f"no {mode} address for {host}")
    deadline = clock() + max(0.1, timeout)
    last: OSError | None = None
    for index, (family, kind, proto, _name, address) in enumerate(infos):
        left = deadline - clock()
        if left <= 0:
            break
        budget = left if index == len(infos) - 1 else min(left, RELAY_CONNECT_ATTEMPT_SECONDS)
        sock = make_socket(family, kind, proto)
        try:
            sock.settimeout(budget)
            sock.connect(address)
            sock.settimeout(None)
            return sock, ("ipv6" if family == socket.AF_INET6 else "ipv4")
        except OSError as exc:
            last = exc
            try:
                sock.close()
            except OSError:
                pass
    raise last or TimeoutError(f"could not connect to {host} within {timeout:g}s")


class CloudRelayTransport:
    """Opens an authenticated executor link to the cloud relay."""

    def __init__(
        self,
        *,
        device_id: str,
        channel_id: str = "",
        base_url: str = DEFAULT_RELAY_BASE_URL,
        token_provider: Callable[[], str | None] | None = None,
        pairing_channel_provider: Callable[[], str | None] | None = None,
        heal_channel_provider: Callable[[], str | None] | None = None,
        on_controller_event: ControllerEvent | None = None,
        on_pairing_expired: Callable[[], None] | None = None,
        fixed_pairing_channel: bool = False,
        on_agent_mail: Callable[[str], None] | None = None,
        on_webhook: Callable[[dict[str, Any]], str] | None = None,
        on_peer: Callable[[dict[str, Any]], None] | None = None,
        on_peer_error: Callable[[dict[str, Any]], bool] | None = None,
        logger: Callable[[str], None] | None = None,
        open_timeout: float = 15.0,
        tcp_user_timeout: float = TCP_USER_TIMEOUT_SECONDS,
        connect: Callable[..., Any] = ws_connect,
    ) -> None:
        self._device_id = device_id
        self._channel_id = channel_id
        self._base_url = base_url
        self._token_provider = token_provider or (lambda: None)
        self._pairing_channel_provider = pairing_channel_provider or (lambda: None)
        self._heal_channel_provider = heal_channel_provider or (lambda: None)
        self._on_controller_event = on_controller_event
        self._on_pairing_expired = on_pairing_expired
        # True for an install token from the app: the pairing channel does not
        # change when the relay drops it, and no code is shown to scan.
        self._fixed_pairing_channel = fixed_pairing_channel
        # "Fetch the mail now" (docs/AGENT_MAIL.md §7): called with
        # ``"frame"`` for an ``agent_mail`` frame and with ``"connected"`` for
        # every authenticated connect, because a frame sent while the host was
        # away is lost.
        self._on_agent_mail = on_agent_mail
        # ``on_webhook(frame) -> outcome`` (docs/WIRE_CONTRACT.md, "Inbound
        # webhooks"): the automations' webhook door.
        self._on_webhook = on_webhook
        # Host to host frames (CHAT-177): a ``peer`` frame in, and the relay's
        # refusal of one of ours.
        self._on_peer = on_peer
        self._on_peer_error = on_peer_error
        self._log = logger or (lambda _msg: None)
        self._open_timeout = open_timeout
        self._tcp_user_timeout = tcp_user_timeout
        self._connect = connect
        # The link of the last connect, for frames the host sends on its own
        # (``peer``). Replaced on every redial.
        self._link: CloudRelayLink | None = None
        # The IP family of the last socket, logged when it changes.
        self._last_family: str | None = None

    def _dial(self, url: str) -> Any:
        """Open the websocket. With the real client the TCP socket is opened
        here, IPv4 first (:data:`RELAY_IP_ENV`, CHAT-265), and a dead path
        is given up after a short close wait. An injected ``connect`` (tests,
        a self-built client) is called as before."""
        if self._connect is not ws_connect:
            return self._connect(url, open_timeout=self._open_timeout)
        started = time.monotonic()
        try:
            opened = open_relay_socket(url, timeout=self._open_timeout)
        except OSError as exc:
            raise CloudRelayError(f"could not reach the relay: {type(exc).__name__}: {exc}") from exc
        if opened is None:
            return ws_connect(
                url,
                open_timeout=self._open_timeout,
                close_timeout=RELAY_CLOSE_TIMEOUT_SECONDS,
            )
        sock, family = opened
        left = max(1.0, self._open_timeout - (time.monotonic() - started))
        try:
            ws = ws_connect(
                url,
                sock=sock,
                open_timeout=left,
                close_timeout=RELAY_CLOSE_TIMEOUT_SECONDS,
            )
        except BaseException:
            _close_quietly(sock)
            raise
        if family != self._last_family:
            self._log(f"cloud relay socket over {family}")
            self._last_family = family
        return ws

    def send_peer_frame(self, frame: dict[str, Any]) -> bool:
        """Send one ``peer`` relay frame on the current link. ``False`` when
        there is no claimed link (not connected, or parked for pairing)."""
        link = self._link
        if link is None or not link.claimed:
            return False
        return link.send_control_checked(frame)

    @property
    def url(self) -> str:
        return relay_ws_url(self._base_url)

    @property
    def device_id(self) -> str:
        return self._device_id

    def credential(self) -> tuple[str, str]:
        """``(kind, value)`` for this connect: ``("token", jwt)`` when an account
        token is stored, else ``("pairing_channel", id)``. A stored token always
        wins — the unauthenticated path is used once per host, ever.

        ``("heal_channel", id)`` is the last resort of a paired host whose token
        died: park where the paired app can find it and renew the session."""
        token = self._token_provider()
        if isinstance(token, str) and token:
            return "token", token
        channel = self._pairing_channel_provider()
        if isinstance(channel, str) and channel:
            return "pairing_channel", channel
        heal = self._heal_channel_provider()
        if isinstance(heal, str) and heal:
            return "heal_channel", heal
        raise CloudRelayError(
            "no account token and no pairing channel: nothing to authenticate with"
        )

    def open(self) -> PartyLink:
        kind, value = self.credential()
        frame = auth_frame(
            device_id=self._device_id,
            token=value if kind == "token" else None,
            pairing_channel=value if kind in ("pairing_channel", "heal_channel") else None,
        )
        url = self.url
        # The credential itself is never logged: one is a live account JWT, the
        # other is the pairing bearer capability.
        label = {
            "token": "account token",
            "pairing_channel": "pairing channel",
            "heal_channel": "heal channel",
        }[kind]
        self._log(f"dialling the cloud relay at {url} as executor ({label})")
        ws = self._dial(url)
        _bound_unacked_sends(ws, self._tcp_user_timeout)
        try:
            ws.send(json.dumps(frame, separators=(",", ":")))
            reply = decode_message(ws.recv(timeout=self._open_timeout))
        except (ConnectionClosed, TimeoutError, OSError) as exc:
            _close_quietly(ws)
            raise CloudRelayError(f"relay handshake failed: {exc}") from exc
        if reply is None or reply.get("type") != TYPE_AUTH_OK:
            detail = "no reply" if reply is None else str(reply.get("detail") or reply.get("type"))
            _close_quietly(ws)
            if kind == "token":
                raise RelayAuthRejected(detail, token=value)
            raise CloudRelayError(f"relay refused the handshake: {detail}")
        # ``auth_ok`` carries extra fields on the pairing path
        # (``mode``, ``expires_in``). Read what is useful, ignore the rest: the
        # server may grow the frame and this client must not care.
        heal = kind == "heal_channel"
        parked = kind in ("pairing_channel", "heal_channel") or reply.get("mode") == "pairing"
        expires_in = reply.get("expires_in")
        if not isinstance(expires_in, (int, float)) or isinstance(expires_in, bool):
            expires_in = None
        if heal:
            self._log(
                "cloud relay parked this host on its heal channel: the account "
                "session is dead, so it waits for a paired app to renew it"
                + (f" (parked for {expires_in:g}s, then again)" if expires_in else "")
            )
        elif parked:
            self._log(
                "cloud relay parked this host on its pairing channel"
                + (
                    ""
                    if not expires_in
                    else f"; the relay holds it for {expires_in:g}s"
                    if self._fixed_pairing_channel
                    else f"; the code dies in {expires_in:g}s"
                )
            )
        else:
            self._log("cloud relay accepted this host as an executor")
        link = CloudRelayLink(
            ws,
            on_controller_event=self._on_controller_event,
            on_pairing_expired=self._on_pairing_expired,
            logger=self._log,
            join_message=(
                join_message(self._channel_id, ROLE_EXECUTOR)
                if self._channel_id
                else None
            ),
            # A token socket is live at once; a parked one may send only pings
            # until the relay says an account claimed the channel.
            claimed=not parked,
            expires_in=expires_in if parked else None,
            heal=heal,
            fixed_pairing_channel=self._fixed_pairing_channel,
            on_agent_mail=self._on_agent_mail,
            on_webhook=self._on_webhook,
            on_peer=self._on_peer,
            on_peer_error=self._on_peer_error,
        )
        self._link = link
        # The same hello the loopback relay gets, as the first payload: it tells a
        # controller already on the channel that the executor is here.
        link.send_join()
        if not parked and self._on_agent_mail is not None:
            try:
                self._on_agent_mail("connected")
            except Exception as exc:  # noqa: BLE001 - a listener must not kill the pipe
                self._log(f"cloud relay: mail listener failed: {type(exc).__name__}")
        return link


class CloudRelayLink:
    """A :class:`~chuk_agents_host.transport.PartyLink` over one relay socket.

    Wraps every outbound party message in a ``cowork_relay`` frame, unwraps every
    inbound one, and answers the relay's own control frames. Controller presence
    is derived here (see the module docstring).
    """

    def __init__(
        self,
        ws: Any,
        *,
        on_controller_event: ControllerEvent | None = None,
        on_pairing_expired: Callable[[], None] | None = None,
        logger: Callable[[str], None] | None = None,
        join_message: dict[str, Any] | None = None,
        claimed: bool = True,
        expires_in: float | None = None,
        heal: bool = False,
        fixed_pairing_channel: bool = False,
        on_agent_mail: Callable[[str], None] | None = None,
        on_webhook: Callable[[dict[str, Any]], str] | None = None,
        on_peer: Callable[[dict[str, Any]], None] | None = None,
        on_peer_error: Callable[[dict[str, Any]], bool] | None = None,
    ) -> None:
        # ``join_message`` here is the built hello dict, not the protocol helper
        # of the same name — the transport builds it and hands it over.
        self._ws = ws
        self._on_controller_event = on_controller_event
        self._on_pairing_expired = on_pairing_expired
        self._log = logger or (lambda _msg: None)
        self._join_message = join_message
        self._lock = threading.Lock()
        self._tokens = 0
        self._controller_token: int | None = None
        # Parked until an account claims the channel: everything but a ping is
        # refused, so outbound messages wait here rather than being spent.
        self._claimed = claimed
        self._pending: list[dict[str, Any]] = []
        self._expired = False
        # Parked on the heal channel, not on a first-pairing code: nobody has a
        # code to scan, and an expiry means "park again", not "print a new code".
        self._heal = heal
        # An install token: the app waits on this same channel, so there is no
        # code on screen to warn about and no fresh one to mint.
        self._fixed_pairing_channel = fixed_pairing_channel
        self._on_agent_mail = on_agent_mail
        self._on_webhook = on_webhook
        self._on_peer = on_peer
        self._on_peer_error = on_peer_error
        self._closed = False
        self._warning: threading.Timer | None = None
        # Every frame off this socket reports what became of it. The pipe is the
        # first place a lost message can disappear, and until this existed a
        # frame that arrived and was ignored looked exactly like a frame that
        # never arrived (see :mod:`chuk_agents_host.relay_ledger`).
        self._frames = InboundFrameLog(self._log)
        if (
            not claimed
            and not heal
            and not fixed_pairing_channel
            and expires_in
            and expires_in > EXPIRY_WARNING_LEAD_SECONDS
        ):
            self._warning = threading.Timer(
                expires_in - EXPIRY_WARNING_LEAD_SECONDS, self._warn_expiring
            )
            self._warning.daemon = True
            self._warning.start()

    def _warn_expiring(self) -> None:
        with self._lock:
            if self._claimed or self._expired:
                return
        self._log(
            f"this pairing code expires in about {EXPIRY_WARNING_LEAD_SECONDS:g}s; "
            "scan it now or a fresh one will be printed"
        )

    # -- outbound --------------------------------------------------------

    #: How many party messages a parked link holds before it starts dropping the
    #: oldest. In practice the queue holds one (the executor hello); the bound is
    #: only there so a bug cannot grow it without limit.
    MAX_PENDING = 32

    def send(self, message: dict[str, Any]) -> None:
        with self._lock:
            if not self._claimed:
                # A parked socket may send ONLY a ping. Holding the message is
                # what makes that constraint invisible to the party above.
                self._pending.append(message)
                del self._pending[: max(0, len(self._pending) - self.MAX_PENDING)]
                return
        self._send_wrapped(message)

    def _send_wrapped(self, message: dict[str, Any]) -> None:
        frame = wrap_payload(message)
        try:
            self._ws.send(json.dumps(frame, separators=(",", ":")))
        except (ConnectionClosed, RuntimeError):
            pass

    @property
    def claimed(self) -> bool:
        """False while the relay has this socket parked on an unclaimed channel."""
        with self._lock:
            return self._claimed

    @property
    def pending(self) -> list[dict[str, Any]]:
        """The party messages held back while parked (diagnostics and tests)."""
        with self._lock:
            return list(self._pending)

    def _on_bound(self) -> None:
        """An account claimed the channel: the socket is an ordinary executor now.

        Flush what was held, then treat it as a controller attaching. The app's
        own ``join`` payload still arrives and is still what carries the ceremony;
        this only makes sure the host is not waiting on it to start.
        """
        with self._lock:
            if self._claimed:
                return
            self._claimed = True
            pending, self._pending = self._pending, []
        self._cancel_warning()
        if self._heal:
            self._log("cloud relay: a paired app claimed the heal channel")
        else:
            self._log("cloud relay: an account claimed the pairing channel")
        for message in pending:
            self._send_wrapped(message)
        self._controller_joined_if_absent()

    def _on_expired(self) -> None:
        """The channel died unclaimed. Never redial it — say so and let the host
        mint a new one."""
        with self._lock:
            if self._expired:
                return
            self._expired = True
            self._pending.clear()
        self._cancel_warning()
        if self._heal:
            # Nothing to mint: the heal channel is derived, so the host simply
            # parks on it again when the relay closes this socket.
            self._log("no paired app came to renew the session in time; parking again")
            return
        if self._fixed_pairing_channel:
            self._log("the pairing channel expired unclaimed; parking on it again")
        else:
            self._log("the pairing code expired unused; minting a fresh one")
        if self._on_pairing_expired is None:
            return
        try:
            self._on_pairing_expired()
        except Exception as exc:  # noqa: BLE001 - a listener must not kill the pipe
            self._log(f"cloud relay: expiry listener failed: {exc}")

    def _cancel_warning(self) -> None:
        timer, self._warning = self._warning, None
        if timer is not None:
            timer.cancel()

    def send_join(self) -> None:
        """Send this pipe's executor hello, when the transport gave us one."""
        if self._join_message is not None:
            self.send(self._join_message)

    def close(self) -> None:
        self._closed = True
        self._cancel_warning()
        try:
            self._ws.close()
        except Exception:  # noqa: BLE001 - closing a dead socket is not an error
            pass

    # -- inbound ---------------------------------------------------------

    def messages(self) -> Iterator[dict[str, Any]]:
        try:
            for raw in self._ws:
                frame = decode_message(raw)
                if frame is None:
                    continue
                yield from self.handle_frame(frame)
        except ConnectionClosed:
            return

    def handle_frame(self, frame: dict[str, Any]) -> list[dict[str, Any]]:
        """One relay frame in, zero or one party messages out.

        Split out from :meth:`messages` so the routing rules are testable without
        a socket — the same reason the relay's own rules live apart from its
        endpoint.
        """
        kind = frame.get("type")
        req_id = frame.get("req_id")
        if kind == TYPE_AGENTS_RELAY:
            message = unwrap_payload(frame)
            if message is None:
                self._log("cloud relay: dropped a frame with an unreadable payload")
                self._frames.dropped(kind, REASON_MALFORMED, req_id=req_id)
                return []
            if self._is_controller_join(message):
                # Belt and braces with ``cowork_pair_bound``: whichever arrives
                # first opens the session, the second is a no-op. Two joins would
                # mean two commits from two fresh ceremonies, and the app would be
                # answering the one we already threw away.
                self._controller_joined_if_absent()
                self._frames.acted(
                    message.get("type"), DECISION_HANDSHAKE, req_id=req_id
                )
                return []
            # Traffic from a peer we never saw join still means one is there.
            self._controller_joined_if_absent()
            # Handed up to the party, which reports what it routed the payload
            # to. This line only says the pipe delivered it, so the two layers
            # can be told apart when a frame stops between them.
            self._frames.acted(
                message.get("type"),
                DECISION_DELIVERED,
                req_id=req_id,
                session_key=message.get("session_key"),
            )
            return [message]
        if kind == TYPE_PAIR_BOUND:
            self._on_bound()
            return []
        if kind == TYPE_PAIR_EXPIRED:
            self._on_expired()
            return []
        if kind == TYPE_AGENT_MAIL:
            self._on_agent_mail_frame(frame)
            return []
        if kind == TYPE_WEBHOOK_EVENT:
            self._on_webhook_frame(frame)
            return []
        if kind == TYPE_PEER:
            self._on_peer_frame(frame)
            return []
        if kind in (TYPE_AGENTS_ERROR, TYPE_ERROR):
            self._on_error(frame)
            return []
        if kind == "ping":
            self.send_control({"type": "pong"})
            return []
        if kind in (TYPE_AUTH_OK, TYPE_EXECUTOR_STATUS, "pong", "cowork_presence"):
            return []
        if kind == TYPE_AUTH_ERROR:
            self._log(f"cloud relay ended the session: {frame.get('detail')}")
            return []
        self._log(f"cloud relay: ignoring frame type {kind!r}")
        self._frames.dropped(kind, REASON_UNKNOWN_TYPE, req_id=req_id)
        return []

    def _on_agent_mail_frame(self, frame: dict[str, Any]) -> None:
        """New mail (docs/AGENT_MAIL.md §6.1). Recorded in the ledger, then
        handed up as "fetch now". The frame has no content, and the id is the
        only field of it that is logged."""
        req_id = frame.get("req_id")
        message_id = frame.get("message_id")
        fields = {
            "req_id": req_id,
            "event": str(frame.get("event") or "")[:32],
            "message_id": message_id[:64] if isinstance(message_id, str) else None,
        }
        if self._on_agent_mail is None:
            self._frames.dropped(TYPE_AGENT_MAIL, REASON_NOT_ENABLED, **fields)
            return
        self._frames.acted(TYPE_AGENT_MAIL, DECISION_MAIL_FETCH, **fields)
        try:
            self._on_agent_mail("frame")
        except Exception as exc:  # noqa: BLE001 - a listener must not kill the pipe
            self._log(f"cloud relay: mail listener failed: {type(exc).__name__}")

    def _on_webhook_frame(self, frame: dict[str, Any]) -> None:
        """An inbound webhook call (docs/WIRE_CONTRACT.md, "Inbound
        webhooks"). Accepted only as this top-level relay frame type. Handed
        to the automations, which answer with what became of it. The ledger
        gets the event id and the server's webhook row id (not the secret
        URL token, which the host never has); never the body or a header,
        which are the caller's data."""
        req_id = frame.get("req_id")
        webhook_id = frame.get("webhook_id")
        event_id = frame.get("event_id")
        fields = {
            "req_id": req_id,
            "webhook_id": webhook_id[:64] if isinstance(webhook_id, str) else None,
            "event_id": event_id[:64] if isinstance(event_id, str) else None,
        }
        if self._on_webhook is None:
            self._frames.dropped(TYPE_WEBHOOK_EVENT, REASON_NOT_ENABLED, **fields)
            return
        body = frame.get("body")
        if isinstance(body, str) and len(body) > MAX_WEBHOOK_FRAME_CHARS:
            self._frames.dropped(TYPE_WEBHOOK_EVENT, REASON_TOO_LARGE, **fields)
            return
        try:
            outcome = self._on_webhook(frame)
        except Exception as exc:  # noqa: BLE001 - a listener must not kill the pipe
            self._log(f"cloud relay: webhook listener failed: {type(exc).__name__}")
            self._frames.dropped(TYPE_WEBHOOK_EVENT, REASON_REJECTED, **fields)
            return
        if outcome in ("queued", "filtered"):
            self._frames.acted(TYPE_WEBHOOK_EVENT, DECISION_WEBHOOK, outcome=outcome, **fields)
            return
        reason = {
            "unknown_webhook": REASON_UNKNOWN_WEBHOOK,
            "too_large": REASON_TOO_LARGE,
            "malformed": REASON_MALFORMED,
        }.get(str(outcome), str(outcome or REASON_REJECTED)[:32])
        self._frames.dropped(TYPE_WEBHOOK_EVENT, reason, **fields)

    def _on_peer_frame(self, frame: dict[str, Any]) -> None:
        """A frame from another host (CHAT-177). The ledger gets the sender id
        only; the body is sealed and is never logged."""
        sender = frame.get("from_device_id")
        fields = {"from": sender[:8] if isinstance(sender, str) else None}
        if self._on_peer is None:
            self._frames.dropped(TYPE_PEER, REASON_NOT_ENABLED, **fields)
            return
        try:
            self._on_peer(frame)
        except Exception as exc:  # noqa: BLE001 - a listener must not kill the pipe
            self._log(f"cloud relay: peer listener failed: {type(exc).__name__}")
            self._frames.dropped(TYPE_PEER, REASON_REJECTED, **fields)
            return
        self._frames.acted(TYPE_PEER, DECISION_DELIVERED, **fields)

    def send_control_checked(self, frame: dict[str, Any]) -> bool:
        """:meth:`send_control` that says whether the socket took the frame."""
        if self._closed:
            return False
        try:
            self._ws.send(json.dumps(frame, separators=(",", ":")))
            return True
        except (ConnectionClosed, RuntimeError, OSError):
            return False

    def send_control(self, frame: dict[str, Any]) -> None:
        """Send a relay control frame verbatim (not wrapped in a payload)."""
        try:
            self._ws.send(json.dumps(frame, separators=(",", ":")))
        except (ConnectionClosed, RuntimeError):
            pass

    # -- controller presence ---------------------------------------------

    @property
    def controller_token(self) -> int | None:
        with self._lock:
            return self._controller_token

    def _is_controller_join(self, message: dict[str, Any]) -> bool:
        return (
            message.get("type") == TYPE_JOIN
            and message.get("role") == ROLE_CONTROLLER
        )

    def _controller_joined(self) -> None:
        with self._lock:
            self._tokens += 1
            token = self._tokens
            self._controller_token = token
        self._log("cloud relay: a controller is on the channel")
        self._emit(EVENT_JOIN, token)

    def _controller_joined_if_absent(self) -> None:
        with self._lock:
            present = self._controller_token is not None
        if not present:
            self._controller_joined()

    def _controller_left(self) -> None:
        with self._lock:
            token = self._controller_token
            self._controller_token = None
        if token is None:
            return
        self._log("cloud relay: no controller is attached any more")
        self._emit(EVENT_LEAVE, token)

    def _emit(self, event: str, token: int) -> None:
        if self._on_controller_event is None:
            return
        try:
            self._on_controller_event(event, token)
        except Exception as exc:  # noqa: BLE001 - a listener must not kill the pipe
            self._log(f"cloud relay: controller-event listener failed: {exc}")

    def _on_error(self, frame: dict[str, Any]) -> None:
        code = frame.get("code")
        if code == CODE_CONTROLLER_OFFLINE:
            self._controller_left()
            return
        if code == CODE_PAIRING_UNCLAIMED:
            # This client is supposed to make that impossible by queueing while
            # parked. If it happens, it is our bug and it must be loud.
            self._log(
                "cloud relay refused a frame sent while parked (pairing_unclaimed) "
                "— nothing but a ping may leave an unclaimed socket"
            )
            return
        if (code in PEER_ERROR_CODES or "target_device_id" in frame) and self._on_peer_error is not None:
            # A refusal of one of our ``peer`` frames (CHAT-177): the waiting
            # call hears it at once instead of running into its timeout.
            try:
                if self._on_peer_error(frame):
                    self._frames.dropped(
                        TYPE_PEER, REASON_REJECTED, code=code, req_id=frame.get("req_id")
                    )
                    return
            except Exception as exc:  # noqa: BLE001 - a listener must not kill the pipe
                self._log(f"cloud relay: peer error listener failed: {type(exc).__name__}")
        # Never silently dropped: the sender must be able to act on a refusal.
        self._log(f"cloud relay refused a frame: {code}")
        self._frames.dropped(
            frame.get("type"), REASON_REJECTED, code=code, req_id=frame.get("req_id")
        )
