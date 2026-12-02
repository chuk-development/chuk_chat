"""The app's ``chat_tool`` (docs/WIRE_CONTRACT.md, "Chat tools"): the
executor hands it to the host's agent hook off the frame loop and sends the
host's ``chat_tool_result`` as the terminal. Never a bare ``error``."""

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
        name="chat-tools",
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


def _frame():
    return {"type": "chat_tool", "call_id": "c1", "chat_id": "chat",
            "tool": "run", "args": {"command": "true"}}


def test_the_host_answer_is_the_terminal(tmp_path):
    seen: list[dict] = []

    def hook(payload):
        seen.append(payload)
        return {"type": "chat_tool_result", "call_id": payload["call_id"], "ok": True,
                "exit_code": 0, "stdout": "", "stderr": ""}

    executor, controller = _boot(tmp_path, hook=hook)
    executor.start()
    try:
        rid = controller.send_payload(_frame())
        reply = controller.collect(rid, timeout=10.0)[-1]
    finally:
        executor.stop()
    assert [p["type"] for p in seen] == ["chat_tool"]
    assert reply["type"] == "chat_tool_result" and reply["ok"] is True
    assert reply["call_id"] == "c1"


def test_without_a_hook_the_call_ends_with_an_error(tmp_path):
    executor, controller = _boot(tmp_path)
    executor.start()
    try:
        rid = controller.send_payload(_frame())
        reply = controller.collect(rid, timeout=10.0)[-1]
    finally:
        executor.stop()
    assert reply == {"type": "chat_tool_result", "call_id": "c1", "ok": False,
                     "error": "chat tools are not enabled on this computer"}


def test_a_failing_or_foreign_hook_answer_is_an_error_result(tmp_path):
    def hook(payload):
        raise RuntimeError("boom")

    executor, controller = _boot(tmp_path, hook=hook)
    executor.start()
    try:
        rid = controller.send_payload(_frame())
        reply = controller.collect(rid, timeout=10.0)[-1]
    finally:
        executor.stop()
    assert reply["type"] == "chat_tool_result" and reply["ok"] is False
    assert "RuntimeError" in reply["error"]
