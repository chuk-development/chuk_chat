"""A run parks while the AI service is paused (incident 2026-12-25).

The OpenRouter account ran out of credit. Every run and every automation
failed and the user saw an error with a Retry button. Now such a failure
parks the run: it waits with its own ladder (Retry-After, 1, 2, 5 min, every
5 min, 24 h at most), asks the upstream status now and then, and goes on as
the SAME run when the service is back: one answer, no new run.
"""

from __future__ import annotations

import json
import threading
from pathlib import Path

import httpx2
import pytest

from chuk_agents_runtime.loop import AgentLoop, KillSwitch, ModelServiceError, StopReason
from chuk_agents_runtime.model_fallback import FallbackChain
from chuk_agents_runtime.model_retry import (
    UPSTREAM_PAUSED,
    PausePolicy,
    RetryPolicy,
    RetryTracker,
    is_upstream_paused,
)
from chuk_agents_runtime.pai.model import ChukModelSpec, chuk_chat_model
from chuk_agents_runtime.registry import ToolRegistry
from chuk_agents_runtime.state import StateStore
from chuk_agents_runtime.upstream_status import UpstreamStatusProbe, read_status

from pai_fakes import FakeChatEndpoint, FakeSession, text_turn, tool_turn

FAST = RetryPolicy(quick_delays=(0.01, 0.01), slow_interval=0.01, window=30.0)
FAST_PAUSE = PausePolicy(ladder=(0.01, 0.01), interval=0.01, window=30.0, max_retry_after=0.01)


class _Err(Exception):
    def __init__(self, status: int | None, body: dict | None = None, headers: dict | None = None) -> None:
        super().__init__(f"HTTP {status}")
        if status is not None:
            self.status_code = status
        self.body = body
        self.headers = headers


def _paused_503(retry_after: str = "60") -> httpx2.Response:
    """The API's new contract: 503, ``error.code: upstream_paused``."""
    return httpx2.Response(
        503,
        json={
            "error": {
                "message": "The AI service is paused. It continues automatically.",
                "type": "api_error",
                "code": UPSTREAM_PAUSED,
            }
        },
        headers={"retry-after": retry_after, "x-should-retry": "false"},
    )


def _today_424() -> httpx2.Response:
    """What api.chuk.chat answers today when OpenRouter refuses our account."""
    return httpx2.Response(
        424,
        json={
            "error": {
                "message": "This model is unavailable right now because of an upstream "
                "problem. We are on it. Please pick another model or try again later.",
                "type": "api_error",
                "param": None,
                "code": "provider_unavailable",
            }
        },
    )


def _no_credit_402() -> httpx2.Response:
    return httpx2.Response(
        402,
        json={"error": {"message": "Insufficient credits.", "type": "insufficient_quota", "code": "insufficient_quota"}},
    )


# -- classification --------------------------------------------------------------


def test_the_new_contract_is_paused():
    assert is_upstream_paused(_Err(503, {"code": "upstream_paused", "message": "x"}))
    # The whole body or its inner error dict: both shapes are read.
    assert is_upstream_paused(_Err(503, {"error": {"code": "upstream_paused"}}))


def test_a_mid_stream_error_event_with_the_code_is_paused():
    # The SDK's ``APIError`` of an SSE error event has no status, only the body.
    assert is_upstream_paused(_Err(None, {"code": "upstream_paused"}))


@pytest.mark.parametrize(
    "exc",
    [
        _Err(402),
        _Err(424, {"code": "provider_unavailable"}),
        _Err(400, {"code": "insufficient_quota", "message": "x"}),
        _Err(None, {"class": "quota"}),
        _Err(None, {"message": "This model is unavailable right now because of an upstream problem."}),
        _Err(500, {"message": "Insufficient credits on the account"}),
        RuntimeError("upstream paused"),
    ],
)
def test_todays_answers_for_no_credit_are_paused(exc):
    assert is_upstream_paused(exc)


