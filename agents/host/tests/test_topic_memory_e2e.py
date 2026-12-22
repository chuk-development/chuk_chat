"""The topic memory from the app to the file and back, over the real relay,
pairing, executor and runtime. Only the models are fakes."""

from __future__ import annotations

import base64
import hashlib
import io
import json
import re
import shutil
import threading
import time
import uuid
import zipfile
import zlib
from pathlib import Path

import pytest
from websockets.sync.client import connect

from chuk_agents_host import LocalHost
from chuk_agents_host.coworker_names import host_agent_id
from chuk_agents_host.memory_topics import TopicMemoryFrames
from chuk_agents_host.protocol import frame_envelope, join_message
from chuk_agents_runtime import MockModelClient, tool_call_response, topic_service
from chuk_agents_runtime.topic_memory import TopicMemory
from chuk_agents_runtime.topic_memory.decide import DECIDE_SCHEMA
from chuk_agents_runtime.topic_memory.extract import EXTRACT_SCHEMA

from test_local_run import ControllerDouble
from test_reprovision import _host

KEY = "thread-1"


class Words:
    name = "words"

    async def embed(self, texts):
        out = []
        for text in texts:
            vector = [0.01] * 64
            for word in re.findall(r"\w+", text.casefold()):
                vector[zlib.crc32(word.encode()) % 64] += 1.0
            out.append(vector)
        return out


class Filer:
    """One claim per sentence. A new insurer or car replaces the old one."""

    async def complete_json(self, _system, user, schema):
        data = json.loads(user)
        if schema is EXTRACT_SCHEMA:
            text = re.sub(r"\[(?:Assistant|Earlier): .*?\]\n", "", data["text"], flags=re.S)
            said = [s.strip(" -#\n") for s in re.split(r"(?<=\.)\s+|\n+", text)]
            return {"claims": [
                {"text": s, "entity": "", "attribute": "", "event_date": "", "quote": s, "topic_hint": "home/car"}
                for s in said if s.startswith("The user")
            ]}
        if schema is not DECIDE_SCHEMA:
            return {}
        texts = {f["id"]: f["text"] for f in [*data["facts"], *data["claims"]]}
        out = []
        for claim in data["claims"]:
            same = [i for i in claim["candidates"] if i != claim["id"] and texts[i].split()[:5] == claim["text"].split()[:5]]
            out.append({
                "claim": claim["id"], "decision": "replace" if same else "new", "fact_id": same[0] if same else "",
                "outdated": [], "topic": "home/car", "topic_title": "Car", "topic_summary": "The car of the user.",
            })
        return {"decisions": out}


class App(ControllerDouble):
    """An app that stays connected."""

    def __enter__(self) -> "App":
        self.got: list[dict] = []
        self.ready = threading.Event()
        self._ws = connect(self._url, open_timeout=10.0)
        self._ws.send(json.dumps(join_message(self._channel_id, "controller")))
        threading.Thread(target=self._listen, daemon=True).start()
        assert self.ready.wait(20)
        return self

    def __exit__(self, *_exc) -> None:
        self._ws.close()

    def _listen(self) -> None:
        try:
            for raw in self._ws:
                message = json.loads(raw)
                if message.get("type") == "pairing":
                    self._on_pairing(self._ws, message.get("data") or {}, "")
                elif message.get("type") == "frame":
                    self.got.append(self._open(message["frame"]))
        except Exception:  # noqa: BLE001 — the socket is closed
            pass

    def _provision_and_task(self, ws, prompt) -> None:
        self.send({
            "type": "account_authentication", "access_token": "a", "refresh_token": "r", "user_id": "user-123",
        })
        self.ready.set()

    def send(self, payload: dict) -> None:
        self._ws.send(json.dumps(frame_envelope(self._seal(payload))))

    def wait(self, check, seconds: float = 25.0):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            for payload in list(self.got):
                if check(payload):
                    return payload
            time.sleep(0.02)
        raise AssertionError(f"no such frame; got {[p.get('type') for p in self.got]}")

    def ask(self, kind: str, **fields) -> dict:
        ident = uuid.uuid4().hex
        self.send({"type": kind, "request_id": ident, "agent_id": self.agent, **fields})
        return self.wait(lambda p: p.get("request_id") == ident)

    def say(self, prompt: str, **fields) -> dict:
        count = sum(p.get("type") == "done" for p in self.got)
        self.send({"type": "task", "prompt": prompt, "session_key": KEY, **fields})
        until(lambda: sum(p.get("type") == "done" for p in self.got) > count)
        return [p for p in self.got if p.get("type") == "done"][count]


