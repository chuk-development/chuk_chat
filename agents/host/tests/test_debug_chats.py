"""The Chats view of ``agents-host debug``: agents and chats from the state
store, a chat as a transcript, the trace join for timings, side runs, the
scrubber, and the HTTP routes. A temp store built by the real ``StateStore``
(the real schema); no host is built."""

from __future__ import annotations

import http.client
import json
import sqlite3
from urllib.parse import quote

import pytest

from chuk_agents_host.debug_store import ChatStore, Scrub
from chuk_agents_host.debug_ui import DebugServer
from chuk_agents_runtime.state import StateStore
from chuk_agents_runtime.telemetry import TRACE_FILENAME
from chuk_agents_runtime.telemetry_debug import TraceIndex

KEY = "local:Song:16:825593472"
SIDE = KEY + "~side~bbbbbbbbbbbb"
T0 = 1_796_470_000.0
SECRET = "vault-secret-value-123456"


def _set_time(db, mid, at):
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE messages SET created_at = ? WHERE id = ?", (at, mid))


def _run(db, run_id, session_id, key, prompt, first, last, started, finished, **extra):
    cols = {
        "run_id": run_id, "session_id": session_id, "session_key": key, "prompt": prompt,
        "state": "finished" if finished else "running", "reason": "finished" if finished else None,
        "first_mid": first, "last_mid": last, "started_at": started, "finished_at": finished,
        "model_calls": 2, "tool_ms": 15000, "origin": "app", **extra,
    }
    with sqlite3.connect(db) as conn:
        conn.execute(
            f"INSERT INTO runs ({', '.join(cols)}) VALUES ({', '.join('?' for _ in cols)})", tuple(cols.values())
        )


@pytest.fixture
def workspace(tmp_path):
    db = tmp_path / "executor-state.db"
    store = StateStore(str(db))
    sid = store.route(KEY)
    before = store.append_message(sid, "system", {"role": "system", "content": "You are Agents."})
    u1 = store.append_message(sid, "user", {"role": "user", "content": "find the song in this reel"})
    a1 = store.append_message(
        sid,
        "assistant",
        {
            "role": "assistant",
            "content": "I'll download it.",
            "reasoning": "Use yt-dlp first.",
            "tool_calls": [
                {"id": "call_cmd", "type": "function", "function": {"name": "run_command", "arguments": json.dumps({"command": f"yt-dlp -x URL --token {SECRET}"})}},
            ],
        },
    )
    t1 = store.append_message(
        sid, "tool",
        {"role": "tool", "tool_call_id": "call_cmd", "name": "run_command",
         "content": {"exit_code": 0, "stdout": "downloaded\n" + "line\n" * 200 + "done", "stderr": "", "duration_s": 12.5}},
    )
    a2 = store.append_message(
        sid, "assistant",
        {"role": "assistant", "tool_calls": [{"id": "call_py", "type": "function", "function": {"name": "python", "arguments": {"code": "print('shazam')"}}}]},
    )
    t2 = store.append_message(
        sid, "tool", {"role": "tool", "tool_call_id": "call_py", "name": "python", "content": {"exit_code": 1, "stdout": "", "stderr": "Traceback: boom"}}
    )
    u2 = store.append_message(sid, "user", {"role": "user", "content": "also the second one", "steered": True})
    ev = store.append_event(sid, {"type": "message", "text": "Looking at it now."})
    a3 = store.append_message(sid, "assistant", {"role": "assistant", "content": "It is Leanin by CorMill."})
    for mid, at in ((before, T0 - 1), (ev, T0 + 26), (u1, T0), (a1, T0 + 5), (t1, T0 + 18), (a2, T0 + 23), (t2, T0 + 24), (u2, T0 + 25), (a3, T0 + 30)):
        _set_time(db, mid, at)

    # A side run: its session starts as a copy of the main chat.
    side_sid = store.route(SIDE)
    store.append_message(side_sid, "system", {"role": "system", "content": "You are Agents."})
    store.append_message(side_sid, "user", {"role": "user", "content": "find the song in this reel"})
    s_user = store.append_message(side_sid, "user", {"role": "user", "content": "https://reel/2"})
    s_ans = store.append_message(side_sid, "assistant", {"role": "assistant", "content": "Side answer."})
    store.close()
    _run(db, "a" * 32, sid, KEY, "find the song in this reel", before, a3, T0, T0 + 31)
    _run(db, "b" * 32, sid, KEY, "https://reel/2", s_user - 1, s_ans, T0 + 10, T0 + 20)

    with sqlite3.connect(tmp_path / "roster.db") as conn:
        conn.execute("CREATE TABLE coworker_names (agent_id TEXT PRIMARY KEY, name TEXT NOT NULL, created_by_app INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL)")
        conn.execute("INSERT INTO coworker_names VALUES (?, 'Song-Finder', 1, 'x')", (KEY,))

    trace_dir = tmp_path / "trace"
    trace_dir.mkdir()
    spans = [
        _span("tool_start", T0 + 5.5, "call_cmd", tool="run_command"),
        _span("tool_end", T0 + 17.9, "call_cmd", tool="run_command", ms=12400.0, ok=True, status="completed"),
        _span("model_call", T0 + 4.8, None, model="m", total_ms=4100.0, first_token_ms=2900.0, completion_tokens=50, prompt_tokens=900),
    ]
    (trace_dir / TRACE_FILENAME).write_text("".join(json.dumps(span) + "\n" for span in spans), encoding="utf-8")
    return tmp_path


