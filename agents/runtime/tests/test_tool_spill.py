"""CHAT-202 (research item 9): an oversized tool result goes to a spill file
in the host state folder; the stored row keeps head + tail and a notice, and
``read_tool_result`` reads the rest."""

from __future__ import annotations

import json
import re
from pathlib import Path

from chuk_agents_runtime.loop import AgentLoop
from chuk_agents_runtime.model import MockModelClient, tool_call_response
from chuk_agents_runtime.registry import ToolRegistry
from chuk_agents_runtime.state import StateStore
from chuk_agents_runtime.tool_spill import (
    READ_TOOL,
    SPILL_HEAD,
    SPILL_TAIL,
    ToolSpill,
    default_spill_root,
    purge_session,
    register_read_tool_result,
)

NOTICE = re.compile(r"\[full result: (\d+) chars, id=([0-9a-f]{16}); call read_tool_result\(id, offset, limit\) to read more\]")


def _text(n: int) -> str:
    # Distinct content, so head, middle and tail can be told apart.
    return "".join(chr(ord("a") + (i // 1000) % 26) for i in range(n))


def test_a_short_result_is_stored_as_it_is(tmp_path):
    spill = ToolSpill(tmp_path)
    spill.bind(1)
    small = "x" * (SPILL_HEAD + SPILL_TAIL)
    assert spill.spill("read_file", small) is small
    assert spill.spill("read_file", {"ok": True, "content": "short"}) == {"ok": True, "content": "short"}
    assert not any(tmp_path.rglob("*.txt"))


def test_a_long_string_keeps_head_tail_and_a_notice(tmp_path):
    spill = ToolSpill(tmp_path)
    spill.bind(7)
    text = _text(20_000) + "😀" * 10  # code points, not bytes
    stored = spill.spill("run_command", text)
    assert stored.startswith(text[:SPILL_HEAD])
    match = NOTICE.search(stored)
    assert match and int(match.group(1)) == len(text)
    assert text[-SPILL_TAIL:] in stored
    assert len(stored) < SPILL_HEAD + SPILL_TAIL + 300
    spill_id = match.group(2)
    # The file is in the session's folder, outside any workspace.
    assert (tmp_path / "7" / f"{spill_id}.txt").is_file()
    page = spill.read(spill_id, offset=SPILL_HEAD, limit=500)
    assert page["ok"] and page["content"] == text[SPILL_HEAD : SPILL_HEAD + 500]
    assert page["next_offset"] == SPILL_HEAD + 500
    last = spill.read(spill_id, offset=len(text) - 5, limit=500)
    assert last["content"] == text[-5:] and last["next_offset"] is None


def test_a_dict_keeps_its_shape_and_only_the_bulk_field_is_cut(tmp_path):
    spill = ToolSpill(tmp_path)
    spill.bind(1)
    body = _text(30_000)
    stored = spill.spill("read_file", {"ok": True, "path": "big.log", "content": body})
    assert stored["ok"] is True and stored["path"] == "big.log"
    assert stored["spilled"]["field"] == "content"
    assert stored["spilled"]["chars"] == len(body)
    assert NOTICE.search(stored["content"])
    page = spill.read(stored["spilled"]["id"], 0, 100)
    assert page["content"] == body[:100]


def test_a_dict_without_one_bulk_field_becomes_text(tmp_path):
    spill = ToolSpill(tmp_path)
    spill.bind(1)
    result = {"items": [{"n": i, "text": "y" * 50} for i in range(400)]}
    stored = spill.spill("web_search", result)
    assert isinstance(stored, str)
    match = NOTICE.search(stored)
    full = spill.read(match.group(2), 0, 16384)["content"]
    assert json.loads(full + spill.read(match.group(2), 16384, 16384)["content"]
                      + spill.read(match.group(2), 32768, 16384)["content"]) == result


def test_reading_is_bound_to_the_session(tmp_path):
    spill = ToolSpill(tmp_path)
    spill.bind(1)
    stored = spill.spill("run_command", _text(10_000))
    spill_id = NOTICE.search(stored).group(2)
    spill.bind(2)
    assert spill.read(spill_id)["ok"] is False
    assert spill.read("../1/" + spill_id)["ok"] is False
    spill.bind(1)
    assert spill.read(spill_id)["ok"] is True


def test_the_disk_cap_per_thread_drops_the_oldest_files(tmp_path):
    spill = ToolSpill(tmp_path, session_cap_bytes=25_000)
    spill.bind(3)
    ids = [NOTICE.search(spill.spill("t", _text(10_000))).group(2) for _ in range(4)]
    files = sorted(p.stem for p in (tmp_path / "3").glob("*.txt"))
    assert len(files) == 2
    assert set(files) == set(ids[-2:])
    assert spill.read(ids[0])["ok"] is False


def test_purge_session_removes_the_threads_files(tmp_path, monkeypatch):
    monkeypatch.setenv("AGENTS_TOOL_SPILL_DIR", str(tmp_path / "spill"))
    db = tmp_path / "executor-state.db"
    root = default_spill_root(db)
    assert root is not None and str(root).startswith(str(tmp_path / "spill"))
    spill = ToolSpill(root)
    spill.bind(5)
    spill.spill("t", _text(10_000))
    spill.bind(6)
    spill.spill("t", _text(10_000))
    assert purge_session(db, 5) == 1
    assert not (root / "5").exists()
    assert (root / "6").is_dir()


def test_default_root_is_outside_the_db_folder(tmp_path, monkeypatch):
    monkeypatch.delenv("AGENTS_TOOL_SPILL_DIR", raising=False)
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "xdg"))
    db = tmp_path / "workspace" / "executor-state.db"
    root = default_spill_root(db)
    assert root is not None
    assert str(root).startswith(str(tmp_path / "xdg" / "chuk-agents" / "tool-spill"))
    assert default_spill_root(":memory:") is None


def test_the_loop_stores_head_tail_and_read_tool_result_reads_on(tmp_path):
    store = StateStore(str(tmp_path / "state.db"))
    spill = ToolSpill(tmp_path / "spill")
    reg = ToolRegistry()
    big = _text(50_000)
    reg.register("run_command", {"type": "object", "properties": {}}, lambda: {"exit_code": 0, "output": big})
    register_read_tool_result(reg, spill)
    assert reg.is_concurrency_safe(READ_TOOL)

    class _Model(MockModelClient):
        def complete(self, messages):
            if len(self.calls) == 1:
                # Read on from the id in the stored row.
                tool_row = [m for m in messages if m.get("role") == "tool"][-1]
                content = tool_row["content"]
                text = content if isinstance(content, str) else json.dumps(content)
                spill_id = NOTICE.search(text).group(2)
                self._responses.insert(
                    0, tool_call_response((READ_TOOL, {"id": spill_id, "offset": 10_000, "limit": 300}))
                )
            return super().complete(messages)

    model = _Model([tool_call_response(("run_command", {})), "done"])
    AgentLoop(model, reg, store, tool_spill=spill).run("s", "go")
    rows = [m.content for m in store.get_conversation(store.route("s")) if m.content.get("role") == "tool"]
    first, second = rows
    assert first["content"]["exit_code"] == 0
    assert first["content"]["spilled"]["chars"] == len(big)
    assert len(json.dumps(first["content"])) < SPILL_HEAD + SPILL_TAIL + 500
    assert second["name"] == READ_TOOL
    assert second["content"]["content"] == big[10_000:10_300]
    # The reader's own result is never spilled.
    assert "spilled" not in second["content"]
