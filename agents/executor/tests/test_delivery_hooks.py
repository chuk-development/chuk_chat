"""The executor's half of the delivery guarantees
(docs/research/AGENT_UX_2026-12-02.md, F1/F2): ``run_ack`` carries
``visible`` / ``device_id`` / a card id to the host, and an approval that
timed out is reported to the host so it can push "skipped"."""

from __future__ import annotations

from types import SimpleNamespace

from chuk_agents_runtime import MockModelClient, StateStore
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import Executor, loopback_pair

from wiring import paired_channel


def _executor(tmp_path, *, on_run_ack=None, on_approval_pending=None) -> Executor:
    workspace = tmp_path / "ws"
    workspace.mkdir(exist_ok=True)
    channel = paired_channel()
    _, executor_ep = loopback_pair()
    return Executor(
        name="acks",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        db_path=str(tmp_path / "state.db"),
        model_factory=lambda: MockModelClient(["unused"]),
        on_run_ack=on_run_ack,
        on_approval_pending=on_approval_pending,
    )


def test_run_ack_passes_visible_device_and_card_ids_to_the_host(tmp_path):
    acks: list[dict] = []
    executor = _executor(tmp_path, on_run_ack=acks.append)
    executor._handle_run_ack({"run_id": "r1", "visible": True, "device_id": "phone"})
    executor._handle_run_ack({"approval_id": "ap1", "visible": True})
    executor._handle_run_ack({"secret_request_id": "s1", "visible": False})
    executor._handle_run_ack({"visible": True})  # names nothing: dropped
    assert acks == [
        {"device_id": "phone", "visible": True, "run_id": "r1"},
        {"approval_id": "ap1", "visible": True},
        {"secret_request_id": "s1", "visible": False},
    ]


def test_a_timed_out_approval_tells_the_host_it_expired(tmp_path, monkeypatch):
    import chuk_agents_executor.executor as executor_module

    monkeypatch.setattr(executor_module, "APPROVAL_WAIT_SECONDS", 0.05)
    hooks: list[dict] = []
    executor = _executor(tmp_path, on_approval_pending=hooks.append)
    executor._event = lambda rid, payload: None  # type: ignore[method-assign]
    gate = executor._make_approval_gate(
        "req-1", SimpleNamespace(interrupted=lambda: False, estop_engaged=lambda: False), "thread-1"
    )
    request = SimpleNamespace(
        path="site", name="My site", file_count=2, total_bytes=1234, base_url="here.now", public=True
    )
    assert gate(request) is False
    assert [h.get("expired") for h in hooks] == [None, True]
    assert hooks[1]["approval_id"] == hooks[0]["approval_id"]
    assert hooks[1]["session_key"] == "thread-1"
    StateStore(str(tmp_path / "state.db")).close()
