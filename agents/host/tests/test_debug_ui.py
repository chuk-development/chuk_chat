"""``agents-host debug`` and ``agents-host trace --json``: the same run data for
a browser and for a coding agent, from a temp trace file. No host is built."""

from __future__ import annotations

import http.client
import json

import pytest

from chuk_agents_host.cli import _build_parser, main, normalize_argv
from chuk_agents_host.debug_ui import DebugServer
from chuk_agents_runtime.telemetry import TRACE_FILENAME
from chuk_agents_runtime.telemetry_debug import TraceIndex

WALL = 1_780_000_000.0


def _span(name, t, *, run_id="run-abcd1234", span_id, ms=None, **attrs):
    start = WALL + t - (ms or 0) / 1000
    return {
        "name": name,
        "trace_id": "trace1",
        "span_id": span_id,
        "parent_id": "runspan",
        "start": start,
        "end": WALL + t,
        "attributes": {
            "t": t,
            "run_id": run_id,
            "session_key": "local:agent:1",
            "round": attrs.pop("round", 1),
            "dt_ms": 0.0,
            **({"ms": ms} if ms is not None else {}),
            **attrs,
        },
    }


def write_trace(directory):
    directory.mkdir(parents=True, exist_ok=True)
    args = {"code": "import time\ntime.sleep(126)\nprint('done')"}
    rows = [
        _span("task_accepted", 0.2, span_id="s1", ms=200.0, round=0, origin="app"),
        _span("task_received", 0.3, span_id="s2", round=0),
        _span("model_call", 4.3, span_id="s3", model="m", total_ms=4000.0, first_frame_ms=3000.0, stream_ms=1000.0, total_tokens=100),
        _span("tool_start", 4.4, span_id="s4", tool="python", call_id="c1", args=json.dumps(args), **{"trace.json_keys": ["args"]}),
        _span("tool_end", 130.4, span_id="s5", tool="python", call_id="c1", ms=126000.0, ok=True, status="completed", exit_code=0, result="done"),
        _span("steer", 131.0, span_id="s6", text="also check the logs"),
        _span("run_finished", 132.0, span_id="s7", round=0, reason="finished"),
    ]
    path = directory / TRACE_FILENAME
    path.write_text("".join(json.dumps(row) + "\n" for row in rows), encoding="utf-8")
    return path


@pytest.fixture
def server(tmp_path):
    write_trace(tmp_path)
    srv = DebugServer(TraceIndex(tmp_path), host="127.0.0.1", port=0)
    srv.start()
    yield srv
    srv.close()


def _get(srv, path, host=None):
    conn = http.client.HTTPConnection("127.0.0.1", srv.port, timeout=5)
    headers = {"Host": host} if host else {}
    conn.request("GET", path, headers=headers)
    response = conn.getresponse()
    body = response.read()
    conn.close()
    return response.status, response.getheader("Content-Type"), body


def test_the_page_is_served_with_no_external_resources(server):
    status, kind, body = _get(server, "/")
    assert status == 200 and kind.startswith("text/html")
    page = body.decode()
    assert "/api/runs" in page
    assert "http://" not in page and "https://" not in page


def test_api_runs_lists_the_run(server):
    status, kind, body = _get(server, "/api/runs")
    assert status == 200 and kind.startswith("application/json")
    data = json.loads(body)
    assert data["count"] == 1
    row = data["runs"][0]
    assert row["run_id"] == "run-abcd1234"
    assert row["status"] == "finished"
    assert row["origin"] == "app"
    assert row["tool_calls"] == 1 and row["steers"] == 1


def test_api_run_detail_has_the_tool_call_with_args_and_result(server):
    status, _, body = _get(server, "/api/runs/run-ab")
    assert status == 200
    detail = json.loads(body)
    tool = next(item for item in detail["items"] if item["kind"] == "tool")
    assert tool["name"] == "python"
    assert tool["dur_ms"] == pytest.approx(126000.0)
    assert tool["content"]["args"]["code"].startswith("import time")
    assert tool["content"]["result"] == "done"
    assert detail["attribution"]["tools"] == pytest.approx(126000.0)
    assert detail["slowest"][0]["name"] == "python"
    # An unknown phase is passed through, not dropped.
    assert any(item["name"] == "steer" for item in detail["items"])


def test_api_report_and_errors(server):
    status, kind, body = _get(server, "/api/runs/run-abcd1234/report")
    assert status == 200 and kind.startswith("text/plain")
    assert "where the time went" in body.decode()
    assert _get(server, "/api/runs/nope")[0] == 404
    assert _get(server, "/nothing")[0] == 404
    status, _, body = _get(server, "/api/health")
    assert status == 200 and json.loads(body)["exists"] is True


def test_a_foreign_host_header_is_refused_on_loopback(server):
    assert _get(server, "/api/runs", host="evil.example:8791")[0] == 403
    assert _get(server, "/api/runs", host=f"localhost:{server.port}")[0] == 200


def test_trace_json_on_the_cli(tmp_path, capsys):
    write_trace(tmp_path)
    assert main(["trace", "--trace-dir", str(tmp_path), "--json"]) == 0
    listing = json.loads(capsys.readouterr().out)
    assert listing["runs"][0]["run_id"] == "run-abcd1234"

    assert main(["trace", "run-abcd", "--trace-dir", str(tmp_path), "--json"]) == 0
    detail = json.loads(capsys.readouterr().out)
    assert detail["run_id"] == "run-abcd1234"
    assert any(item["kind"] == "tool" for item in detail["items"])

    assert main(["trace", "--last", "--trace-dir", str(tmp_path), "--json"]) == 0
    assert json.loads(capsys.readouterr().out)["run_id"] == "run-abcd1234"

    assert main(["trace", "zzz", "--trace-dir", str(tmp_path), "--json"]) == 1


def test_debug_is_a_subcommand_with_a_loopback_default():
    assert normalize_argv(["debug"]) == ["debug"]
    args = _build_parser().parse_args(["debug"])
    assert args.host == "127.0.0.1"
    assert args.port == 8791
    args = _build_parser().parse_args(["debug", "--port", "9000", "--host", "0.0.0.0", "--trace-dir", "/x"])
    assert (args.port, args.host, args.trace_dir) == (9000, "0.0.0.0", "/x")
