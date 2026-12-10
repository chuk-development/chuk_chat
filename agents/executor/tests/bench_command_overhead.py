"""CHAT-238: per-command / per-step overhead of the Agents host.

Runs N trivial tool calls through the REAL executor path (encrypted frames,
Executor, runtime loop, tool registry, approval/safety checks, sandbox) with a
scripted model whose think time is zero. The time between the model's turn
k returning and turn k+1 starting is the overhead the host adds for one step
(the command itself, ``true``/``echo hi``, takes well under 1 ms).

The relay is the in-process loopback with a stated one-way latency per frame
(``--relay-ms``): a send blocks for that long, like a socket write that waits
for the relay (worst case). Run with 0 for pure host overhead.

  agents/executor/.venv/bin/python agents/executor/tests/bench_command_overhead.py \
      --sandbox local --n 40 --relay-ms 0
  ... --sandbox docker   (needs agents-base:latest; uses its own container)

Writes nothing outside ``_scratch/chat238`` (state db, workspace).
"""

from __future__ import annotations

import argparse
import json
import os
import queue
import threading
import statistics
import sys
import time
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from wiring import paired_channel  # noqa: E402

from chuk_agents_executor import ControllerSession, Executor, loopback_pair  # noqa: E402
from chuk_agents_executor.transport import LoopbackEndpoint  # noqa: E402
from chuk_agents_runtime import MockModelClient, tool_call_response  # noqa: E402
from chuk_agents_runtime.model import ModelResponse  # noqa: E402

REPO = HERE.parents[2]
SCRATCH = REPO / "_scratch" / "chat238"

CMDS = {
    "true": ("run_command", {"command": "true"}),
    "echo": ("run_command", {"command": "echo hi"}),
    "write": ("write_file", {"path": "bench.txt", "content": "hello\n"}),
    "read": ("read_file", {"path": "bench.txt"}),
}


class TimedModel(MockModelClient):
    """MockModelClient that stamps the entry and exit of every turn."""

    def __init__(self, responses):
        super().__init__(responses)
        self.enter: list[float] = []
        self.leave: list[float] = []

    def complete(self, messages):
        self.enter.append(time.perf_counter())
        try:
            return super().complete(messages)
        finally:
            self.leave.append(time.perf_counter())


class DelayedEndpoint(LoopbackEndpoint):
    """The executor's endpoint with a relay of ``delay_s`` one-way latency.

    Production wiring (``chuk_agents_host.serve``): the executor sends into a
    loopback queue and the host's result pump thread writes to the cloud
    relay socket. So a send never waits for the network; a frame reaches the
    app ``delay_s`` later. That is what this models: ``send`` returns at once
    and a pump thread delivers each frame at ``t_send + delay_s``, in order.
    ``arrivals`` records (sent, delivered) for every frame."""

    def __init__(self, inner: LoopbackEndpoint, delay_s: float) -> None:
        super().__init__(inner._outbox, inner._inbox)
        self._delay = delay_s
        self.sends = 0
        self.arrivals: list[tuple[float, float]] = []
        self._q: "queue.Queue[tuple[float, bytes] | None]" = queue.Queue()
        self._pump = threading.Thread(target=self._run, name="bench-relay", daemon=True)
        self._pump.start()

    def send(self, data: bytes) -> None:
        self.sends += 1
        self._q.put((time.perf_counter(), data))

    def _run(self) -> None:
        while True:
            item = self._q.get()
            if item is None:
                return
            sent, data = item
            wait = sent + self._delay - time.perf_counter()
            if wait > 0:
                time.sleep(wait)
            LoopbackEndpoint.send(self, data)
            self.arrivals.append((sent, time.perf_counter()))

    def close(self) -> None:
        self._q.put(None)


def make_env(kind: str, workdir: Path):
    if kind == "local":
        from chuk_agents_sandbox import LocalEnvironment

        return LocalEnvironment(workdir=str(workdir))
    if kind == "bwrap":
        from chuk_agents_sandbox import LocalEnvironment

        return LocalEnvironment(workdir=str(workdir), isolation="bwrap")
    if kind == "docker":
        from chuk_agents_sandbox import DockerEnvironment

        return DockerEnvironment(
            image=os.environ.get("BENCH_IMAGE", "agents-base:latest"),
            agent_id="chat238-bench",
            task_id="bench-" + uuid.uuid4().hex[:6],
            workdir=str(workdir),
            owner="chat238-bench",
        )
    if kind == "null":
        # The host's own floor: every sandbox call returns at once. What is
        # left per step is the Python side (loop, store, frames, tools).
        from chuk_agents_sandbox import BaseEnvironment, ProcessResult

        class NullEnvironment(BaseEnvironment):
            def __init__(self) -> None:
                super().__init__(snapshot_path="/nonexistent", initial_cwd=str(workdir))

            def init_session(self) -> None:
                self._session_initialized = True

            def _run_bash(self, cmd, **_kw):
                if "sha256sum" in cmd:
                    return ProcessResult("2026-01-01|6\nabc\n", "", 0)
                return ProcessResult("", "", 0)

            def cleanup(self) -> None:
                return None

        return NullEnvironment()
    raise SystemExit(f"unknown sandbox {kind}")


