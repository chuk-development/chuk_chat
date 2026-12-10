"""CHAT-249 (audit item 31): the executor waits on events, not on 100 ms
polls. A user wait wakes at once on the answer and on Stop; the serve and
task threads block until there is work and ``stop()`` wakes them."""

from __future__ import annotations

import threading
import time

from chuk_agents_executor import Executor, loopback_pair
from chuk_agents_executor.executor import USER_WAIT_SLICE_S, _WakeEvent
from chuk_agents_runtime import KillSwitch, MockModelClient
from wiring import paired_channel


def _executor(tmp_path):
    channel = paired_channel()
    _c_ep, e_ep = loopback_pair()
    return Executor(
        name="waits",
        endpoint=e_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=None,
        db_path=str(tmp_path / "state.db"),
        model_factory=lambda: MockModelClient(["ok"]),
        heartbeat_seconds=0,
    )


def test_wake_event_sets_its_links():
    event = _WakeEvent()
    other = threading.Event()
    event.link(other)
    event.set()
    assert other.is_set()
    late = threading.Event()
    event.link(late)  # linked after the set: set at once
    assert late.is_set()
    gone = threading.Event()
    event.unlink(other)
    event.clear()
    event.link(gone)
    event.unlink(gone)
    event.set()
    assert not gone.is_set()


def test_kill_switch_listener_can_be_removed():
    kill = KillSwitch()
    fired = []
    listener = lambda: fired.append(1)  # noqa: E731
    kill.on_interrupt(listener)
    kill.off_interrupt(listener)
    kill.off_interrupt(listener)  # unknown: ignored
    kill.interrupt()
    assert fired == []


def test_user_wait_returns_on_the_answer_at_once(tmp_path):
    ex = _executor(tmp_path)
    event, kill = _WakeEvent(), KillSwitch()
    threading.Timer(0.05, event.set).start()
    started = time.monotonic()
    assert ex._wait_user(event, kill, 30.0) is True
    assert time.monotonic() - started < 0.5


def test_user_wait_returns_on_stop_at_once(tmp_path):
    ex = _executor(tmp_path)
    event, kill = _WakeEvent(), KillSwitch()
    threading.Timer(0.05, kill.interrupt).start()
    started = time.monotonic()
    assert ex._wait_user(event, kill, 30.0) is False
    assert time.monotonic() - started < 0.5
    # The wait took its listener back off the switch.
    assert kill._listeners == []


def test_user_wait_without_estop_sleeps_the_whole_timeout(tmp_path):
    ex = _executor(tmp_path)
    event, kill = _WakeEvent(), KillSwitch()
    started = time.monotonic()
    assert ex._wait_user(event, kill, 0.3) is False
    took = time.monotonic() - started
    assert 0.28 <= took < 1.0


def test_user_wait_with_estop_looks_once_a_slice(tmp_path):
    ex = _executor(tmp_path)
    event, kill = _WakeEvent(), KillSwitch(estop_path=str(tmp_path / "ESTOP"))
    started = time.monotonic()
    assert ex._wait_user(event, kill, 30.0) is False
    took = time.monotonic() - started
    assert USER_WAIT_SLICE_S - 0.05 <= took < USER_WAIT_SLICE_S + 0.5


def test_estop_ends_a_question_wait(tmp_path):
    ex = _executor(tmp_path)
    estop = tmp_path / "ESTOP"
    kill = KillSwitch(estop_path=str(estop))
    out: dict = {}

    def ask():
        out["r"] = ex._ask_questions("rq", kill, "s1", "q1", [{"question": "x?"}], 600)

    thread = threading.Thread(target=ask)
    thread.start()
    time.sleep(0.2)
    estop.write_text("")
    thread.join(USER_WAIT_SLICE_S + 2.0)
    assert not thread.is_alive()
    assert out["r"] == {"stopped": True}


def test_a_question_answer_wakes_the_wait(tmp_path):
    ex = _executor(tmp_path)
    kill = KillSwitch()
    out: dict = {}

    def ask():
        out["r"] = ex._ask_questions("rq", kill, "s1", "q1", [{"question": "x?"}], 600)

    thread = threading.Thread(target=ask)
    thread.start()
    deadline = time.monotonic() + 5
    while "q1" not in ex._questions and time.monotonic() < deadline:
        time.sleep(0.01)
    pending = ex._questions["q1"]
    started = time.monotonic()
    with pending.lock:
        pending.answers = [{"answer": "y"}]
    pending.event.set()
    thread.join(5)
    assert out["r"] == {"answers": [{"answer": "y"}]}
    assert time.monotonic() - started < 0.5


def test_stop_wakes_the_blocked_threads_at_once(tmp_path):
    ex = _executor(tmp_path)
    ex.start()
    time.sleep(0.2)
    serve, worker = ex._thread, ex._worker
    started = time.monotonic()
    ex.stop(join_timeout=5.0)
    assert time.monotonic() - started < 1.0
    assert not serve.is_alive() and not worker.is_alive()
