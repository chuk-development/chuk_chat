"""CHAT-261: a frame of an unknown ``type`` gets a typed refusal.

The refusal carries ``code: unsupported_type`` and the refused
``request_type``, so the app can drop it without reading the message text
and never ends a thread's stream with it.
"""

from __future__ import annotations

import time

from chuk_agents_manager import decode_frames
from chuk_agents_runtime import MockModelClient
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import ControllerSession, Executor, loopback_pair
from chuk_agents_executor.protocol import (
    UNSUPPORTED_TYPE_CODE,
    b64_to_frame,
    decode_payload,
    unsupported_type_payload,
)
from wiring import paired_channel


def _drain(endpoint, opener, *, until: float = 5.0) -> list[dict]:
    out: list[dict] = []
    rx = b""
    deadline = time.monotonic() + until
    while time.monotonic() < deadline:
        data = endpoint.recv(timeout=0.3)
        if data is None:
            if out:
                break
            continue
        rx += data
        frames, rx = decode_frames(rx)
        for frame in frames:
            inner = (
                (frame.get("result") or {}).get("frame")
                if frame.get("type") == "response"
                else (frame.get("params") or {}).get("frame")
            )
            if inner:
                out.append(decode_payload(opener.open(b64_to_frame(inner))))
    return out


def test_the_payload_names_the_refused_type():
    payload = unsupported_type_payload("thread_reads_get")
    assert payload["type"] == "error"
    assert payload["code"] == UNSUPPORTED_TYPE_CODE == "unsupported_type"
    assert payload["request_type"] == "thread_reads_get"
    # No thread is named: it is not the error of any run.
    assert "session_key" not in payload
    assert "run_id" not in payload


def test_an_unknown_frame_type_is_refused_with_the_typed_payload(tmp_path):
    channel = paired_channel()
    controller_ep, executor_ep = loopback_pair()
    workspace = tmp_path / "ws"
    workspace.mkdir()
    executor = Executor(
        name="unsupported",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        db_path=str(tmp_path / "state.db"),
        workspace=str(workspace),
        model_factory=lambda: MockModelClient([]),
    )
    controller = ControllerSession(
        endpoint=controller_ep,
        sealer=channel.controller.sealer,
        opener=channel.controller.opener,
    )
    executor.start()
    try:
        controller.send_payload({"type": "made_up_future_frame"})
        frames = _drain(controller_ep, channel.controller.opener)
    finally:
        executor.stop()
    errors = [f for f in frames if f.get("type") == "error"]
    assert errors, frames
    assert errors[-1]["code"] == UNSUPPORTED_TYPE_CODE
    assert errors[-1]["request_type"] == "made_up_future_frame"
