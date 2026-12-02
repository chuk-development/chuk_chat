"""CHAT-201: per-tool time limits (research item 24), parallel read-only
tool calls (item 25) and the context-overflow retry (item 18)."""

from __future__ import annotations

import threading
import time
from pathlib import Path

import pytest

from chuk_agents_runtime.context import AuxSummarizer, ContextLadder, LadderConfig
from chuk_agents_runtime.loop import AgentLoop, StopReason
from chuk_agents_runtime.mcp_client import MCPToolInfo, concurrency_safe
from chuk_agents_runtime.model import MockModelClient, ModelResponse, tool_call_response
from chuk_agents_runtime.model_retry import is_context_overflow
from chuk_agents_runtime.registry import (
    DEFAULT_TOOL_TIMEOUT_S,
    ToolRegistry,
    call_cancelled,
)
from chuk_agents_runtime.state import StateStore

OBJ = {"type": "object", "properties": {"n": {"type": "integer"}}}


def _store(tmp_path: Path) -> StateStore:
    return StateStore(str(tmp_path / "state.db"))


def _tool_rows(store: StateStore, session_id: int) -> list[dict]:
    return [m.content for m in store.get_conversation(session_id) if m.content.get("role") == "tool"]


# -- item 24: per-tool time limit ---------------------------------------------


def test_timeouts_by_tool():
    reg = ToolRegistry()
    noop = lambda **_: {"ok": True}  # noqa: E731
    reg.register("read_file", OBJ, noop)
    reg.register("run_command", OBJ, noop)
    reg.register("ask_user", OBJ, noop)
    reg.register("mcp__srv__x", OBJ, noop)
    reg.register("custom", OBJ, noop, timeout_s=5)
    reg.register("never", OBJ, noop, timeout_s=None)
    assert reg.timeout_for("read_file") == DEFAULT_TOOL_TIMEOUT_S
    # The shell moves a long command to a background job itself: no second limit.
    assert reg.timeout_for("run_command") is None
    assert reg.timeout_for("ask_user") is None  # waits for a person
    assert reg.timeout_for("mcp__srv__x") is None  # the MCP client bounds it
    assert reg.timeout_for("custom") == 5
    assert reg.timeout_for("never") is None
    assert reg.timeout_for("unknown") is None


def test_a_hung_tool_becomes_an_error_result_and_the_run_goes_on(tmp_path):
    reg = ToolRegistry()
    released = threading.Event()
    saw_cancel: list[bool] = []

    def hang(**_) -> dict:
        # Cooperative cancel: the tool polls the flag and stops early.
        for _ in range(500):
            if call_cancelled():
                saw_cancel.append(True)
                break
            time.sleep(0.01)
        released.set()
        return {"ok": True, "late": True}

    reg.register("slow_lookup", OBJ, hang, timeout_s=0.3)
    store = _store(tmp_path)
    model = MockModelClient([tool_call_response(("slow_lookup", {"n": 1})), "done"])
    started = time.monotonic()
    result = AgentLoop(model, reg, store).run("s", "go")
    assert time.monotonic() - started < 4.0
    assert result.reason == StopReason.FINISHED
    assert result.final_answer == "done"
    (row,) = _tool_rows(store, store.route("s"))
    assert row["content"]["timed_out"] is True
    assert "timed out after 0.3 s" in row["content"]["error"]
    assert released.wait(5.0)
    assert saw_cancel == [True]
    # The late result never replaces the stored error.
    (row,) = _tool_rows(store, store.route("s"))
    assert row["content"].get("late") is None


def test_a_fast_tool_is_not_touched_by_the_limit(tmp_path):
    reg = ToolRegistry()
    reg.register("quick", OBJ, lambda n=0: {"ok": True, "n": n}, timeout_s=5)
    store = _store(tmp_path)
    model = MockModelClient([tool_call_response(("quick", {"n": 3})), "done"])
    AgentLoop(model, reg, store).run("s", "go")
    (row,) = _tool_rows(store, store.route("s"))
    assert row["content"] == {"ok": True, "n": 3}


# -- item 25: parallel read-only calls ------------------------------------------


def test_concurrency_safe_flags():
    reg = ToolRegistry()
    noop = lambda **_: {"ok": True}  # noqa: E731
    for name in ("read_file", "web_search", "write_file", "run_command", "ask_user"):
        reg.register(name, OBJ, noop)
    reg.register("mcp__s__lookup", OBJ, noop, concurrency_safe=True)
    assert reg.is_concurrency_safe("read_file")
    assert reg.is_concurrency_safe("web_search")
    assert reg.is_concurrency_safe("mcp__s__lookup")
    assert not reg.is_concurrency_safe("write_file")
    assert not reg.is_concurrency_safe("run_command")
    assert not reg.is_concurrency_safe("ask_user")
    assert not reg.is_concurrency_safe("unknown")


