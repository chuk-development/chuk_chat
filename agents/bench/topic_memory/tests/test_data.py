from collections import Counter

import pytest

from topic_memory.authoring.build import build
from topic_memory.cases import CATEGORIES, DATA, SPLITS, dump, load, problems
from topic_memory.long_scenario import generate
from topic_memory.match import matches

from .fakes import right_answer


def test_files_are_up_to_date():
    for split, cases in build().items():
        assert (DATA / f"{split}.jsonl").read_text(encoding="utf-8") == dump(cases), "run topic_memory.authoring.build"


def test_size_split_and_languages():
    dev, held = load("dev"), load("held_out")
    total = len(dev) + len(held)
    assert total >= 150
    assert 0.55 <= len(dev) / total <= 0.65
    for cases in (dev, held):
        assert set(Counter(c.category for c in cases)) == set(CATEGORIES)
        langs = Counter(c.lang for c in cases)
        assert min(langs["de"], langs["en"]) >= 0.25 * len(cases)
    assert not {c.id for c in dev} & {c.id for c in held}
    texts = [{s.text for c in cases for s in c.sources if s.text} for cases in (dev, held)]
    assert not texts[0] & texts[1]


@pytest.mark.parametrize("split", SPLITS)
def test_labels_are_consistent(split):
    for case in load(split):
        assert problems(case) == []
        for q in case.questions:
            if q.grade == "match":
                assert matches(q.match, right_answer(q.match)), (case.id, q.q)


@pytest.mark.parametrize("seed", [1, 7, 99])
def test_long_scenario(seed):
    case = generate(seed)
    assert dump([case]) == dump([generate(seed)])
    assert dump([case]) != dump([generate(seed + 1)])
    assert problems(case) == []
    assert len(case.sources) >= 300
    first, last = min(s.at for s in case.sources), max(s.at for s in case.sources)
    assert (int(last[5:7]) - int(first[5:7])) >= 6
    changes = Counter(d.target.split("-")[0] for d in case.decisions if d.accept == ["replace"] and not d.late)
    assert max(changes.values()) >= 2
    # Each fact stands in the source that states it, and every text carries
    # only the facts that it should.
    for d in case.decisions:
        fact = case.facts[d.claim or d.target]
        assert matches(fact.match, case.sources[d.source - 1].text)
    for f in case.facts.values():
        assert [g.id for g in case.facts.values() if matches(g.match, f.text)] == [f.id]


def test_long_scenario_restates_only_what_holds():
    case = generate()
    now = {}
    for d in case.decisions:
        if d.accept == ["same"]:
            assert now[d.target.rsplit("-", 1)[0]] == d.target
        elif not d.late and not d.claim.startswith("event"):
            now[d.claim.rsplit("-", 1)[0]] = d.claim
