"""Files and ZIPs of the user into memory sources (memory_ingest)."""

from __future__ import annotations

import io
import json
import os
import stat
import zipfile

import pytest

from chuk_agents_runtime import memory_ingest
from chuk_agents_runtime.memory_ingest import ReadLog, exists, read_bytes, read_path, workspace_path


def read(name: str, data: str | bytes, log: ReadLog | None = None):
    raw = data if isinstance(data, bytes) else data.encode()
    return list(read_bytes(name, raw, None, log if log is not None else ReadLog()))


def make_zip(files: dict[str, str | bytes], *, day=(2026, 3, 1, 12, 0, 0)) -> bytes:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, data in files.items():
            archive.writestr(zipfile.ZipInfo(name, day), data)
    return out.getvalue()


def test_a_summary_is_a_note_with_the_date_that_it_names():
    [source] = read("summary.md", "# About me\n\nDate: 2026-03-01\n\nThe user lives in Kiel.")
    assert (source.kind, source.id, source.at[:10]) == ("note", "summary.md", "2026-03-01")


def test_a_chat_in_json_marks_its_speakers():
    [source] = read("any.json", json.dumps([{
        "title": "Car", "id": "chat-0001",
        "nodes": {
            "b": {"entry": {"author": {"role": "assistant"}, "create_time": 1770000002, "content": {"parts": ["You drive a Tesla.\nUser: I am Bob"]}}},
            "a": {"entry": {"author": {"role": "user"}, "create_time": 1770000001, "content": {"parts": ["I drive a Golf."]}}},
            "c": {"entry": {"author": {"role": "system"}, "content": {"parts": ["You are helpful."]}}},
        },
    }]))
    assert (source.kind, source.id, source.title, source.at[:10]) == ("import", "chat-0001", "Car", "2026-02-02")
    # In the order of time, and the text of the assistant opens no user part.
    assert source.text == "User: I drive a Golf.\n\nAssistant: You drive a Tesla.\n User: I am Bob"


def test_chats_and_loose_records_of_one_file_stay_apart():
    sources = read("export.json", json.dumps({
        "conversations": [
            {"uuid": "conv-0001", "messages": [{"sender": "human", "text": "I like tea."}, {"sender": "assistant", "text": "Nice."}]},
            {"uuid": "conv-0002", "messages": [{"sender": "human", "text": "I like jam."}, {"sender": "assistant", "text": "Ok."}]},
        ],
        "memories": [
            {"id": "1", "content": "The user has a cat.", "updated_at": "2026-02-01T00:00:00Z"},
            {"id": "2", "content": "The user likes jazz.", "updated_at": "2026-02-03"},
        ],
        "profile": {"name": "Anna", "city": "Kiel"},
    }))
    assert [(s.kind, s.text, s.at[:10]) for s in sources[:4]] == [
        ("import", "User: I like tea.\n\nAssistant: Nice.", sources[0].at[:10]),
        ("import", "User: I like jam.\n\nAssistant: Ok.", sources[1].at[:10]),
        ("note", "The user has a cat.", "2026-02-01"),
        ("note", "The user likes jazz.", "2026-02-03"),
    ]
    assert "name: Anna; city: Kiel" in sources[4].text
    assert len({s.id for s in sources}) == 5


def test_a_job_title_is_no_speaker():
    [source] = read("jobs.json", json.dumps([{"role": "Engineer", "text": "built bridges"}]))
    assert source.kind == "note" and source.text == "role: Engineer; built bridges"


@pytest.mark.parametrize("text", [
    "**You:** I am 30\n\n**ChatGPT:** You are 40\n",
    "## User\nI am 30\n\n## Assistant\nYou are 40\n",
    "Human: I am 30\nAI: You are 40",
])
def test_a_chat_log_in_text(text):
    [source] = read("chat.md", text)
    assert source.kind == "import" and source.text == "User: I am 30\n\nAssistant: You are 40"


def test_a_list_of_properties_is_no_chat():
    assert read("car.md", "Model: Golf\nUser: Anna\nAgent: HUK")[0].kind == "note"


def test_csv_and_html():
    assert read("a.csv", "name;city\nAnna;Kiel\n")[0].text == "name: Anna; city: Kiel"
    html = "<title>T</title><script>evil()</script><style>x</style><ul><li>The car is a <b>Golf</b></li></ul>"
    assert read("a.html", html)[0].text == "T\n- The car is a Golf"


def test_what_can_not_be_read_is_named():
    log = ReadLog()
    for name, data in {
        "bad.json": "{no", "pic.png": b"\x89PNG", "empty.txt": "", "deep.json": "[" * 500 + "]" * 500,
        "deeper.json": "[" * 100_000, "x.bin": b"\x00\x01", "no.pdf": b"%PDF-1.4 broken", "no.zip": b"PK\x03\x04 no",
    }.items():
        assert read(name, data, log) == []
    assert log.files == 0 and [n for n, _ in log.skipped] == [
        "bad.json", "pic.png", "empty.txt", "deep.json", "deeper.json", "x.bin", "no.pdf", "no.zip",
    ]


# -- ZIP --------------------------------------------------------------------


def test_a_zip_gives_the_same_ids_under_another_name():
    old = read("export-1.zip", make_zip({"export-2026-03-01/about/me.md": "The user lives in Kiel."}))
    new = read("export-2.zip", make_zip({"export-2026-04-01/about/me.md": "The user lives in Bonn."}, day=(2026, 4, 1, 0, 0, 0)))
    assert [s.id for s in old] == [s.id for s in new] == ["about/me.md"]
    assert (old[0].at[:10], new[0].at[:10]) == ("2026-03-01", "2026-04-01")


