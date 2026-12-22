"""The one-time takeover of the old memories, what stays forgotten, and the
lines that the agent writes itself. All on fakes."""

from __future__ import annotations

import asyncio
import time
from types import SimpleNamespace

import pytest

from chuk_agents_runtime import LocalEnvironment, MockModelClient, build_runtime, tool_call_response, topic_service
from chuk_agents_runtime import topic_takeover as takeover
from chuk_agents_runtime.mcp_client import ForwardedConnectorStore
from chuk_agents_runtime.topic_memory import Source

from test_topic_memory_kit import ScriptLlm
from test_topic_service import Rig, note, until


def row(n: int, text: str, day: str = "2026-01-05", tags=(), kind: str = "world") -> dict:
    return {"id": f"u{n}", "text": text, "mentioned_at": f"{day}T10:00:00+00:00", "tags": list(tags), "fact_type": kind}


class OldApi:
    def __init__(self, rows):
        self.rows, self.waiting, self.fail, self.deleted = rows, 0, False, []

    def list_banks(self, **_):
        return [self.bank]

    def list_memories(self, bank, *, limit, offset=0, fact_type=None):
        if self.fail:
            raise ConnectionError("down")
        return [r for r in self.rows if r["fact_type"] == fact_type][offset : offset + limit]

    def pending_operations(self, bank):
        self.waiting -= 1
        return max(0, self.waiting)

    def recall(self, bank, query, **_):
        return self.rows

    def list_documents(self, bank, *, tags, limit):
        return [] if self.deleted else [{"id": "d1"}]

    def delete_document(self, bank, ident):
        self.deleted.append(ident)


class OldService:
    """Stands in for the Hindsight sidecar."""

    def __init__(self, home, rows):
        self.settings = SimpleNamespace(data_dir=home / "hindsight")
        (home / "hindsight" / "pg0").mkdir(parents=True)
        self._api, self.ready, self.stops, self.starts = OldApi(rows), True, 0, 0
        self.state = "ready"

    def wait_ready(self, timeout):
        self.starts += timeout > 0
        return self.ready

    def api(self):
        return self._api if self.ready else None

    def recall_ticket(self):
        return ""

    def stop(self, *_):
        self.stops += 1


class OldRig(Rig):
    def __init__(self, tmp_path, rows=()):
        self.known: set[str] | None = None
        self.lines: list[str] = []
        self.old = OldService(tmp_path / "home", list(rows))
        super().__init__(tmp_path)

    def start(self, **options):
        super().start(
            old_service=lambda: self.old, connectors=lambda: self.known, logger_fn=self.lines.append, **options)
        self.old._api.bank = self.service._bank(self.work).id
        return self.service

    def record(self) -> dict:
        return self.service._bank(self.work).old

    def taken(self) -> bool:
        bank = self.service._bank(self.work)
        return not bank.old["open"] and not bank.spool.items and self.pending() == 0


@pytest.fixture
def make(tmp_path, monkeypatch):
    monkeypatch.setattr(topic_service, "PUSH_SECONDS", 0.05)
    rigs = []

    def build(rows=()):
        rigs.append(OldRig(tmp_path, rows))
        return rigs[-1]

    yield build
    for rig in rigs:
        rig.service.stop()


async def _never(_kind, _data):
    await asyncio.sleep(3600)


# -- the takeover ---------------------------------------------------------------------


def test_the_old_stores_are_taken_over_once(make):
    rig = make([row(1, "The user has a dog."), row(2, "The user likes jazz.", "2025-03-01"),
                row(3, "The user has a dog, says the summary.", kind="observation")])
    (rig.work / "memory/legacy").mkdir(parents=True)
    (rig.work / "memory/imported_notes.md").write_text(
        "# Imported\n\n## Imported from ChatGPT, 2026-02-03\n\n- The user grew up in Bonn.\n")
    (rig.work / "memory/legacy/user_notes.md").write_text(
        "- 2025-05-06 (note, user): The user rows on Sundays.\n- 2025-05-07 (candidate, auto): The user is a pilot.\n")
    rig.service.register(rig.work)
    until(rig.taken)
    found = {f.text: f.date for f in rig.service.call(rig.work, lambda m: m.topic("life/notes").facts)}
    assert found == {
        "The user has a dog.": "2026-01-05", "The user likes jazz.": "2025-03-01",
        "The user grew up in Bonn.": "2026-02-03", "The user rows on Sundays.": "2025-05-06",
    }
    assert rig.service.import_progress(rig.work) == {"total": 4, "done": 4, "failed": 0}
    until(lambda: rig.old.stops)  # The sidecar ran for this only.
    assert len(rig.old._api.rows) == 3 and (rig.work / "memory/imported_notes.md").exists()

    calls = len(rig.llm.calls)
    rig.service.stop()
    rig.start()
    rig.service.register(rig.work)
    until(rig.taken)
    time.sleep(0.2)
    assert len(rig.llm.calls) == calls and rig.old.starts == 1


