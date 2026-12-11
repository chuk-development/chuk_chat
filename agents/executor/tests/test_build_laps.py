"""CHAT-257: the run's timing line says what the "build" was made of.

A first "hi" on a cloud computer spent 3.6 s in "build" and the line could
not say on which step. The executor's own bindings and each step of
``build_runtime`` now show in the line, as names and numbers only.
"""

from __future__ import annotations

import logging
import re

from chuk_agents_runtime import MockModelClient
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import ControllerSession, Executor, loopback_pair
from chuk_agents_executor.protocol import task_payload

from wiring import paired_channel

BUILD_STEPS = ("git", "tools", "memory", "skills", "mcp", "search", "loop")


def test_timing_line_breaks_the_build_down(tmp_path, caplog):
    workspace = tmp_path / "ws"
    workspace.mkdir()
    channel = paired_channel()
    controller_ep, executor_ep = loopback_pair()
    finished: list[dict] = []
    executor = Executor(
        name="ex",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        db_path=str(tmp_path / "state.db"),
        model_factory=lambda: MockModelClient(["hello"]),
        on_run_finished=finished.append,
    )
    controller = ControllerSession(
        endpoint=controller_ep,
        sealer=channel.controller.sealer,
        opener=channel.controller.opener,
    )
    executor.start()
    try:
        with caplog.at_level(logging.INFO, logger="chuk_agents_executor.executor"):
            request_id = controller.send_payload(task_payload("hi", "thread-1"))
            events = controller.collect(request_id, timeout=30.0)
        assert events[-1]["type"] == "done"
    finally:
        executor.stop()

    lines = [r.getMessage() for r in caplog.records if "timing: pre-run" in r.getMessage()]
    assert len(lines) == 1
    line = lines[0]
    match = re.search(r"build (\d+)\) \[build: ([^\]]+)\]", line)
    assert match, line
    parts = dict(p.rsplit(" ", 1) for p in match.group(2).split(", "))
    assert "bind" in parts
    for step in BUILD_STEPS:
        assert step in parts, (step, line)
    # The headline "build" is the bindings plus build_runtime; the steps
    # cannot add up to more than it (rounding aside).
    total = int(match.group(1))
    assert sum(int(v) for v in parts.values()) <= total + len(parts)
    assert "hi" not in line.split("timing:")[1]
    assert "| loop:" in line