@pytest.mark.parametrize(
    "exc",
    [
        _Err(503),
        _Err(502, {"code": "upstream_unavailable", "message": "The upstream failed."}),
        _Err(504, {"code": "upstream_timeout"}),
        _Err(429, {"message": "quota exceeded, slow down"}),
        _Err(404, {"code": "model_not_found"}),
        _Err(400, {"code": "invalid_request", "message": "bad"}),
        _Err(401),
        TimeoutError(),
        ValueError("bug"),
    ],
)
def test_hiccups_and_wrong_requests_are_not_paused(exc):
    assert not is_upstream_paused(exc)


def test_the_cause_chain_is_read():
    try:
        try:
            raise _Err(402)
        except _Err as inner:
            raise RuntimeError("wrapped") from inner
    except RuntimeError as outer:
        assert is_upstream_paused(outer)


def test_a_paused_upstream_never_falls_back():
    chain = FallbackChain("m1", ["m2"], build=lambda model_id: object())
    assert not chain.wants_fallback(_Err(503, {"code": "upstream_paused"}), attempts=9)
    assert not chain.wants_fallback(_Err(424, {"code": "provider_unavailable"}), attempts=9)
    # A hiccup still falls back after its retries.
    assert chain.wants_fallback(_Err(503), attempts=2)


# -- the ladder -------------------------------------------------------------------


def test_the_ladder_honours_retry_after_then_one_two_five_minutes():
    policy = PausePolicy()
    assert [policy.delay(n, retry_after=60) for n in range(1, 7)] == [60, 60, 120, 300, 300, 300]
    # No Retry-After: the ladder from its first step.
    assert [policy.delay(n) for n in range(1, 6)] == [60, 60, 120, 300, 300]
    # A short Retry-After is the first wait; it never cuts a later step short.
    assert policy.delay(1, retry_after=5) == 5
    assert policy.delay(3, retry_after=5) == 120
    # A long one is the floor, at most an hour.
    assert policy.delay(2, retry_after=900) == 900
    assert policy.delay(1, retry_after=99999) == 3600


def test_the_window_comes_from_the_environment(monkeypatch):
    monkeypatch.setenv("AGENTS_UPSTREAM_PAUSE_WINDOW_S", "600")
    assert PausePolicy.from_env().window == 600
    monkeypatch.setenv("AGENTS_UPSTREAM_PAUSE_WINDOW_S", "0")
    assert not PausePolicy.from_env().enabled
    monkeypatch.delenv("AGENTS_UPSTREAM_PAUSE_WINDOW_S")
    assert PausePolicy.from_env().window == 24 * 3600


def test_the_tracker_parks_for_24_hours_then_gives_up_with_a_plain_sentence():
    now = [0.0]
    tracker = RetryTracker(RetryPolicy(window=180), clock=lambda: now[0], pause_policy=PausePolicy())
    paused = _Err(503, {"code": "upstream_paused"}, {"retry-after": "60"})
    waits = []
    while (delay := tracker.next_delay(paused)) is not None:
        assert tracker.paused
        waits.append(delay)
        now[0] += delay
    assert waits[:4] == [60, 60, 120, 300]
    assert set(waits[4:]) == {300}
    assert 24 * 3600 - 300 < sum(waits) <= 24 * 3600
    assert tracker.gave_up and not tracker.paused
    message = tracker.give_up_message()
    assert "AI service was paused" in message and "24 h" in message
    assert "402" not in message and "503" not in message
    # The attended 3 min window did not cut the pause short.
    assert tracker.attempts == 0


def test_a_hiccup_after_a_pause_uses_the_normal_retries():
    tracker = RetryTracker(FAST, pause_policy=FAST_PAUSE)
    assert tracker.next_delay(_Err(402)) is not None and tracker.paused
    assert tracker.next_delay(_Err(503)) is not None
    assert not tracker.paused and tracker.attempts == 1 and tracker.last_reason == "HTTP 503"


def test_parking_off_keeps_the_old_rule():
    tracker = RetryTracker(FAST, pause_policy=PausePolicy(window=0))
    assert tracker.next_delay(_Err(402)) is None and not tracker.gave_up
    # The new 503 then is a plain hiccup.
    assert tracker.next_delay(_Err(503, {"code": "upstream_paused"})) is not None
    assert not tracker.paused


# -- the loop ---------------------------------------------------------------------


def _store(tmp_path: Path) -> StateStore:
    return StateStore(str(tmp_path / "state.db"))


