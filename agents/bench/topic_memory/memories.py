"""The memories under test: the engine behind its contract, and two baselines."""

from __future__ import annotations

import inspect
import json
import math
import re
import shutil
from dataclasses import dataclass, replace
from datetime import datetime
from pathlib import Path
from typing import Any, Protocol

from .cases import Src
from .llm import Embedder, Llm, prompt


@dataclass(frozen=True)
class Line:
    """One stored fact."""

    id: str
    text: str
    path: str = ""
    current: bool = True
    conflict: str = ""
    date: str = ""
    until: str = ""
    source: str = ""


@dataclass(frozen=True)
class Hit:
    text: str
    date: str = ""
    until: str = ""
    conflict: str = ""


class Memory(Protocol):
    async def ingest(self, src: Src) -> None: ...
    async def user_action(self, src: Src, line: Line | None) -> None: ...
    async def recall(self, query: str, limit: int, include_history: bool) -> list[Hit]: ...
    def snapshot(self) -> list[Line]: ...


# --- the engine ----------------------------------------------------------------

_BULLET = re.compile(r"^\s*[-*] (?P<text>.*?)\s*(?:<!--(?P<meta>.*?)-->)?\s*$")


def parse_topic(path: str, markdown: str) -> list[Line]:
    """The lines of one topic file, in the format of TOPIC_MEMORY.md."""
    out, current = [], True
    for n, raw in enumerate(markdown.splitlines()):
        if raw.startswith("#"):
            if raw.startswith("## "):
                current = raw[3:].strip().casefold() != "history"
            continue
        found = _BULLET.match(raw)
        if not found or not found["text"]:
            continue
        meta = found["meta"] or ""
        tags = dict(re.findall(r"(\w+):(\S+)", meta))
        date = re.search(r"(?<!\S)\d{4}-\d{2}-\d{2}(?!\S)", meta)
        out.append(Line(tags.get("f") or f"{path}#{n}", found["text"], path, current,
                        tags.get("conflict", ""), date[0] if date else "", tags.get("until", ""), tags.get("s", "")))
    return out


class EngineMemory:
    """``TopicMemory`` from the outside: its public methods and its files."""

    def __init__(self, folder: Path, llm: Llm, embedder: Embedder) -> None:
        from chuk_agents_runtime.topic_memory import Source, TopicMemory

        shutil.rmtree(folder, ignore_errors=True)
        (folder / "workspace").mkdir(parents=True)
        self._root = folder / "workspace" / "memory" / "topics"
        self._Source = Source
        self._memory = TopicMemory(folder / "workspace", folder / "topic_memory.db", llm=llm, embedder=embedder)
        # The contract does not say if ``at`` is text or a datetime.
        kind = str(inspect.signature(Source).parameters["at"].annotation)
        self._as_datetime = "datetime" in kind
        self._knows_undated = "dated" in inspect.signature(Source).parameters

    async def ingest(self, src: Src) -> None:
        at: Any = datetime.fromisoformat(src.at) if self._as_datetime else src.at
        more = {"dated": False} if src.undated and self._knows_undated else {}
        await self._memory.ingest(self._Source(kind=src.kind, id=src.id, text=src.text, at=at, **more))

    async def ingest_many(self, sources: list[Src]) -> None:
        """All at once, as a bulk import does it."""
        made = []
        for src in sources:
            at: Any = datetime.fromisoformat(src.at) if self._as_datetime else src.at
            made.append(self._Source(kind=src.kind, id=src.id, text=src.text, at=at, **({"dated": False} if src.undated else {})))
        result = await self._memory.ingest_many(made)
        while result.status == "pending" and result.sources:
            result = await self._memory.ingest_many([])

    async def user_action(self, src: Src, line: Line | None) -> None:
        """Change the files as a text editor does, then let the engine read them."""
        if src.op == "move" and line and line.path == src.path:
            return
        if src.op == "upkeep":
            await self._memory.upkeep()
            return
        if src.op == "forget":
            if line:
                await self._memory.forget_fact(line.id)
            return
        if src.op in ("edit", "move") and line:
            file = self._root / line.path
            rows = file.read_text(encoding="utf-8").splitlines()
            index = next(i for i, r in enumerate(rows) if (m := _BULLET.match(r)) and m["text"] == line.text)
            if src.op == "edit":
                rows[index] = rows[index].replace(line.text, src.text, 1)
            else:
                moved = rows.pop(index)
                self._add(src.path, moved)
            file.write_text("\n".join(rows) + "\n", encoding="utf-8")
        elif src.op != "move":
            self._add(src.path or "notes/user.md", f"- {src.text}")
        await self._memory.sync_files()
        if src.op != "move" and self._set_date(src):
            await self._memory.sync_files()

    def _set_date(self, src: Src) -> bool:
        """The engine dates a user line with today. In the case the user wrote
        it on ``src.at``; with today every later source would look older."""
        day = src.at[:10]
        for file in self._root.rglob("*.md"):
            rows = file.read_text(encoding="utf-8").splitlines()
            for n, row in enumerate(rows):
                found = _BULLET.match(row)
                if found and found["text"] == src.text and found["meta"]:
                    meta = re.sub(r"(?<!\S)\d{4}-\d{2}-\d{2}(?!\S)", day, found["meta"], count=1)
                    if meta != found["meta"]:
                        rows[n] = row.replace(found["meta"], meta)
                        file.write_text("\n".join(rows) + "\n", encoding="utf-8")
                        return True
        return False

    def _add(self, path: str, row: str) -> None:
        file = self._root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        if not file.exists():
            title = Path(path).stem.replace("-", " ").capitalize()
            file.write_text(f"# {title}\n\n{row}\n", encoding="utf-8")
            return
        rows = file.read_text(encoding="utf-8").splitlines()
        end = next((i for i, r in enumerate(rows) if r.strip().casefold() == "## history"), len(rows))
        rows[end:end] = [row] if end == len(rows) else [row, ""]
        file.write_text("\n".join(rows) + "\n", encoding="utf-8")

    async def recall(self, query: str, limit: int, include_history: bool) -> list[Hit]:
        found = await self._memory.recall(query, limit=limit, include_history=include_history)
        text = lambda f, key: str(getattr(f, key, None) or "")  # noqa: E731
        return [Hit(f.text, text(f, "date"), text(f, "until"), text(f, "conflict_with")) for f in found]

    def snapshot(self) -> list[Line]:
        out = []
        for file in sorted(self._root.rglob("*.md")):
            if file.name != "INDEX.md":
                out += parse_topic(file.relative_to(self._root).as_posix(), file.read_text(encoding="utf-8"))
        return out


