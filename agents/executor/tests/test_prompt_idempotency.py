"""Research #106, #107, #116 and #117 on the executor.

#106: a resend of the same message (same ``task_id``) is one run, also after a
host restart. #107: a prompt taken but never answered stays in the thread.
#116: a run the host stopped while shutting down says so. #117: the shared
read position per thread.
"""

from __future__ import annotations

import threading

import pytest
from chuk_agents_runtime import MockModelClient, StateStore
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import ControllerSession, Executor, loopback_pair
from chuk_agents_executor.protocol import task_payload

from wiring import paired_channel


class _BlockingModel(MockModelClient):
    gate = threading.Event()

    def complete(self, messages):  # type: ignore[override]
        self.gate.wait(timeout=20.0)
        return super().complete(messages)


def _rig(tmp_path, db_path, factory):
    channel = paired_channel()
    controller_ep, executor_ep = loopback_pair()
    workspace = tmp_path / "ws"
    workspace.mkdir(exist_ok=True)
    executor = Executor(
        name="idem",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        db_path=db_path,
        model_factory=factory,
    )
    controller = ControllerSession(
        endpoint=controller_ep,
        sealer=channel.controller.sealer,
        opener=channel.controller.opener,
    )
    executor.start()
    return controller, executor


def _send(controller, prompt, key="thread-i", task_id=None, **extra):
    payload = task_payload(prompt, key)
    if task_id is not None:
        payload["task_id"] = task_id
    payload.update(extra)
    return controller.send_payload(payload)


def _runs(db_path, key="thread-i"):
    store = StateStore(db_path)
    try:
        return store._conn().execute(  # noqa: SLF001
            "SELECT run_id, task_id, origin, state FROM runs WHERE session_key=?", (key,)
        ).fetchall()
    finally:
        store.close()


def _user_rows(db_path, key="thread-i"):
    store = StateStore(db_path)
    try:
        sid = store.resolve_session(key)
        return [m.content for m in store.get_conversation(sid) if m.role == "user"]
    finally:
        store.close()


@pytest.fixture
def db_path(tmp_path):
    return str(tmp_path / "state.db")


# -- #106 -------------------------------------------------------------------


def test_a_resend_while_the_run_works_adopts_it(tmp_path, db_path):
    _BlockingModel.gate.clear()
    controller, executor = _rig(tmp_path, db_path, lambda: _BlockingModel(["done"]))
    try:
        first = _send(controller, "eins", task_id="t-1")
        for _ in range(200):
            if executor._live_task("thread-i", "t-1") is not None:
                break
            threading.Event().wait(0.05)
        # A resend after an edit the host never saw: same id, other text.
        second = _send(controller, "eins (again)", task_id="t-1")
        events = controller.collect(second, timeout=10.0)
        assert events[-1]["type"] == "done"
        assert events[-1]["reason"] == "duplicate"
        assert executor.task_known("thread-i", "t-1")["state"] == "running"
        _BlockingModel.gate.set()
        assert controller.collect(first, timeout=20.0)[-1]["reason"] == "finished"
    finally:
        _BlockingModel.gate.set()
        executor.stop()
    assert len(_runs(db_path)) == 1


def test_a_resend_after_a_host_restart_gets_the_stored_answer(tmp_path, db_path):
    controller, executor = _rig(tmp_path, db_path, lambda: MockModelClient(["the answer"]))
    try:
        first = controller.collect(_send(controller, "frage", task_id="t-2"), timeout=15.0)
    finally:
        executor.stop()
    run_id = first[-1]["run_id"]
    [row] = _runs(db_path)
    assert row["task_id"] == "t-2" and row["origin"] == "app"

    # A new executor on the same file: the host restarted, memory is gone.
    controller, executor = _rig(tmp_path, db_path, lambda: MockModelClient(["NEVER"]))
    try:
        assert executor.task_known("thread-i", "t-2") == {"run_id": run_id, "state": "finished"}
        events = controller.collect(_send(controller, "frage", task_id="t-2"), timeout=15.0)
    finally:
        executor.stop()
    done = events[-1]
    assert done["type"] == "done" and done["resent"] is True
    assert done["run_id"] == run_id
    assert done["final_answer"] == "the answer"
    assert len(_runs(db_path)) == 1
    assert len(_user_rows(db_path)) == 1


def test_task_ids_are_per_thread_and_optional(tmp_path, db_path):
    controller, executor = _rig(tmp_path, db_path, lambda: MockModelClient(["a"] * 4))
    try:
        controller.collect(_send(controller, "x", task_id="same"), timeout=15.0)
        other = controller.collect(_send(controller, "x", key="thread-o", task_id="same"), timeout=15.0)
        assert other[-1]["reason"] == "finished"
        # An old app sends no id: two runs, as before.
        controller.collect(_send(controller, "y"), timeout=15.0)
        controller.collect(_send(controller, "y"), timeout=15.0)
    finally:
        executor.stop()
    assert len(_runs(db_path)) == 3
    assert len(_runs(db_path, "thread-o")) == 1


def test_an_id_refused_before_it_ran_may_come_again(tmp_path, db_path):
    """The error path: an attachment the host does not have refuses the task
    before it is admitted. The id is not a duplicate; the resend runs."""
    controller, executor = _rig(tmp_path, db_path, lambda: MockModelClient(["ok"] * 2))
    try:
        refused = controller.collect(
            _send(controller, "mit bild", task_id="t-3", attachments=[{"blob_id": "nope"}]),
            timeout=15.0,
        )
        assert refused[-1]["type"] == "error"
        assert executor.task_known("thread-i", "t-3") == {"run_id": None, "state": "refused"}
        again = controller.collect(_send(controller, "mit bild", task_id="t-3"), timeout=15.0)
        assert again[-1]["reason"] == "finished"
        assert executor.task_known("thread-i", "t-3")["state"] == "finished"
    finally:
        executor.stop()


