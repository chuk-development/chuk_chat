"""CHAT-249 (audit item 11): every subagent child has a token, a wall-clock
and a step cap by default (no caller ever set one, so children ran
uncapped), each configurable, and the parent is told which cap stopped it."""

from __future__ import annotations

from chuk_agents_runtime.environment import LocalEnvironment
from chuk_agents_runtime.loop import LoopResult, StopReason
from chuk_agents_runtime.model import MockModelClient, tool_call_response
from chuk_agents_runtime.runtime import SubagentConfig, build_runtime
from chuk_agents_runtime.state import StateStore
from chuk_agents_runtime.subagents import (
    CHILD_TIMEOUT_ENV,
    DEFAULT_CHILD_TIMEOUT_S,
    DEFAULT_MAX_CHILD_STEPS,
    DEFAULT_MAX_CHILD_TOKENS,
    MAX_CHILD_STEPS_ENV,
    MAX_CHILD_TOKENS_ENV,
    SubagentLimits,
    SubagentSupervisor,
)


def test_default_caps_are_set(monkeypatch):
    for name in (MAX_CHILD_TOKENS_ENV, CHILD_TIMEOUT_ENV, MAX_CHILD_STEPS_ENV):
        monkeypatch.delenv(name, raising=False)
    limits = SubagentLimits()
    assert limits.max_child_tokens == DEFAULT_MAX_CHILD_TOKENS == 300_000
    assert limits.child_timeout_s == DEFAULT_CHILD_TIMEOUT_S == 900.0
    assert limits.max_child_steps == DEFAULT_MAX_CHILD_STEPS == 40
    assert SubagentConfig(model_factory=lambda: None).limits.max_child_tokens == 300_000


def test_caps_come_from_the_environment(monkeypatch):
    monkeypatch.setenv(MAX_CHILD_TOKENS_ENV, "50000")
    monkeypatch.setenv(CHILD_TIMEOUT_ENV, "120")
    monkeypatch.setenv(MAX_CHILD_STEPS_ENV, "5")
    limits = SubagentLimits()
    assert (limits.max_child_tokens, limits.child_timeout_s, limits.max_child_steps) == (50000, 120.0, 5)


def test_zero_switches_a_cap_off_and_bad_values_keep_the_default(monkeypatch):
    monkeypatch.setenv(MAX_CHILD_TOKENS_ENV, "0")
    monkeypatch.setenv(CHILD_TIMEOUT_ENV, "nope")
    monkeypatch.setenv(MAX_CHILD_STEPS_ENV, "0")
    limits = SubagentLimits()
    assert limits.max_child_tokens is None
    assert limits.child_timeout_s == DEFAULT_CHILD_TIMEOUT_S
    assert limits.max_child_steps is None


def test_explicit_limits_still_win(monkeypatch):
    monkeypatch.setenv(MAX_CHILD_TOKENS_ENV, "50000")
    assert SubagentLimits(max_child_tokens=120).max_child_tokens == 120


def _supervisor(tmp_path, runner, limits):
    return SubagentSupervisor(
        parent_key="agent:test",
        store=StateStore(str(tmp_path / "parent.db")),
        runner=runner,
        root=str(tmp_path / "subagents"),
        limits=limits,
    )


def test_the_parent_is_told_the_token_cap_stopped_the_child(tmp_path):
    def runner(ctx):
        return LoopResult(
            reason=StopReason.TOKEN_BUDGET_EXHAUSTED,
            final_answer="half done",
            iterations=7,
            session_id=1,
            tokens_spent=300_123,
        )

    sup = _supervisor(tmp_path, runner, SubagentLimits(max_child_tokens=300_000, heartbeat_s=0.05))
    child = sup.delegate("big job")["subagents"][0]
    assert child["state"] == "failed"
    assert "token cap of 300000 tokens" in child["error"]
    assert MAX_CHILD_TOKENS_ENV in child["error"]
    assert child["result"] == "half done"


def test_the_parent_is_told_the_step_cap_stopped_the_child(tmp_path):
    def runner(ctx):
        return LoopResult(
            reason=StopReason.MAX_ITERATIONS, final_answer=None, iterations=40, session_id=1
        )

    sup = _supervisor(tmp_path, runner, SubagentLimits(heartbeat_s=0.05))
    child = sup.delegate("long job")["subagents"][0]
    assert "step cap" in child["error"] and MAX_CHILD_STEPS_ENV in child["error"]


def test_the_time_cap_note_names_its_switch(tmp_path):
    import time

    def runner(ctx):
        while not ctx.kill_switch.wait_interrupted(0.02):
            pass
        return LoopResult(reason=StopReason.INTERRUPTED, final_answer=None, iterations=1, session_id=1)

    sup = _supervisor(
        tmp_path, runner, SubagentLimits(stall_idle_s=None, child_timeout_s=0.2, heartbeat_s=0.05)
    )
    started = time.monotonic()
    child = sup.delegate("spin")["subagents"][0]
    assert child["state"] == "stalled"
    assert CHILD_TIMEOUT_ENV in child["stall_note"]
    assert time.monotonic() - started < 5.0


def test_a_child_stops_at_its_step_cap(tmp_path):
    """A child that never answers stops after ``max_child_steps`` rounds,
    not after the parent's ``max_iterations``."""

    class Looper:
        def __init__(self):
            self.calls = 0

        def complete(self, messages):
            self.calls += 1
            return tool_call_response(("echo", {}))

    children: list[Looper] = []

    def child_model():
        child = Looper()
        children.append(child)
        return child

    config = SubagentConfig(
        model_factory=child_model,
        env_factory=lambda task_id: LocalEnvironment(),
        task_id="root",
        root=str(tmp_path / "kids"),
        max_iterations=30,
        limits=SubagentLimits(max_child_steps=3, max_child_tokens=None),
    )
    parent = MockModelClient(
        [
            tool_call_response(("delegate_task", {"tasks": [{"prompt": "loop", "title": "kid"}]})),
            "parent is done",
        ]
    )
    loop = build_runtime(
        parent,
        db_path=str(tmp_path / "parent.db"),
        workspace=str(tmp_path / "ws"),
        version_workspace=False,
        enable_terminal=False,
        subagents=config,
    )
    result = loop.run("root", "delegate this")
    assert result.reason is StopReason.FINISHED
    assert len(children) == 1 and children[0].calls == 3
    [record] = config.supervisor.records()
    assert "step cap" in (record.error or "")
    config.supervisor.shutdown()
