"""The app's ``memory_import`` / ``memory_export`` (CHAT-267): the executor
hands them to the host's agent hook and sends the host's ``memory_transfer``
answer as the terminal. Never a bare ``error``."""

from __future__ import annotations

import threading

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


def test_topic_memory_frames_answer_off_the_frame_loop(tmp_path):
    gate = threading.Event()

    def hook(payload):
        if payload["type"] == "memory_search":
            gate.wait(10)
        return {"type": f"{payload['type']}_result", "request_id": payload["request_id"], "ok": True}

    executor, controller = _boot(tmp_path, hook=hook)
    executor.start()
    try:
        slow = controller.send_payload({"type": "memory_search", "agent_id": "a", "request_id": "1", "query": "x"})
        for kind in ("memory_topics", "memory_topic", "memory_edit"):
            rid = controller.send_payload({"type": kind, "agent_id": "a", "request_id": kind})
            reply = controller.collect(rid, timeout=10.0)[-1]
            assert reply["type"] == f"{kind}_result" and reply["request_id"] == kind
        gate.set()
        assert controller.collect(slow, timeout=10.0)[-1]["type"] == "memory_search_result"
    finally:
        gate.set()
        executor.stop()


def test_topic_memory_without_a_host_is_a_named_refusal(tmp_path):
    executor, controller = _boot(tmp_path)
    executor.start()
    try:
        rid = controller.send_payload({"type": "memory_topics", "agent_id": "a", "request_id": "r"})
        reply = controller.collect(rid, timeout=10.0)[-1]
    finally:
        executor.stop()
    assert reply == {
        "type": "memory_topics_result", "agent_id": "a", "request_id": "r", "ok": False,
        "error": "topic memory not enabled",
    }
