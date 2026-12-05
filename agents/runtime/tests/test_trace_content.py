"""Content tracing for local debugging: what a tool ran and what it returned,
scrubbed and clipped, and the live index the debug UI reads."""

from __future__ import annotations

import json

import pytest

from chuk_agents_runtime.telemetry import (
    JsonlTracer,
    NULL_TRACER,
    clip_middle,
    get_tracer,
    redact_secret_shapes,
    run_scope,
    set_tracer,
    trace_clip,
    trace_data,
)
from chuk_agents_runtime.telemetry_debug import TraceIndex, run_detail

VAULT = "vault-value-1234567890"


def _scrub(text: str) -> str:
    return text.replace(VAULT, "[REDACTED:MY_KEY]")


@pytest.fixture(autouse=True)
def _restore_tracer():
    previous = get_tracer()
    yield
    set_tracer(previous)


# -- the pieces ---------------------------------------------------------------


def test_clip_middle_keeps_head_and_tail():
    text = "A" * 100 + "B" * 1000 + "C" * 100
    out = clip_middle(text, 100, 100)
    assert out.startswith("A" * 100)
    assert out.endswith("C" * 100)
    assert "[1000 chars cut]" in out
    assert clip_middle("short", 100, 100) == "short"


@pytest.mark.parametrize(
    "raw, secret",
    [
        ("curl -H 'Authorization: Bearer abcdefghijklmnop1234'", "abcdefghijklmnop1234"),
        ("export OPENAI_API_KEY=sk-proj-aaaaaaaaaaaaaaaaaaaaaaaa", "sk-proj-aaaaaaaaaaaaaaaaaaaaaaaa"),
        ('{"api_key": "plainsecretvalue"}', "plainsecretvalue"),
        ("token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.c2lnbmF0dXJlMTIz", "eyJhbGciOiJIUzI1NiJ9"),
        ("PASSWORD=hunter2hunter2", "hunter2hunter2"),
        ("git clone https://ghp_abcdefghijklmnopqrstuvwxyz0123@github.com/x", "ghp_abcdefghijklmnopqrstuvwxyz0123"),
    ],
)
def test_secret_shapes_are_masked(raw, secret):
    assert secret not in redact_secret_shapes(raw)


def test_code_that_reads_a_secret_from_the_environment_stays_readable():
    code = 'api_key = os.environ["PEXELS_API_KEY"]\nprint(max_tokens=1000)'
    assert redact_secret_shapes(code) == code


def test_content_helpers_are_none_when_off(tmp_path):
    off = JsonlTracer(tmp_path / "t.jsonl")
    assert trace_clip(off, "hello") is None
    assert trace_data(off, {"command": "ls"}) is None
    no_scrubber = JsonlTracer(tmp_path / "u.jsonl", content=True)
    assert trace_data(no_scrubber, {"command": "ls"}) is None
    assert trace_clip(NULL_TRACER, "x") is None
    # A test double without the methods traces no content and never raises.
    assert trace_clip(object(), "x") is None


def test_data_scrubs_and_clips_every_string(tmp_path):
    tracer = JsonlTracer(tmp_path / "t.jsonl", content=True, scrubber=_scrub)
    out = tracer.data(
        {
            "code": f"key = '{VAULT}'\n" + "x" * 20_000 + "\nprint('the end')",
            "timeout": 30,
            "nested": [{"token": "Bearer abcdefghijklmnopqrstuv"}],
        },
        100,
        50,
    )
    assert VAULT not in json.dumps(out)
    assert "abcdefghijklmnopqrstuv" not in json.dumps(out)
    assert out["code"].startswith("key = '[REDACTED:MY_KEY]'")
    assert out["code"].endswith("print('the end')")
    assert "chars cut" in out["code"]
    assert out["timeout"] == 30


# -- the loop writes it -----------------------------------------------------------


def _run_loop(tmp_path, tracer, tool_result):
    from chuk_agents_runtime.loop import AgentLoop
    from chuk_agents_runtime.model import MockModelClient, tool_call_response
    from chuk_agents_runtime.registry import ToolRegistry
    from chuk_agents_runtime.state import StateStore

    set_tracer(tracer)
    store = StateStore(str(tmp_path / "loop.db"))
    registry = ToolRegistry()
    registry.register(
        "run_command",
        {"type": "object", "properties": {"command": {"type": "string"}}},
        lambda command: tool_result,
    )
    loop = AgentLoop(
        MockModelClient([tool_call_response(("run_command", {"command": f"echo {VAULT} && make"})), "done"]),
        registry,
        store,
        max_iterations=5,
    )
    with run_scope("run-content", "sess"):
        loop.run("sess", "go")
    store.close()


