"""``user_saved``: the live frame that names the stored prompt row of a task
(docs/WIRE_CONTRACT.md, "Checkpoints, rewind and fork", CHAT-200). The app
writes ``user_mid`` on the message it just sent, so "Fork from here" works
before the next replay."""

from __future__ import annotations

from chuk_agents_runtime import MockModelClient, StateStore
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import ControllerSession, Executor, loopback_pair

from wiring import paired_channel


def _run(tmp_path, db_path, prompts: list[str]) -> list[list[dict]]:
    channel = paired_channel()
    controller_ep, executor_ep = loopback_pair()
    workspace = tmp_path / "ws"
    workspace.mkdir(exist_ok=True)
    executor = Executor(
        name="saver",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        db_path=db_path,
        model_factory=lambda: MockModelClient(["ok"] * 4),
    )
    controller = ControllerSession(
        endpoint=controller_ep,
        sealer=channel.controller.sealer,
        opener=channel.controller.opener,
    )
    executor.start()
    try:
        out = []
        for prompt in prompts:
            rid = controller.send_task(prompt, session_key="thread-u")
            out.append(controller.collect(rid, timeout=15.0))
        return out
    finally:
        executor.stop()


def test_user_saved_names_the_stored_prompt_row(tmp_path):
    db_path = str(tmp_path / "state.db")
    first, second = _run(tmp_path, db_path, ["first question", "second question"])

    saved = [e for e in first if e["type"] == "user_saved"]
    assert len(saved) == 1
    frame = saved[0]
    assert frame["session_key"] == "thread-u"
    assert isinstance(frame["user_mid"], int)
    # Not the replay cursor: the frame carries no ``mid`` of its own.
    assert "mid" not in frame
    # It names the run like every other live event (CHAT-80).
    assert frame["run_id"] == first[-1]["run_id"]
    # It comes before the run's terminal.
    assert first.index(frame) < len(first) - 1

    store = StateStore(db_path)
    try:
        sid = store.route("thread-u")
        users = [
            e for e in store.replay_events(sid) if e["type"] == "user"
        ]
    finally:
        store.close()
    # The replay's user rows carry the same ids the live frames named.
    assert [u["mid"] for u in users] == [
        frame["user_mid"],
        [e for e in second if e["type"] == "user_saved"][0]["user_mid"],
    ]
    assert users[0]["text"] == "first question"


def test_side_run_sends_no_user_saved(tmp_path):
    """A side run keeps its prompt row in a private store session; its id
    names nothing in the thread, so no frame goes out for it."""
    from chuk_agents_runtime import KillSwitch

    from chuk_agents_executor.executor import Executor as _E, _Run

    run = _Run(
        request_id="r1",
        session_key="thread-u",
        prompt="x",
        kill=KillSwitch(),
        store_key="thread-u~side~abc",
    )
    assert _E._user_saved_sink(object.__new__(_E), "r1", run, "thread-u") is None
