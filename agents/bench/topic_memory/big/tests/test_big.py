"""The large test with fakes behind its real clients, runtime and engine."""

import json
import threading
from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace

import httpx
import pytest

from topic_memory.big import build as building
from topic_memory.big import corpora, run, world
from topic_memory.big.agent import run_loop
from topic_memory.big.arms import Arms
from topic_memory.big.embeds import Embedder, VectorCache
from topic_memory.big.melious import BASE_URL, CallFailed, Key, Ledger, Melious, SafeCache, Stop
from topic_memory.big.report import render
from topic_memory.match import matches

from .fakes import FakeAccount, FakePlan, Session

SECRET = "sk-mel-very-secret"


def plan_client(folder, plan, **more):
    more = {"backoff": 0.0, "log": lambda _t: None, "run": "t", **more}
    return Melious(Key(SECRET), Ledger(folder / "ledger.sqlite"), SafeCache(folder / "chat.sqlite"), transport=httpx.MockTransport(plan), **more)


def account(folder, fake, **more):
    from chuk_agents_runtime.route_guard import RouteGuard

    return Embedder(VectorCache(folder / "vectors.sqlite"), Ledger(folder / "ledger.sqlite"), session=Session(), guard=RouteGuard(),
                    transport=httpx.MockTransport(fake), pace=0, gather=0.005, **more)


# -- the key and the plan ----------------------------------------------------------


def test_key_file_is_read_once_and_never_shown(tmp_path):
    file = tmp_path / "key"
    file.write_text(SECRET + "\n")
    key = Key.load(file)
    file.unlink()
    assert key.header() == {"Authorization": f"Bearer {SECRET}"} and SECRET not in repr(key) + str(vars(key).keys())
    for bad in ("", "A=b c", "one\ntwo"):
        file.write_text(bad)
        with pytest.raises(SystemExit) as error:
            Key.load(file)
        assert "key file" in str(error.value) and (not bad or bad not in str(error.value))
    with pytest.raises(SystemExit, match="can not be read"):
        Key.load(tmp_path / "none")


def test_requests_look_like_a_browser_and_hold_no_name(tmp_path):
    plan = FakePlan()
    plan_client(tmp_path, plan).ask({"messages": [{"role": "user", "content": "x"}]})
    head = plan.headers[0]
    assert head["user-agent"].startswith("Mozilla/5.0") and "chuk" not in str(head).lower()
    assert plan.bodies[0]["model"] == "deepseek-v4.1-flash-1214"
    with pytest.raises(SystemExit):
        plan_client(tmp_path, plan, model="kimi-k3")


@pytest.mark.parametrize("paid", ["credits", ""])
def test_an_answer_that_costs_money_ends_the_run(tmp_path, paid):
    plan = FakePlan(paid=paid)
    client = plan_client(tmp_path, plan)
    with pytest.raises(Stop, match="not paid with energy"):
        client.ask({"messages": []})
    with pytest.raises(Stop):
        client.ask({"messages": [1]})
    assert len(plan.bodies) == 1


@pytest.mark.parametrize(("status", "text"), [(401, "bad key " + SECRET), (403, "no"), (429, '{"code": "billing_insufficient_balance"}')])
def test_refusals_end_the_run_without_the_key_in_the_error(tmp_path, status, text):
    plan = FakePlan(broken=lambda n, b: httpx.Response(status, text=text))
    with pytest.raises(Stop) as error:
        plan_client(tmp_path, plan).ask({"messages": []})
    assert SECRET not in str(error.value) and len(plan.bodies) == 1


def test_rate_limit_and_outage_are_tried_again(tmp_path):
    plan = FakePlan(broken=lambda n, b: httpx.Response(429, text="slow down") if n == 1 else httpx.Response(502) if n == 2 else None)
    client = plan_client(tmp_path, plan)
    assert client.ask({"messages": [{"role": "user", "content": "x"}], "tools": [], "tool_choice": "none"})["message"]["content"]
    assert client.stats["rate_limited"] == 1 and len(plan.bodies) == 3
    dead = plan_client(tmp_path, FakePlan(broken=lambda n, b: httpx.Response(500)))
    with pytest.raises(CallFailed):
        dead.ask({"messages": [2]})
    assert not dead.stopped


