"""Chat tools on the host (docs/agents/BOX_FOR_CHATS.md, docs/WIRE_CONTRACT.md
"Chat tools"): folder per chat, bwrap fence, no secrets, quota, timeout,
cleanup and forget."""

from __future__ import annotations

import base64
import io
import os
import shutil
import zipfile
from pathlib import Path

import pytest

from chuk_agents_host.chat_tools import (
    CAPABILITY,
    CAPABILITY_PANDOC_TYPST,
    CAPABILITY_SANDBOXED,
    CAPABILITY_TYPST,
    CHAT_TOOL_RESULT,
    ChatWorkspaces,
    chat_hash,
)
from chuk_agents_sandbox.bwrap import bwrap_usable

HAS_BWRAP = shutil.which("bwrap") is not None and bwrap_usable()
needs_bwrap = pytest.mark.skipif(not HAS_BWRAP, reason="bwrap cannot run here")


def _ws(tmp_path: Path, **kw) -> ChatWorkspaces:
    home = tmp_path / "home"
    home.mkdir(exist_ok=True)
    kw.setdefault("tool_probe", lambda: set())
    return ChatWorkspaces(tmp_path / "home" / "chats", home=home, **kw)


def _call(ws: ChatWorkspaces, tool: str, chat: str = "chat-1", **args) -> dict:
    return ws.handle({"type": "chat_tool", "call_id": "c1", "chat_id": chat,
                      "tool": tool, "args": args})


def test_folder_is_a_hash_of_the_chat_id(tmp_path):
    ws = _ws(tmp_path)
    answer = _call(ws, "write_file", path="a.txt", content="hi")
    assert answer["ok"] and answer["type"] == CHAT_TOOL_RESULT and answer["call_id"] == "c1"
    folder = ws.root / chat_hash("chat-1")
    assert (folder / "a.txt").read_text() == "hi"
    assert (folder / "in").is_dir() and (folder / "out").is_dir()
    assert "chat-1" not in str(folder)


def test_paths_cannot_leave_the_chat_folder(tmp_path):
    ws = _ws(tmp_path)
    secret = tmp_path / "home" / "secrets.enc"
    secret.write_text("KEY")
    for bad in ("../../secrets.enc", str(secret), "/etc/passwd"):
        answer = _call(ws, "read_file", path=bad)
        assert not answer["ok"]
        assert "inside the chat folder" in answer["error"]


def test_symlink_and_hardlink_out_are_refused(tmp_path):
    ws = _ws(tmp_path)
    _call(ws, "write_file", path="x.txt", content="x")
    folder = ws.root / chat_hash("chat-1")
    secret = tmp_path / "home" / "secrets.enc"
    secret.write_text("KEY")
    (folder / "out" / "link").symlink_to(secret)
    assert not _call(ws, "read_file", path="out/link")["ok"]
    assert not _call(ws, "get_files", paths=["out/link"])["ok"]
    os.link(secret, folder / "out" / "hard")
    answer = _call(ws, "get_files", paths=["out/hard"])
    assert not answer["ok"] and "hard link" in answer["error"]


def test_chats_do_not_share_folders(tmp_path):
    ws = _ws(tmp_path)
    _call(ws, "write_file", chat="a", path="note.txt", content="from a")
    answer = _call(ws, "read_file", chat="b", path="note.txt")
    assert not answer["ok"]


def test_get_files_single_and_zip(tmp_path):
    ws = _ws(tmp_path)
    _call(ws, "write_file", path="out/plot.png", data=base64.b64encode(b"\x89PNGxx").decode())
    _call(ws, "write_file", path="out/data.csv", content="a,b\n1,2\n")
    one = _call(ws, "get_files", paths=["out/plot.png"])
    assert one["ok"]
    row = one["files"][0]
    assert row["name"] == "plot.png" and row["mime_type"] == "image/png"
    assert base64.b64decode(row["data"]) == b"\x89PNGxx"
    many = _call(ws, "get_files", paths=["out/plot.png", "out/data.csv"], zip_name="results")
    assert many["ok"]
    z = many["files"][0]
    assert z["name"] == "results.zip" and z["mime_type"] == "application/zip"
    names = zipfile.ZipFile(io.BytesIO(base64.b64decode(z["data"]))).namelist()
    assert sorted(names) == ["data.csv", "plot.png"]