def until(check, seconds: float = 25.0):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        found = check()
        if found:
            return found
        time.sleep(0.03)
    raise AssertionError("it did not happen in time")


class Agent(MockModelClient):
    """Reads files into memory when the user asks, else says ok."""

    seen: list[str] = []

    def __init__(self) -> None:
        super().__init__([])
        self._chosen = False

    def complete(self, messages):
        type(self).seen.append(json.dumps(messages, ensure_ascii=False))
        if not self._chosen:
            self._chosen = True
            asked = [str(m.get("content")) for m in messages if m.get("role") == "user"]
            found = [p for text in asked for p in re.findall(r"memory: (\S+\.zip)", text)]
            last = next((t for t in reversed(asked) if not t.startswith(("[clock]", "[memory recall"))), "")
            self._responses = ["Ok."]
            if found and "into your memory" in last:
                self._responses = [tool_call_response(("memory_ingest_files", {"paths": [found[-1]]})), "I read it."]
        return super().complete(messages)


@pytest.fixture
def boot(tmp_path, monkeypatch):
    monkeypatch.setenv("AGENTS_TOPIC_MEMORY", "1")
    monkeypatch.setattr(topic_service, "_SHARED", None)
    monkeypatch.setattr(topic_service, "PUSH_SECONDS", 0.05)
    monkeypatch.setattr(
        topic_service.TopicMemoryService, "_build",
        lambda self, work, db: TopicMemory(work, db, llm=Filer(), embedder=Words()),
    )
    Agent.seen = []
    hosts: list[LocalHost] = []

    def start(**options) -> LocalHost:
        host = LocalHost(
            port=0, workspace_dir=str(tmp_path / "state"), agent_name="anna", model_factory_override=Agent, **options)
        # With a model of the test the host never makes an account session.
        host._session = object()
        host.start()
        hosts.append(host)
        return host

    yield start
    for host in hosts:
        host.stop()


def make_zip(files: dict[str, str], day: tuple) -> bytes:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        for name, text in files.items():
            archive.writestr(zipfile.ZipInfo(name, (*day, 12, 0, 0)), text)
    return out.getvalue()