def test_it_goes_on_after_a_stop(make):
    rig = make([row(n, f"The user has the thing number{n}.") for n in range(60)])

    async def stop_late(_kind, _data):
        if len(rig.service._bank(rig.work).memory.tree()) and rig.record()["next"] > topic_service.OLD_SLICE:
            await asyncio.sleep(3600)

    rig.llm.hook = stop_late
    rig.service.register(rig.work)
    until(lambda: rig.record()["next"] > topic_service.OLD_SLICE)
    progress = rig.service.import_progress(rig.work)
    assert progress["total"] == 60 and progress["done"] < 60
    assert rig.service.tick() == 0  # No upkeep beside it.
    rig.service.stop()
    rig.llm.hook = None
    rig.start()
    until(rig.taken)
    assert len(rig.facts()) == 60 and rig.old.starts == 1


def test_a_store_that_can_not_be_read_is_tried_at_the_next_start(make):
    rig = make([row(1, "The user has a dog.")])
    rig.old.ready = False
    rig.service.register(rig.work)
    until(lambda: any("could not read the old memory (hindsight)" in line for line in rig.lines))
    until(lambda: rig.record()["open"] == ["hindsight"])
    rig.service.observe(rig.work, note("n1", "The user lives in Kiel."))
    until(lambda: rig.facts() == ["The user lives in Kiel."])
    rig.service.stop()
    rig.old.ready = True
    rig.start()
    until(rig.taken)
    assert sorted(rig.facts()) == ["The user has a dog.", "The user lives in Kiel."]


def test_it_waits_for_turns_that_the_sidecar_still_works_on(make):
    rig = make([row(1, "The user has a dog.")])
    rig.old._api.waiting = 3
    rig.service.register(rig.work)
    until(rig.taken)
    assert rig.facts() == ["The user has a dog."] and rig.old.starts == 3


def test_mem0_is_read_by_the_sandboxed_reader(make, monkeypatch):
    from chuk_agents_runtime import memory_hindsight

    rig = make()
    (rig.work / "memory/qdrant").mkdir(parents=True)
    monkeypatch.setattr(memory_hindsight, "read_mem0_facts", lambda folder, name: [
        {"id": "a1", "text": "The user has a boat.", "created_at": "2025-01-02T00:00:00"}])
    rig.service.register(rig.work)
    until(rig.taken)
    assert rig.facts() == ["The user has a boat."] and (rig.work / "memory/qdrant").is_dir()


def test_files_of_the_user_come_between(make):
    rig = make([row(n, f"The user has the thing number{n}.") for n in range(60)])
    rig.llm.hook = _never
    rig.service.register(rig.work)
    until(lambda: rig.llm.calls)
    (rig.work / "me.md").write_text("The user lives in Kiel.")
    assert rig.store().ingest_files(["me.md"])["ok"]
    until(lambda: rig.state() == "filing")
    assert rig.service.import_progress(rig.work)["total"] == 61
    rig.service.stop()
    rig.llm.hook = None
    rig.start()
    until(lambda: rig.state() == "done")
    status = rig.service.files_status(rig.work)
    assert status["facts"]["new"] == 1 and status["documents"] == {"total": 1, "done": 1, "failed": 0, "unchanged": 0}
    until(rig.taken)


# -- recall in the meantime ----------------------------------------------------------------


def test_recall_covers_what_is_not_filed_yet(make):
    rig = make([row(1, "The user has a dog named Rex.")])
    rig.llm.hook = _never
    rig.service.register(rig.work)
    until(lambda: rig.service._bank(rig.work).spool.items)
    rig.service._bank(rig.work).old["next"] = 0  # As if its slice had not started.
    [message] = rig.store().recall_messages("Has the user a dog named Rex?")
    assert "- The user has a dog named Rex. (earlier memory, 2026-01-05)" in message["content"]
    assert rig.service.recall(rig.work, "Has the user a dog named Rex?", old=False) == []


