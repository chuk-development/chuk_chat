import asyncio
import json

import pytest

from topic_memory import pages, plan
from topic_memory.cases import load, problems
from topic_memory.llm import Budget, TransportError
from topic_memory.match import matches
from topic_memory.runner import Store, report, run

from .fakes import HonestReader, NoLlm, Perfect


@pytest.fixture
def home(tmp_path, monkeypatch):
    monkeypatch.setattr(plan, "FOLDER", tmp_path / "plan")
    monkeypatch.setattr(plan, "RESULTS", tmp_path)
    return tmp_path


class Scripted(plan.Plan):
    """Steps that end with the codes of ``script`` and cost 0.10 EUR each."""

    script: list[int] = []
    ran: list[str] = []

    def run(self, step):
        self.ran.append(step.name)
        (plan.RESULTS / f"plan-{step.name}.json").write_text(json.dumps({"meta": {"cost_eur": 0.1}}))
        return self.script.pop(0) if self.script else 0


def start(script, max_cost=8.0):
    Scripted.script, Scripted.ran = list(script), []
    one = Scripted("dev", max_cost)
    return one.go(), Scripted.ran, one


def test_the_plan_goes_on_where_it_stopped(home):
    names = [s.name for s in plan.steps("dev")]
    code, ran, _ = start([0, 4])
    assert (code, ran) == (4, names[:2])
    code, ran, one = start([3, 0, 3, 3, 3])
    assert code == 0 and ran[:5] == [names[1], names[1], names[2], names[2], names[2]]
    assert one.state[names[2]]["incomplete"] and "incomplete" not in one.state[names[1]]
    assert one.spent() == pytest.approx(0.1 * (len(names) + 1 + 1 + 2), abs=0.11)
    assert start([])[1] == []


def test_the_plan_stops_at_the_cost_and_at_a_broken_step(home):
    code, ran, _ = start([], max_cost=0.25)
    assert code == 2 and len(ran) == 2
    assert start([1, 1, 1])[0] == 1


def test_all_memories_of_a_stage_see_the_same_cases():
    for stage in ("dev", "final"):
        chosen = {tuple(a for a in s.args if a in ("dev", "held_out", str(plan.DEV_CASES)))
                  for s in plan.steps(stage) if s.name.startswith(("dev-", "final-")) and "--model" not in s.args}
        assert len(chosen) == 1


def test_a_stopped_run_keeps_its_cases(tmp_path):
    cases, made = load("dev")[:4], []

    def go(broken, stamp="a"):
        class Sometimes(Perfect):
            async def ingest(self, src):
                if self.case.id == broken:
                    raise TransportError("down")
                await super().ingest(src)

        def make(case, *_):
            made.append(case.id)
            return Sometimes(case)

        made.clear()
        store = Store(tmp_path / "x.cases.jsonl", stamp)
        return asyncio.run(run(cases, make, NoLlm(), NoLlm(), HonestReader(), Budget(1), tmp_path / "w", store=store))

    first = go(cases[1].id)
    assert [r.status for r in first].count("transport") == 1 and len(made) == 4
    second = go("")
    assert made == [cases[1].id] and {r.status for r in second} == {"done"}
    whole = go("", stamp="other")
    assert len(made) == 4  # Another engine: nothing old is used.
    assert report(second, {}, show_cases=True)["metrics"] == report(whole, {}, show_cases=True)["metrics"]


def test_pages_have_their_size_and_unique_facts():
    case = pages.generate(20)
    assert problems(case) == [] and 45_000 < sum(len(s.text) for s in case.sources) < 60_000
    text = "\n".join(s.text for s in case.sources)
    assert len(case.current) > 200 and all(f.text in text for f in case.current)
    assert all(sum(matches(g.match, f.text) for g in case.current) == 1 for f in case.current[:50])
    assert len({f.text for f in case.current}) == len(case.current)