# --- the baselines ---------------------------------------------------------------

_FACTS = {
    "type": "object", "additionalProperties": False, "required": ["facts"],
    "properties": {"facts": {"type": "array", "items": {"type": "string"}}},
}


class AppendOnly:
    """Extract facts and write them at the end of one file. No look at what is
    there. Recall gives the newest lines, like a file cut to a prompt budget."""

    def __init__(self, folder: Path, llm: Llm, embedder: Embedder) -> None:
        self._llm, self._embedder = llm, embedder
        self._lines: list[Line] = []
        self._next = 0

    async def ingest(self, src: Src) -> None:
        schema_user = json.dumps({"text": src.text}, ensure_ascii=False)
        answer = await self._llm.complete_json(prompt("extract", date=src.at[:10]), schema_user, _FACTS)
        facts = [f.strip() for f in answer.get("facts") or [] if isinstance(f, str) and f.strip()]
        await self._store(facts, src.at[:10], source=src.id)

    async def _store(self, facts: list[str], date: str, path: str = "memory.md", source: str = "user") -> None:
        for text in facts:
            self._next += 1
            self._lines.append(Line(str(self._next), text, path, date=date, source=source))

    async def user_action(self, src: Src, line: Line | None) -> None:
        if src.op == "move" and line:
            self._lines = [replace(x, path=src.path) if x.id == line.id else x for x in self._lines]
        elif src.op == "forget" and line:
            self._lines = [x for x in self._lines if x.id != line.id]
        elif src.op in ("edit", "line"):
            if line:
                self._lines = [x for x in self._lines if x.id != line.id]
            await self._store([src.text], src.at[:10], src.path or (line.path if line else "memory.md"))

    async def recall(self, query: str, limit: int, include_history: bool) -> list[Hit]:
        return [Hit(x.text, x.date) for x in reversed(self._lines[-limit:])]

    def snapshot(self) -> list[Line]:
        return list(self._lines)


class EmbeddingAddOnly(AppendOnly):
    """The same write path, and a plain vector search over all lines."""

    def __init__(self, folder: Path, llm: Llm, embedder: Embedder) -> None:
        super().__init__(folder, llm, embedder)
        self._vectors: dict[str, list[float]] = {}

    async def _store(self, facts: list[str], date: str, path: str = "memory.md", source: str = "user") -> None:
        if not facts:
            return
        vectors = await self._embedder.embed(facts)
        first = self._next
        await super()._store(facts, date, path, source)
        for n, vector in enumerate(vectors, first + 1):
            self._vectors[str(n)] = vector

    async def recall(self, query: str, limit: int, include_history: bool) -> list[Hit]:
        if not self._lines:
            return []
        special = getattr(self._embedder, "embed_query", None)
        wanted = await special(query) if special else (await self._embedder.embed([query]))[0]
        ranked = sorted(self._lines, key=lambda x: -_cosine(wanted, self._vectors[x.id]))
        return [Hit(x.text, x.date) for x in ranked[:limit]]


def _cosine(a: list[float], b: list[float]) -> float:
    norm = math.sqrt(sum(x * x for x in a)) * math.sqrt(sum(x * x for x in b))
    return sum(x * y for x, y in zip(a, b)) / norm if norm else 0.0


MEMORIES = {"engine": EngineMemory, "append": AppendOnly, "embed": EmbeddingAddOnly}
