"""CHAT-249 (audit item 31): idle wake-ups of the executor.

Counts the context switches of THIS process (every thread, from
``/proc/self/task/*/status``) while

* ``idle``  - a started Executor waits for work (no run, no frame);
* ``wait``  - a run waits on the user (an ``ask_user`` question with a
  600 s timeout and an ESTOP sentinel path, like production);

and reports wake-ups per minute, plus how fast a Stop ends the user wait
(interrupt -> the wait returns) and how fast ``Executor.stop()`` returns.

  agents/executor/.venv/bin/python agents/executor/tests/bench_idle_wakeups.py --seconds 20

Writes only under ``_scratch/chat249`` (state db, workspace).
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import threading
import time
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from wiring import paired_channel  # noqa: E402

from chuk_agents_executor import ControllerSession, Executor, loopback_pair  # noqa: E402
from chuk_agents_runtime import KillSwitch, MockModelClient  # noqa: E402

REPO = HERE.parents[2]
SCRATCH = REPO / "_scratch" / "chat249"


def switches() -> int:
    total = 0
    for task in Path("/proc/self/task").iterdir():
        try:
            text = (task / "status").read_text()
        except OSError:
            continue
        for line in text.splitlines():
            if line.startswith(("voluntary_ctxt_switches", "nonvoluntary_ctxt_switches")):
                total += int(line.split()[1])
    return total


def measure(seconds: float) -> float:
    """Wake-ups per minute of every thread but the measuring one's sleep."""
    before = switches()
    time.sleep(seconds)
    after = switches()
    # The sleeping main thread itself switches about once.
    return round((after - before - 1) * 60.0 / seconds, 1)


def make_executor(run_dir: Path):
    from chuk_agents_sandbox import LocalEnvironment

    ws = run_dir / "ws"
    ws.mkdir(parents=True)
    channel = paired_channel()
    c_ep, e_ep = loopback_pair()
    ex = Executor(
        name="idle-bench",
        endpoint=e_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(ws)),
        db_path=str(run_dir / "state.db"),
        model_factory=lambda: MockModelClient(["ok"]),
        heartbeat_seconds=0,
    )
    ControllerSession(
        endpoint=c_ep, sealer=channel.controller.sealer, opener=channel.controller.opener
    )
    return ex


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=float, default=20.0)
    ap.add_argument("--label", default="")
    args = ap.parse_args()
    run_dir = SCRATCH / f"idle-{uuid.uuid4().hex[:6]}"
    run_dir.mkdir(parents=True)

    baseline = measure(min(5.0, args.seconds))  # the bare interpreter
    ex = make_executor(run_dir)
    ex.start()
    time.sleep(0.5)
    idle = measure(args.seconds)

    kill = KillSwitch(estop_path=str(run_dir / "ESTOP"))
    result: dict = {}

    def ask() -> None:
        result["out"] = ex._ask_questions(
            "bench-request", kill, "bench-1", "q1", [{"question": "x?"}], 600
        )
        result["t"] = time.monotonic()

    thread = threading.Thread(target=ask, daemon=True)
    thread.start()
    time.sleep(0.5)
    wait = measure(args.seconds)
    t0 = time.monotonic()
    kill.interrupt()
    thread.join(5)
    stop_ms = round((result.get("t", time.monotonic()) - t0) * 1000, 1)

    t1 = time.monotonic()
    ex.stop()
    executor_stop_ms = round((time.monotonic() - t1) * 1000, 1)
    print(
        json.dumps(
            {
                "label": args.label,
                "seconds": args.seconds,
                "baseline_wakeups_per_min": baseline,
                "idle_executor_wakeups_per_min": idle,
                "user_wait_wakeups_per_min": wait,
                "stop_reaches_user_wait_ms": stop_ms,
                "wait_result": result.get("out"),
                "executor_stop_ms": executor_stop_ms,
            }
        )
    )


if __name__ == "__main__":
    main()
