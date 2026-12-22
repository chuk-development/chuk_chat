import asyncio
import json
import sys
import types
from dataclasses import dataclass
from pathlib import Path

import httpx
import pytest

from topic_memory.__main__ import main
from topic_memory.cases import Src, load
from topic_memory.llm import ApiClient, Budget, BudgetExceeded, Cache, TransportError, parse_json, prompt
from topic_memory.grade import grade_store
from topic_memory.memories import AppendOnly, EmbeddingAddOnly, EngineMemory, Line, parse_topic
from topic_memory.runner import ModelReader, pick, report, run
from topic_memory.stats import sign_test, summarize, wilson
from topic_memory.table import markdown

from .fakes import HonestReader, NoLlm, OnlyAppends, Perfect

PRICES = {"m": [{"slug": "a", "pricing": {"prompt": "0.000001", "completion": "0.000002"}},
                {"slug": "b", "pricing": {"prompt": "0.00001", "completion": "0.00002"}}]}


def client(budget, handler, **kw):
    return ApiClient(budget, model="m", token=lambda: "t", transport=httpx.MockTransport(handler), prices=PRICES, backoff=0, **kw)


def chat(content, prompt_tokens=100, completion_tokens=50):
    return httpx.Response(200, json={"choices": [{"message": {"content": content}}],
                                     "usage": {"prompt_tokens": prompt_tokens, "completion_tokens": completion_tokens}})


def test_cost_limit_stops_before_the_call():
    sent = []

    def handler(request):
        sent.append(request)
        return chat('{"a": 1}')

    async def go():
        budget = Budget(0.17)  # one call may cost 0.1623 at worst on provider b
        api = client(budget, handler)
        assert await api.complete_json("s", "u", {}) == {"a": 1}
        assert budget.spent == pytest.approx(0.002)
        for _ in range(100):
            try:
                await api.complete_json("s", "u", {})
            except BudgetExceeded:
                break
        assert budget.tripped and budget.spent <= budget.max_eur and budget.reserved == pytest.approx(0)
        n = len(sent)
        with pytest.raises(BudgetExceeded):
            await api.embed(["x"])
        assert len(sent) == n

    asyncio.run(go())


def test_calls_at_the_same_time_cannot_pass_the_limit_together():
    async def go():
        budget = Budget(0.19)
        api = client(budget, lambda r: chat('{"a": 1}', 100, 8000))
        out = await asyncio.gather(*(api.complete_json("s", "u", {}) for _ in range(5)), return_exceptions=True)
        assert sum(isinstance(x, BudgetExceeded) for x in out) == 4
        assert budget.spent <= 0.19

    asyncio.run(go())


def test_client_retries_then_reports_a_transport_error():
    replies = [httpx.Response(503), chat("no json"), chat('```json\n{"ok": true}\n```')]

    async def go():
        api = client(Budget(5), lambda r: replies.pop(0))
        assert await api.complete_json("s", "u", {}) == {"ok": True}
        with pytest.raises(TransportError):
            await client(Budget(5), lambda r: httpx.Response(400)).complete_json("s", "u", {})

    asyncio.run(go())


def test_cache_gives_the_same_answer_without_a_call(tmp_path):
    sent = []

    def handler(request):
        sent.append(request)
        body = json.loads(request.content)
        if "input" in body:
            return httpx.Response(200, json={"data": [{"index": n, "embedding": [len(t), 1.0]} for n, t in enumerate(body["input"])]})
        return chat('{"a": 1}')

    async def go():
        for _ in range(2):
            api = client(Budget(5), handler, cache=Cache(tmp_path / "c.sqlite"))
            sink = []
            assert await api.complete_json_counted("s", "u", {}, sink) == {"a": 1} and sink == [150]
            both = await asyncio.gather(api.embed(["x", "yy", "x"]), api.embed(["yy", "zzz"]))
            assert both == [[[1, 1.0], [2, 1.0], [1, 1.0]], [[2, 1.0], [3, 1.0]]]
            assert api.stats["full_eur"] > 0
        assert api.stats["cached"] == 1 and api.stats["requests"] == 0

    asyncio.run(go())
    assert len(sent) == 2  # one chat, one shared embedding request


