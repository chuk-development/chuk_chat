"""Steering: a message the user types while the agent works goes INTO the
running run, like a coding agent (docs/WIRE_CONTRACT.md, "Steering").

Before this (CHAT-80 side runs) every such message started a second run with
its own copy of the history: four reels sent one after another became four
parallel download + Shazam pipelines in one sandbox (2026-12-05, agent
"Song"). Now the message becomes a ``user`` row marked ``steered`` in the
thread, written after the run's current tool round; the run's next model
request reads it. The message's own task ends with that run (``done`` with
``steered_into``). A message that came too late for the run's last model
request runs next in the lane, as a normal run. Nothing is lost.
"""

from __future__ import annotations

import threading

from chuk_agents_runtime import ModelResponse, StateStore, tool_call_response
from chuk_agents_runtime.sources import STEERED_NOTE

from test_heartbeat import _rig

AGENT = "local:Song:16:825593472"


def _done(events):
    return [e for e in events if e.get("type") == "done"]


def _flat(messages) -> str:
    return " ".join(str(m.get("content")) for m in messages)


class _Script:
    """One shared model: scripted turns, the first one blocks until released."""

    def __init__(self, turns):
        self.turns = list(turns)
        self.calls: list[list[dict]] = []
        self.started = threading.Event()
        self.gate = threading.Event()

    def complete(self, messages):
        self.calls.append([dict(m) for m in messages])
        if len(self.calls) == 1:
            self.started.set()
            if not self.gate.wait(15.0):
                raise AssertionError("the gate never opened")
        item = self.turns.pop(0) if self.turns else "(exhausted)"
        if isinstance(item, ModelResponse):
            return item
        return ModelResponse(text=item, raw={"content": item})

    def cancel(self):
        self.gate.set()


def _rows(tmp_path, key=AGENT):
    store = StateStore(str(tmp_path / "state.db"))
    try:
        sid = store.route(key)
        return store, sid, store.get_conversation(sid)
    except Exception:
        store.close()
        raise


def test_a_message_while_the_agent_works_goes_into_the_running_run(tmp_path):
    model = _Script(
        [
            tool_call_response(("run_command", {"command": "true"})),
            "Reel 1: Song A. Reel 2: Song B.",
        ]
    )
    executor, controller = _rig(tmp_path, lambda: model)
    executor.start()
    try:
        first = controller.send_task("which song is in reel 1?", session_key=AGENT)
        assert model.started.wait(10.0)
        second = controller.send_task("and this reel 2?", session_key=AGENT)
        model.gate.set()
        one = controller.collect(first, timeout=15.0)
        two = controller.collect(second, timeout=15.0)
    finally:
        model.gate.set()
        executor.stop()

    host_done = _done(one)[-1]
    steered_done = _done(two)[-1]
    # ONE run answered both messages: two model calls, no second run.
    assert len(model.calls) == 2
    assert host_done["final_answer"] == "Reel 1: Song A. Reel 2: Song B."
    # The message's own stream ends with the run it went into.
    assert steered_done["steered_into"] == host_done["run_id"]
    assert steered_done["run_id"] != host_done["run_id"]
    assert steered_done["final_answer"] == host_done["final_answer"]
    assert steered_done["reason"] == "finished"
    # The second request held the new message, with the note for the model.
    flat = _flat(model.calls[1])
    assert "and this reel 2?" in flat and STEERED_NOTE in flat
    assert "and this reel 2?" not in _flat(model.calls[0])
    # The app learns the id of the steered row.
    saved = [e for e in two if e.get("type") == "user_saved"]
    assert len(saved) == 1

    store, sid, rows = _rows(tmp_path)
    try:
        roles = [(m.role, m.content.get("content")) for m in rows if m.role in ("user", "assistant", "tool")]
        steer_at = next(i for i, m in enumerate(rows) if m.content.get("steered"))
        # The steered row comes after the round's tool result, never inside it.
        tool_at = max(i for i, m in enumerate(rows) if m.role == "tool")
        assert tool_at < steer_at
        assert rows[steer_at].id == saved[0]["user_mid"]
        assert roles[-1] == ("assistant", "Reel 1: Song A. Reel 2: Song B.")
        # The replay shows the message as the user's, marked steered, and
        # draws no terminal of its own for it.
        users = [e for e in store.replay_events(sid) if e["type"] == "user"]
        assert [u["text"] for u in users] == ["which song is in reel 1?", "and this reel 2?"]
        assert users[1].get("steered") is True and "steered" not in users[0]
        terminals = store.run_terminals(AGENT)
        assert [t["run_id"] for t in terminals] == [host_done["run_id"]]
        row = store.get_run(steered_done["run_id"])
        assert row["reason"] == "steered"
    finally:
        store.close()