def _span(name, wall, call_id, **attrs):
    attributes = {"t": wall, "run_id": "a" * 32, "session_key": KEY, "round": 1, "dt_ms": 0.0, **attrs}
    if call_id:
        attributes["call_id"] = call_id
    return {"name": name, "trace_id": "t", "span_id": name + str(wall), "parent_id": "p", "start": wall, "end": wall, "attributes": attributes}


def _store(workspace):
    return ChatStore(workspace, trace_index=TraceIndex(workspace / "trace", clock=lambda: T0 + 100))


def test_agents_group_chats_with_names_and_side_runs(workspace):
    agents = _store(workspace).agents()
    assert len(agents) == 1
    agent = agents[0]
    assert agent["name"] == "Song-Finder"
    kinds = {chat["session_key"]: chat for chat in agent["chats"]}
    assert kinds[KEY]["kind"] == "main" and kinds[KEY]["runs"] == 1
    assert kinds[SIDE]["kind"] == "side"
    assert kinds[SIDE]["title"] == "Side run: https://reel/2"


def test_transcript_has_thinking_text_commands_results_and_timings(workspace):
    tr = _store(workspace).transcript(KEY)
    kinds = [entry["kind"] for entry in tr["entries"]]
    # The system row is written before the run's range starts.
    assert kinds[0] == "system" and kinds[1] == "run_start" and kinds[-1] == "run_end"
    assert "side_run" in kinds
    first = next(entry for entry in tr["entries"] if entry["kind"] == "assistant")
    assert first["reasoning"] == "Use yt-dlp first."
    assert first["text"] == "I'll download it."
    call = first["tool_calls"][0]
    assert call["name"] == "run_command"
    assert call["command"].startswith("yt-dlp -x URL")
    assert call["result"]["stdout"].endswith("done")
    assert call["exit_code"] == 0 and call["status"] == "ok"
    # The trace wins over the tool's own duration, and 12.4 s is slow.
    assert call["ms"] == 12400.0 and call["time_source"] == "trace" and call["slow"] is True
    assert first["model"]["ms"] == 4100.0 and first["model"]["first_token_ms"] == 2900.0
    second = [entry for entry in tr["entries"] if entry["kind"] == "assistant"][1]
    py = second["tool_calls"][0]
    assert py["code"] == "print('shazam')"
    assert py["status"] == "error" and py["exit_code"] == 1
    # No trace entry and no tool duration: no time at all, never a made-up one.
    assert "ms" not in py and second["model"] is None
    steered = [entry for entry in tr["entries"] if entry["kind"] == "user"]
    assert steered[0]["steered"] is False and steered[1]["steered"] is True
    assert any(entry["kind"] == "event" and entry["text"] == "Looking at it now." for entry in tr["entries"])
    end = tr["entries"][-1]
    assert end["total_ms"] == pytest.approx(31000.0) and end["reason"] == "finished"