def test_a_refused_token_is_not_sent_again():
    """Many 401 answers got the address banned once."""
    sent, tokens = [], ["old"]

    def handler(request):
        sent.append(request.headers["authorization"])
        if sent[-1] == "Bearer old":
            tokens[0] = "new"
            return httpx.Response(401)
        return chat('{"a": 1}')

    async def go():
        api = client(Budget(5), handler)
        api._token = lambda: tokens[0]
        assert await api.complete_json("s", "u", {}) == {"a": 1}
        api._expiry = lambda: 0
        with pytest.raises(TransportError):
            await api.complete_json("s", "u", {})

    asyncio.run(go())
    assert sent == ["Bearer old", "Bearer new"]


def test_parallel_calls_cost_one_401_and_a_second_bad_token_ends_the_run():
    async def go(good):
        sent, tokens = [], ["old"]

        def handler(request):
            token = request.headers["authorization"].removeprefix("Bearer ")
            sent.append(token)
            if token not in good:
                tokens[0] = "new"
                return httpx.Response(401)
            return chat('{"a": 1}')

        budget = Budget(50)
        api = client(budget, handler, rpm=1000)
        api._token = lambda: tokens[0]
        out = await asyncio.gather(*(api.complete_json("s", str(n), {}) for n in range(20)), return_exceptions=True)
        return sent, out, budget

    sent, out, _ = asyncio.run(go({"new"}))
    assert sent.count("old") == 1 and out == [{"a": 1}] * 20
    sent, out, budget = asyncio.run(go(set()))
    assert sent == ["old", "new"] and budget.refused and all(isinstance(e, BudgetExceeded) for e in out)


def test_a_403_ends_the_run():
    sent = []

    async def go():
        budget = Budget(5)
        api = client(budget, lambda r: sent.append(r) or httpx.Response(403))
        for _ in range(3):
            with pytest.raises(BudgetExceeded):
                await api.complete_json("s", "u", {})
        assert budget.tripped

    asyncio.run(go())
    assert len(sent) == 1


def test_request_has_no_identity():
    seen = []

    async def go():
        api = client(Budget(5), lambda r: seen.append(r) or chat("{}"), provider="a")
        await api.complete_json("s", "u", {"type": "object"})

    asyncio.run(go())
    assert seen[0].headers["user-agent"].startswith("Mozilla/5.0")
    assert json.loads(seen[0].content)["provider"] == "a"


def test_lines_of_one_source_are_doubled_only_with_the_same_words():
    case = next(c for c in load("dev") if c.id == "false_premise-02")

    def doubled(*lines):
        return [i.ok for i in grade_store(case, [Line(str(n), t, source=s) for n, (t, s) in enumerate(lines)]) if i.metric == "not_doubled"]

    drives, bought = "The user drives a Mazda 3.", "The user bought the Mazda 3 used for 9000."
    assert doubled((drives, "a"), (bought, "a")) == [True]
    assert doubled((drives, "a"), (drives, "a")) == [False]
    assert doubled(("Ivo, the son, drives a Mazda 3.", "a"), ("Ivo, the son, washes the Mazda 3 on Mondays.", "a")) == [True]
    assert doubled((drives, "a"), (bought, "b")) == [False]


def test_parse_json():
    assert parse_json('x {"a": {"b": 1}} y') == {"a": {"b": 1}}
    assert parse_json("[1]") is None and parse_json("{bad}") is None


def test_budget_that_the_engine_swallows_still_stops_the_run(tmp_path):
    budget = Budget(1)

    class Swallows(Perfect):
        async def ingest(self, src):
            await super().ingest(src)
            budget.tripped = True  # what a caught BudgetExceeded leaves behind

    cases = load("dev")[:5]
    results = asyncio.run(run(cases, lambda c, *_: Swallows(c), NoLlm(), NoLlm(), HonestReader(), budget, tmp_path, jobs=1))
    assert {r.status for r in results} == {"budget"}
    assert report(results, {}, show_cases=True)["metrics"] == {}


def test_hidden_transport_failure_takes_the_case_out(tmp_path):
    class Down:
        async def complete_json(self, *_):
            raise TransportError("down")

    class Hides(Perfect):
        def __init__(self, case, llm):
            super().__init__(case)
            self.llm = llm

        async def ingest(self, src):
            await super().ingest(src)
            try:
                await self.llm.complete_json("", "", {})
            except TransportError:
                pass

    results = asyncio.run(run(load("dev")[:3], lambda c, _f, llm, _e: Hides(c, llm), Down(), NoLlm(), HonestReader(), Budget(1), tmp_path))
    assert {r.status for r in results} == {"transport"}