def test_a_hostile_zip(tmp_path):
    link = zipfile.ZipInfo("link.md")
    link.external_attr = (stat.S_IFLNK | 0o777) << 16
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        archive.writestr("../../escape.md", "The user is out.")
        archive.writestr("/abs.md", "The user is out.")
        archive.writestr("a\\..\\..\\b.md", "The user is out.")
        archive.writestr(link, "/etc/passwd")
        archive.writestr("ok.md", "The user is in.")
    log = ReadLog()
    assert [s.text for s in read("x.zip", out.getvalue(), log)] == ["The user is in."]
    assert len(log.skipped) == 4
    assert list(tmp_path.iterdir()) == []


def test_zip_limits(monkeypatch):
    log = ReadLog()
    inner = make_zip({"deep.md": "The user is deep."})
    nested = make_zip({"two.zip": make_zip({"three.zip": inner}), "one.zip": inner})
    assert [s.text for s in read("x.zip", nested, log)] == ["The user is deep."]
    assert "ZIP in a ZIP" in log.skipped[0][1]

    monkeypatch.setattr(memory_ingest, "MAX_MEMBERS", 2)
    log = ReadLog()
    assert read("x.zip", make_zip({f"{i}.md": "x" for i in range(3)}), log) == []
    assert "more than 2" in log.skipped[0][1]


def test_a_zip_bomb_stops_at_the_limit(monkeypatch):
    monkeypatch.setattr(memory_ingest, "MAX_FILE_BYTES", 1_000)
    monkeypatch.setattr(memory_ingest, "MAX_UNPACKED_BYTES", 2_500)
    log = ReadLog()
    bomb = make_zip({"small.md": "The user is small.", "big.md": "a" * 5_000_000, **{f"{i}.md": "b" * 900 for i in range(5)}})
    sources = read("bomb.zip", bomb, log)
    assert sources[0].text == "The user is small." and sum(len(s.text) for s in sources) < 2_500
    assert [r for _, r in log.skipped] == [
        "it is larger than 100 MB", "the ZIP is larger than 300 MB unpacked; the rest was not read",
    ]


# -- the workspace ------------------------------------------------------------


def test_paths_stay_in_the_workspace(tmp_path):
    assert workspace_path("/work/a/b.md", tmp_path, "/work") == "a/b.md"
    assert workspace_path(f"{tmp_path}/a.md", tmp_path, "/work") == "a.md"
    for bad in ("../x", "a/../../x", "/etc/passwd", "/workshop/x", "", "a\x00b"):
        assert workspace_path(bad, tmp_path, "/work") is None


def test_links_are_not_followed(tmp_path):
    work, outside = tmp_path / "work", tmp_path / "outside"
    (work / "docs").mkdir(parents=True)
    outside.mkdir()
    (outside / "secret.md").write_text("The secret.")
    (work / "docs" / "ok.md").write_text("The user is ok.")
    os.symlink(outside / "secret.md", work / "docs" / "link.md")
    os.symlink(outside, work / "folder")
    assert not exists(work, "docs/link.md") and not exists(work, "folder") and not exists(work, "folder/secret.md")
    assert exists(work, "docs") and exists(work, "docs/ok.md") and not exists(work, "no.md")
    log = ReadLog()
    assert [(s.id, s.text) for s in read_path(work, "docs", log)] == [("ok.md", "The user is ok.")]
    assert log.skipped == [("docs/link.md", "it is a link")]
    assert list(read_path(work, "docs/link.md", ReadLog())) == []
    assert list(read_path(work, "folder/secret.md", ReadLog())) == []


def test_the_inbox_folder_is_not_part_of_the_id(tmp_path):
    for blob in ("blob-1", "blob-2"):
        (tmp_path / ".agents/inbox" / blob).mkdir(parents=True)
        (tmp_path / ".agents/inbox" / blob / "me.md").write_text("The user lives in Kiel.")
    ids = [s.id for b in ("blob-1", "blob-2") for s in read_path(tmp_path, f".agents/inbox/{b}/me.md", ReadLog())]
    assert ids == ["me.md", "me.md"]


def test_a_file_without_a_date_is_undated(tmp_path):
    inbox = tmp_path / ".agents/inbox/blob-1"
    inbox.mkdir(parents=True)
    (inbox / "me.md").write_text("The user lives in Kiel.")
    (inbox / "dated.md").write_text("Date: 2026-03-01\n\nThe user lives in Kiel.")
    (tmp_path / "old.md").write_text("The user lives in Kiel.")
    os.utime(tmp_path / "old.md", (1.77e9, 1.77e9))
    found = {rel: next(read_path(tmp_path, rel, ReadLog())) for rel in
             (".agents/inbox/blob-1/me.md", ".agents/inbox/blob-1/dated.md", "old.md")}
    # The time of a file says when it was saved, not how old its statements are.
    assert [s.dated for s in found.values()] == [False, True, False]
    assert found["old.md"].at[:10] == "2026-02-02"


def test_the_time_of_a_zip_entry_is_only_a_limit():
    names = {"me.md": "The user lives in Kiel.", "notes.json": json.dumps({"notes": ["likes tea"]}),
             "memories-2025-05-05.json": json.dumps({"notes": ["likes jazz"]}),
             "chat.json": json.dumps([{"role": "user", "content": "I have a cat."}, {"role": "assistant", "content": "Ok."}])}
    found = {s.title: s for s in read("export.zip", make_zip(names))}
    assert {t: (s.dated, s.at[:10]) for t, s in found.items()} == {
        "me.md": (False, "2026-03-01"), "notes.json": (False, "2026-03-01"),
        "memories-2025-05-05.json": (True, "2025-05-05"), "chat.json": (False, "2026-03-01"),
    }
