"""The app's ``memory_import`` / ``memory_export`` (CHAT-267): the executor
hands them to the host's agent hook and sends the host's ``memory_transfer``
answer as the terminal. Never a bare ``error``."""

from __future__ import annotations

from chuk_agents_runtime import MockModelClient
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import ControllerSession, Executor, loopback_pair

from wiring import paired_channel


def _boot(tmp_path, *, hook=None):
    workspace = tmp_path / "ws"
    workspace.mkdir(exist_ok=True)
    channel = paired_channel()
    controller_ep, executor_ep = loopback_pair()
    executor = Executor(
        name="memory",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        db_path=str(tmp_path / "state.db"),
        model_factory=lambda: MockModelClient(["unused"]),
        on_agent_frame=hook,
    )
    controller = ControllerSession(
        endpoint=controller_ep,
        sealer=channel.controller.sealer,
        opener=channel.controller.opener,
    )
    return executor, controller


def test_both_frames_reach_the_host_and_its_answer_is_the_terminal(tmp_path):
    seen: list[dict] = []

    def hook(payload):
        seen.append(payload)
        return {
            "type": "memory_transfer",
            "transfer_id": payload["transfer_id"],
            "ok": True,
        }

    executor, controller = _boot(tmp_path, hook=hook)
    executor.start()
    try:
        replies = []
        for kind in ("memory_import", "memory_export"):
            rid = controller.send_payload(
                {"type": kind, "agent_id": "local:a", "transfer_id": kind}
            )
            replies.append(controller.collect(rid, timeout=10.0)[-1])
    finally:
        executor.stop()
    assert [p["type"] for p in seen] == ["memory_import", "memory_export"]
    assert [r["transfer_id"] for r in replies] == ["memory_import", "memory_export"]
    assert all(r["type"] == "memory_transfer" and r["ok"] for r in replies)


def test_without_a_host_hook_the_answer_is_a_transfer_error(tmp_path):
    executor, controller = _boot(tmp_path)
    executor.start()
    try:
        rid = controller.send_payload(
            {"type": "memory_export", "agent_id": "local:a", "transfer_id": "t1"}
        )
        reply = controller.collect(rid, timeout=10.0)[-1]
    finally:
        executor.stop()
    assert reply["type"] == "memory_transfer"
    assert reply["action"] == "export"
    assert reply["transfer_id"] == "t1"
    assert reply["ok"] is False and "not enabled" in reply["error"]