def test_put_file_chunks_land_in_in(tmp_path):
    ws = _ws(tmp_path)
    a = _call(ws, "put_file", name="../report.pdf", data=base64.b64encode(b"abc").decode(), offset=0)
    assert a["ok"] and a["path"] == "in/report.pdf"
    b = _call(ws, "put_file", name="report.pdf", data=base64.b64encode(b"def").decode(), offset=3)
    assert b["ok"] and b["size"] == 6
    bad = _call(ws, "put_file", name="report.pdf", data=base64.b64encode(b"x").decode(), offset=99)
    assert not bad["ok"]
    assert (ws.root / chat_hash("chat-1") / "in" / "report.pdf").read_bytes() == b"abcdef"


def test_read_file_text_binary_and_listing(tmp_path):
    ws = _ws(tmp_path)
    _call(ws, "write_file", path="t.txt", content="hello")
    assert _call(ws, "read_file", path="t.txt")["content"] == "hello"
    _call(ws, "write_file", path="b.bin", data=base64.b64encode(b"\xff\xfe\x00").decode())
    answer = _call(ws, "read_file", path="b.bin")
    assert not answer["ok"] and "computer_send_files" in answer["error"]
    listing = _call(ws, "read_file", path=".")
    assert "t.txt" in listing["listing"] and ".last_used" not in listing["listing"]


def test_quota_refuses_new_work(tmp_path):
    ws = _ws(tmp_path, quota_bytes=1000)
    assert _call(ws, "write_file", path="big", content="x" * 900)["ok"]
    answer = _call(ws, "write_file", path="more", content="y" * 200)
    assert not answer["ok"] and "2 GiB" in answer["error"]
    assert _call(ws, "write_file", path="big2", content="z" * 100)["ok"]
    answer = _call(ws, "write_file", path="last", content="z")
    assert not answer["ok"] and "full" in answer["error"]


def test_no_sandbox_no_command(tmp_path):
    ws = _ws(tmp_path, sandbox_check=lambda: False)
    answer = _call(ws, "run", command="echo hi")
    assert not answer["ok"] and "bubblewrap" in answer["error"]
    assert CAPABILITY_SANDBOXED not in ws.capabilities()
    assert ws.capabilities()[0] == CAPABILITY


def test_capabilities_name_tools(tmp_path):
    ws = _ws(tmp_path, sandbox_check=lambda: True,
             tool_probe=lambda: {CAPABILITY_TYPST, CAPABILITY_PANDOC_TYPST})
    caps = _call(ws, "capabilities")["capabilities"]
    assert caps == [CAPABILITY, CAPABILITY_SANDBOXED, CAPABILITY_PANDOC_TYPST, CAPABILITY_TYPST]


def test_forget_and_sweep(tmp_path):
    now = [1_000_000_000.0]
    ws = _ws(tmp_path, clock=lambda: now[0])
    _call(ws, "write_file", chat="old", path="a", content="a")
    _call(ws, "write_file", chat="new", path="a", content="a")
    old = ws.root / chat_hash("old")
    os.utime(old / ".last_used", (now[0] - 31 * 86400, now[0] - 31 * 86400))
    os.utime(ws.root / chat_hash("new") / ".last_used", (now[0], now[0]))
    (ws.root / "not-a-chat").mkdir()
    assert ws.sweep() == 1
    assert not old.exists() and (ws.root / chat_hash("new")).exists()
    assert (ws.root / "not-a-chat").exists()
    assert _call(ws, "forget", chat="new")["forgotten"] is True
    assert not (ws.root / chat_hash("new")).exists()