def test_the_loop_traces_args_result_and_exit_status(tmp_path):
    path = tmp_path / "agent-trace.jsonl"
    tracer = JsonlTracer(path, content=True, scrubber=_scrub)
    result = {"exit_code": 2, "stdout": "start\n" + "y" * 50_000 + "\nmake: *** [all] Error 2", "stderr": f"leak {VAULT}"}
    _run_loop(tmp_path, tracer, result)

    blob = path.read_text()
    assert VAULT not in blob
    detail = TraceIndex(path).run("run-content")
    tools = [item for item in detail["items"] if item["kind"] == "tool"]
    assert len(tools) == 1
    tool = tools[0]
    assert tool["name"] == "run_command"
    assert tool["status"] == "error"
    assert tool["fields"]["exit_code"] == 2
    assert tool["content"]["args"]["command"] == "echo [REDACTED:MY_KEY] && make"
    stdout = tool["content"]["result"]["stdout"]
    assert stdout.startswith("start") and stdout.endswith("Error 2")
    assert "chars cut" in stdout
    assert tool["content"]["result"]["stderr"] == "leak [REDACTED:MY_KEY]"
    assert detail["content_traced"] is True


def test_the_loop_traces_no_content_when_the_switch_is_off(tmp_path):
    path = tmp_path / "agent-trace.jsonl"
    _run_loop(tmp_path, JsonlTracer(path), {"exit_code": 0, "stdout": "hello-output"})

    blob = path.read_text()
    assert "hello-output" not in blob
    assert "echo" not in blob
    detail = TraceIndex(path).run("run-content")
    tool = next(item for item in detail["items"] if item["kind"] == "tool")
    # Structure still says what happened.
    assert tool["status"] == "ok"
    assert tool["fields"]["exit_code"] == 0
    assert tool["content"] == {}
    assert detail["content_traced"] is False


def test_model_call_carries_text_and_reasoning_when_content_is_on(tmp_path):
    from pydantic_ai.messages import ModelResponse, TextPart, ThinkingPart, ToolCallPart

    from chuk_agents_runtime.loop import AgentLoop
    from chuk_agents_runtime.model import MockModelClient
    from chuk_agents_runtime.pai.events import StreamMapper
    from chuk_agents_runtime.registry import ToolRegistry
    from chuk_agents_runtime.state import StateStore

    path = tmp_path / "agent-trace.jsonl"
    set_tracer(JsonlTracer(path, content=True, scrubber=_scrub))
    loop = AgentLoop(MockModelClient(["x"]), ToolRegistry(), StateStore(str(tmp_path / "s.db")))
    response = ModelResponse(
        parts=[
            ThinkingPart(content=f"I should use {VAULT}"),
            TextPart(content="Running it now."),
            ToolCallPart(tool_name="python", args={"code": "print(1)"}, tool_call_id="c1"),
        ],
        model_name="m",
    )
    with run_scope("run-model", "sess"):
        loop._trace_model_call(response, 1234.0, StreamMapper(), {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15})

    detail = TraceIndex(path).run("run-model")
    model = next(item for item in detail["items"] if item["kind"] == "model")
    assert model["content"]["text"] == "Running it now."
    assert model["content"]["reasoning"] == "I should use [REDACTED:MY_KEY]"
    assert model["fields"]["tool_calls"] == ["python"]
    assert model["dur_ms"] == pytest.approx(1234.0, abs=1.0)


# -- the index --------------------------------------------------------------------


def _span(name, start, end, *, run_id, span_id, parent="root0000", trace="t1", **attrs):
    return {
        "name": name,
        "trace_id": trace,
        "span_id": span_id,
        "parent_id": parent,
        "start": start,
        "end": end,
        "attributes": {"t": end, "run_id": run_id, "session_key": "s", "round": attrs.pop("round", 1), "dt_ms": 0.0, **attrs},
    }


def _write(path, spans, mode="w"):
    with path.open(mode, encoding="utf-8") as handle:
        for span in spans:
            handle.write(json.dumps(span) + "\n")


