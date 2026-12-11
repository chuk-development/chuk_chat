"""CHAT-265: the cloud box's relay socket dropped 2-5 times an hour.

Cause (journal + ping on the box, 2026-12-11): the box's IPv6 path to the
Cloudflare edge went dark for ~30 s about every 10 minutes while IPv4 to the
same edge lost nothing; the relay socket ran over IPv6 and died with
"keepalive ping timeout". Pinned here:

- the relay is dialled over IPv4 first, IPv6 only when IPv4 does not connect
  (``AGENTS_RELAY_IP``), and a black-holed address does not eat the whole
  open budget;
- the first redial after a drop is quick and spread by jitter;
- a run that ends while the pipe is away, or whose ack window the pipe
  spent away, does not push just because of that.
"""

from __future__ import annotations

import socket
import threading
import time

import pytest

import chuk_agents_host.host as host_module
from chuk_agents_host import cloud_relay
from chuk_agents_host.cloud_relay import (
    RELAY_IP_AUTO,
    RELAY_IP_SYSTEM,
    RELAY_IP_V4,
    RELAY_IP_V6,
    CloudRelayTransport,
    open_relay_socket,
    order_addresses,
    relay_ip_mode,
)
from chuk_agents_host.host import LocalHost
from chuk_agents_host.party import HostParty

V4 = (socket.AF_INET, socket.SOCK_STREAM, 6, "", ("188.114.96.2", 443))
V4B = (socket.AF_INET, socket.SOCK_STREAM, 6, "", ("188.114.97.2", 443))
V6 = (socket.AF_INET6, socket.SOCK_STREAM, 6, "", ("2a06:98c1:3121::2", 443, 0, 0))


# -- address family -----------------------------------------------------------


def test_the_mode_defaults_to_ipv4_first():
    assert relay_ip_mode({}) == RELAY_IP_AUTO
    assert relay_ip_mode({"AGENTS_RELAY_IP": "nonsense"}) == RELAY_IP_AUTO
    assert relay_ip_mode({"AGENTS_RELAY_IP": "6"}) == RELAY_IP_V6
    assert relay_ip_mode({"AGENTS_RELAY_IP": "IPv4"}) == RELAY_IP_V4
    assert relay_ip_mode({"AGENTS_RELAY_IP": "system"}) == RELAY_IP_SYSTEM


def test_ipv4_comes_before_ipv6_whatever_getaddrinfo_says():
    infos = [V6, V4, V4B]
    assert order_addresses(infos, RELAY_IP_AUTO) == [V4, V4B, V6]
    assert order_addresses(infos, RELAY_IP_V4) == [V4, V4B]
    assert order_addresses(infos, RELAY_IP_V6) == [V6]
    assert order_addresses(infos, RELAY_IP_SYSTEM) == infos


class _Sock:
    """A socket whose connect succeeds or fails per address."""

    def __init__(self, family, outcomes, log):
        self.family = family
        self._outcomes = outcomes
        self._log = log
        self.timeout = None
        self.closed = False

    def settimeout(self, value):
        if self.timeout is None or value is None:
            self.timeout = value if value is not None else self.timeout

    def connect(self, address):
        self._log.append((address[0], self.timeout))
        outcome = self._outcomes.get(address[0], "ok")
        if outcome != "ok":
            raise outcome

    def close(self):
        self.closed = True


def _opener(infos, outcomes):
    log: list = []
    made: list[_Sock] = []

    def make(family, kind, proto):
        sock = _Sock(family, outcomes, log)
        made.append(sock)
        return sock

    def getaddrinfo(host, port, type=0):  # noqa: A002 - socket's own name
        assert host == "api.chuk.chat" and port == 443
        return list(infos)

    return log, made, make, getaddrinfo


def test_the_relay_socket_is_opened_over_ipv4(monkeypatch):
    for key in cloud_relay._PROXY_ENVS:
        monkeypatch.delenv(key, raising=False)
    log, made, make, gai = _opener([V6, V4], {})
    sock, family = open_relay_socket(
        "wss://api.chuk.chat/v2/relay/ws", timeout=15.0, mode=RELAY_IP_AUTO,
        getaddrinfo=gai, make_socket=make,
    )
    assert family == "ipv4"
    assert [a for a, _t in log] == ["188.114.96.2"]
    assert sock is made[0]


