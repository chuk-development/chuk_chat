"""Three ways to look something up: the memory with the tools of a Sidekick,
an add-only list with vector search, and plain files with text search.

Every arm has the same loop, the same model and the same limit of calls. A
long tool result is cut as the runtime does it (``tool_spill``), in each arm."""

from __future__ import annotations

import itertools
import re
import shutil
import threading
import time
from collections.abc import Callable
from pathlib import Path
from typing import Any

import numpy as np

from .build import Built, Finder

#: Tools of the memory that write. All others belong to the test, so a new
#: read tool of the engine is in the next run without a change here.
WRITE_TOOLS = frozenset({"memory_add", "memory_fix", "memory_ingest_files"})
RECALL = 5
_numbers = itertools.count(1)


class Session:
    """The tools and the first messages for one question."""

    def __init__(self, built: Built, embedder: Any) -> None:
        from chuk_agents_runtime.registry import ToolRegistry
        from chuk_agents_runtime.tool_spill import ToolSpill, register_read_tool_result

        self.built, self.embedder = built, embedder
        self.registry = ToolRegistry()
        self._number = next(_numbers)
        self._spill = ToolSpill(built.folder / "spill")
        self._spill.bind(self._number)
        self.system = ""
        self.first: list[dict] = []
        self.prepare()
        register_read_tool_result(self.registry, self._spill)

    def prepare(self) -> None:
        raise NotImplementedError

    def recall(self, question: str) -> list[dict]:
        """What stands in front of the question without a tool call."""
        return []

    @property
    def names(self) -> list[str]:
        return [n for n in self.registry.names() if n not in WRITE_TOOLS]

    @property
    def tools(self) -> list[dict]:
        return [self.registry.openai_tool(n) for n in self.names]

    def dispatch(self, name: str, args: dict) -> tuple[str, float]:
        """``(what the model reads, seconds)``. The vectors come first and do
        not count: they wait for the rate limit of the account."""
        from chuk_agents_runtime.tool_spill import result_text

        if name not in self.names:
            return '{"ok": false, "error": "no such tool"}', 0.0
        if isinstance(args.get("query"), str) and args["query"].strip():
            self.warm(args["query"])
        start = time.monotonic()
        result = self.registry.dispatch(name, args)
        if isinstance(result, dict) and str(result.get("status", "")).endswith("_failed"):
            raise RuntimeError(f"{name} failed: {result['status']}")
        text = result_text(self._spill.spill(name, result) if name != "read_tool_result" else result)
        return text, time.monotonic() - start

    def warm(self, query: str) -> None:
        self.embedder.query(" ".join(query.split())[:2_000])

    def close(self) -> None:
        shutil.rmtree(self.built.folder / "spill" / str(self._number), ignore_errors=True)


class EngineSession(Session):
    """The store of the runtime: its index in the prompt, its recall in front
    of the question, its tools."""

    def prepare(self) -> None:
        from chuk_agents_runtime.topic_store import TopicMemoryStore, register_topic_tools

        self.store = TopicMemoryStore(self.built.workspace / "memory", service=self.built.service, seed_defaults=False)
        register_topic_tools(self.registry, self.store)
        self.system = self.store.snapshot()

    def recall(self, question: str) -> list[dict]:
        self.warm(question)
        return [{"role": "user", "content": m["content"]} for m in self.store.recall_messages(question)]


class Added:
    """All lines of the add-only memory with their vectors."""

    def __init__(self, built: Built, embedder: Any) -> None:
        self.rows = built.added
        found = embedder.vectors([x.text for x in self.rows]) if self.rows else []
        matrix = np.stack(found) if found else np.zeros((0, 1), dtype=np.float32)
        self.matrix = matrix / np.maximum(np.linalg.norm(matrix, axis=1, keepdims=True), 1e-9)

    def search(self, vector: np.ndarray, limit: int) -> list[Any]:
        if not self.rows:
            return []
        scores = np.einsum("ij,j->i", self.matrix, vector / max(float(np.linalg.norm(vector)), 1e-9))
        return [self.rows[i] for i in np.argsort(-scores)[:limit]]