def test_recall_asks_the_old_store_until_it_is_read(make, monkeypatch):
    rig = make([row(1, "The user has a dog named Rex."), row(2, "The user got mail from Rex.", tags=["connector:gmail"])])
    rig.known = {"slack"}
    monkeypatch.setattr(topic_service.takeover, "read_hindsight", lambda *_a, **_k: time.sleep(1.5) or ([], True))
    rig.service.register(rig.work)
    until(lambda: rig.record()["open"] == ["hindsight"])
    assert [f.text for f in rig.service.recall(rig.work, "Has the user a dog?")] == ["The user has a dog named Rex."]


# -- corrected, forgotten, disconnected --------------------------------------------------------


def test_what_the_user_corrected_or_forgot_does_not_come_back(make):
    rig = make([row(1, "The user has a dog."), row(2, "The user drives a red Golf."), row(3, "The user likes jazz.")])
    rig.old.ready = False
    rig.service.register(rig.work)
    until(lambda: rig.record()["open"] == ["hindsight"])
    rig.service.observe(rig.work, note("n1", "The user has a dog. The user drives a red Golf."))
    until(lambda: len(rig.facts()) == 2)
    store = rig.store()
    ids = {f["text"]: f["id"] for f in store.topic("life/notes")["facts"]}
    assert store.fix(ids["The user has a dog."], "forget")["ok"]
    assert store.fix(ids["The user drives a red Golf."], "correct", "The user drives a blue Polo.")["ok"]
    rig.service.stop()
    # No text of what is gone, only hashed words and a vector.
    record = next(rig.service.folder.glob("*.json")).read_text()
    assert "dog" not in record and rig.record()["marks"]

    rig.old.ready = True
    rig.start()
    until(rig.taken)
    assert sorted(rig.facts()) == ["The user drives a blue Polo.", "The user likes jazz."]
    assert rig.record()["marks"] == []


def test_forget_reaches_the_spool_and_the_sources_in_work(make):
    rig = make([row(n, f"The user has the thing number{n}.", f"2026-01-{n + 1:02}") for n in range(28)]
               + [row(90, "The user has a dog named Rex.", "2026-02-01"), row(91, "The user has a dog.", "2025-01-01")])
    gate = {"open": False}

    async def wait(_kind, _data):
        while not gate["open"]:
            await asyncio.sleep(0.01)

    rig.old.ready = False
    rig.service.observe(rig.work, note("n1", "The user has a dog."))
    until(lambda: rig.record()["open"] == ["hindsight"] and rig.facts())
    rig.service.stop()
    rig.old.ready, rig.llm.hook = True, wait
    rig.start()
    # The old one about the dog from 2025 is in the first slice, Rex is not.
    until(lambda: rig.record()["next"] == topic_service.OLD_SLICE)
    [fact] = [f for f in rig.store().topic("life/notes")["facts"] if f["text"] == "The user has a dog."]
    assert rig.store().fix(fact["id"], "forget")["ok"]
    gate["open"] = True
    until(rig.taken)
    # Rex goes too: who has a dog named Rex has a dog.
    assert not [t for t in rig.facts() if "number" not in t] and len(rig.facts()) == 28 and not [t for t in rig.facts() if "dog" in t]
    assert "forgotten" not in rig.service._bank(rig.work).record or not rig.service._bank(rig.work).record["forgotten"]


def test_an_old_memory_that_is_not_filed_can_be_forgotten(make):
    rig = make([row(n, f"The user has the thing number{n}.", f"2026-01-{n + 1:02}") for n in range(28)]
               + [row(90, "The user keeps bees.", "2026-02-01")])
    rig.llm.hook = _never
    rig.service.register(rig.work)
    until(lambda: rig.record()["next"] == topic_service.OLD_SLICE)
    store = rig.store()
    [hit] = [r for r in store.search("The user keeps bees")["results"] if "bees" in r["text"]]
    assert hit["id"] == "old-h-u90" and store.fix(hit["id"], "forget")["ok"]
    assert not [r for r in store.search("The user keeps bees")["results"] if "bees" in r["text"]]
    rig.service.stop()
    assert "bees" not in "".join(p.read_text() for p in rig.service.folder.glob("*.json"))


def test_a_disconnected_connector_teaches_nothing(make):
    rig = make([row(1, "The user got a bill.", tags=["connector:gmail"]), row(2, "The user met Ben.", tags=["connector:slack"]),
                row(3, "The user has a dog.")])
    rig.known = {"slack"}
    rig.service.register(rig.work)
    until(rig.taken)
    assert sorted(rig.facts()) == ["The user has a dog.", "The user met Ben."]
    rig.service.purge_connectors(["slack"])
    until(lambda: rig.facts() == ["The user has a dog."])
    until(lambda: rig.old._api.deleted == ["d1"])
    assert "Ben" not in "".join(p.read_text() for p in rig.work.glob("memory/**/*.md"))