def test_the_energy_limit_holds_with_many_calls_and_after_a_restart(tmp_path):
    plan = FakePlan(energy=50)

    def ask(client, n):
        try:
            return client.ask({"messages": [{"role": "user", "content": str(n)}], "tools": [], "tool_choice": "none"})
        except Stop:
            return None

    client = plan_client(tmp_path, plan, max_energy=1_000)
    with ThreadPoolExecutor(16) as pool:
        done = list(pool.map(lambda n: ask(client, n), range(60)))
    assert client.stopped and client.spent <= 1_000 and 5 < sum(d is not None for d in done) < 21 and plan.most <= 8
    again = plan_client(tmp_path, plan, max_energy=1_000)
    assert again.spent == client.spent


def test_embeddings_share_calls_and_stop_at_a_403_and_at_the_limit(tmp_path):
    fake = FakeAccount()
    embedder = account(tmp_path, fake)
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(lambda n: embedder.vectors([f"text {n}", "common"]), range(40)))
    assert fake.texts == 41 and fake.calls < 20
    assert len(embedder.vectors(["common"])[0]) == 1024 and fake.texts == 41
    halted = []
    closed = account(tmp_path, FakeAccount(403), halt=lambda why: halted.append(why) or Stop(why))
    for text in ("new one", "new two"):
        with pytest.raises(Stop):
            closed.vectors([text])
    assert closed.calls == 1 and halted and closed.stopped
    with pytest.raises(Stop, match="limit"):
        account(tmp_path, fake, max_eur=0.0).vectors(["dear"])


def test_energy_is_read_from_any_likely_form():
    from topic_memory.big.melious import energy_of

    assert energy_of({"paid_with": "energy", "energy": 7}) == 7 == energy_of({"paid_with": "energy", "energy_cost": {"energy_total": 7.0}})
    assert energy_of({"energy": "1.509", "credits": "0.0001509", "paid_with": "energy"}) == 1.509  # a real answer
    assert energy_of({"paid_with": "energy", "total": 0.0012, "currency": "EUR"}) == pytest.approx(12)
    assert energy_of({"paid_with": "energy"}, {"prompt_tokens": 9_000, "completion_tokens": 250}) == 10


# -- the memories ---------------------------------------------------------------------


def test_worlds_have_their_size_and_the_same_questions():
    small, large = world.corpus(1_000), world.corpus(5_000)
    again = world.corpus(1_000)
    assert small.base == again.base and small.questions == again.questions and small.sources == again.sources
    assert [q.q for q in small.questions] == [q.q for q in large.questions] and len(small.questions) > 300
    ids = {f.id for f in small.base}
    assert ids < {f.id for f in large.base} and 950 < len(small.base) <= 1_000 and 4_950 < len(large.base) <= 5_000
    for q in small.questions:
        assert q.grade == "unknown" or matches(q.match, q.answer), q
        for g in q.gold:
            assert g.id in ids or matches(g.match, g.text), g
    told = "\n".join(s.text for s in small.sources)
    for q in small.questions:
        if q.via == "ingest" and q.kind in ("single", "now"):
            assert q.answer.split()[-1] in told
    # What is told now is not in the files before.
    texts = {f.text for f in small.base}
    for q in small.questions:
        if q.kind == "now" and q.via == "ingest":
            assert q.gold[0].text not in texts


def test_notes_and_files_hold_what_is_asked():
    for corpus in (corpora.notes(), corpora.files()):
        text = "\n".join([*(s.text for s in corpus.sources), *corpus.files.values()])
        assert len(corpus.questions) > 300
        for q in corpus.questions:
            if q.grade == "match" and q.kind not in ("when", "collect"):
                assert q.answer in text, q
    assert 100 <= sum(map(len, corpora.files().files.values())) / 2_500 <= 200