def test_mcp_read_only_hint_makes_a_tool_concurrency_safe():
    def info(name: str, annotations: dict) -> MCPToolInfo:
        return MCPToolInfo(name=name, description="", schema={}, annotations=annotations)

    assert concurrency_safe(info("search", {"readOnlyHint": True}))
    assert not concurrency_safe(info("search", {}))
    assert not concurrency_safe(info("delete", {"readOnlyHint": True, "destructiveHint": True}))
    # Browser tools share one page: never side by side.
    assert not concurrency_safe(info("browser_snapshot", {"readOnlyHint": True}))


class _Overlap:
    """Records how many calls run at once."""

    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.now = 0
        self.peak = 0
        self.order: list[str] = []

    def tool(self, label: str, seconds: float = 0.25):
        def run(n: int = 0) -> dict:
            with self.lock:
                self.now += 1
                self.peak = max(self.peak, self.now)
                self.order.append(f"start {label}{n}")
            time.sleep(seconds)
            with self.lock:
                self.now -= 1
                self.order.append(f"end {label}{n}")
            return {"ok": True, "tool": label, "n": n}

        return run


def test_read_only_calls_of_one_turn_run_together_and_results_keep_call_order(tmp_path):
    overlap = _Overlap()
    reg = ToolRegistry()
    reg.register("read_file", OBJ, overlap.tool("r"))
    store = _store(tmp_path)
    turn = tool_call_response(*[("read_file", {"n": i}) for i in range(3)])
    started = time.monotonic()
    AgentLoop(MockModelClient([turn, "done"]), reg, store).run("s", "go")
    elapsed = time.monotonic() - started
    assert overlap.peak == 3
    assert elapsed < 0.7, "three 0.25 s reads ran one after another"
    rows = _tool_rows(store, store.route("s"))
    assert [r["tool_call_id"] for r in rows] == ["call_0", "call_1", "call_2"]
    assert [r["content"]["n"] for r in rows] == [0, 1, 2]


def test_parallel_calls_are_bounded(tmp_path, monkeypatch):
    import chuk_agents_runtime.pai.tools as tools_module

    monkeypatch.setattr(tools_module, "MAX_PARALLEL_TOOLS", 2)
    overlap = _Overlap()
    reg = ToolRegistry()
    reg.register("read_file", OBJ, overlap.tool("r", 0.15))
    store = _store(tmp_path)
    turn = tool_call_response(*[("read_file", {"n": i}) for i in range(5)])
    AgentLoop(MockModelClient([turn, "done"]), reg, store).run("s", "go")
    assert overlap.peak == 2
    assert len(_tool_rows(store, store.route("s"))) == 5


def test_a_writing_call_is_a_barrier(tmp_path):
    overlap = _Overlap()
    reg = ToolRegistry()
    reg.register("read_file", OBJ, overlap.tool("r", 0.15))
    reg.register("write_file", OBJ, overlap.tool("w", 0.15))
    store = _store(tmp_path)
    turn = tool_call_response(
        ("read_file", {"n": 0}),
        ("read_file", {"n": 1}),
        ("write_file", {"n": 2}),
        ("read_file", {"n": 3}),
    )
    AgentLoop(MockModelClient([turn, "done"]), reg, store).run("s", "go")
    order = overlap.order
    # The write starts after both reads before it ended, and the read after
    # it starts only when the write ended.
    assert order.index("start w2") > max(order.index("end r0"), order.index("end r1"))
    assert order.index("start r3") > order.index("end w2")
    rows = _tool_rows(store, store.route("s"))
    assert [r["tool_call_id"] for r in rows] == ["call_0", "call_1", "call_2", "call_3"]


def test_only_unsafe_tools_run_one_after_another(tmp_path):
    overlap = _Overlap()
    reg = ToolRegistry()
    reg.register("edit_file", OBJ, overlap.tool("e", 0.1))
    store = _store(tmp_path)
    turn = tool_call_response(*[("edit_file", {"n": i}) for i in range(3)])
    AgentLoop(MockModelClient([turn, "done"]), reg, store).run("s", "go")
    assert overlap.peak == 1
    assert overlap.order == [
        "start e0", "end e0", "start e1", "end e1", "start e2", "end e2",
    ]


# -- item 18: context overflow ------------------------------------------------------


class _StatusError(Exception):
    def __init__(self, status: int, body: dict | None) -> None:
        super().__init__(f"HTTP {status}")
        self.status_code = status
        self.body = body