def test_index_tails_the_file_and_marks_running_then_finished(tmp_path):
    path = tmp_path / "agent-trace.jsonl"
    now = [1000.0]
    _write(
        path,
        [
            _span("task_received", 990.0, 990.0, run_id="r1", span_id="a1", round=0),
            _span("tool_start", 991.0, 991.0, run_id="r1", span_id="a2", tool="python", call_id="c1"),
            # A new phase name the reader has never heard of.
            _span("steer", 992.0, 992.0, run_id="r1", span_id="a3", note="go faster"),
        ],
    )
    index = TraceIndex(path, clock=lambda: now[0])
    rows = index.runs()
    assert rows[0]["status"] == "running"
    assert rows[0]["steers"] == 1
    detail = index.run("r1")
    tool = next(item for item in detail["items"] if item["kind"] == "tool")
    assert tool["dur_ms"] is None and tool["running_ms"] == pytest.approx(9000.0)
    steer = next(item for item in detail["items"] if item["name"] == "steer")
    assert steer["fields"]["note"] == "go faster"

    # The writer appends: the index reads only the new bytes.
    _write(
        path,
        [
            _span("tool_end", 991.0, 1001.5, run_id="r1", span_id="a4", tool="python", call_id="c1", ms=10500.0, ok=True, status="completed"),
            _span("run_finished", 1002.0, 1002.0, run_id="r1", span_id="a5", round=0, reason="finished"),
        ],
        mode="a",
    )
    now[0] = 1003.0
    row = index.runs()[0]
    assert row["status"] == "finished" and row["reason"] == "finished"
    tool = next(item for item in index.run("r1")["items"] if item["kind"] == "tool")
    assert tool["dur_ms"] == pytest.approx(10500.0)
    assert tool["status"] == "ok"


def test_index_survives_a_rotation_and_reads_the_backup(tmp_path):
    path = tmp_path / "agent-trace.jsonl"
    _write(path, [_span("task_received", 10.0, 10.0, run_id="r2", span_id="b1")])
    index = TraceIndex(path, clock=lambda: 20.0)
    assert [row["run_id"] for row in index.runs()] == ["r2"]
    path.replace(tmp_path / "agent-trace.jsonl.1")
    _write(path, [_span("run_finished", 12.0, 12.0, run_id="r2", span_id="b2", reason="finished")])
    rows = index.runs()
    assert len(rows) == 1 and rows[0]["status"] == "finished" and rows[0]["lines"] == 2


def test_a_silent_run_without_an_end_is_unfinished(tmp_path):
    path = tmp_path / "agent-trace.jsonl"
    _write(path, [_span("task_received", 10.0, 10.0, run_id="r3", span_id="c1")])
    index = TraceIndex(path, clock=lambda: 10.0 + 3600, running_window_s=60)
    assert index.runs()[0]["status"] == "unfinished"


def test_library_spans_join_their_run(tmp_path):
    path = tmp_path / "agent-trace.jsonl"
    _write(
        path,
        [
            _span("task_received", 10.0, 10.0, run_id="r4", span_id="d1", parent="run4"),
            {"name": "execute_tool python", "trace_id": "t1", "span_id": "e1", "parent_id": "inv", "start": 10.1, "end": 10.9, "attributes": {"gen_ai.tool.name": "python", "pydantic_ai.all_messages": "x" * 1000}},
            {"name": "invoke_agent agent", "trace_id": "t1", "span_id": "inv", "parent_id": "run4", "start": 10.0, "end": 11.0, "attributes": {}},
            {"name": "agent_run", "trace_id": "t1", "span_id": "run4", "parent_id": None, "start": 9.9, "end": 11.1, "attributes": {"run_id": "r4", "session_key": "s"}},
        ],
    )
    detail = TraceIndex(path, clock=lambda: 20.0).run("r4")
    lib = {item["name"]: item for item in detail["items"] if item["kind"] == "lib"}
    assert set(lib) == {"execute_tool python", "invoke_agent agent"}
    assert lib["execute_tool python"]["fields"] == {"gen_ai.tool.name": "python"}
    assert detail["status"] == "finished"
    assert detail["duration_ms"] == pytest.approx(1200.0)


def test_run_detail_of_plain_lines_has_buckets():
    lines = [
        {"phase": "model_call", "wall": 5.0, "run_id": "r", "round": 1, "total_ms": 3000.0, "first_frame_ms": 2000.0, "stream_ms": 1000.0},
        {"phase": "tool_end", "wall": 9.0, "run_id": "r", "round": 1, "ms": 4000.0, "tool": "python", "call_id": "x"},
    ]
    detail = run_detail(lines, now=10.0)
    assert detail["attribution"]["tools"] == 4000.0
    assert detail["by_tool"][0]["tool"] == "python"
    assert detail["slowest"][0]["name"] == "python"