def test_from_a_voice_note_to_the_file_and_back(boot):
    host = boot(channel_id="testchannel00", digits="428913")
    app = App(host.url, host.channel_id, host.pairing_code)
    app.agent = host_agent_id(host._device_id)
    work = Path(host._kept_workspace(app.agent))
    file = work / "memory/topics/home/car.md"

    with app:
        # A voice note goes in. The answer does not wait for the memory.
        app.say("The user drives a red Golf.", voice=True)
        app.wait(lambda p: p.get("type") == "memory_changed" and p["agent_id"] == app.agent)
        until(lambda: file.exists() and "red Golf" in file.read_text())
        assert list(work.glob("memory/sources/voice/*.md"))
        app.send({"type": "agent_list"})
        route = app.wait(lambda p: p.get("type") == "host_route")
        assert "topic_memory" in route["capabilities"]
        assert route["attachment_max_bytes"] == 100 * 1024 * 1024

        # Later the opposite. The old line goes to History.
        app.say("The user drives a red Polo.")
        until(lambda: "Polo" in file.read_text())
        now, past = file.read_text().split("## History")
        assert "Polo" in now and "Golf" not in now and "Golf" in past

        # The first model call of the next question has the fact.
        app.say("Does the user drive a red car?")
        assert "The user drives a red Polo. (home/car, " in Agent.seen[-1]

        # The frames give it back.
        overview = app.ask("memory_topics")
        assert overview["type"] == "memory_topics_result" and overview["ok"]
        assert [(t["path"], t["fact_count"]) for t in overview["topics"]] == [("home/car.md", 1)]
        assert [c["kind"] for c in overview["changes"]] == ["updated", "added"]
        assert overview["changes"][0]["before"] == "The user drives a red Golf."
        topic = app.ask("memory_topic", path="home/car.md")
        [fact], [old] = topic["facts"], topic["history"]
        assert fact["text"] == "The user drives a red Polo." and fact["source_kind"] == "turn"
        assert old["replaced_by"] == fact["id"] and old["until"] and "red Golf" in old["quote"]
        assert app.ask("memory_search", query="drives a red Polo")["facts"][0]["id"] == fact["id"]

        # The user edits, moves, takes it back and forgets.
        assert app.ask("memory_edit", op="edit", id=fact["id"], text="The user drives a blue Polo.")["ok"]
        assert "blue Polo" in file.read_text()
        assert app.ask("memory_edit", op="move", id=fact["id"], path="life/things")["ok"]
        assert "blue Polo" in (work / "memory/topics/life/things.md").read_text()
        moved = app.ask("memory_topics")["changes"][0]
        assert moved["kind"] == "moved" and app.ask("memory_edit", op="undo", id=moved["id"])["ok"]
        assert "blue Polo" in file.read_text()
        assert app.ask("memory_edit", op="forget", id=old["id"])["ok"]
        assert "Golf" not in "".join(p.read_text() for p in work.glob("memory/**/*.md"))
        assert not app.ask("memory_edit", op="forget", id=old["id"])["ok"]

        # "Forget" from the screen also reaches what an old store still has.
        assert "red Golf" not in json.dumps(topic_service.shared_topic_memory()._bank(work).record)

        # A path or an agent that is not ours.
        for path in ("../../../etc/passwd", "/etc/passwd", "../sources/voice"):
            assert app.ask("memory_topic", path=path)["ok"] is False
            assert app.ask("memory_edit", op="move", id=fact["id"], path=path)["ok"] is False
        refused = app.ask("memory_topics", agent_id="local:someone")
        assert refused["ok"] is False and "topics" not in refused
        trust = app.trust()
    host.stop()

    # The host starts again: the memory is there, for the app and the agent.
    host = boot()
    app = App(host.url, host.channel_id, reconnect_trust=trust)
    app.agent = host_agent_id(host._device_id)
    with app:
        assert [f["text"] for f in app.ask("memory_topic", path="home/car")["facts"]] == ["The user drives a blue Polo."]


def test_a_zip_from_the_chat(boot):
    host = boot(channel_id="testchannel00", digits="428913")
    app = App(host.url, host.channel_id, host.pairing_code)
    app.agent = host_agent_id(host._device_id)
    work = Path(host._kept_workspace(app.agent))
    chats = json.dumps([{"id": "chat-0001", "messages": [
        {"role": "user", "content": "The user owns a cat."}, {"role": "assistant", "content": "The user owns a horse."},
    ]}])

    def drop(name: str, car: str, day: tuple) -> str:
        blob, data = uuid.uuid4().hex, make_zip({"me.md": f"# Me\n\nThe user drives a red {car}.", "chats.json": chats}, day)
        app.send({
            "type": "attachment_put", "session_key": KEY, "upload_id": blob, "name": name, "mime": "application/zip",
            "size": len(data), "sha256": hashlib.sha256(data).hexdigest(), "index": 0, "count": 1,
            "data": base64.b64encode(data).decode(),
        })
        ack = app.wait(lambda p: p.get("type") == "attachment_ack" and p.get("upload_id") == blob)
        assert ack["complete"], ack
        ran = len([p for p in app.got if p.get("type") == "done"])
        app.say(f"Put this into your memory: .agents/inbox/{blob}/{name}", attachments=[{"blob_id": blob}])
        # The agent is called again by itself and has the result.
        until(lambda: len([p for p in app.got if p.get("type") == "done"]) >= ran + 2)
        return next(s for s in reversed(Agent.seen) if "[memory files]" in s).rpartition("[memory files]")[2]

    with app:
        assert "Facts: 2 new, 0 updated" in drop("export.zip", "Golf", (2026, 3, 1))
        topic = app.ask("memory_topic", path="home/car")
        assert {f["text"]: (f["date"], f["source_kind"]) for f in topic["facts"]} == {
            "The user drives a red Golf.": ("2026-03-01", "note"),
            "The user owns a cat.": ("2026-03-01", "import"),
        }
        assert app.ask("memory_topics")["import"] == {"total": 2, "done": 2, "failed": 0}

        assert "Facts: 0 new, 0 updated" in drop("export.zip", "Golf", (2026, 3, 1))

        assert "Facts: 0 new, 1 updated" in drop("export-april.zip", "Polo", (2026, 4, 1))
        topic = app.ask("memory_topic", path="home/car")
        assert sorted(f["text"] for f in topic["facts"]) == ["The user drives a red Polo.", "The user owns a cat."]
        assert [(f["text"], f["until"]) for f in topic["history"]] == [("The user drives a red Golf.", "2026-04-01")]