def _model(endpoint: FakeChatEndpoint):
    return chuk_chat_model(
        FakeSession(), ChukModelSpec(model_id="m"), base_url="https://api.test",
        transport=httpx2.MockTransport(endpoint.handler),
    )


def _mail_registry(sent: list[str]) -> ToolRegistry:
    reg = ToolRegistry()

    def send_mail(to: str = "") -> dict:
        sent.append(to)
        return {"ok": True, "sent_to": to}

    reg.register("send_mail", {"type": "object", "properties": {"to": {"type": "string"}}}, send_mail)
    return reg


@pytest.mark.parametrize("failure", [_paused_503, _today_424, _no_credit_402])
def test_a_paused_run_parks_and_the_same_run_answers_once(tmp_path, failure):
    """The tool ran, then the service paused three times. The run waits as a
    parked run (no error), goes on by itself, sends the mail once and ends
    with ONE answer."""
    sent: list[str] = []
    endpoint = FakeChatEndpoint(
        [
            tool_turn([("c1", "send_mail", {"to": "a@b.c"})]),
            failure(), failure(), failure(),
            text_turn(["sent it"]),
        ]
    )
    model, settings = _model(endpoint)
    retries: list[dict | None] = []
    upstream: list[tuple[str, dict]] = []
    loop = AgentLoop(
        model, _mail_registry(sent), _store(tmp_path), model_settings=settings,
        retry_policy=FAST, pause_policy=FAST_PAUSE, retry_observer=retries.append,
        upstream_observer=lambda state, info: upstream.append((state, info)),
    )
    result = loop.run("s", "mail a@b.c")
    assert result.reason == StopReason.FINISHED
    assert result.final_answer == "sent it"
    assert sent == ["a@b.c"]
    assert result.iterations == 2
    waits = [info for info in retries if info is not None]
    # Each SDK try is one request (``x-should-retry: false`` on the new 503;
    # the 4xx are never retried by the SDK).
    assert [w["attempt"] for w in waits] == [1, 2, 3]
    assert all(w["paused"] is True and w["reason"] == UPSTREAM_PAUSED for w in waits)
    assert all(w["retry_at"].endswith("Z") and "T" in w["retry_at"] for w in waits)
    assert waits[0]["gives_up_in"] > 29
    assert retries[-1] is None
    # One "paused" for the incident, one "resumed" when the answer came.
    assert [state for state, _ in upstream] == ["paused", "resumed"]
    assert upstream[1][1]["attempts"] == 3
    # The stored thread holds one answer, not one per attempt.
    store = _store(tmp_path)
    rows = [m.content for m in store.get_conversation(store.resolve_session("s"))]
    answers = [r for r in rows if r.get("role") == "assistant" and "sent it" in str(r.get("content"))]
    assert len(answers) == 1
    assert sum(1 for r in rows if r.get("role") == "user") == 1


def test_an_attended_run_parks_too(tmp_path):
    """A person waits for this run: the 3 min window of hiccups does not end
    a pause (the user must not have to do anything)."""
    endpoint = FakeChatEndpoint([_no_credit_402(), text_turn(["back"])])
    model, settings = _model(endpoint)
    loop = AgentLoop(
        model, ToolRegistry(), _store(tmp_path), model_settings=settings,
        retry_policy=RetryPolicy(quick_delays=(0.01,), slow_interval=0.01, window=0.05),
        pause_policy=FAST_PAUSE,
    )
    assert loop.run("s", "q").final_answer == "back"
    assert len(endpoint.requests) == 2


def test_the_pause_gives_up_with_a_clear_reason(tmp_path):
    endpoint = FakeChatEndpoint([_paused_503() for _ in range(400)])
    model, settings = _model(endpoint)
    policy = PausePolicy(ladder=(0.02,), interval=0.02, window=0.1, max_retry_after=0.02)
    loop = AgentLoop(
        model, ToolRegistry(), _store(tmp_path), model_settings=settings,
        retry_policy=FAST, pause_policy=policy,
    )
    with pytest.raises(ModelServiceError) as info:
        loop.run("s", "q")
    assert "AI service was paused" in info.value.user_message


