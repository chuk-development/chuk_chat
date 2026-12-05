"""Steered rows (docs/WIRE_CONTRACT.md, "Steering"): a ``user`` row the
executor wrote into a RUNNING run. The model reads it with a note; it starts
no new turn (the context ladder keeps the run's tool rows, a Retry replaces
the whole run); the replay shows it as the user's message."""

from __future__ import annotations

from chuk_agents_runtime import StateStore
from chuk_agents_runtime.context import _current_turn_start
from chuk_agents_runtime.pai.convert import rows_to_messages
from chuk_agents_runtime.sources import STEERED_KEY, STEERED_NOTE, is_steered
from chuk_agents_runtime.state import STEERED_REASON


def _steer(text: str) -> dict:
    return {"role": "user", "content": text, STEERED_KEY: True}


def test_the_model_reads_the_note_the_thread_keeps_the_words():
    rows = [
        {"role": "user", "content": "reel 1?"},
        _steer("reel 2?"),
    ]
    request = rows_to_messages(rows)[0]
    texts = [part.content for part in request.parts]
    assert texts[0] == "reel 1?"
    assert texts[1] == f"{STEERED_NOTE}\nreel 2?"
    assert rows[1]["content"] == "reel 2?"


def test_a_steered_row_starts_no_turn():
    rows = [
        {"role": "user", "content": "task"},
        {"role": "assistant", "content": None, "tool_calls": []},
        _steer("more"),
    ]
    assert _current_turn_start(rows) == 0
    assert is_steered(rows[2]) and not is_steered(rows[0])


def test_a_retry_replaces_the_whole_run_with_its_steers(tmp_path):
    store = StateStore(str(tmp_path / "s.db"))
    try:
        sid = store.route("local:A:1:x")
        store.append_message(sid, "user", {"role": "user", "content": "old"})
        store.append_message(sid, "assistant", {"role": "assistant", "content": "old answer"})
        store.append_message(sid, "user", {"role": "user", "content": "task"})
        store.append_message(sid, "tool", {"role": "tool", "content": "x", "tool_call_id": "1"})
        store.append_message(sid, "user", _steer("more"))
        store.append_message(sid, "assistant", {"role": "assistant", "content": "answer"})
        assert store.drop_last_user_turn(sid) == 4
        left = [m.content["content"] for m in store.get_conversation(sid)]
        assert left == ["old", "old answer"]
    finally:
        store.close()


def test_a_steered_run_has_no_replayed_terminal(tmp_path):
    store = StateStore(str(tmp_path / "s.db"))
    try:
        key = "local:A:1:x"
        sid = store.route(key)
        store.begin_run("host", sid, key, "task")
        store.begin_run("steer", sid, key, "more")
        store.append_message(sid, "user", {"role": "user", "content": "task"})
        mid = store.append_message(sid, "user", _steer("more"))
        store.finish_run("steer", reason=STEERED_REASON, final_answer="a", iterations=0, tokens_spent=0)
        store.finish_run("host", reason="finished", final_answer="a", iterations=1, tokens_spent=0)
        assert [t["run_id"] for t in store.run_terminals(key)] == ["host"]
        # A row no model request read is removed again (it runs on its own).
        assert store.delete_message(sid, mid) is True
        assert len(store.get_conversation(sid)) == 1
    finally:
        store.close()