def test_a_host_without_the_switch(tmp_path, monkeypatch):
    monkeypatch.setattr(topic_service, "_SHARED", None)
    host, party = _host(tmp_path, attached=True)
    host._on_agent_frame({"type": "agent_list"})
    route = [f for f in party.frames if f.get("type") == "host_route"][-1]
    assert "topic_memory" not in route["capabilities"]
    answer = host._on_agent_frame({"type": "memory_topics", "agent_id": host_agent_id(host._device_id), "request_id": "r1"})
    assert answer == {
        "type": "memory_topics_result", "agent_id": host_agent_id(host._device_id), "request_id": "r1", "ok": False,
        "error": "The topic memory is off on this computer.",
    }


def test_the_two_ends_of_a_conflict(tmp_path):
    service = topic_service.TopicMemoryService(
        tmp_path / "home", lambda: object(), factory=lambda work, db: TopicMemory(work, db, llm=Filer(), embedder=Words()))
    file = tmp_path / "work/memory/topics/a.md"
    frames = TopicMemoryFrames(lambda _id: str(tmp_path / "work"), lambda: service)

    def ask(kind, **fields):
        return frames.handle_frame({"type": kind, "agent_id": "a", "request_id": "r", **fields})

    try:
        for op in ("resolve", "keep_both"):
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(
                "# A\n\n- The user is 30. <!-- f:01AAAA 2026-01-01 s:user conflict:01BBBB -->\n"
                "- The user is 31. <!-- f:01BBBB 2026-02-01 s:turn-x conflict:01AAAA -->\n")
            [pair] = ask("memory_topics")["conflicts"]
            assert {f["id"] for f in pair["facts"]} == {"01AAAA", "01BBBB"}
            assert ask("memory_edit", op=op, id="01BBBB") == {
                "type": "memory_edit_result", "agent_id": "a", "request_id": "r", "ok": True}
            assert ask("memory_topics")["conflicts"] == []
            topic = ask("memory_topic", path="a")
            assert [f["id"] for f in topic["history"]] == (["01AAAA"] if op == "resolve" else [])
            assert ask("memory_edit", op=op, id="01BBBB")["ok"] is False
        for bad in ({}, {"op": "drop", "id": "x"}, {"op": "edit", "id": "01BBBB"}, {"op": "edit", "id": 7, "text": "x"}):
            assert ask("memory_edit", **bad)["ok"] is False
        assert ask("memory_search", query="")["ok"] is False
    finally:
        service.stop()


@pytest.fixture
def frames(tmp_path):
    """A memory with one fact of each sort, and the frames on it."""
    service = topic_service.TopicMemoryService(
        tmp_path / "home", lambda: object(), factory=lambda work, db: TopicMemory(work, db, llm=Filer(), embedder=Words()))
    file = tmp_path / "work/memory/topics/home/car.md"
    file.parent.mkdir(parents=True)
    file.write_text(
        "# Car\n\n> The car of the user.\n\n"
        "- The car is red. <!-- f:01AAAA 2026-01-01 s:user conflict:01BBBB -->\n"
        "- The car is blue. <!-- f:01BBBB 2026-02-01 s:turn-x conflict:01AAAA -->\n\n## History\n\n"
        "- The car is green. <!-- f:01CCCC 2025-01-01 s:turn-x until:2026-01-01 by:01AAAA -->\n")
    handler = TopicMemoryFrames(lambda ident: str(tmp_path / "work") if ident == "a" else None, lambda: service)

    def ask(kind, **fields):
        answer = handler.handle_frame({"type": kind, "agent_id": "a", "request_id": "r1", **fields})
        return json.loads(json.dumps(answer))  # Only what can go over the wire.

    yield ask
    service.stop()


# The exact JSON that lib/features/assistant/memory/topic_memory_models.dart
# reads. A changed name here is a broken screen there.
HEAD = {"agent_id": "a", "request_id": "r1", "ok": True}
RED = {"id": "01AAAA", "text": "The car is red.", "path": "home/car.md", "date": "2026-01-01", "source_kind": "user",
       "source_title": "", "quote": "", "conflict_with": "01BBBB"}