def test_the_names_of_the_connectors(tmp_path):
    store = ForwardedConnectorStore(SimpleNamespace(_key=None))
    assert store.names() is None
    store.put("a", [{"name": "Gmail"}])
    store.put("b", [])
    assert store.names() == {topic_service.connector_tag("Gmail").removeprefix("connector:")}


def test_marks_know_other_words():
    import numpy as np

    near = np.array([1, 0.1], dtype=np.float16)
    near = (near / np.linalg.norm(near)).astype(np.float16).tobytes()
    far = np.array([0, 1], dtype=np.float16).tobytes()
    gone = takeover.mark("The user has a dog.", near, "s")
    assert takeover.matches(gone, "Der Nutzer besitzt einen Hund.", near, "s")
    assert not takeover.matches(gone, "The user lives in Kiel.", far, "s")
    assert not takeover.matches(gone, "The dog of Anna is very ill since Monday.", far, "s")
    assert takeover.without("I moved to Kiel. Forget that I have a dog. Bye.", [gone], "s") == "I moved to Kiel. Bye."


# -- the turn that forgets ----------------------------------------------------------------------


def test_the_rest_of_a_forgetting_turn_is_filed(make):
    rig = make()
    rig.service.observe(rig.work, note("n1", "The user has a dog."))
    until(lambda: rig.facts())
    store = rig.store()
    [fact] = store.topic("life/notes")["facts"]
    assert store.fix(fact["id"], "forget")["ok"]
    # The model says it in other words, that only the claim filter can see.
    rig.llm.extract = lambda data: {"claims": [
        ScriptLlm.claim("The user moved to Kiel.", quote="I moved to Kiel."),
        ScriptLlm.claim("The user has a dog.", quote="about my four-legged friend"),
    ]}
    assert store.observe_user_turn(
        [], "Forget that I have a dog. I moved to Kiel. I mean what I said about my four-legged friend.", "I forgot the dog.")
    until(lambda: rig.facts() == ["The user moved to Kiel."])
    [source] = rig.work.glob("memory/sources/turn/*.md")
    assert "Kiel" in source.read_text() and "dog" not in source.read_text() and "four-legged" not in source.read_text()
    assert not rig.service._bank(rig.work).record["forgotten"]
    # Said again later on purpose, it counts again.
    rig.llm.extract = rig.llm.each_sentence
    assert store.observe_user_turn([], "The user has a dog.", "Nice.")
    until(lambda: len(rig.facts()) == 2)


# -- lines of the agent ------------------------------------------------------------------------------


def test_a_line_of_the_agent_is_not_a_line_of_the_user(make, tmp_path, monkeypatch):
    rig = make()
    monkeypatch.setattr(topic_service, "_SHARED", rig.service)
    file = rig.work / "memory/topics/car.md"
    file.parent.mkdir(parents=True)
    file.write_text("# Car\n\n- The user wrote this about the car.\n")
    command = f"echo '- The agent wrote this about the boat.' >> '{file}'"
    model = MockModelClient([tool_call_response(("run_command", {"command": command})), "Done."])
    loop = build_runtime(
        model, db_path=str(tmp_path / "s.db"), environment=LocalEnvironment(), workspace=str(rig.work),
        shell_session_key="anna")
    loop.run("anna", "Write it down.")
    kinds = {f["text"]: f for f in rig.store().topic("car")["facts"]}
    assert set(kinds) == {"The user wrote this about the car.", "The agent wrote this about the boat."}
    raw = file.read_text()
    assert " s:agent -->" in [l for l in raw.splitlines() if "boat" in l][0]
    assert " s:user -->" in [l for l in raw.splitlines() if "the car." in l][0]

    # An automatic write can replace the agent's line, not the user's.
    rig.llm.topic = "car"
    rig.llm.rules = {"ship": ("replace", "boat"), "truck": ("replace", "about the car")}
    today = time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime(time.time() + 60))
    rig.service.observe(rig.work, Source(
        "note", "n1", "The user wrote this about the ship. The user wrote this about the truck.", today))
    until(lambda: rig.pending() == 0 and "ship" in file.read_text())
    now, past = file.read_text().split("## History")
    assert "boat" in past and "about the car" in now