# -- #107 -------------------------------------------------------------------


def test_a_failure_before_the_first_step_keeps_the_prompt(tmp_path, db_path):
    def broken():
        raise RuntimeError("no model today")

    controller, executor = _rig(tmp_path, db_path, broken)
    try:
        events = controller.collect(_send(controller, "bitte merken", task_id="t-4"), timeout=15.0)
    finally:
        executor.stop()
    assert events[-1]["type"] == "error"
    assert events[-1]["input_returned"] is True
    [row] = _user_rows(db_path)
    assert row["content"] == "bitte merken"
    assert row["returned"] == "failed_before_start"


def test_stop_while_queued_returns_the_prompt(tmp_path, db_path):
    _BlockingModel.gate.clear()
    controller, executor = _rig(tmp_path, db_path, lambda: _BlockingModel(["done"] * 4))
    try:
        first = _send(controller, "lange arbeit")
        for _ in range(200):
            if executor._run_in_flight("thread-i", "lange arbeit") is not None:
                break
            threading.Event().wait(0.05)
        queued = _send(controller, "danach bitte")
        for _ in range(200):
            if executor._run_in_flight("thread-i", "danach bitte") is not None:
                break
            threading.Event().wait(0.05)
        stop = controller.send_stop(session_key="thread-i")
        controller.collect(stop, timeout=10.0)
        _BlockingModel.gate.set()
        controller.collect(first, timeout=20.0)
        events = controller.collect(queued, timeout=20.0)
    finally:
        _BlockingModel.gate.set()
        executor.stop()
    done = events[-1]
    assert done["type"] == "done" and done["reason"] == "interrupted"
    assert done["input_returned"] is True
    assert [r["content"] for r in _user_rows(db_path)][-1] == "danach bitte"


# -- #116 -------------------------------------------------------------------


class _OwnGateModel(MockModelClient):
    """Blocks in its call until cancelled; its own gate, so no other test's
    run can open it."""

    def __init__(self) -> None:
        super().__init__(["done"])
        self.entered = threading.Event()
        self.gate = threading.Event()

    def cancel(self) -> None:
        self.gate.set()

    def complete(self, messages):  # type: ignore[override]
        self.entered.set()
        self.gate.wait(timeout=20.0)
        return super().complete(messages)


def test_a_host_shutdown_is_not_the_users_stop(tmp_path, db_path):
    model = _OwnGateModel()
    controller, executor = _rig(tmp_path, db_path, lambda: model)
    rid = _send(controller, "läuft")
    # The model call is under way: a run still preparing would end as
    # "executor stopped before the task ran".
    assert model.entered.wait(15.0)
    try:
        executor.stop()
        events = controller.collect(rid, timeout=20.0)
    finally:
        model.gate.set()
    assert events[-1]["type"] == "done"
    assert events[-1]["reason"] == "host_shutdown"


def test_an_idle_run_state_names_how_the_last_run_ended(tmp_path, db_path):
    store = StateStore(db_path)
    store.begin_run("r1", store.route("thread-i"), "thread-i", "p", origin="app")
    store.sweep_orphan_runs()
    store.close()
    controller, executor = _rig(tmp_path, db_path, lambda: MockModelClient(["x"]))
    try:
        events = controller.collect(
            controller.send_payload({"type": "replay", "session_key": "thread-i"}), timeout=10.0
        )
    finally:
        executor.stop()
    [state] = [e for e in events if e["type"] == "run_state"]
    assert state["state"] == "idle"
    assert state["last_run"] == {
        "run_id": "r1",
        "state": "failed",
        "reason": "host_restarted",
        "finished_at": state["last_run"]["finished_at"],
    }
    # The prompt the crash cut off is back in the thread.
    assert [r["content"] for r in _user_rows(db_path)] == ["p"]


# -- #117 -------------------------------------------------------------------


def test_read_state_rides_the_run_and_the_read_frames(tmp_path, db_path):
    controller, executor = _rig(tmp_path, db_path, lambda: MockModelClient(["a"] * 2))
    try:
        events = controller.collect(_send(controller, "hallo"), timeout=15.0)
        [state] = [e for e in events if e["type"] == "thread_read_state"]
        [entry] = state["threads"]
        assert entry["unread"] is True and state["full"] is False
        run_id = events[-1]["run_id"]
        assert entry["latest_run_id"] == run_id

        read = controller.collect(
            controller.send_payload(
                {"type": "thread_read", "session_key": "thread-i", "run_id": run_id, "source": "auto"}
            ),
            timeout=10.0,
        )
        assert read[-1]["type"] == "thread_read_state"
        assert read[-1]["threads"][0]["unread"] is False

        unread = controller.collect(
            controller.send_payload({"type": "thread_unread", "session_key": "thread-i"}),
            timeout=10.0,
        )
        assert unread[-1]["threads"][0]["manual_unread"] is True

        full = controller.collect(controller.send_payload({"type": "thread_reads_get"}), timeout=10.0)
        assert full[-1]["full"] is True
        assert [t["session_key"] for t in full[-1]["threads"]] == ["thread-i"]
        assert full[-1]["threads"][0]["unread"] is True
    finally:
        executor.stop()
