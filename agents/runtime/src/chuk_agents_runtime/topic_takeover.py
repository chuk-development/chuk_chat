"""The one-time takeover of the memories from before the topic memory.

With ``AGENTS_TOPIC_MEMORY=1`` no agent reads Hindsight or Mem0 any more. So
that nothing is forgotten, :class:`~.topic_service.TopicMemoryService` reads
each old store once and files its memories as ``note`` sources, with their day
and a stable id. This module has the parts without a clock or a loop:

- the readers, one per old store (:func:`read_hindsight`, :func:`read_mem0`,
  :func:`read_files`). They write nothing into the old store;
- :class:`Spool`: what was read and is not filed yet, with vectors, so that
  recall can already use it;
- :func:`mark` and :func:`matches`: a statement that must not come back,
  kept as hashed words and a vector, never as text.
"""

from __future__ import annotations

import base64
import hashlib
import json
import re
from collections.abc import Callable, Iterable, Sequence
from pathlib import Path
from typing import Any

import numpy as np

from .memory_files import _write_atomic
from .topic_memory import Source
from .topic_memory.text import content_words, digest, one_line, scrub, sentences

HINDSIGHT, MEM0, FILES = "hindsight", "mem0", "files"
PARTS = (FILES, MEM0, HINDSIGHT)
#: The source id of every old memory starts with this.
PREFIX = "old-"
TITLE = "Earlier memory"
PAGE = 200
#: Two texts say the same thing about a person. Measured on labelled pairs
#: (``topic_memory.guard`` in the bench, TOPIC_MEMORY_RESULTS.md).
SAME_SCORE = 0.80
#: The memory knows something about this already, newer than the old store. No
#: limit is good here: "works in Bremen" is nearer to "lives in Bremen" than
#: "moved to Trier". It only counts until the takeover is done.
KNOWN_SCORE = 0.75
#: The share of words that two texts must have in common, seen from both.
#: ``ALONE``: the words decide without a look at the vectors. ``BLIND``: there
#: is no vector to look at.
ALONE, BLIND = 0.8, 0.6
_NOT_TELLING = {"user", "users", "nutzer", "nutzers", "benutzer", "benutzers", "forget", "vergiss"}


class Unreadable(RuntimeError):
    """The store can not be read now. The next start tries again."""


# -- what must not come back ------------------------------------------------------


def _hashes(text: str, salt: str) -> set[str]:
    # The start of a word, so that "drive" and "drives" are one.
    words = [w.rstrip("s")[:5] for w in content_words(text) if w not in _NOT_TELLING]
    return {hashlib.sha256(f"{salt}{w}".encode()).hexdigest()[:16] for w in words}


def mark(text: str, vec: bytes | None, salt: str) -> dict[str, Any]:
    return {"words": sorted(_hashes(text, salt)), "vec": base64.b64encode(vec).decode() if vec else ""}


def _same_words(marked: dict, text: str, salt: str, share: float = BLIND, of_text: float = 0.0) -> bool:
    gone, here = set(marked["words"]), _hashes(text, salt)
    both = len(gone & here)
    return bool(both) and both >= share * len(gone) and both >= (of_text or share) * len(here)


def unpack(vec: bytes) -> np.ndarray:
    return np.frombuffer(vec, dtype=np.float16).astype(np.float32)


def matches(marked: dict, text: str, vec: bytes | None, salt: str) -> bool:
    """``text`` says what the marked statement said."""
    if not vec or not marked["vec"]:
        return _same_words(marked, text, salt)
    if len(marked["words"]) > 1 and _same_words(marked, text, salt, ALONE):
        return True
    a, b = unpack(base64.b64decode(marked["vec"])), unpack(vec)
    return a.shape == b.shape and float(a @ b) >= SAME_SCORE


def without(text: str, marks: Sequence[dict], salt: str) -> str:
    """``text`` without the sentences that say it in nearly the same words. The
    user has just named it, so this is less strict ("I forgot the dog")."""
    if not marks:
        return text
    return "".join(s for s in sentences(text) if not any(_same_words(m, s, salt, of_text=0.5) for m in marks))


# -- the readers -------------------------------------------------------------------


def _item(ident: str, text: str, at: str, tags: Iterable[str] = ()) -> dict[str, Any] | None:
    text = scrub(str(text or "").strip())
    if not text:
        return None
    return {"id": f"{PREFIX}{ident}", "text": text, "at": at or "", "tags": sorted(tags)}


def read_hindsight(
    service: Any, bank_id: str, *, wait: float, left_out: Callable[[list[str]], bool]
) -> tuple[list[dict], bool]:
    """``(memories, complete)``. Not complete: the sidecar still works on
    turns from before the switch, so more can come. Observations are left out:
    Hindsight made them from the other memories."""
    if service is None or not (service.settings.data_dir / "pg0").exists():
        return [], True
    if not service.wait_ready(wait):
        raise Unreadable(f"the Hindsight sidecar is {getattr(service, 'state', 'not ready')}")
    api = service.api()
    if api is None:
        raise Unreadable("the Hindsight sidecar is gone")
    if bank_id not in api.list_banks():
        return [], True
    out: list[dict] = []
    for kind in ("world", "experience"):
        offset = 0
        while True:
            page = api.list_memories(bank_id, limit=PAGE, offset=offset, fact_type=kind)
            for row in page:
                tags = [str(t) for t in row.get("tags") or [] if str(t).startswith("connector:")]
                if left_out(tags):
                    continue
                at = str(row.get("mentioned_at") or row.get("date") or "")
                item = _item(f"h-{row.get('id')}", row.get("text") or "", at, tags)
                if item:
                    out.append(item)
            if len(page) < PAGE:
                break
            offset += len(page)
    return out, api.pending_operations(bank_id) == 0