# -- the whole way ------------------------------------------------------------------------


@pytest.fixture
def quick(monkeypatch):
    monkeypatch.setattr(building, "POLL_SECONDS", 0.05)
    monkeypatch.setattr(building, "OUTAGE_SECONDS", 0.05)


def small_corpora():
    base = world.corpus(1_000)
    middle = replace(world.corpus(1_200), name="world-1200")
    large = replace(world.corpus(1_500), name="world-1500")
    files = corpora.files(german=4, english=1)
    out = [base, middle, large, corpora.notes(count=4), files]
    for c in out:
        c.questions = run._spread(c.questions)[:14]
    return {c.name: c for c in out}


def talk_file(folder):
    item = {
        "sample_id": "conv-1", "conversation": {
            "speaker_a": "Ann", "speaker_b": "Bob",
            "session_1_date_time": "1:56 pm on 8 May, 2023", "session_1": [
                {"speaker": "Ann", "dia_id": "D1:1", "text": "I adopted a grey parrot called Rio last week."},
                {"speaker": "Bob", "dia_id": "D1:2", "text": "My brother moved to Oslo for his new job."}],
            "session_2_date_time": "9:00 am on 1 June, 2023", "session_2": [
                {"speaker": "Ann", "dia_id": "D2:1", "text": "The parrot broke my favourite blue vase."}]},
        "qa": [
            {"question": "What is the parrot of Ann called?", "answer": "Rio", "evidence": ["D1:1"], "category": 4},
            {"question": "Where did the brother of Bob move?", "answer": "Oslo", "evidence": ["D1:2"], "category": 1},
            {"question": "Which car does Ann drive?", "adversarial_answer": "a Volvo", "evidence": ["D1:1"], "category": 5}]}
    file = folder / "talk.json"
    file.write_text(json.dumps([item]))
    return file


def make(folder, plan, fake, **more):
    all_ = small_corpora()
    talks, ids = corpora.locomo(talk_file(folder))
    all_ |= {c.name: c for c in talks}
    order = [(talks[0].name, i) for i in ids]
    client = plan_client(folder, plan, **more)
    embedder = account(folder, fake, halt=client.halt)
    logs = []
    runner = run.Runner(folder / "run", client, embedder, all_, meta={"engine": "x"}, log=logs.append, outage_seconds=0.01, workers=8)
    return runner, client, embedder, run.plan(all_, order), run.smoke_stage(all_, order), logs


def test_the_whole_run_with_a_stop_in_the_middle(tmp_path, quick):
    plan, fake = FakePlan(), FakeAccount()
    # 1. The energy ends in the middle.
    runner, client, embedder, stages, smoke, logs = make(tmp_path, plan, fake, max_energy=420)
    assert run.drive(runner, client, embedder, stages, smoke) == run.EXIT["stopped"], "\n".join(logs)
    half = len(runner.results.rows)
    assert client.spent <= 420
    # 2. The same command goes on.
    runner, client, embedder, stages, smoke, logs = make(tmp_path, plan, fake, max_energy=1e6)
    code = run.drive(runner, client, embedder, stages, smoke)
    assert code == 0, "\n".join(logs)
    rows = list(runner.results.rows.values())
    keys = {j.key for s in stages for j in s.jobs}
    assert keys <= set(runner.results.rows) and len(rows) > half
    assert [s.name for s in stages] == ["world-1500", "locomo-first", "notes", "files", "world-1000", "repeats", "world-1200"]
    engine = [r for r in rows if r["arm"] == "engine" and r["corpus"].startswith("world")]
    assert sum(r["ok"] for r in engine) > len(engine) / 2
    assert all(r["model"] == client.model and r["calls"] for r in rows)
    assert {r["reason"] for r in rows if not r["ok"]} <= {"not stored", "not found", "read wrong", "invented"}
    talk = {(r["arm"], r["reference"]): r for r in rows if r["corpus"] == "locomo-conv-1" and not r["repeat"]}
    assert talk["engine", "Rio"]["ok"] and talk["engine", "Rio"]["seen"] == [True] == talk["engine", "Rio"]["stored"]
    text = render(runner.folder)
    assert "Memory with tools" in text and "## Why answers are wrong" in text and client.model in text
    assert SECRET not in text + "".join(logs) + "".join(p.read_text(errors="replace") for p in runner.folder.glob("*.json*"))
    # 3. All is there: a third start asks nothing but its first call.
    n = len(plan.bodies)
    runner, client, embedder, stages, smoke, logs = make(tmp_path, plan, fake, max_energy=1e6)
    assert run.drive(runner, client, embedder, stages, smoke) == 0 and len(plan.bodies) == n + 1