def test_a_message_too_late_for_the_last_request_runs_next(tmp_path):
    """The run is already in its last model request (its final answer) when
    the message arrives: no request reads it, so it runs right after, as a
    normal run of its own. Nothing is lost and nothing is doubled."""
    model = _Script(["answer one", "answer two"])
    executor, controller = _rig(tmp_path, lambda: model)
    executor.start()
    try:
        first = controller.send_task("first", session_key=AGENT)
        assert model.started.wait(10.0)
        second = controller.send_task("second", session_key=AGENT)
        model.gate.set()
        one = controller.collect(first, timeout=15.0)
        two = controller.collect(second, timeout=15.0)
    finally:
        model.gate.set()
        executor.stop()

    assert _done(one)[-1]["final_answer"] == "answer one"
    late = _done(two)[-1]
    assert late["final_answer"] == "answer two"
    assert "steered_into" not in late
    assert len(model.calls) == 2
    # A normal prompt, no steering note.
    assert STEERED_NOTE not in _flat(model.calls[1])
    store, _sid, rows = _rows(tmp_path)
    try:
        users = [m.content for m in rows if m.role == "user"]
        assert [u["content"] for u in users] == ["first", "second"]
        assert not any(u.get("steered") for u in users)
    finally:
        store.close()


def test_a_retry_waits_in_the_lane(tmp_path):
    """A Retry replaces the last answer: it is no new message and is never
    steered. It waits for the running run, as before."""
    model = _Script(
        [tool_call_response(("run_command", {"command": "true"})), "one", "retried"]
    )
    executor, controller = _rig(tmp_path, lambda: model)
    executor.start()
    try:
        first = controller.send_task("work", session_key=AGENT)
        assert model.started.wait(10.0)
        retry = controller.send_task("work, retried", session_key=AGENT, regenerate=True)
        model.gate.set()
        assert _done(controller.collect(first, timeout=15.0))[-1]["final_answer"] == "one"
        again = _done(controller.collect(retry, timeout=15.0))[-1]
    finally:
        model.gate.set()
        executor.stop()
    assert again["final_answer"] == "retried" and "steered_into" not in again
    assert len(model.calls) == 3


def test_a_stop_on_the_steered_message_stops_the_run(tmp_path):
    """The app's stop target is its newest send. Stopping it stops the run
    the message went into; the message stays in the thread for the next run."""
    model = _Script([tool_call_response(("run_command", {"command": "true"})), "never"])
    executor, controller = _rig(tmp_path, lambda: model)
    executor.start()
    try:
        first = controller.send_task("long work", session_key=AGENT)
        assert model.started.wait(10.0)
        second = controller.send_task("stop that", session_key=AGENT)
        stop_id = controller.send_stop(request_id=second)
        stopping = controller.collect(stop_id, timeout=10.0)[-1]["stopping"]
        assert second in stopping and first in stopping
        model.gate.set()
        one = _done(controller.collect(first, timeout=15.0))[-1]
        two = _done(controller.collect(second, timeout=15.0))[-1]
    finally:
        model.gate.set()
        executor.stop()
    assert one["reason"] == "interrupted"
    assert two["reason"] == "interrupted" and two["steered_into"] == one["run_id"]
    assert two.get("input_returned") is True
    assert len(model.calls) == 1


def test_only_user_messages_in_agent_threads_are_steered(tmp_path):
    from chuk_agents_runtime import KillSwitch

    from chuk_agents_executor.executor import _Run

    executor, _controller = _rig(tmp_path, lambda: _Script([]))
    host = _Run(request_id="h", session_key=AGENT, prompt="x", kill=KillSwitch(), run_id="h1")
    executor._lane_current[AGENT] = host
    executor._runs["h"] = host

    def task(**kw):
        return _Run(request_id="t", session_key=kw.pop("key", AGENT), prompt="y", kill=KillSwitch(), **kw)

    assert executor._steer_target(task()) is host
    assert executor._steer_target(task(regenerate=True)) is None
    assert executor._steer_target(task(origin="automation")) is None
    assert executor._steer_target(task(profile="mail_untrusted")) is None
    assert executor._steer_target(task(key="thread-plain")) is None
    host.origin = "automation"
    assert executor._steer_target(task()) is None
    host.origin = "app"
    host.steer_closed = True
    assert executor._steer_target(task()) is None


def test_two_agents_run_at_the_same_time(tmp_path):
    from chuk_agents_runtime import MockModelClient

    work = _Script(["long done"])
    executor, controller = _rig(
        tmp_path,
        lambda: work if not work.started.is_set() else MockModelClient(["other agent"]),
    )
    executor.start()
    try:
        first = controller.send_task("long job", session_key="local:A:1:x")
        assert work.started.wait(10.0)
        second = controller.send_task("quick", session_key="local:B:1:y")
        other = controller.collect(second, timeout=15.0)
        assert _done(other)[-1]["final_answer"] == "other agent"
        assert not work.gate.is_set()
        work.gate.set()
        assert _done(controller.collect(first, timeout=15.0))
    finally:
        work.gate.set()
        executor.stop()
