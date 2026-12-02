"""Research #117: one read position per thread, shared by every device."""

from __future__ import annotations

import time

from chuk_agents_runtime import thread_reads
from chuk_agents_runtime.state import StateStore


def _store(tmp_path) -> StateStore:
    return StateStore(str(tmp_path / "s.db"))


def _finish(store: StateStore, key: str, run_id: str, *, failed: bool = False, seen: bool = False):
    store.begin_run(run_id, store.route(key), key, "p")
    if failed:
        store.fail_run(run_id, reason="model down")
    else:
        store.finish_run(run_id, reason="finished", final_answer="a", iterations=1, tokens_spent=0)
    if seen:
        store.mark_run_seen(run_id)
    time.sleep(0.01)  # distinct finished_at


def test_a_run_that_finished_while_every_device_was_away_is_unread(tmp_path):
    store = _store(tmp_path)
    _finish(store, "t", "r1")
    [entry] = thread_reads.all_thread_states(store)
    assert entry["session_key"] == "t"
    assert entry["latest_run_id"] == "r1"
    assert entry["unread"] is True
    assert entry["failed"] is False


def test_a_run_seen_live_is_read_without_a_record(tmp_path):
    """After an upgrade the threads the user already watched stay quiet."""
    store = _store(tmp_path)
    _finish(store, "t", "r1", seen=True)
    assert thread_reads.thread_state(store, "t")["unread"] is False


def test_the_read_position_only_moves_forward(tmp_path):
    store = _store(tmp_path)
    _finish(store, "t", "r1")
    _finish(store, "t", "r2", failed=True)
    entry = thread_reads.mark_read(store, "t", run_id="r2", source="auto")
    assert entry["unread"] is False and entry["read_run_id"] == "r2"
    assert entry["failed"] is True
    # An older run is no step back, and changes nothing.
    assert thread_reads.mark_read(store, "t", run_id="r1", source="auto") is None
    assert thread_reads.thread_state(store, "t")["read_run_id"] == "r2"
    # A newer run is unread again.
    _finish(store, "t", "r3")
    assert thread_reads.thread_state(store, "t")["unread"] is True


def test_auto_read_needs_a_rendered_run_of_this_thread(tmp_path):
    store = _store(tmp_path)
    _finish(store, "t", "r1")
    _finish(store, "u", "u1")
    assert thread_reads.mark_read(store, "t", run_id=None, source="auto") is None
    assert thread_reads.mark_read(store, "t", run_id="u1", source="auto") is None
    assert thread_reads.mark_read(store, "t", run_id="r1", source="bogus") is None
    assert thread_reads.thread_state(store, "t")["unread"] is True


def test_manual_unread_survives_auto_read_until_the_thread_is_opened(tmp_path):
    store = _store(tmp_path)
    _finish(store, "t", "r1")
    thread_reads.mark_read(store, "t", run_id="r1", source="open")
    entry = thread_reads.mark_unread(store, "t")
    assert entry["unread"] is True and entry["manual_unread"] is True
    # The open thread view renders the same turn again: still unread.
    thread_reads.mark_read(store, "t", run_id="r1", source="auto")
    assert thread_reads.thread_state(store, "t")["unread"] is True
    # The user opens it: read.
    entry = thread_reads.mark_read(store, "t", run_id=None, source="open")
    assert entry["unread"] is False and entry["manual_unread"] is False


def test_a_thread_without_runs_is_not_listed(tmp_path):
    store = _store(tmp_path)
    store.route("empty")
    assert thread_reads.all_thread_states(store) == []
    payload = thread_reads.read_state_payload([], full=True)
    assert payload == {"type": "thread_read_state", "full": True, "threads": []}