def test_the_status_probe_ends_the_wait_early(tmp_path, monkeypatch):
    """The ladder says wait 10 min; the status says the service is back after
    the first probe, so the run goes on long before."""
    import chuk_agents_runtime.loop as loop_mod

    monkeypatch.setattr(loop_mod, "PROBE_INTERVAL_S", 0.05)
    endpoint = FakeChatEndpoint([_paused_503("600"), text_turn(["back"])])
    model, settings = _model(endpoint)
    probes: list[int] = []

    def probe() -> bool:
        probes.append(1)
        return len(probes) >= 2

    loop = AgentLoop(
        model, ToolRegistry(), _store(tmp_path), model_settings=settings,
        retry_policy=FAST, pause_policy=PausePolicy(), upstream_probe=probe,
    )
    done: dict = {}
    worker = threading.Thread(target=lambda: done.setdefault("r", loop.run("s", "q")), daemon=True)
    worker.start()
    worker.join(10)
    assert not worker.is_alive(), "the probe did not end the 10 min wait"
    assert done["r"].final_answer == "back"
    assert len(probes) == 2


def test_a_probe_that_fails_or_does_not_know_never_ends_the_wait(tmp_path, monkeypatch):
    import chuk_agents_runtime.loop as loop_mod

    monkeypatch.setattr(loop_mod, "PROBE_INTERVAL_S", 0.01)
    endpoint = FakeChatEndpoint([_paused_503(), text_turn(["back"])])
    model, settings = _model(endpoint)
    answers = iter([None, False, RuntimeError("down")] * 100)

    def probe():
        answer = next(answers)
        if isinstance(answer, Exception):
            raise answer
        return answer

    pause = PausePolicy(ladder=(0.2,), interval=0.2, window=30.0, max_retry_after=0.2)
    loop = AgentLoop(
        model, ToolRegistry(), _store(tmp_path), model_settings=settings,
        retry_policy=FAST, pause_policy=pause, upstream_probe=probe,
    )
    assert loop.run("s", "q").final_answer == "back"


def test_a_stop_while_parked_ends_the_run_at_once(tmp_path):
    endpoint = FakeChatEndpoint([_paused_503("3600"), text_turn(["never"])])
    model, settings = _model(endpoint)
    kill = KillSwitch()
    parked = threading.Event()
    loop = AgentLoop(
        model, ToolRegistry(), _store(tmp_path), model_settings=settings, kill_switch=kill,
        retry_policy=FAST, pause_policy=PausePolicy(),
        retry_observer=lambda info: info and info.get("paused") and parked.set(),
    )
    threading.Thread(target=lambda: parked.wait(10) and kill.interrupt(), daemon=True).start()
    result = loop.run("s", "q")
    assert result.reason == StopReason.INTERRUPTED
    assert len(endpoint.requests) == 1


# -- the status probe -------------------------------------------------------------


def test_read_status():
    assert read_status({"openrouter": {"ok": True, "since": 1}}) is True
    assert read_status({"openrouter": {"ok": False}, "fireworks": {"ok": True}}) is False
    assert read_status({"fireworks": {"ok": True}, "other": {"ok": True}}) is True
    assert read_status({"fireworks": {"ok": False}}) is False
    assert read_status({}) is None
    assert read_status([1]) is None


def test_the_probe_reads_the_route_and_stays_quiet_after_a_404():
    calls: list[str] = []
    answers = [(404, b""), (200, json.dumps({"openrouter": {"ok": True}}).encode())]
    now = [0.0]

    def fetch(url: str, timeout: float):
        calls.append(url)
        return answers.pop(0)

    probe = UpstreamStatusProbe("https://api.test/v1", fetch=fetch, clock=lambda: now[0])
    assert probe.url == "https://api.test/v1/upstream/status"
    assert probe() is None
    assert probe() is None  # quiet: no second request
    assert len(calls) == 1
    now[0] += 601
    assert probe() is True
    assert len(calls) == 2


def test_the_probe_never_raises():
    def fetch(url: str, timeout: float):
        raise OSError("no network")

    assert UpstreamStatusProbe("https://api.test", fetch=fetch)() is None
    assert UpstreamStatusProbe("https://api.test", fetch=lambda u, t: (200, b"not json"))() is None
    assert UpstreamStatusProbe("https://api.test", fetch=lambda u, t: (500, b""))() is None