def test_a_bad_smoke_run_stops_before_the_large_part(tmp_path, quick):
    def always_wrong(_n, body):
        if "tools" in body:
            return httpx.Response(200, json={"model": body["model"], "choices": [{"message": {"content": "I do not know."}}],
                                             "billing_cost": {"paid_with": "energy", "energy": 1}})

    runner, client, embedder, stages, smoke, logs = make(tmp_path, FakePlan(broken=always_wrong), FakeAccount())
    assert run.drive(runner, client, embedder, stages, smoke) == run.EXIT["smoke"]
    assert any("never used a tool" in t for t in logs) and len(runner.results.rows) == len(smoke.jobs)


def test_a_403_of_the_account_ends_the_run_at_once(tmp_path, quick):
    fake = FakeAccount(403)
    runner, client, embedder, stages, smoke, _ = make(tmp_path, FakePlan(), fake)
    assert run.drive(runner, client, embedder, stages, smoke) == run.EXIT["stopped"] and fake.calls == 1


# -- the loop ---------------------------------------------------------------------------------


def test_the_ai_has_only_read_tools_and_at_most_eight_calls(tmp_path, quick):
    plan = FakePlan()
    client, embedder = plan_client(tmp_path, plan), account(tmp_path, FakeAccount())
    corpus = small_corpora()["world-1000"]
    built = building.build(corpus, tmp_path / "m", client, embedder, log=lambda _t: None)
    arms = Arms(built, embedder)
    names = {arm: set(arms.session(arm).names) for arm in run.ARMS}
    assert {"memory_search", "memory_topic"} <= names["engine"] and not names["engine"] & {"memory_add", "memory_fix", "memory_ingest_files"}
    assert names["embed"] == {"memory_search", "read_tool_result"} and "read_file" in names["files"]

    class Greedy:
        """Always wants two more searches."""

        def __init__(self):
            self.n = 0

        def ask(self, body, salt=""):
            self.n += 1
            stop = body["tool_choice"] == "none"
            calls = [{"id": f"{self.n}-{i}", "function": {"name": "memory_topic", "arguments": '{"path": "../../x"}'}} for i in range(2)]
            calls[1]["function"]["arguments"] = "{"
            return {"message": {"content": "done"} if stop else {"content": "", "tool_calls": calls}, "seconds": 1, "in": 1, "out": 1, "model": "m"}

    out = run_loop(Greedy(), arms.session("engine"), "x?", "2026-12-01")
    assert len(out["calls"]) == 8 and out["limit_hit"] and out["answer"] == "done"
    files = arms.session("files")
    assert '"no such file"' in files.dispatch("read_file", {"path": "../../../m/done.json"})[0]
    assert "no such tool" in arms.session("engine").dispatch("memory_add", {"text": "x"})[0]
    built.service.stop()


def test_supervisor_starts_a_dead_worker_again(tmp_path):
    import os

    counter = tmp_path / "n"
    counter.write_text("0")
    logs = []
    code = run.supervise(logs.append, restarts=3, pause=0)
    if code is None:  # The child: it dies twice and then ends well.
        n = int(counter.read_text()) + 1
        counter.write_text(str(n))
        os._exit(1 if n < 3 else 2)
    assert code == 2 and counter.read_text() == "3" and len(logs) == 4
    assert threading.active_count() >= 1