def test_a_dead_ipv4_falls_back_to_ipv6_within_the_budget(monkeypatch):
    for key in cloud_relay._PROXY_ENVS:
        monkeypatch.delenv(key, raising=False)
    log, made, make, gai = _opener(
        [V4, V6], {"188.114.96.2": TimeoutError("timed out")}
    )
    sock, family = open_relay_socket(
        "wss://api.chuk.chat/v2/relay/ws", timeout=15.0, mode=RELAY_IP_AUTO,
        getaddrinfo=gai, make_socket=make,
    )
    assert family == "ipv6"
    # The first address got a bounded slice, not the whole open budget.
    assert log[0][1] <= cloud_relay.RELAY_CONNECT_ATTEMPT_SECONDS
    assert made[0].closed and sock is made[1]


def test_no_address_connects_raises_the_last_error(monkeypatch):
    for key in cloud_relay._PROXY_ENVS:
        monkeypatch.delenv(key, raising=False)
    _log, made, make, gai = _opener(
        [V4], {"188.114.96.2": ConnectionRefusedError("refused")}
    )
    with pytest.raises(ConnectionRefusedError):
        open_relay_socket(
            "wss://api.chuk.chat/v2/relay/ws", timeout=2.0, mode=RELAY_IP_V4,
            getaddrinfo=gai, make_socket=make,
        )
    assert all(s.closed for s in made)


def test_system_mode_and_a_proxy_leave_the_dial_to_the_library(monkeypatch):
    for key in cloud_relay._PROXY_ENVS:
        monkeypatch.delenv(key, raising=False)
    assert open_relay_socket("wss://api.chuk.chat/v2/relay/ws", timeout=1.0, mode=RELAY_IP_SYSTEM) is None
    monkeypatch.setenv("HTTPS_PROXY", "http://proxy.invalid:3128")
    assert open_relay_socket("wss://api.chuk.chat/v2/relay/ws", timeout=1.0, mode=RELAY_IP_AUTO) is None