def read_mem0(folder: Path, collection: str) -> list[dict]:
    """A Mem0 store that Hindsight has not taken yet. The folder is in the
    workspace of the agent, so the sandboxed reader opens it."""
    from .memory_hindsight import mem0_import_pending, read_mem0_facts

    if not mem0_import_pending(folder):
        return []
    try:
        facts = read_mem0_facts(folder, collection)
    except ValueError as exc:
        raise Unreadable(f"the Mem0 store was refused: {exc}") from None
    items = (_item(f"m-{f['id'] or digest(f['text'])[:24]}", f["text"], f["created_at"]) for f in facts)
    return [i for i in items if i]


_NOTE = re.compile(r"^- (?P<day>\d{4}-\d{2}-\d{2}|undated) \((?P<status>\w+), [^)]*\): (?P<text>.+)$")


def read_files(root: Path) -> list[dict]:
    """What did not fit into USER.md and MEMORY.md: the notes of an import
    (``imported_notes.md``) and those from before the last layout. The two
    files themselves are whole in every prompt, also over their budget, so
    they are not read. A candidate that the user never approved stays out."""
    from .memory_migrate import IMPORTED_NOTES, LEGACY_DIR, LEGACY_NOTES

    found: list[tuple[str, str]] = []
    day = ""
    for line in _lines(root / IMPORTED_NOTES):
        if line.startswith("## "):
            named = re.search(r"\d{4}-\d{2}-\d{2}", line)
            day = named.group(0) if named else ""
        elif line.startswith("- "):
            found.append((line[2:], day))
    for line in _lines(root / LEGACY_DIR / LEGACY_NOTES):
        note = _NOTE.match(line)
        if note and note["status"] == "note":
            found.append((note["text"], "" if note["day"] == "undated" else note["day"]))
    items = (_item(f"f-{digest(one_line(text))[:24]}", text, at) for text, at in found)
    return list({i["id"]: i for i in items if i}.values())


def _lines(path: Path) -> list[str]:
    try:
        return [] if path.is_symlink() else path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return []


# -- what waits to be filed -----------------------------------------------------------


class Spool:
    """The old memories of one Sidekick, oldest first, each with its vector.
    Two files next to the index, deleted when all is filed."""

    def __init__(self, base: Path) -> None:
        self._items_file = base.with_name(base.name + ".old.json")
        self._vectors_file = base.with_name(base.name + ".old.npy")
        #: ``{"id", "gone": True}`` is one that must not be filed.
        self.items: list[dict] = []
        self._matrix = np.zeros((0, 0), dtype=np.float16)
        try:
            self.items = json.loads(self._items_file.read_text(encoding="utf-8"))
            self._matrix = np.load(self._vectors_file, allow_pickle=False)
        except (OSError, ValueError):
            self.items = []
        if len(self.items) != len(self._matrix):
            self.items, self._matrix = [], np.zeros((0, 0), dtype=np.float16)

    def add(self, items: list[dict], vectors: list[bytes]) -> None:
        if not items:
            return
        order = sorted(range(len(items)), key=lambda i: items[i]["at"])
        new = np.stack([np.frombuffer(vectors[i], dtype=np.float16) for i in order])
        self._matrix = np.concatenate([self._matrix, new]) if len(self.items) else new
        self.items += [items[i] for i in order]
        self.save()

    def save(self) -> None:
        # The vectors first: after a stop in between the lengths differ, and
        # the store is read again.
        tmp = self._vectors_file.with_name(self._vectors_file.name + ".tmp.npy")
        np.save(tmp, self._matrix)
        tmp.replace(self._vectors_file)
        _write_atomic(self._items_file, json.dumps(self.items, ensure_ascii=False))

    def delete(self) -> None:
        self._items_file.unlink(missing_ok=True)
        self._vectors_file.unlink(missing_ok=True)
        self.items, self._matrix = [], np.zeros((0, 0), dtype=np.float16)

    def vector(self, i: int) -> bytes:
        return self._matrix[i].tobytes()

    def drop(self, start: int, gone: Callable[[dict, bytes], bool]) -> int:
        """Delete the text of each waiting item for which ``gone`` holds."""
        count = 0
        for i in range(start, len(self.items)):
            item = self.items[i]
            if not item.get("gone") and gone(item, self.vector(i)):
                self.items[i] = {"id": item["id"], "gone": True}
                self._matrix[i] = 0
                count += 1
        if count:
            self.save()
        return count

    def nearest(self, start: int, query: bytes, limit: int) -> list[tuple[float, int]]:
        if start >= len(self.items):
            return []
        want = unpack(query)
        if want.size != self._matrix.shape[1]:
            return []
        scores = np.einsum("ij,j->i", self._matrix[start:].astype(np.float32), want)
        best = np.argsort(-scores)[:limit]
        return [(float(scores[i]), start + int(i)) for i in best if not self.items[start + int(i)].get("gone")]


def source_of(item: dict) -> Source:
    names = ", ".join(t.removeprefix("connector:") for t in item["tags"])
    return Source("note", item["id"], item["text"], item["at"], f"{TITLE} ({names})" if names else TITLE,
                  dated=bool(item["at"]))


__all__ = [
    "FILES", "HINDSIGHT", "KNOWN_SCORE", "MEM0", "PARTS", "PREFIX", "SAME_SCORE", "Spool", "TITLE", "Unreadable",
    "mark", "matches", "read_files", "read_hindsight", "read_mem0", "source_of", "without",
]
