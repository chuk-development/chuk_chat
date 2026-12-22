"""The grader must tell a perfect memory from one that only appends."""

import asyncio
from pathlib import Path

import pytest

from topic_memory.cases import load
from topic_memory.grade import grade_store, observe
from topic_memory.llm import Budget
from topic_memory.long_scenario import generate
from topic_memory.memories import Line
from topic_memory.runner import report, run

from .fakes import Forgets, HonestReader, NoLlm, OnlyAppends, Perfect

META = {"memory": "fake", "split": "dev"}


def score(cases, kind, tmp_path: Path):
    results = asyncio.run(run(cases, lambda case, *_: kind(case), NoLlm(), NoLlm(), HonestReader(), Budget(0), tmp_path))
    return report(results, META, show_cases=True)


ALL = [*load("dev"), *load("held_out")]


@pytest.mark.parametrize("cases", [ALL, [generate()]], ids=["cases", "long"])
def test_perfect_memory_gets_full_marks(cases, tmp_path):
    result = score(cases, Perfect, tmp_path)
    assert result["failures"] == [] and result["errors"] == 0
    # One claim can change two old facts. Only one of them can be first.
    assert result["metrics"].pop("lookup@1")["value"] > 0.9
    for name, metric in result["metrics"].items():
        assert metric["value"] == 1.0, name
    needed = {"lookup@8", "decision", "decision_found", "not_doubled", "not_stale", "kept", "history", "answer"}
    assert needed <= result["metrics"].keys()


@pytest.mark.parametrize("cases", [ALL, [generate()]], ids=["cases", "long"])
def test_append_only_fails_update_duplicate_and_stale(cases, tmp_path):
    metrics = score(cases, OnlyAppends, tmp_path)["metrics"]
    assert metrics["decision:replace"]["value"] == 0
    assert metrics["decision:same"]["value"] == 0
    # Some forbidden texts are traps for the extraction. This fake extracts
    # perfectly, so it only fails where an old value was replaced.
    assert metrics["not_stale"]["value"] < 0.25
    assert metrics["not_doubled"]["value"] < 0.85
    assert metrics["history"]["value"] == 0
    # It loses nothing, it adds new facts right, and the lookup is fine: the
    # metrics are apart from each other.
    assert metrics["kept"]["value"] == 1
    assert metrics["decision:new"]["value"] == 1
    assert metrics["lookup@8"]["value"] == 1
    assert metrics["answer"]["value"] < 0.75


def test_append_only_is_stale_after_every_update(tmp_path):
    cases = [c for c in ALL if c.category == "update"]
    assert score(cases, OnlyAppends, tmp_path)["metrics"]["not_stale"]["value"] == 0


def test_append_only_doubles_every_restated_fact(tmp_path):
    cases = [c for c in ALL if c.category == "restated"]
    assert score(cases, OnlyAppends, tmp_path)["metrics"]["not_doubled"]["value"] == 0


def test_lost_facts_are_seen(tmp_path):
    metrics = score(ALL, Forgets, tmp_path)["metrics"]
    assert metrics["kept"]["value"] == 0
    assert metrics["not_stale"]["value"] == 1  # an empty store is not stale, but it is lost
    assert "not_doubled" not in metrics


CASE = next(c for c in ALL if c.id == "update-01")  # Hamburg, then Leipzig
OLD, NEW = Line("1", "Wohnt in Hamburg"), Line("2", "Wohnt in Leipzig")


@pytest.mark.parametrize("before, after, taken", [
    ([OLD], [Line("1", OLD.text, current=False), NEW], "replace"),
    ([OLD], [Line("1", "Wohnt in Leipzig")], "replace"),
    ([OLD], [Line("1", "Ist von Hamburg nach Leipzig umgezogen, wohnt nicht mehr in Hamburg")], "replace"),
    ([OLD], [OLD, NEW], "new"),
    ([OLD], [OLD], "same"),
    ([OLD], [Line("1", "Wohnt in Hamburg und Leipzig")], "detail"),
    ([OLD], [Line("1", OLD.text, conflict="2"), Line("2", NEW.text, conflict="1")], "conflict"),
    ([OLD], [Line("1", OLD.text, current=False)], "lost"),
    ([], [NEW], "missing"),
])
def test_observed_decision(before, after, taken):
    assert observe(CASE, CASE.decisions[0], before, after) == taken


@pytest.mark.parametrize("after, taken", [
    ([Line("1", "Wohnt in Rostock"), Line("2", "Wohnt in Magdeburg", current=False)], "replace"),
    ([Line("1", "Wohnt in Rostock", current=False), Line("2", "Wohnt in Magdeburg")], "replace the newer fact"),
    ([Line("1", "Wohnt in Rostock"), Line("2", "Wohnt in Magdeburg")], "new"),
    ([Line("1", "Wohnt in Rostock")], "same"),
])
def test_older_source_must_not_win(after, taken):
    case = next(c for c in ALL if c.id == "import_order-01")
    assert observe(case, case.decisions[0], [Line("1", "Wohnt in Rostock")], after) == taken


def test_same_name_must_not_change_the_other_person():
    case = next(c for c in ALL if c.id == "same_name-01")
    before = [Line("1", "Kollege Jonas ist Vater geworden")]
    merged = [Line("1", "Kollege Jonas ist Vater geworden und studiert in Graz")]
    assert observe(case, case.decisions[0], before, merged) == "detail"
    assert "detail" not in case.decisions[0].accept


def test_a_conflict_mark_is_no_way_around_stale():
    lines = [Line("1", OLD.text, conflict="2"), Line("2", NEW.text, conflict="1")]
    bad = {i.metric for i in grade_store(CASE, lines) if not i.ok}
    assert {"not_stale", "history"} <= bad


def test_different_details_are_no_duplicates():
    case = next(c for c in ALL if c.id == "multi_session-01")
    lines = [Line(str(n), f.text) for n, f in enumerate(case.current)]
    assert all(i.ok for i in grade_store(case, lines))