def run_once(kind: str, n: int, mix: list[str], relay_ms: float, warm: int = 2) -> dict:
    run_dir = SCRATCH / f"run-{kind}-{uuid.uuid4().hex[:6]}"
    ws = run_dir / "ws"
    ws.mkdir(parents=True)
    (ws / "bench.txt").write_text("hello\n")
    steps = [CMDS[mix[i % len(mix)]] for i in range(n + warm)]
    # A real backend reports usage on every turn; without it Pydantic AI
    # estimates the tokens of the whole history per turn, a cost production
    # never pays. So the scripted turns carry usage too.
    usage = {"usage": {"prompt_tokens": 4000, "completion_tokens": 40}}
    turns = []
    for s in steps:
        turn = tool_call_response(s)
        turn.raw = dict(usage)
        turns.append(turn)
    final = ModelResponse(text="done", raw={"content": "done", **usage})
    model = TimedModel(turns + [final])
    channel = paired_channel()
    c_ep, e_ep = loopback_pair()
    e_ep = DelayedEndpoint(e_ep, relay_ms / 1000.0)
    env = make_env(kind, ws)
    ex = Executor(
        name="bench",
        endpoint=e_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=env,
        db_path=str(run_dir / "state.db"),
        model_factory=lambda: model,
    )
    ctl = ControllerSession(
        endpoint=c_ep, sealer=channel.controller.sealer, opener=channel.controller.opener
    )
    ex.start()
    try:
        t0 = time.perf_counter()
        rid = ctl.send_task("bench", session_key="bench-1")
        events = ctl.collect(rid, timeout=600.0)
        t_end = time.perf_counter()
        total = t_end - t0
    finally:
        ex.stop()
        e_ep.close()
        try:
            if kind == "docker":
                env.remove()
            else:
                env.cleanup()
        except Exception:
            pass
    tools = [e for e in events if e.get("type") == "tool"]
    assert events[-1].get("type") == "done", events[-1]
    # Step k overhead: model turn k returned -> turn k+1 starts.
    gaps = [model.enter[i + 1] - model.leave[i] for i in range(len(model.leave) - 1)]
    gaps = gaps[warm:]
    return {
        "sandbox": kind,
        "n": n,
        "mix": mix,
        "relay_ms": relay_ms,
        "tool_events": len(tools),
        "frames_sent": e_ep.sends,
        "first_turn_s": model.enter[0] - t0,
        # Last model turn returned -> the done frame reached the controller.
        "answer_delivery_ms": (t_end - model.leave[-1]) * 1000,
        "total_s": total,
        "step_ms_median": statistics.median(gaps) * 1000,
        "step_ms_p90": sorted(gaps)[int(len(gaps) * 0.9) - 1] * 1000,
        "step_ms_min": min(gaps) * 1000,
        "step_ms_mean": statistics.mean(gaps) * 1000,
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sandbox", default="local", choices=["local", "bwrap", "docker", "null"])
    ap.add_argument("--n", type=int, default=40)
    ap.add_argument("--mix", default="true,echo,write,read")
    ap.add_argument("--relay-ms", type=float, default=0.0)
    ap.add_argument("--repeat", type=int, default=1)
    ap.add_argument("--label", default="")
    args = ap.parse_args()
    results = []
    for _ in range(args.repeat):
        r = run_once(args.sandbox, args.n, args.mix.split(","), args.relay_ms)
        r["label"] = args.label
        results.append(r)
        print(json.dumps(r))
    SCRATCH.mkdir(parents=True, exist_ok=True)
    with open(SCRATCH / "bench_results.jsonl", "a", encoding="utf-8") as fh:
        for r in results:
            fh.write(json.dumps({"ts": time.time(), **r}) + "\n")


if __name__ == "__main__":
    main()