class EmbedSession(Session):
    def __init__(self, built: Built, embedder: Any, added: Added) -> None:
        self._added = added
        super().__init__(built, embedder)

    def prepare(self) -> None:
        from chuk_agents_runtime.topic_store import SEARCH_SCHEMA

        def memory_search(query: str, limit: int | None = None) -> dict:
            rows = self._find(query, max(1, min(int(limit or 5), 20)))
            return {"ok": True, "action": "search", "results": [{"id": x.id, "text": x.text, "date": x.date} for x in rows]}

        schema = {**SEARCH_SCHEMA, "description": "Search what you know about the user. Returns facts with id and date."}
        self.registry.register("memory_search", schema, memory_search)
        self.system = "# Memory\n\nA list of facts, each with the day on which it was said. An old fact stays in the list when a new one comes. `memory_search` finds them."

    def _find(self, query: str, limit: int) -> list[Any]:
        return self._added.search(self.embedder.query(" ".join(query.split())[:2_000]), limit)

    def recall(self, question: str) -> list[dict]:
        from chuk_agents_runtime.memory import recall_block

        notes = [f"{x.text} ({x.date})" if x.date else x.text for x in self._find(question, RECALL)]
        return [{"role": "user", "content": m["content"]} for m in recall_block(notes)]


MAX_HITS = 50
MAX_LISTED = 400


class FilesSession(Session):
    """No memory engine: the same Markdown files, a list and a text search."""

    def prepare(self) -> None:
        root = self.built.topics.resolve()

        def inside(path: str) -> Path | None:
            full = (root / str(path or "").strip().lstrip("/")).resolve()
            return full if full.is_relative_to(root) and full.exists() else None

        def list_files(folder: str = "") -> dict:
            here = inside(folder)
            if here is None or not here.is_dir():
                return {"ok": False, "error": "no such folder"}
            rows = [f"{p.relative_to(root).as_posix()}{'/' if p.is_dir() else ''}" for p in sorted(here.iterdir()) if not p.name.startswith(".")]
            return {"ok": True, "files": rows[:MAX_LISTED], "more": max(0, len(rows) - MAX_LISTED)}

        def search_text(pattern: str, folder: str = "") -> dict:
            here = inside(folder)
            if here is None or not pattern.strip():
                return {"ok": False, "error": "no such folder, or no pattern"}
            try:
                wanted = re.compile(pattern, re.IGNORECASE)
            except re.error as error:
                return {"ok": False, "error": f"bad pattern: {error}"}
            hits, total = [], 0
            for file in sorted(here.rglob("*.md")) if here.is_dir() else [here]:
                for n, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
                    if wanted.search(line):
                        total += 1
                        if len(hits) < MAX_HITS:
                            hits.append(f"{file.relative_to(root).as_posix()}:{n}: {line}")
            return {"ok": True, "matches": hits, "total": total}

        def read_file(path: str, offset: int = 1, limit: int = 200) -> dict:
            file = inside(path)
            if file is None or not file.is_file():
                return {"ok": False, "error": "no such file"}
            rows = file.read_text(encoding="utf-8").splitlines()
            first = max(1, int(offset))
            return {"ok": True, "path": path, "lines": len(rows), "content": "\n".join(rows[first - 1 : first - 1 + max(1, min(int(limit), 500))])}

        text = {"type": "string"}
        for name, about, props, need, tool in (
            ("list_files", "List the files and folders in one folder of your memory. Without a folder: the top.", {"folder": text}, [], list_files),
            ("search_text", "Search all memory files for a text, line by line, like grep -i. `pattern` is a regular expression.",
             {"pattern": text, "folder": text}, ["pattern"], search_text),
            ("read_file", "Read a memory file.", {"path": text, "offset": {"type": "integer"}, "limit": {"type": "integer"}}, ["path"], read_file),
        ):
            self.registry.register(name, {"type": "object", "description": about, "properties": props, "required": need}, tool)
        self.system = "# Memory\n\nYour memory is a folder of Markdown files, one topic per file. What is no longer true stands under `## History`. Find things with `list_files`, `search_text` and `read_file`."


ARMS = ("engine", "embed", "files")


class Arms:
    """Makes sessions. The vectors of the add-only list are loaded once."""

    def __init__(self, built: Built, embedder: Any) -> None:
        self.built, self.embedder = built, embedder
        self._added: Added | None = None
        self._lock = threading.Lock()
        self.finders = {"engine": Finder(built), "embed": Finder(built, added=True)}
        self.finders["files"] = self.finders["engine"]

    def session(self, arm: str) -> Session:
        if arm == "engine":
            return EngineSession(self.built, self.embedder)
        if arm == "files":
            return FilesSession(self.built, self.embedder)
        with self._lock:
            if self._added is None:
                self._added = Added(self.built, self.embedder)
        return EmbedSession(self.built, self.embedder, self._added)


MakeSession = Callable[[str], Session]
