"""The guard in front of the account API: a refused call is never repeated.

On 2026-12-22 parallel calls with an expired token got the address banned."""

from __future__ import annotations

import threading
import time
from concurrent.futures import ThreadPoolExecutor

import httpx
import pytest

from chuk_agents_runtime import route_guard
from chuk_agents_runtime.memory_gateway import GatewayError, MemoryGateway
from chuk_agents_runtime.route_guard import AUTH_FIRST_SECONDS, PAUSE_FIRST_SECONDS, PLACES, RouteGuard, shared_guard
from chuk_agents_runtime.topic_memory.adapters import ClientLlm, GatewayLlm, ModelCallError

CHAT = {"messages": [{"role": "user", "content": "x"}]}


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


class Session:
    """Good tokens are in ``good``. ``refresh`` gives the next one."""

    def __init__(self, *next_tokens: str, fails: bool = False) -> None:
        self.access_token, self._next, self.fails = "old", list(next_tokens), fails
        self.refreshes = 0
        self.expired = False

    def is_expired(self) -> bool:
        return self.expired

    def refresh(self, *, seen_token=None) -> None:
        self.refreshes += 1
        time.sleep(0.02)
        if self.fails:
            raise ConnectionError("no login server")
        self.access_token, self.expired = self._next.pop(0), False


class Server:
    def __init__(self, *good: str) -> None:
        self.good, self.forbidden = set(good), False
        self.calls: list[tuple[str, int]] = []
        self.at_once = self.most = 0
        self._lock = threading.Lock()

    def __call__(self, request: httpx.Request) -> httpx.Response:
        with self._lock:
            self.at_once += 1
            self.most = max(self.most, self.at_once)
        time.sleep(0.01)
        token = request.headers["authorization"].removeprefix("Bearer ")
        status = 403 if self.forbidden else 200 if token in self.good else 401
        with self._lock:
            self.at_once -= 1
            self.calls.append((token, status))
        if status != 200:
            return httpx.Response(status)
        if request.url.path.endswith("/embeddings"):
            return httpx.Response(200, json={"data": [{"index": 0, "embedding": [1.0, 0.0]}]})
        return httpx.Response(200, json={"choices": [{"message": {"content": "{}"}, "finish_reason": "stop"}]})

    def count(self, status: int) -> int:
        return sum(s == status for _, s in self.calls)


def gateway(session, server, guard):
    return MemoryGateway(
        lambda: session, embed_dims=2, rate_per_minute=10_000, rate_wait_seconds=10, guard=guard,
        http_client=httpx.Client(transport=httpx.MockTransport(server)),
    )


def storm(gw, count=24):
    """Many chat and embedding calls at once. Returns the status of each."""
    def one(i):
        try:
            return (gw.chat(CHAT) if i % 2 else gw.embeddings({"input": ["x"]}))[0]
        except GatewayError as error:
            return error.code
    with ThreadPoolExecutor(count) as pool:
        return list(pool.map(one, range(count)))


def test_one_caller_renews_the_token_and_all_others_wait():
    session, server = Session("new"), Server("new")
    assert set(storm(gateway(session, server, RouteGuard()))) == {200}
    assert session.refreshes == 1
    assert server.count(401) <= sum(PLACES.values())
    assert server.most <= sum(PLACES.values())


def test_an_expired_token_is_never_sent():
    session, server = Session("new"), Server("new")
    session.expired = True
    assert set(storm(gateway(session, server, RouteGuard()))) == {200}
    assert (session.refreshes, server.count(401)) == (1, 0)


@pytest.mark.parametrize("session", [Session("also-bad", "bad-3", "bad-4", "bad-5"), Session(fails=True)])
def test_a_token_that_stays_bad_stops_all_calls(session):
    clock, server = Clock(), Server("good")
    gw = gateway(session, server, RouteGuard(clock=clock))
    answers = storm(gw, 40)
    assert 200 not in answers and "no_session" in answers
    sent, refreshes = len(server.calls), session.refreshes
    assert sent <= sum(PLACES.values()) + 1 and refreshes == 1
    storm(gw, 40)
    assert (len(server.calls), session.refreshes) == (sent, refreshes)
    clock.now += AUTH_FIRST_SECONDS + 1  # One more try, again by one caller.
    storm(gw, 40)
    assert session.refreshes == refreshes + 1 or session.refreshes == refreshes + 2
    assert len(server.calls) - sent <= sum(PLACES.values()) + 1
    # The app hands over a good token: no need to wait.
    session.access_token = "good"
    assert set(storm(gw)) == {200}


def test_a_403_pauses_the_whole_memory_and_the_pause_grows():
    clock, server, session = Clock(), Server("old"), Session()
    gw = gateway(session, server, RouteGuard(clock=clock))
    server.forbidden = True
    storm(gw, 40)
    sent = len(server.calls)
    assert sent <= sum(PLACES.values()) and session.refreshes == 0
    clock.now += PAUSE_FIRST_SECONDS - 1
    assert set(storm(gw)) == {"paused"} and len(server.calls) == sent
    clock.now += 2
    storm(gw, 40)
    assert len(server.calls) == sent + 1  # One call looks if the door is open.
    clock.now += PAUSE_FIRST_SECONDS + 1
    assert set(storm(gw)) == {"paused"}  # The second pause is twice as long.
    clock.now += PAUSE_FIRST_SECONDS
    server.forbidden = False
    assert gw.chat(CHAT)[0] == 200
    assert set(storm(gw)) == {200}


def test_a_paused_call_takes_no_slot_and_says_when_to_come_back():
    server = Server("old")
    server.forbidden = True
    gw = gateway(Session(), server, RouteGuard()).start()
    try:
        ask = lambda: httpx.post(f"{gw.base_url}/chat/completions", json=CHAT, headers={"Authorization": f"Bearer {gw.secret}"})  # noqa: E731
        assert ask().status_code == 403
        answer = ask()
        assert answer.status_code == 503 and int(answer.headers["retry-after"]) > PAUSE_FIRST_SECONDS - 60
        assert len(gw._limiter._stamps) == 1
    finally:
        gw.stop()


def test_the_adapter_does_not_repeat_a_refused_call():
    import asyncio

    server = Server("old")
    server.forbidden = True
    llm = GatewayLlm(gateway(Session(), server, RouteGuard()))

    async def many():
        return await asyncio.gather(*(llm.complete_json("s", "u", {}) for _ in range(20)), return_exceptions=True)

    started = time.monotonic()
    assert all(isinstance(e, ModelCallError) for e in asyncio.run(many()))
    assert len(server.calls) <= PLACES["chat"] and time.monotonic() - started < 2


def test_an_own_model_client_pauses_too():
    import asyncio

    calls = []

    class Status(Exception):
        status_code = 403

    class Forbidden(Exception):  # As BackendModelError: the status is on its cause.
        pass

    class Client:
        def complete(self, messages):
            calls.append(1)
            raise Forbidden from Status()

    llm = ClientLlm(Client(), RouteGuard())
    with pytest.raises(Forbidden):
        asyncio.run(llm.complete_json("s", "u", {}))
    with pytest.raises(ModelCallError):
        asyncio.run(llm.complete_json("s", "u", {}))
    assert len(calls) == 1


def test_all_real_gateways_share_one_guard(monkeypatch):
    monkeypatch.setattr(route_guard, "_SHARED", {})
    one, two = MemoryGateway(Session), MemoryGateway(Session)
    try:
        assert one._guard is two._guard is shared_guard("https://api.chuk.chat/v1/")
    finally:
        one.stop()
        two.stop()