BLUE = {"id": "01BBBB", "text": "The car is blue.", "path": "home/car.md", "date": "2026-02-01", "source_kind": "turn",
        "source_title": "", "quote": "", "conflict_with": "01AAAA"}
GREEN = {"id": "01CCCC", "text": "The car is green.", "path": "home/car.md", "date": "2025-01-01", "source_kind": "turn",
         "source_title": "", "quote": "", "until": "2026-01-01", "replaced_by": "01AAAA"}


def test_contract_memory_topics(frames):
    first = frames("memory_topics")
    updated = first["topics"][0].pop("updated_at")
    assert re.match(r"\d{4}-\d\d-\d\dT", updated)
    [pair] = first.pop("conflicts")
    assert set(pair) == {"facts"} and sorted(pair["facts"], key=lambda f: f["id"]) == [RED, BLUE]
    assert first == {
        "type": "memory_topics_result", **HEAD, "changes": [],
        "topics": [{"path": "home/car.md", "title": "Car", "summary": "The car of the user.", "fact_count": 2}],
    }
    assert frames("memory_edit", op="edit", id="01AAAA", text="The car is pink.")["ok"]
    assert frames("memory_edit", op="move", id="01AAAA", path="life/things.md")["ok"]
    moved, edited = frames("memory_topics")["changes"]
    assert set(edited) == set(moved) == {"id", "kind", "text", "before", "path", "at"}
    assert (edited["kind"], edited["before"], edited["text"], edited["path"]) == (
        "updated", "The car is red.", "The car is pink.", "home/car.md")
    assert moved["kind"] == "moved" and re.match(r"\d{4}-\d\d-\d\dT", moved["at"])


def test_contract_memory_topic(frames):
    assert frames("memory_topic", path="home/car.md") == {
        "type": "memory_topic_result", **HEAD, "path": "home/car.md", "title": "Car", "summary": "The car of the user.",
        "facts": [BLUE, RED], "history": [GREEN],
    }


def test_contract_memory_search(frames):
    frames("memory_topics")
    assert frames("memory_search", query="The car is blue.") | {"facts": []} == {
        "type": "memory_search_result", **HEAD, "facts": []}
    assert frames("memory_search", query="The car is blue.")["facts"][0] == BLUE


def test_contract_memory_edit(frames):
    frames("memory_topics")
    assert frames("memory_edit", op="keep_both", id="01BBBB") == {"type": "memory_edit_result", **HEAD}
    refused = frames("memory_edit", op="edit", id="nope", text="x")
    assert refused.pop("error") and refused == {"type": "memory_edit_result", **HEAD, "ok": False}
    refused = frames("memory_topics", agent_id="b")
    assert refused.pop("error") and refused == {"type": "memory_topics_result", **HEAD, "agent_id": "b", "ok": False}


def test_contract_memory_changed(tmp_path):
    host, party = _host(tmp_path, attached=True)
    host._on_agent_frame({"type": "agent_create", "agent_id": "local:ben", "name": "Ben"})
    own, ben = host_agent_id(host._device_id), "local:ben"
    for agent in (own, ben):
        host._on_topic_memory_change(Path(host._kept_workspace(agent)).resolve(), ["home/car.md"])
    assert [f for f in party.frames if f.get("type") == "memory_changed"] == [
        {"type": "memory_changed", "agent_id": agent, "paths": ["home/car.md"]} for agent in (own, ben)]


def test_the_start_takes_over_the_old_notes_of_every_sidekick(boot, tmp_path):
    host = boot(channel_id="testchannel00", digits="428913")
    host._on_agent_frame({"type": "agent_create", "agent_id": "local:ben", "name": "Ben"})
    works = [Path(host._kept_workspace(a)) for a in (host_agent_id(host._device_id), "local:ben")]
    host.stop()
    shutil.rmtree(tmp_path / "state" / "topic_memory")
    for n, work in enumerate(works):
        (work / "memory").mkdir(parents=True, exist_ok=True)
        (work / "memory/imported_notes.md").write_text(f"## Imported from X, 2026-02-03\n\n- The user has boat number {n}.\n")
    boot()
    for n, work in enumerate(works):
        until(lambda: (work / "memory/topics/home/car.md").exists())
        assert f"boat number {n}. <!--" in (work / "memory/topics/home/car.md").read_text()