@pytest.mark.parametrize(
    "exc",
    [
        _StatusError(400, {"error": {"code": "context_length_exceeded", "message": "x"}}),
        _StatusError(400, {"code": "context_length_exceeded", "message": "x"}),
        # api.chuk.chat: the upstream class on its own error.
        _StatusError(400, {"error": {"code": "upstream_rejected", "class": "context_window_exceeded"}}),
        _StatusError(413, None),
        # No code at all (Anthropic-style): the wording of a 400.
        _StatusError(400, {"error": {"type": "invalid_request_error", "message": "prompt is too long: 210000 tokens"}}),
        _StatusError(400, {"error": {"message": "This model's maximum context length is 128000 tokens"}}),
    ],
)
def test_context_overflow_is_classified(exc):
    assert is_context_overflow(exc)
    wrapped = RuntimeError("model call failed")
    wrapped.__cause__ = exc
    assert is_context_overflow(wrapped)


@pytest.mark.parametrize(
    "exc",
    [
        _StatusError(400, {"error": {"code": "invalid_value", "message": "bad maximum context length param"}}),
        _StatusError(400, {"error": {"message": "bad tool schema"}}),
        _StatusError(429, {"error": {"message": "maximum context length"}}),
        _StatusError(500, None),
        TimeoutError("read timed out"),
    ],
)
def test_other_errors_are_not_context_overflow(exc):
    # A real code that names something else wins over the wording.
    assert not is_context_overflow(exc)


class _OverflowingModel(MockModelClient):
    """Refuses the first ``refusals`` requests as over the context window."""

    def __init__(self, responses, refusals: int) -> None:
        super().__init__(responses)
        self.refusals = refusals
        self.sizes: list[int] = []

    def complete(self, messages):
        self.sizes.append(len(messages))
        if self.refusals > 0:
            self.refusals -= 1
            raise _StatusError(400, {"error": {"code": "context_length_exceeded", "message": "too long"}})
        return super().complete(messages)


class _Aux:
    def __init__(self) -> None:
        self.calls = 0

    def complete(self, messages):
        self.calls += 1
        return ModelResponse(text="GOAL: answer\nCOMPLETED: read earlier files")


def _seeded(store: StateStore, turns: int) -> None:
    sid = store.route("s")
    store.append_message(sid, "system", {"role": "system", "content": "sys"})
    store.append_message(sid, "user", {"role": "user", "content": "first"})
    for i in range(turns):
        store.append_message(sid, "assistant", {"role": "assistant", "content": f"note {i} " + "x" * 400})
        store.append_message(sid, "user", {"role": "user", "content": f"more {i}"})


def _big_window_ladder(aux) -> ContextLadder:
    # A window the estimate thinks is far from full: only the provider says no.
    config = LadderConfig(
        context_length=1_000_000,
        reserved_output=1_000,
        head_messages=2,
        tail_token_budget=400,
    )
    return ContextLadder(config=config, summarizer=AuxSummarizer(aux))


def test_a_context_overflow_compacts_and_retries_the_round_once(tmp_path):
    store = _store(tmp_path)
    _seeded(store, 20)
    aux = _Aux()
    model = _OverflowingModel(["the answer"], refusals=1)
    result = AgentLoop(model, ToolRegistry(), store, context_ladder=_big_window_ladder(aux)).run(
        "s", "go on"
    )
    assert result.reason == StopReason.FINISHED
    assert result.final_answer == "the answer"
    assert aux.calls == 1, "the retry compacted the middle"
    assert model.sizes[1] < model.sizes[0], "the retried request is shorter"


def test_a_second_overflow_in_the_same_round_ends_the_run(tmp_path):
    store = _store(tmp_path)
    _seeded(store, 20)
    model = _OverflowingModel(["never"], refusals=5)
    with pytest.raises(Exception) as caught:
        AgentLoop(model, ToolRegistry(), store, context_ladder=_big_window_ladder(_Aux())).run(
            "s", "go on"
        )
    assert is_context_overflow(caught.value)
    assert len(model.sizes) == 2, "one compaction retry, not a loop"


def test_without_a_ladder_an_overflow_is_not_retried(tmp_path):
    model = _OverflowingModel(["never"], refusals=5)
    with pytest.raises(Exception):
        AgentLoop(model, ToolRegistry(), _store(tmp_path)).run("s", "go")
    assert len(model.sizes) == 1


def test_force_compact_trims_without_an_aux_model():
    ladder = ContextLadder(
        config=LadderConfig(context_length=1_000_000, reserved_output=1_000, head_messages=2, tail_token_budget=400)
    )
    messages = [{"role": "system", "content": "sys"}, {"role": "user", "content": "first"}]
    for i in range(20):
        messages += [
            {"role": "assistant", "content": f"note {i} " + "x" * 400},
            {"role": "user", "content": f"more {i}"},
        ]
    assert ladder.compress(messages) == messages  # far under every threshold
    ladder.force_compact()
    out = ladder.compress(messages)
    assert len(out) < len(messages)
    assert ladder.last_stats.summary_fallback == "forced_trim"
    # One pass only.
    assert ladder.compress(messages) == messages