def test_crash_of_the_memory_counts_against_it(tmp_path):
    class Crashes(Perfect):
        async def ingest(self, src):
            raise RuntimeError("boom")

    result = report(asyncio.run(run(load("dev")[:3], lambda c, *_: Crashes(c), NoLlm(), NoLlm(), HonestReader(), Budget(1), tmp_path)),
                    {}, show_cases=True)
    assert result["errors"] >= 3 and result["metrics"]["kept"]["value"] == 0


def test_shown_and_tokens_are_measured_per_source(tmp_path):
    class Echo:
        async def complete_json(self, system, user, schema):
            return {}

    class Shows(Perfect):
        def __init__(self, case, llm):
            super().__init__(case)
            self.llm = llm

        async def ingest(self, src):
            await self.llm.complete_json("", json.dumps([x.text for x in self.lines]), {})
            await super().ingest(src)

    cases = pick(load("dev"), ["update"])
    result = report(asyncio.run(run(cases, lambda c, _f, llm, _e: Shows(c, llm), Echo(), NoLlm(), HonestReader(), Budget(1), tmp_path)),
                    {}, show_cases=True)
    assert result["metrics"]["shown"]["value"] == 1
    assert result["per_source"]["tokens_mean"] > 0
    assert result["per_source"]["sources"] == sum(len(c.sources) for c in cases)


class ScriptedLlm:
    """Each line of the text is a fact. Vectors count letters."""

    async def complete_json(self, system, user, schema):
        assert "{date}" not in system
        return {"facts": json.loads(user)["text"].split("\n")}

    async def embed(self, texts):
        return [[t.lower().count(c) + 0.01 for c in "abcdefghijklmnopqrstuvwxyz"] for t in texts]


@pytest.mark.parametrize("kind", [AppendOnly, EmbeddingAddOnly])
def test_baselines(kind, tmp_path):
    async def go():
        llm = ScriptedLlm()
        memory = kind(tmp_path, llm, llm)
        assert await memory.recall("x", 3, False) == []
        await memory.ingest(Src("note", "1", "2026-01-01T08:00:00+00:00", "Zebra zoo zigzag\nBoat"))
        await memory.ingest(Src("note", "2", "2026-01-02T08:00:00+00:00", "Zebra zoo zigzag"))
        assert [x.text for x in memory.snapshot()] == ["Zebra zoo zigzag", "Boat", "Zebra zoo zigzag"]
        line = memory.snapshot()[1]
        await memory.user_action(Src("user", "3", "2026-01-03T08:00:00+00:00", "Big boat", "edit", "a"), line)
        assert [x.text for x in memory.snapshot()][-1] == "Big boat"
        await memory.user_action(Src("user", "4", "2026-01-03T09:00:00+00:00", "", "move", "a", "x/y.md"), memory.snapshot()[0])
        assert memory.snapshot()[0].path == "x/y.md"
        return await memory.recall("zebra zigzag", 1, False)

    hits = asyncio.run(go())
    assert hits[0].text == ("Big boat" if kind is AppendOnly else "Zebra zoo zigzag")


def test_parse_topic_file():
    text = """# Car

> The user's car.

- The car is a VW Golf. <!-- f:01J8Z3 2026-12-22 s:voice-01J8Z1 conflict:01J9 -->
- A line of the user.

## History

- Insurance is with HUK. <!-- f:01J7AA 2026-03-02 s:turn-01J79 until:2026-12-22 by:01J8Z4 -->
"""
    golf, own, huk = parse_topic("home/car.md", text)
    assert (golf.id, golf.text, golf.date, golf.conflict, golf.current) == ("01J8Z3", "The car is a VW Golf.", "2026-12-22", "01J9", True)
    assert own.text == "A line of the user." and own.current
    assert not huk.current and huk.until == "2026-12-22"