def test_side_chat_skips_the_copied_history(workspace):
    tr = _store(workspace).transcript(SIDE)
    assert tr["copied_rows_skipped"] == 2
    texts = [entry.get("text") for entry in tr["entries"] if entry["kind"] in ("user", "assistant")]
    assert texts == ["https://reel/2", "Side answer."]


def test_tool_duration_is_used_when_the_trace_has_none(workspace):
    tr = ChatStore(workspace).transcript(KEY)
    call = next(entry for entry in tr["entries"] if entry["kind"] == "assistant")["tool_calls"][0]
    assert call["ms"] == 12500.0 and call["time_source"] == "tool"


def test_the_store_is_opened_read_only(workspace):
    db = workspace / "executor-state.db"
    before = db.stat().st_mtime_ns
    store = _store(workspace)
    store.agents()
    store.transcript(KEY)
    assert db.stat().st_mtime_ns == before
    assert store.transcript("no-such-chat") is None


def test_scrub_masks_vault_values_and_secret_shapes():
    scrub = Scrub("/nonexistent", vault_loader=lambda _ws: (lambda text: text.replace(SECRET, "[REDACTED:K]")))
    scrub._workspace = None  # no file to watch: load the fake vault by hand
    scrub._vault = lambda text: text.replace(SECRET, "[REDACTED:K]")
    out = scrub({"a": [f"x {SECRET} y", "Authorization: Bearer abcdefghijklmnopqrstu"], "n": 3})
    assert out["a"][0] == "x [REDACTED:K] y"
    assert "abcdefghijklmnopqrstu" not in out["a"][1]
    assert out["n"] == 3


# -- HTTP ---------------------------------------------------------------------


@pytest.fixture
def server(workspace):
    index = TraceIndex(workspace / "trace", clock=lambda: T0 + 100)
    scrub = Scrub(None)
    scrub._vault = lambda text: text.replace(SECRET, "[REDACTED:K]")
    srv = DebugServer(index, host="127.0.0.1", port=0, store=ChatStore(workspace, trace_index=index), scrub=scrub)
    srv.start()
    yield srv
    srv.close()


def _get(srv, path):
    conn = http.client.HTTPConnection("127.0.0.1", srv.port, timeout=5)
    conn.request("GET", path)
    response = conn.getresponse()
    body = response.read()
    conn.close()
    return response.status, body


def test_http_agents_chat_and_transcript(server):
    status, body = _get(server, "/api/agents")
    assert status == 200
    assert json.loads(body)["agents"][0]["name"] == "Song-Finder"
    status, body = _get(server, "/api/chats/" + quote(KEY, safe=""))
    assert status == 200 and json.loads(body)["agent"] == "Song-Finder"
    status, body = _get(server, "/api/chats/" + KEY + "/transcript")
    assert status == 200
    assert SECRET not in body.decode()
    data = json.loads(body)
    call = next(entry for entry in data["entries"] if entry["kind"] == "assistant")["tool_calls"][0]
    assert "[REDACTED:K]" in call["command"]
    assert _get(server, "/api/chats/nope/transcript")[0] == 404
    # The page answers on the chat URL itself.
    status, body = _get(server, "/chat/" + quote(KEY, safe=""))
    assert status == 200 and b"<title>Agents trace</title>" in body