def test_a_real_handshake_runs_over_the_socket_this_module_opened(monkeypatch):
    """The real websocket client on a socket we opened (``sock=``): a local
    relay stand-in answers ``auth_ok`` and the transport logs the family."""
    from websockets.sync.server import serve

    for key in cloud_relay._PROXY_ENVS:
        monkeypatch.delenv(key, raising=False)
    monkeypatch.setenv("AGENTS_RELAY_IP", "auto")

    def handler(ws):
        ws.recv()
        ws.send('{"type":"auth_ok"}')
        try:
            ws.recv(timeout=2)
        except Exception:  # noqa: BLE001 - the client closes
            pass

    server = serve(handler, "127.0.0.1", 0)
    port = server.socket.getsockname()[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    logged: list[str] = []
    try:
        transport = CloudRelayTransport(
            device_id="0b9f8f4e-4f7e-4c43-9f0c-1f2d3e4a5b6c",
            base_url=f"ws://localhost:{port}",
            token_provider=lambda: "jwt",
            logger=logged.append,
            open_timeout=5.0,
        )
        link = transport.open()
        link.close()
    finally:
        server.shutdown()
    assert "cloud relay accepted this host as an executor" in logged
    assert "cloud relay socket over ipv4" in logged


# -- backoff --------------------------------------------------------------


class _DeadTransport:
    def __init__(self) -> None:
        self.calls = 0

    def open(self):
        self.calls += 1
        raise OSError("down")


def _party(transport, logged, **kwargs) -> HostParty:
    return HostParty(
        transport=transport,
        channel_id="testchannel00",
        pairing_factory=lambda: None,
        device_id="host",
        device_identity=None,
        key_version=1,
        build_task_server=lambda *_a: None,
        logger=logged.append,
        reconnect=True,
        **kwargs,
    )


def test_the_default_first_redial_is_half_a_second():
    logged: list[str] = []
    party = _party(_DeadTransport(), logged)
    assert party._backoff[0] == 0.5


def test_jitter_spreads_the_wait_around_the_step():
    logged: list[str] = []
    party = _party(_DeadTransport(), logged, backoff_seconds=(10.0,), jitter=0.2)
    party.start()
    try:
        deadline = time.monotonic() + 2
        while not any("redialling" in line for line in logged) and time.monotonic() < deadline:
            time.sleep(0.01)
    finally:
        party.stop()
    line = next(line for line in logged if "redialling in" in line)
    delay = float(line.split("redialling in ")[1].rstrip("s"))
    assert 8.0 <= delay <= 12.0


# -- run_ack and a pipe that was away -------------------------------------


class _Notifier:
    def __init__(self) -> None:
        self.summaries: list[dict] = []
        self.fired = threading.Event()

    def notify_run_finished(self, summary: dict) -> bool:
        self.summaries.append(summary)
        self.fired.set()
        return True


class _Party:
    """The two things the ack clock reads from the party."""

    def __init__(self, *, link_up=True, present_at_drop=False) -> None:
        self.link_up = link_up
        self.link_changed_at = 0.0
        self.present_at_drop = present_at_drop
        self.controller_attached = link_up


def _host(tmp_path, monkeypatch, party: _Party, timeout: float = 0.3):
    monkeypatch.setattr(host_module, "RUN_ACK_TIMEOUT_SECONDS", timeout)
    host = LocalHost(
        port=0,
        workspace_dir=str(tmp_path),
        agent_name="t",
        channel_id="testchannel00",
        digits="428913",
        model_factory_override=lambda: None,
    )
    notifier = _Notifier()
    host._notifier = notifier  # type: ignore[assignment]
    host._party = party  # type: ignore[assignment]
    host._controller_attached = lambda: party.controller_attached  # type: ignore[method-assign]
    return host, notifier


def _summary(run_id: str = "run-1") -> dict:
    return {"run_id": run_id, "session_key": "thread-1", "reason": "finished", "origin": "app"}


def test_a_reconnect_inside_the_ack_window_gives_the_app_a_full_window(tmp_path, monkeypatch):
    party = _Party()
    host, notifier = _host(tmp_path, monkeypatch, party)
    host._on_run_finished(_summary())
    time.sleep(0.2)
    # The pipe dropped and came back 0.2 s into the 0.3 s window.
    party.link_changed_at = time.monotonic()
    time.sleep(0.25)  # the first window is over
    assert notifier.summaries == [], "pushed only because the pipe was away"
    # The app, back on the pipe, shows the answer.
    host._on_run_ack({"run_id": "run-1", "visible": True})
    assert not notifier.fired.wait(0.5)
    assert host._ack_pending == {}


def test_after_the_extra_window_an_unseen_run_is_still_pushed(tmp_path, monkeypatch):
    party = _Party()
    host, notifier = _host(tmp_path, monkeypatch, party)
    host._on_run_finished(_summary())
    time.sleep(0.1)
    party.link_changed_at = time.monotonic()
    assert notifier.fired.wait(2.0)
    assert [s["run_id"] for s in notifier.summaries] == ["run-1"]


def test_without_a_reconnect_the_rule_is_unchanged(tmp_path, monkeypatch):
    party = _Party()
    host, notifier = _host(tmp_path, monkeypatch, party, timeout=0.15)
    started = time.monotonic()
    host._on_run_finished(_summary())
    assert notifier.fired.wait(2.0)
    assert time.monotonic() - started < 0.6


def test_a_run_that_ends_while_the_pipe_is_briefly_away_does_not_push_at_once(tmp_path, monkeypatch):
    party = _Party(link_up=False, present_at_drop=True)
    party.link_changed_at = time.monotonic()
    host, notifier = _host(tmp_path, monkeypatch, party)
    host._on_run_finished(_summary())
    assert notifier.summaries == []
    assert "run-1" in host._ack_pending
    # The pipe comes back and the app acks what it replays.
    party.link_up = True
    party.controller_attached = True
    party.link_changed_at = time.monotonic()
    host._on_run_ack({"run_id": "run-1", "visible": True})
    assert not notifier.fired.wait(0.6)


def test_a_pipe_that_stays_away_still_ends_in_a_push(tmp_path, monkeypatch):
    party = _Party(link_up=False, present_at_drop=True)
    party.link_changed_at = time.monotonic()
    host, notifier = _host(tmp_path, monkeypatch, party, timeout=0.15)
    host._on_run_finished(_summary())
    assert notifier.fired.wait(2.0)


def test_a_run_with_no_app_before_the_drop_pushes_at_once(tmp_path, monkeypatch):
    party = _Party(link_up=False, present_at_drop=False)
    party.link_changed_at = time.monotonic()
    host, notifier = _host(tmp_path, monkeypatch, party)
    host._on_run_finished(_summary())
    assert [s["run_id"] for s in notifier.summaries] == ["run-1"]
