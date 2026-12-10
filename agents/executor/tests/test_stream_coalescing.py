"""CHAT-249 (audit item 10): live text chunks of a run are joined into few
relay frames, without delaying the first chunk and without changing the
order of the frames on the wire."""

from __future__ import annotations

import time

import pytest

from chuk_agents_executor import ControllerSession, Executor, loopback_pair
from chuk_agents_executor.transport import LoopbackEndpoint
from chuk_agents_runtime import MockModelClient
from wiring import paired_channel


class CountingEndpoint(LoopbackEndpoint):
    def __init__(self, inner: LoopbackEndpoint) -> None:
        super().__init__(inner._outbox, inner._inbox)
        self.sent: list[float] = []

    def send(self, data: bytes) -> None:
        self.sent.append(time.monotonic())
        super().send(data)


@pytest.fixture
def rig(tmp_path, monkeypatch):
    def make(coalesce_ms: str | None = None):
        if coalesce_ms is None:
            monkeypatch.delenv("AGENTS_STREAM_COALESCE_MS", raising=False)
        else:
            monkeypatch.setenv("AGENTS_STREAM_COALESCE_MS", coalesce_ms)
        channel = paired_channel()
        c_ep, e_ep = loopback_pair()
        e_ep = CountingEndpoint(e_ep)
        ex = Executor(
            name="coalesce",
            endpoint=e_ep,
            opener=channel.executor.opener,
            sealer=channel.executor.sealer,
            environment=None,
            db_path=str(tmp_path / "state.db"),
            model_factory=lambda: MockModelClient(["ok"]),
            heartbeat_seconds=0,
        )
        ctl = ControllerSession(
            endpoint=c_ep, sealer=channel.controller.sealer, opener=channel.controller.opener
        )
        made.append(ex)
        return ex, ctl, e_ep

    made: list[Executor] = []
    yield make
    for ex in made:
        ex._stop_stream_flusher()


def _finish(ex, ctl, rid="r1"):
    """End the stream with the run's terminal (which flushes the buffer) and
    return the events the app opened, in order. Everything was sent before
    ``_terminal`` returned, so the queue is read until it is empty."""
    ex._terminal(rid, {"type": "done", "reason": "finished"})
    from chuk_agents_manager import decode_frames

    while True:
        data = ctl._endpoint.recv(timeout=0.05)
        if data is None:
            break
        ctl._rx += data
        frames, ctl._rx = decode_frames(ctl._rx)
        for frame in frames:
            ctl._consume(frame)
    return ctl._inbox.pop(rid, [])


def test_a_burst_of_chunks_becomes_few_frames_with_the_same_text(rig):
    ex, ctl, ep = rig()
    chunks = [f"w{i} " for i in range(200)]
    for chunk in chunks:
        ex._stream_text("r1", "delta", chunk)
    events = _finish(ex, ctl)
    deltas = [e for e in events if e["type"] == "delta"]
    assert "".join(e["text"] for e in deltas) == "".join(chunks)
    # The first chunk alone, the rest joined (flushed by the terminal).
    assert len(deltas) <= 3
    assert deltas[0]["text"] == "w0 "


def test_the_first_chunk_is_sent_at_once(rig):
    ex, ctl, ep = rig()
    before = len(ep.sent)
    started = time.monotonic()
    ex._stream_text("r1", "delta", "Hello")
    assert len(ep.sent) == before + 1
    assert ep.sent[-1] - started < 0.05
    _finish(ex, ctl)


def test_a_buffered_tail_is_sent_by_the_clock_without_another_event(rig):
    ex, ctl, ep = rig()
    ex._stream_text("r1", "delta", "a")
    ex._stream_text("r1", "delta", "b")
    sent = len(ep.sent)
    deadline = time.monotonic() + 2.0
    while len(ep.sent) == sent and time.monotonic() < deadline:
        time.sleep(0.005)
    assert len(ep.sent) == sent + 1
    events = _finish(ex, ctl)
    assert [e["text"] for e in events if e["type"] == "delta"] == ["a", "b"]


def test_other_frames_flush_the_buffer_first_and_keep_the_order(rig):
    ex, ctl, ep = rig()
    ex._stream_text("r1", "reasoning", "think ")
    ex._stream_text("r1", "reasoning", "hard")
    ex._stream_text("r1", "delta", "ans")
    ex._stream_text("r1", "delta", "wer")
    ex._event("r1", {"type": "tool", "name": "x", "ok": True})
    ex._stream_text("r1", "delta", " more")
    events = _finish(ex, ctl)
    seen = [(e["type"], e.get("text")) for e in events if e["type"] in ("delta", "reasoning", "tool")]
    assert seen == [
        ("reasoning", "think "),
        ("reasoning", "hard"),
        ("delta", "answer"),
        ("tool", None),
        ("delta", " more"),
    ]


def test_many_chunks_over_time_are_capped_at_one_frame_per_window(rig):
    ex, ctl, ep = rig("50")
    start_frames = len(ep.sent)
    chunks = 0
    end = time.monotonic() + 0.5
    while time.monotonic() < end:
        ex._stream_text("r1", "delta", "x")
        chunks += 1
        time.sleep(0.002)
    events = _finish(ex, ctl)
    frames = len(ep.sent) - start_frames - 1  # minus the terminal
    assert "".join(e["text"] for e in events if e["type"] == "delta") == "x" * chunks
    # 0.5 s at one frame per 50 ms: about 10 frames for ~150+ chunks.
    assert frames <= 15 < chunks


def test_zero_switches_coalescing_off(rig):
    ex, ctl, ep = rig("0")
    for chunk in ("a", "b", "c"):
        ex._stream_text("r1", "delta", chunk)
    events = _finish(ex, ctl)
    assert [e["text"] for e in events if e["type"] == "delta"] == ["a", "b", "c"]


def test_listeners_see_the_joined_text(rig):
    ex, ctl, ep = rig()
    seen: list[dict] = []
    ex.add_event_listener(seen.append)
    for chunk in ("a", "b", "c"):
        ex._stream_text("r1", "delta", chunk)
    _finish(ex, ctl)
    texts = "".join(p["text"] for p in seen if p.get("type") == "delta")
    assert texts == "abc"
