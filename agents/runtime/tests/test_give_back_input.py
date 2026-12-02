"""Research #107: a prompt that was taken but never answered is given back.

The user's message must never vanish. A run that ends before its first model
step really started (a Stop while it prepared or compacted, a crash while it
waited in the queue) has not consumed the prompt. The prompt stays in the
thread, unanswered, and the next run of the thread reads it.
"""

from __future__ import annotations

from chuk_agents_runtime.context import ContextLadder
from chuk_agents_runtime.loop import AgentLoop, KillSwitch, StopReason
from chuk_agents_runtime.model import MockModelClient, ModelResponse
from chuk_agents_runtime.registry import ToolRegistry
from chuk_agents_runtime.state import (
    ORIGIN_APP,
    RETURNED_HOST_RESTARTED,
    StateStore,
)


def _store(tmp_path) -> StateStore:
    return StateStore(str(tmp_path / "s.db"))


def _user_texts(store: StateStore, key: str) -> list[str]:
    sid = store.resolve_session(key)
    assert sid is not None
    return [
        m.content.get("content")
        for m in store.get_conversation(sid)
        if m.role == "user"
    ]


class _StopWhileCompacting(ContextLadder):
    """A compaction that the user stops while it runs: the Stop lands inside
    ``prepare``, before the model request is sent."""

    def __init__(self, kill: KillSwitch) -> None:
        super().__init__()
        self._kill = kill
        self.calls = 0

    def prepare(self, messages, **kwargs):  # type: ignore[override]
        self.calls += 1
        if self.calls == 1:
            self._kill.interrupt()
        return super().prepare(messages, **kwargs)


def test_stop_during_compaction_gives_the_prompt_back(tmp_path):
    store = _store(tmp_path)
    kill = KillSwitch()
    ladder = _StopWhileCompacting(kill)
    model = MockModelClient([ModelResponse(text="never sent")])
    loop = AgentLoop(
        model, ToolRegistry(), store, kill_switch=kill, context_ladder=ladder
    )

    result = loop.run("t", "first question")

    assert result.reason is StopReason.INTERRUPTED
    assert result.step_started is False
    assert model.calls == [], "the request must not be sent after the Stop"
    # The prompt is still in the thread ...
    assert _user_texts(store, "t") == ["first question"]

    # ... and the next run of the thread reads it with the new message.
    kill.clear_interrupt()
    model2 = MockModelClient([ModelResponse(text="both answered")])
    loop2 = AgentLoop(model2, ToolRegistry(), store)
    result2 = loop2.run("t", "second question")
    assert result2.reason is StopReason.FINISHED
    assert result2.step_started is True
    sent = [m.get("content") for m in model2.calls[0] if m.get("role") == "user"]
    assert "first question" in sent and "second question" in sent


def test_stop_before_the_first_round_is_not_a_started_step(tmp_path):
    kill = KillSwitch()
    kill.interrupt()
    loop = AgentLoop(
        MockModelClient([ModelResponse(text="never")]), ToolRegistry(), _store(tmp_path),
        kill_switch=kill,
    )
    result = loop.run("t", "queued and stopped")
    assert result.step_started is False
    assert loop.last_step_started is False


def test_a_run_that_reached_the_model_started_its_step(tmp_path):
    loop = AgentLoop(MockModelClient(["ok"]), ToolRegistry(), _store(tmp_path))
    assert loop.run("t", "hi").step_started is True
    assert loop.last_step_started is True


def _orphan(store: StateStore, key: str, run_id: str, prompt: str, *, origin, user_mid=None):
    store.begin_run(run_id, store.route(key), key, prompt, origin=origin)
    if user_mid is not None:
        store.set_run_user_mid(run_id, user_mid)


def test_a_crash_before_the_step_gives_queued_prompts_back_in_order(tmp_path):
    store = _store(tmp_path)
    sid = store.route("t")
    # The run that was working: its prompt row exists.
    mid = store.append_message(sid, "user", {"role": "user", "content": "working on it"})
    _orphan(store, "t", "r1", "working on it", origin=ORIGIN_APP, user_mid=mid)
    # Two prompts that waited behind it and never reached the thread.
    _orphan(store, "t", "r2", "queued one", origin=ORIGIN_APP)
    _orphan(store, "t", "r3", "queued two", origin=ORIGIN_APP)

    assert store.sweep_orphan_runs() == 3

    assert _user_texts(store, "t") == ["working on it", "queued one", "queued two"]
    rows = [m.content for m in store.get_conversation(sid) if m.role == "user"]
    assert rows[1]["returned"] == RETURNED_HOST_RESTARTED
    assert "returned" not in rows[0]
    # Given back once: a second sweep writes nothing again.
    assert store.get_run("r2")["user_mid"] is not None
    store.sweep_orphan_runs()
    assert len(_user_texts(store, "t")) == 3


def test_a_crash_does_not_give_back_input_that_owns_its_retry(tmp_path):
    """A fired schedule or a goal round retries on its own; and a row written
    before the ``origin`` column existed is left alone."""
    store = _store(tmp_path)
    _orphan(store, "t", "a1", "scheduled", origin="automation")
    _orphan(store, "t", "a2", "old row", origin=None)
    store.sweep_orphan_runs()
    sid = store.resolve_session("t")
    assert [m for m in store.get_conversation(sid) if m.role == "user"] == []


def test_task_id_lookup_is_per_thread_and_bounded(tmp_path):
    from chuk_agents_runtime.state import TASK_ID_WINDOW

    store = _store(tmp_path)
    store.begin_run("r1", store.route("a"), "a", "hi", task_id="t-1", origin=ORIGIN_APP)
    assert store.run_for_task_id("a", "t-1")["run_id"] == "r1"
    assert store.run_for_task_id("b", "t-1") is None
    # A fork copies messages, never runs: the new thread has no ids.
    from chuk_agents_runtime.checkpoints import fork_session

    mid = store.append_message(store.route("a"), "user", {"role": "user", "content": "hi"})
    fork_session(store, "a", mid, "a-fork")
    assert store.run_for_task_id("a-fork", "t-1") is None
    # Only the newest runs of a thread are searched.
    for n in range(TASK_ID_WINDOW):
        store.begin_run(f"x{n}", store.route("a"), "a", f"p{n}")
    assert store.run_for_task_id("a", "t-1") is None