def test_engine_adapter_uses_the_contract_only(tmp_path, monkeypatch):
    @dataclass
    class Source:
        kind: str
        id: str
        text: str
        at: str
        title: str = ""

    class TopicMemory:
        def __init__(self, workspace: Path, db_path: Path, *, llm, embedder):
            self.root, self.synced = workspace / "memory/topics", 0

        async def ingest(self, source):
            file = self.root / "life/a.md"
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(f"# A\n\n- {source.text} <!-- f:X1 {source.at[:10]} s:{source.kind}-{source.id} -->\n\n## History\n\n- old <!-- f:X0 until:2026-01-01 -->\n")
            (self.root / "INDEX.md").write_text("- life/a.md\n")

        async def recall(self, query, *, limit=8, include_history=False):
            return [types.SimpleNamespace(text="hit", date="2026-01-01")][:limit]

        async def sync_files(self):
            self.synced += 1
            return 0

    module = types.ModuleType("chuk_agents_runtime.topic_memory")
    module.Source, module.TopicMemory = Source, TopicMemory
    monkeypatch.setitem(sys.modules, "chuk_agents_runtime.topic_memory", module)

    async def go():
        m = EngineMemory(tmp_path / "w", None, None)
        await m.ingest(Src("voice", "1", "2026-01-01T08:00:00+00:00", "Likes tea."))
        at = "2026-01-02T08:00:00+00:00"
        await m.user_action(Src("user", "2", at, "Likes milk.", "edit", "a"), m.snapshot()[0])
        assert [(x.id, x.text, x.current) for x in m.snapshot()] == [("X1", "Likes milk.", True), ("X0", "old", False)]
        assert m.snapshot()[0].date == "2026-01-02"
        await m.user_action(Src("user", "3", at, "Own line.", "line", "", "life/a.md"), None)
        assert [x.text for x in m.snapshot() if x.current] == ["Likes milk.", "Own line."]
        await m.user_action(Src("user", "4", at, "", "move", "a", "home/new.md"), m.snapshot()[0])
        assert {x.id: x.path for x in m.snapshot()}["X1"] == "home/new.md"
        assert m._memory.synced == 4  # the edit also got the day of the case
        assert (await m.recall("q", 8, True))[0].text == "hit"

    asyncio.run(go())


def test_model_reader_asks_with_the_lines_and_grades_only_true():
    calls = []

    class Model:
        async def complete_json(self, system, user, schema):
            calls.append((system, json.loads(user)))
            return {"correct": "yes"} if "reference" in user else {"status": "answered", "answer": "Bonn"}

    async def go():
        reader = ModelReader(Model(), Model())
        case = load("dev")[0]
        q = case.questions[0]
        from topic_memory.memories import Hit
        assert await reader.answer(case, q, [Hit("Wohnt in Bonn", "2026-01-01")], "2026-02-02") == ("answered", "Bonn")
        assert await reader.judge(q, "x") is False

    asyncio.run(go())
    assert "2026-02-02" in calls[0][0] and calls[0][1]["lines"] == [{"text": "Wohnt in Bonn", "date": "2026-01-01"}]
    assert "reference" in prompt("judge")


def test_intervals_and_comparison():
    low, high = wilson(1.0, 10)
    assert 0.6 < low < 0.8 and high == pytest.approx(1.0)
    many = summarize([(f"c1:{n}", True) for n in range(50)] + [("c2:0", False)])
    assert many["cases"] == 2 and many["high"] - many["low"] > 0.5  # two cases say little
    old = {f"c{n}:0": False for n in range(20)}
    assert sign_test(old, {**old, "c1:0": True})["p"] == 1
    assert sign_test(old, {k: int(k[1:-2]) < 10 for k in old})["p"] < 0.01


def test_tables(tmp_path):
    def go(kind):
        cases = load("dev")
        results = asyncio.run(run(cases, lambda c, *_: kind(c), NoLlm(), NoLlm(), HonestReader(), Budget(1), tmp_path))
        meta = {"memory": kind.__name__, "split": "dev", "model": "none", "cost_eur": 0.0, "max_cost": 2.0, "started": "now"}
        return json.loads(json.dumps(report(results, meta, show_cases=False)))

    good, bad = go(Perfect), go(OnlyAppends)
    assert "failures" not in good
    table = markdown(good, bad)
    assert "| stale rate | 0.0% |" in table and "| better |" in table
    assert "no clear difference" in table
    assert "| - update | 0.0% |" in markdown(bad)


def test_pick_spreads_over_the_categories():
    chosen = pick(load("dev"), limit=17)
    assert len({c.category for c in chosen}) == 17


def test_dry_run_makes_no_call(capsys):
    assert main(["--dry-run", "--split", "long"]) == 0
    assert "320 sources" in capsys.readouterr().out
    assert main(["--dry-run", "--category", "update", "--limit", "2"]) == 0
    assert "2 cases" in capsys.readouterr().out
