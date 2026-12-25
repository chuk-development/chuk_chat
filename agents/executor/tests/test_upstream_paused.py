"""A run parks on a paused AI service and goes on as the same run (incident
2026-12-25: the OpenRouter account had no credit).

The executor side: the beat says ``paused`` (``heartbeat.retry``), the run
gives its parallel slot back while it waits, the wall-clock guard leaves the
parked time out, the run row notes ``parked_at`` for a restart, the host
hears ``paused`` / ``resumed`` once each, and the run ends with ONE ``done``
of the same run id.
"""

from __future__ import annotations

import threading
import time

from chuk_agents_runtime import ModelResponse, StateStore
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import ControllerSession, Executor, loopback_pair

from wiring import paired_channel


class _NoCredit(Exception):
    """What the route raises when the AI service is paused (402, with the
    API's ``Retry-After``)."""

    def __init__(self, retry_after: float) -> None:
        super().__init__("Insufficient credits")
        self.status_code = 402
        self.body = {"error": {"code": "insufficient_quota", "message": "Insufficient credits."}}
        self.headers = {"retry-after": str(retry_after)}


class _PausedThenBack:
    """Fails ``pauses`` times as a paused service, then answers."""

    def __init__(self, *, retry_after: float, answer: str = "done", on_retry=None) -> None:
        self.calls = 0
        self._retry_after = retry_after
        self._answer = answer
        self._on_retry = on_retry
        self.parked_at_seen: list[float | None] = []

    def complete(self, messages: list[dict]) -> ModelResponse:
        self.calls += 1
        if self.calls == 1:
            raise _NoCredit(self._retry_after)
        if self._on_retry is not None:
            self._on_retry()
        return ModelResponse(text=self._answer)


def _rig(tmp_path, model_factory, **kwargs):
    (tmp_path / "ws").mkdir(exist_ok=True)
    channel = paired_channel()
    controller_ep, executor_ep = loopback_pair()
    executor = Executor(
        name="parked",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(tmp_path / "ws")),
        db_path=str(tmp_path / "state.db"),
        model_factory=model_factory,
        **kwargs,
    )
    controller = ControllerSession(
        endpoint=controller_ep,
        sealer=channel.controller.sealer,
        opener=channel.controller.opener,
    )
    return executor, controller


def _parked_at(tmp_path, run_id: str):
    store = StateStore(str(tmp_path / "state.db"))
    try:
        row = store.get_run(run_id)
    finally:
        store.close()
    return None if row is None else row.get("parked_at")


def test_a_parked_run_says_paused_and_ends_once_as_the_same_run(tmp_path):
    hooks: list[dict] = []
    run_ids: list[str] = []
    parked_during: list = []

    def on_retry() -> None:
        # The second call: the run row still says it was parked.
        parked_during.append(_parked_at(tmp_path, run_ids[0]) if run_ids else "no run id")

    model = _PausedThenBack(retry_after=0.6, on_retry=on_retry)
    executor, controller = _rig(
        tmp_path, lambda: model, heartbeat_seconds=0.1, on_upstream_status=hooks.append
    )
    executor.start()
    try:
        request_id = controller.send_task("hi", session_key="thread-1")
        events: list[dict] = []
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            batch = controller.collect(request_id, timeout=0.2)
            for event in batch:
                if event.get("run_id") and not run_ids:
                    run_ids.append(event["run_id"])
            events.extend(batch)
            if any(e["type"] in ("done", "error") for e in events):
                break
    finally:
        executor.stop()

    terminals = [e for e in events if e["type"] in ("done", "error")]
    assert [t["type"] for t in terminals] == ["done"], terminals
    done = terminals[0]
    assert done["final_answer"] == "done" and done["reason"] == "finished"
    # Every frame of the stream names the one run.
    assert {e["run_id"] for e in events if e.get("run_id")} == {done["run_id"]}
    # The beat said "paused" while it waited, with the planned time.
    paused = [e for e in events if e["type"] == "heartbeat" and (e.get("retry") or {}).get("paused")]
    assert paused, [e for e in events if e["type"] == "heartbeat"]
    retry = paused[0]["retry"]
    assert paused[0]["phase"] == "retrying"
    assert retry["reason"] == "upstream_paused" and retry["attempt"] == 1
    assert retry["retry_at"].endswith("Z") and retry["gives_up_in"] > 3600
    # No raw status anywhere the app reads.
    assert "402" not in str(retry)
    # The host heard it once each way.
    assert [h["state"] for h in hooks] == ["paused", "resumed"]
    assert hooks[0]["run_id"] == done["run_id"] and hooks[0]["session_key"] == "thread-1"
    assert hooks[0]["origin"] == "app"
    # parked_at was set while it waited and is cleared after the answer.
    assert parked_during and isinstance(parked_during[0], float)
    assert _parked_at(tmp_path, done["run_id"]) is None


