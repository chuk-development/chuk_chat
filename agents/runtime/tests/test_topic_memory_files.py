"""The topic file format: what we do not understand keeps its bytes."""

import pytest

from chuk_agents_runtime.topic_memory.files import Document, TopicFiles, model_path, new_document
from chuk_agents_runtime.topic_memory.text import (
    cut_spans, drop_forgotten, find_spans, iso_date, pieces, scrub, tombstone,
)
from chuk_agents_runtime.topic_memory.types import Row, TopicMemoryError

CONTRACT = """# Car

> The user's car: model, service, insurance.

- The car is a VW Golf, built in 2019. <!-- f:01J8Z3 2026-12-22 s:voice-01J8Z1 -->

## History

- Insurance is with HUK. <!-- f:01J7AA 2026-03-02 s:turn-01J79 until:2026-12-22 by:01J8Z4 -->
"""

WILD = (
    "\ufeff---\ntags:\n- not a fact\n---\r\n# My  car #\n\n> one\n> two\n\nFree text  \n"
    "* starred  item\twith tab <!-- mine -->\n  - nested\n  second line <!-- f:ABCD12 2026-01-02 s:user x:9 -->\n"
    "- [ ] a task\n\n```\n- code, not a fact\n## History\n```\n- - -\n| a | b |\n\n### Sub\n+ plus\nlazy line\n"
    "1. numbered\n\n##  History \n- old\n\n## After\n- current again\u2028x\x0cy"
)


@pytest.mark.parametrize("raw", [CONTRACT, WILD, CONTRACT.replace("\n", "\r\n"), "", "\n\n", "- x", "- a\n## History"])
def test_round_trip_is_exact(raw):
    assert Document(raw).render() == raw


def test_parses_the_contract_example():
    doc = Document(CONTRACT)
    assert (doc.title, doc.summary) == ("Car", "The user's car: model, service, insurance.")
    golf, huk = doc.bullets()
    assert (golf.id, golf.date, golf.source, golf.history) == ("01J8Z3", "2026-12-22", "voice-01J8Z1", False)
    assert golf.text == "The car is a VW Golf, built in 2019."
    assert (huk.until, huk.by, huk.history) == ("2026-12-22", "01J8Z4", True)


def test_wild_file_finds_only_real_bullets():
    texts = [(b.text, b.history) for b in Document(WILD).bullets()]
    assert [t for t, _ in texts] == [
        "starred item with tab <!-- mine --> - nested second line", "[ ] a task", "plus lazy line", "old",
        "current again x y",
    ]
    assert [h for _, h in texts] == [False, False, False, True, False]


def test_a_change_touches_only_its_own_line():
    doc = Document(WILD)
    bullet = doc.find("ABCD12")
    doc.put(bullet.row("a/b.md").but(conflict="ZZZZ99"))
    text = doc.render()
    assert text == WILD.replace("s:user x:9", "s:user conflict:ZZZZ99 x:9")


def test_put_moves_a_line_to_history_and_back():
    doc = new_document("Car", "All about it")
    row = Row("AAAA11", "car/car.md", "It is red.", "2026-01-01", "turn-1")
    doc.put(row)
    doc.put(Row("BBBB22", "car/car.md", "It is fast.", "2026-01-01", "turn-1"), after="AAAA11")
    doc.put(row.but(history=True, until="2026-02-02", by="BBBB22"))
    assert doc.render() == (
        "# Car\n\n> All about it\n\n- It is fast. <!-- f:BBBB22 2026-01-01 s:turn-1 -->\n\n## History\n\n"
        "- It is red. <!-- f:AAAA11 2026-01-01 s:turn-1 until:2026-02-02 by:BBBB22 -->\n"
    )
    doc.put(row)
    again = Document(doc.render())
    assert [(b.id, b.history) for b in again.bullets()] == [("BBBB22", False), ("AAAA11", False)]


def test_fact_text_can_not_break_the_format():
    doc = new_document("T", "")
    from chuk_agents_runtime.topic_memory.text import one_line

    text = one_line("a <!-- f:EVIL99 s:user --> b\n## History\n- c")
    doc.put(Row("AAAA11", "a/b.md", text, "2026-01-01", "turn-1"))
    bullets = Document(doc.render()).bullets()
    assert [(b.id, b.text, b.history) for b in bullets] == [("AAAA11", text, False)]


@pytest.mark.parametrize("path", ["", "../x", "a/../../x", "/etc/passwd", "a/.git/x", "a\\b", "INDEX.md", "a/\nb", ".", "a//../b"])
def test_paths_stay_inside(tmp_path, path):
    with pytest.raises(TopicMemoryError):
        TopicFiles(tmp_path).absolute(path)


def test_links_are_refused(tmp_path):
    outside = tmp_path / "outside"
    outside.mkdir()
    (outside / "x.md").write_text("- secret")
    root = tmp_path / "topics"
    root.mkdir()
    (root / "link").symlink_to(outside)
    (root / "file.md").symlink_to(outside / "x.md")
    files = TopicFiles(root)
    for path in ("link/x", "file"):
        with pytest.raises(TopicMemoryError):
            files.absolute(path)
    assert list(files.scan()) == []


def test_model_paths_are_made_safe():
    assert model_path("../../etc/passwd") == "etc/passwd.md"
    assert model_path("Haus & Hof/Versicherung für Zuhause.md") == "haus-hof/versicherung-für-zuhause.md"
    assert model_path("car") == "general/car.md"
    assert model_path("x/index") == "x/overview.md"
    assert model_path("...") == ""


def test_text_helpers():
    text = "Well, my car's a Golf! And so on."
    (span,) = find_spans(text, "my CAR's a golf")
    assert text[slice(*span)] == "my car's a Golf"
    assert find_spans(text, "my Golf") == []
    assert drop_forgotten(text, [tombstone("my car's a Golf")]) == cut_spans(text, [span]) == "Well, […]! And so on."
    long = "word " * 5_000 + "x" * 3_000 + ". End."
    assert "".join(pieces(long, 700)) == long and max(map(len, pieces(long, 700))) <= 700
    assert iso_date("2019") == "2019-01-01" and iso_date("2026-02-30", "d") == "d"
    assert "hunter22" not in scrub("password: hunter22") and scrub("the password manager Bitwarden").endswith("Bitwarden")
