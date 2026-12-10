"""File tools after CHAT-238: the version travels in the same sandbox call.

A read used two calls (the window, then ``stat_version``), a write two or
three (the guard check, the write, then ``stat_version``). The version is the
same one ``stat_version`` gives, and the compare-and-swap guard behaves as
before, now with no gap between the check and the write.
"""

from __future__ import annotations

import hashlib

from chuk_agents_runtime import LocalEnvironment
from chuk_agents_runtime.file_edit import (
    VERSION_MARK,
    EditGuard,
    split_version,
    stat_version,
    version_snippet,
)
from chuk_agents_runtime.tools import make_read_file_handler, make_write_file_handler


class CountingEnv(LocalEnvironment):
    def __init__(self) -> None:
        super().__init__()
        self.calls = 0

    def run_bash(self, cmd, *, timeout=120, internal=False, env=None):
        self.calls += 1
        return super().run_bash(cmd, timeout=timeout, internal=internal, env=env)


def _setup(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    env = CountingEnv()
    guard = EditGuard(env)
    return env, guard, make_read_file_handler(env, guard), make_write_file_handler(env, guard)


def test_read_is_one_call_and_records_the_same_version(tmp_path, monkeypatch):
    env, guard, read, _ = _setup(tmp_path, monkeypatch)
    (tmp_path / "a.txt").write_text("one\ntwo\n")
    env.calls = 0
    out = read(path="a.txt")
    assert out["ok"] is True and out["content"] == "one\ntwo\n" and out["total_lines"] == 2
    assert env.calls == 1
    recorded = guard.seen.get(guard.key("a.txt"))
    assert recorded == stat_version(env, "a.txt")
    assert recorded.sha256 == hashlib.sha256(b"one\ntwo\n").hexdigest()
    assert VERSION_MARK not in out["content"]


def test_read_of_an_empty_file_records_its_version(tmp_path, monkeypatch):
    env, guard, read, _ = _setup(tmp_path, monkeypatch)
    (tmp_path / "e.txt").write_text("")
    out = read(path="e.txt")
    assert out["ok"] is True and out["total_lines"] == 0
    assert guard.seen.get(guard.key("e.txt")).size == 0


def test_write_is_one_call_and_the_next_write_passes_the_guard(tmp_path, monkeypatch):
    env, guard, read, write = _setup(tmp_path, monkeypatch)
    env.calls = 0
    first = write(path="n.txt", content="hello\n")
    assert first["ok"] is True
    # The guard check, the write and the new version: one call.
    assert env.calls == 1
    assert guard.seen.get(guard.key("n.txt")) == stat_version(env, "n.txt")
    env.calls = 0
    second = write(path="n.txt", content="hello again\n")
    assert second["ok"] is True and env.calls == 1
    assert (tmp_path / "n.txt").read_text() == "hello again\n"
    assert guard.seen.get(guard.key("n.txt")) == stat_version(env, "n.txt")


def test_a_change_after_the_read_still_refuses_the_write(tmp_path, monkeypatch):
    env, guard, read, write = _setup(tmp_path, monkeypatch)
    (tmp_path / "c.txt").write_text("v1\n")
    assert read(path="c.txt")["ok"] is True
    (tmp_path / "c.txt").write_text("v2 from someone else\n")
    refused = write(path="c.txt", content="mine\n")
    assert refused["ok"] is False and "changed since it was read" in refused["error"]
    assert (tmp_path / "c.txt").read_text() == "v2 from someone else\n"


def test_an_unread_existing_file_is_still_protected(tmp_path, monkeypatch):
    _, _, _, write = _setup(tmp_path, monkeypatch)
    (tmp_path / "x.txt").write_text("keep\n")
    refused = write(path="x.txt", content="overwrite\n")
    assert refused["ok"] is False and "has not been read" in refused["error"]


def test_split_version_round_trip(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    env = LocalEnvironment()
    (tmp_path / "f.txt").write_text("abc")
    out = env.run_bash(f"{version_snippet(env, 'f.txt')}echo after").stdout
    version, rest = split_version(out)
    assert version == stat_version(env, "f.txt")
    assert rest.strip() == "after"
    # No file: no version line, and the command still succeeds.
    out = env.run_bash(f"{version_snippet(env, 'missing.txt')}echo after")
    assert out.ok and split_version(out.stdout) == (None, "after\n")


def test_a_file_deleted_after_the_read_refuses_the_write(tmp_path, monkeypatch):
    env, guard, read, write = _setup(tmp_path, monkeypatch)
    (tmp_path / "d.txt").write_text("v1\n")
    assert read(path="d.txt")["ok"] is True
    (tmp_path / "d.txt").unlink()
    refused = write(path="d.txt", content="mine\n")
    assert refused["ok"] is False and "changed since it was read" in refused["error"]
    assert not (tmp_path / "d.txt").exists()


def test_append_needs_no_read(tmp_path, monkeypatch):
    _, _, _, write = _setup(tmp_path, monkeypatch)
    (tmp_path / "log.txt").write_text("a\n")
    out = write(path="log.txt", content="b\n", append=True)
    assert out["ok"] is True and (tmp_path / "log.txt").read_text() == "a\nb\n"