def test_a_parked_run_gives_its_slot_to_another_agent(tmp_path, monkeypatch):
    """One parallel slot. Agent A parks for 2 s; agent B's run is not
    queued behind it and ends first."""
    monkeypatch.setenv("AGENTS_MAX_PARALLEL_RUNS", "1")
    order: list[str] = []
    lock = threading.Lock()

    class _Quick:
        def complete(self, messages):
            return ModelResponse(text="b done")

    a_model = _PausedThenBack(retry_after=2.0, answer="a done")
    parked = threading.Event()

    def factory():
        return a_model if a_model.calls == 0 else _Quick()

    executor, controller = _rig(
        tmp_path,
        factory,
        heartbeat_seconds=0.1,
        on_upstream_status=lambda info: info["state"] == "paused" and parked.set(),
        on_run_finished=lambda summary: (lock.acquire(), order.append(summary.get("session_key")), lock.release()),
    )
    executor.start()
    try:
        a_request = controller.send_task("a", session_key="agent-a")
        assert parked.wait(10), "agent A never parked"
        b_request = controller.send_task("b", session_key="agent-b")
        b_done = [e for e in controller.collect(b_request, timeout=10) if e["type"] == "done"]
        a_events = controller.collect(a_request, timeout=15)
    finally:
        executor.stop()
    assert b_done and b_done[0]["final_answer"] == "b done"
    a_done = [e for e in a_events if e["type"] == "done"]
    assert a_done and a_done[0]["final_answer"] == "a done"
    assert order[:2] == ["agent-b", "agent-a"]
    # The slot came back: nothing leaked, nothing over-released.
    assert executor._parallel.acquire(timeout=1)
    executor._parallel.release()


def test_parked_time_does_not_count_against_the_wall_clock(tmp_path):
    """Guard 0.5 s, parked 1.5 s: the run is not stopped as a timeout."""
    model = _PausedThenBack(retry_after=1.5)
    executor, controller = _rig(tmp_path, lambda: model, run_max_seconds=0.5)
    executor.start()
    try:
        request_id = controller.send_task("hi", session_key="thread-1")
        events = controller.collect(request_id, timeout=15)
    finally:
        executor.stop()
    done = events[-1]
    assert done["type"] == "done", events
    assert done["reason"] == "finished" and done["final_answer"] == "done"


def test_a_stop_while_parked_ends_the_run_and_frees_the_slot(tmp_path, monkeypatch):
    monkeypatch.setenv("AGENTS_MAX_PARALLEL_RUNS", "1")
    model = _PausedThenBack(retry_after=3600)
    parked = threading.Event()
    executor, controller = _rig(
        tmp_path, lambda: model,
        on_upstream_status=lambda info: info["state"] == "paused" and parked.set(),
    )
    executor.start()
    try:
        request_id = controller.send_task("hi", session_key="thread-1")
        assert parked.wait(10)
        assert executor.stop_session("thread-1") == 1
        events = controller.collect(request_id, timeout=15)
        assert events[-1]["type"] == "done" and events[-1]["reason"] == "interrupted"
        # The slot is free again for the next run.
        assert any(executor._parallel.acquire(timeout=0.1) for _ in range(50))
        executor._parallel.release()
    finally:
        executor.stop()
    assert model.calls == 1
