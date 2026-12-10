"""CHAT-249 (audit item 10): relay frames per streamed answer.

One real run through the executor (sealed frames, loopback relay, controller
that opens every frame). The model streams ``--reasoning`` thinking chunks and
``--chunks`` answer chunks at ``--rate`` chunks per second, like a backend
stream, then finishes. Reported: frames the executor sent for the run, the
text/reasoning events the app decrypts, whether the joined text is the same,
and the first-chunk latency (the model's first chunk -> its frame on the
wire).

  agents/executor/.venv/bin/python agents/executor/tests/bench_stream_frames.py --rate 100
  AGENTS_STREAM_COALESCE_MS=0 ... (every chunk its own frame, the old way)

Writes only under ``_scratch/chat249``.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from wiring import paired_channel  # noqa: E402

from chuk_agents_executor import ControllerSession, Executor, loopback_pair  # noqa: E402
from chuk_agents_executor.transport import LoopbackEndpoint  # noqa: E402
from chuk_agents_runtime.model import ModelResponse  # noqa: E402

REPO = HERE.parents[2]
SCRATCH = REPO / "_scratch" / "chat249"


class StreamingModel:
    """Streams through ``on_reasoning`` / ``on_delta`` like the backend
    client, at a fixed chunk rate."""

    def __init__(self, reasoning: int, chunks: int, rate: float) -> None:
        self.on_delta = None
        self.on_reasoning = None
        self.reasoning = [f"r{i} " for i in range(reasoning)]
        self.chunks = [f"w{i} " for i in range(chunks)]
        self.gap = 1.0 / rate
        self.first_chunk_at: float | None = None
        self.last_chunk_at: float | None = None

    def complete(self, messages):
        for sink, parts in ((self.on_reasoning, self.reasoning), (self.on_delta, self.chunks)):
            for part in parts:
                if self.first_chunk_at is None:
                    self.first_chunk_at = time.perf_counter()
                sink(part)
                self.last_chunk_at = time.perf_counter()
                time.sleep(self.gap)
        text = "".join(self.chunks)
        return ModelResponse(text=text, raw={"content": text, "reasoning": "".join(self.reasoning),
                                             "usage": {"prompt_tokens": 10, "completion_tokens": 10}})


class CountingEndpoint(LoopbackEndpoint):
    def __init__(self, inner: LoopbackEndpoint) -> None:
        super().__init__(inner._outbox, inner._inbox)
        self.sent: list[float] = []

    def send(self, data: bytes) -> None:
        self.sent.append(time.perf_counter())
        super().send(data)


def run(reasoning: int, chunks: int, rate: float) -> dict:
    run_dir = SCRATCH / f"stream-{uuid.uuid4().hex[:6]}"
    (run_dir / "ws").mkdir(parents=True)
    from chuk_agents_sandbox import LocalEnvironment

    model = StreamingModel(reasoning, chunks, rate)
    channel = paired_channel()
    c_ep, e_ep = loopback_pair()
    e_ep = CountingEndpoint(e_ep)
    ex = Executor(
        name="stream-bench",
        endpoint=e_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(run_dir / "ws")),
        db_path=str(run_dir / "state.db"),
        model_factory=lambda: model,
        heartbeat_seconds=0,
    )
    ctl = ControllerSession(endpoint=c_ep, sealer=channel.controller.sealer, opener=channel.controller.opener)
    ex.start()
    try:
        t0 = time.perf_counter()
        rid = ctl.send_task("stream please", session_key="s1")
        events = ctl.collect(rid, timeout=600.0)
    finally:
        ex.stop()
    deltas = [e for e in events if e.get("type") == "delta"]
    thinks = [e for e in events if e.get("type") == "reasoning"]
    first = min(t for t in e_ep.sent if t >= model.first_chunk_at)
    return {
        "rate_chunks_per_s": rate,
        "model_chunks": reasoning + chunks,
        "frames_total": len(e_ep.sent),
        "text_frames": len(deltas) + len(thinks),
        "delta_frames": len(deltas),
        "reasoning_frames": len(thinks),
        "chunks_per_text_frame": round((reasoning + chunks) / max(1, len(deltas) + len(thinks)), 1),
        "text_ok": "".join(e["text"] for e in deltas) == "".join(model.chunks),
        "reasoning_ok": "".join(e["text"] for e in thinks) == "".join(model.reasoning),
        "first_chunk_to_frame_ms": round((first - model.first_chunk_at) * 1000, 3),
        "stream_s": round(model.last_chunk_at - model.first_chunk_at, 2),
        "run_s": round(time.perf_counter() - t0, 2),
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rate", type=float, nargs="+", default=[50.0, 100.0, 200.0])
    ap.add_argument("--chunks", type=int, default=200)
    ap.add_argument("--reasoning", type=int, default=100)
    args = ap.parse_args()
    for rate in args.rate:
        print(json.dumps(run(args.reasoning, args.chunks, rate)))


if __name__ == "__main__":
    main()