def test_bad_frames_answer_with_an_error(tmp_path):
    ws = _ws(tmp_path)
    assert not ws.handle({"type": "chat_tool", "tool": "nope", "chat_id": "x"})["ok"]
    assert not ws.handle({"type": "chat_tool", "tool": "run"})["ok"]
    assert not ws.handle("garbage")["ok"]  # type: ignore[arg-type]


def test_typst_needs_the_binary(tmp_path):
    ws = _ws(tmp_path, sandbox_check=lambda: True)
    answer = _call(ws, "typst", source="= Hi", format="pdf")
    assert not answer["ok"] and "typst is not installed" in answer["error"]


@needs_bwrap
def test_run_in_the_fence(tmp_path):
    ws = _ws(tmp_path)
    home = tmp_path / "home"
    (home / ".config").mkdir()
    (home / ".config" / "secrets.enc").write_text("KEY")
    os.environ["CHAT_TOOLS_TEST_TOKEN"] = "sekrit"
    try:
        answer = _call(
            ws, "run",
            command=(
                "echo hi > out/a.txt; "
                f"cat {home}/.config/secrets.enc; echo rc=$?; "
                "echo token=${CHAT_TOOLS_TEST_TOKEN:-none}; "
                "touch /usr/x 2>/dev/null; echo ro=$?; "
                "echo $HOME; pwd"
            ),
        )
    finally:
        del os.environ["CHAT_TOOLS_TEST_TOKEN"]
    assert answer["ok"], answer
    out = answer["stdout"]
    folder = str(ws.root / chat_hash("chat-1"))
    assert "rc=1" in out  # the home directory is dark
    assert "KEY" not in out
    assert "token=none" in out  # no host environment
    assert "ro=1" in out
    assert folder in out
    assert answer["out_files"] == [{"path": "out/a.txt", "size": 3}]
    assert answer["folder_was_new"] is True


@needs_bwrap
def test_run_times_out(tmp_path):
    ws = _ws(tmp_path)
    answer = _call(ws, "run", command="sleep 30", timeout_s=1)
    assert answer["ok"] and answer["timed_out"] is True
    assert "stopped after 1 s" in answer["stderr"]


@needs_bwrap
def test_output_is_cut(tmp_path):
    ws = _ws(tmp_path)
    answer = _call(ws, "run", command="head -c 100000 /dev/zero | tr '\\0' a")
    assert len(answer["stdout"]) < 17 * 1024
    assert "characters cut" in answer["stdout"]


@needs_bwrap
@pytest.mark.skipif(shutil.which("typst") is None, reason="typst is not installed")
def test_typst_compiles_with_chat_files(tmp_path):
    ws = _ws(tmp_path, tool_probe=lambda: {CAPABILITY_TYPST})
    _call(ws, "write_file", path="out/data.txt", content="forty-two")
    answer = _call(ws, "typst", source='= Report\n#read("out/data.txt")', format="pdf",
                   filename="report")
    assert answer["ok"], answer
    row = answer["files"][0]
    assert row["name"] == "report.pdf" and row["mime_type"] == "application/pdf"
    assert base64.b64decode(row["data"]).startswith(b"%PDF")


def test_the_host_routes_chat_tool_and_names_the_capability(tmp_path, monkeypatch):
    monkeypatch.setenv("AGENTS_CHATS_DIR", str(tmp_path / "chats"))
    from test_reprovision import _host

    host, party = _host(tmp_path, attached=True)
    answer = host._on_agent_frame({"type": "chat_tool", "call_id": "c9", "chat_id": "x",
                                   "tool": "write_file", "args": {"path": "a.txt", "content": "1"}})
    assert answer["type"] == CHAT_TOOL_RESULT and answer["ok"] and answer["call_id"] == "c9"
    assert (tmp_path / "chats" / chat_hash("x") / "a.txt").read_text() == "1"
    host._on_agent_frame({"type": "agent_list"})
    routes = [f for f in party.frames if f.get("type") == "host_route"]
    assert routes and CAPABILITY in routes[-1]["capabilities"]
