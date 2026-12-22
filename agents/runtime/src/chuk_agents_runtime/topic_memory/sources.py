"""The raw input: ``memory/sources/<kind>/<ref>.<hash>.md``.

The text is stored as it came, without secrets. A file whose name ends in
``.pending.md`` is not filed yet, so a lost index does not cost the state.
Only ``forget`` changes a stored text."""

from __future__ import annotations

import json
import logging
import re
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

from ..memory_files import _write_atomic
from .index import Index
from .text import (
    content_words, cut_spans, digest, drop_forgotten, find_spans, iso_time, local_date, norm,
    overlap, scrub, sentences, tombstone,
)
from .types import SOURCE_KINDS, Source, TopicMemoryError

logger = logging.getLogger(__name__)
#: An import retries a source this often by itself. After that it waits for a
#: new ``ingest`` of the same source.
MAX_ATTEMPTS = 5
_MARK = re.compile(r"^(User|Assistant):[ \t]*", re.MULTILINE)
_COLUMNS = "ref, hash, kind, id, title, at, day, file, state"


@dataclass(frozen=True)
class Stored:
    ref: str
    hash: str
    kind: str
    id: str
    title: str
    at: str
    #: Empty when nobody knows the age of the text.
    day: str
    file: str
    state: str

    @property
    def key(self) -> tuple[str, str]:
        return self.ref, self.hash


def source_ref(kind: str, source_id: str) -> str:
    """The word in the ``s:`` part of a fact. Different ids never share one."""
    clean = re.sub(r"[^0-9A-Za-z_-]+", "-", source_id).strip("-")[:40]
    if clean != source_id:
        clean = f"{clean}-{digest(source_id)[:8]}".strip("-")
    return f"{kind}-{clean}"


def speakers(kind: str, text: str) -> list[tuple[str, str]]:
    """``(role, text)`` parts; the role is ``user`` or ``assistant``."""
    marks = list(_MARK.finditer(text)) if kind in ("turn", "import") else []
    if not marks:
        return [("user", text)]
    parts = [("user", text[: marks[0].start()])]
    for mark, following in zip(marks, [*marks[1:], None], strict=True):
        parts.append((mark.group(1).lower(), text[mark.end() : following.start() if following else None]))
    return [(role, part) for role, part in parts if part.strip()]


class Sources:
    def __init__(self, root: Path, index: Index) -> None:
        self.root = root
        self.index = index

    # -- files ---------------------------------------------------------------

    def _path(self, file: str) -> Path:
        path = self.root / file
        if path.is_symlink() or not path.parent.resolve().is_relative_to(self.root.resolve()):
            raise TopicMemoryError("the source path leaves the memory folder")
        return path

    def _read(self, file: str) -> tuple[dict, str]:
        path = self._path(file)
        if not path.exists():
            # Stopped between the rename and the index write of ``finish``.
            path = self._path(file.replace(".pending.md", ".md"))
        raw = path.read_bytes().decode("utf-8", "replace")
        head, _, text = raw.removeprefix("---\n").partition("\n---\n")
        data: dict = {}
        for line in head.split("\n"):
            key, _, value = line.partition(": ")
            try:
                data[key] = json.loads(value)
            except ValueError:
                continue
        return data, text

    def _write(self, file: str, data: dict, text: str) -> None:
        head = "\n".join(f"{k}: {json.dumps(v, ensure_ascii=False)}" for k, v in data.items())
        _write_atomic(self._path(file), f"---\n{head}\n---\n{text}")

    def text(self, stored: Stored) -> str:
        return self._read(stored.file)[1]

    # -- state ---------------------------------------------------------------

    def save(self, source: Source) -> Stored:
        """Store ``source`` once. The same content again gives the first one."""
        if source.kind not in SOURCE_KINDS or source.kind == "user":
            raise TopicMemoryError(f"unknown source kind: {source.kind!r}")
        if not str(source.id).strip():
            raise TopicMemoryError("a source needs an id")
        text = scrub(source.text.replace("\r\n", "\n")).encode("utf-8", "replace").decode("utf-8")
        ref, hashed = source_ref(source.kind, str(source.id)), digest(text)
        old = self.get(ref, hashed)
        if old:
            return old
        forgotten = self.tombstones(ref)
        text = drop_forgotten(text, forgotten)
        file = f"{source.kind}/{ref}.{hashed[:12]}.pending.md"
        out = Stored(
            ref, hashed, source.kind, str(source.id), scrub(" ".join(source.title.split())),
            iso_time(source.at), local_date(source.at) if source.dated else "", file, "pending",
        )
        data = {k: getattr(out, k) for k in ("kind", "id", "title", "at", "day", "hash")}
        self._write(file, {**data, "forgotten": forgotten}, text)
        self._insert(out)
        return self.get(ref, hashed) or out

    def _insert(self, stored: Stored) -> None:
        values = [getattr(stored, c) for c in _COLUMNS.split(", ")]
        self.index.run(
            f"INSERT OR IGNORE INTO sources({_COLUMNS}) VALUES({', '.join('?' * len(values))})", values
        )

    def get(self, ref: str, hashed: str) -> Stored | None:
        found = self.index.one(f"SELECT {_COLUMNS} FROM sources WHERE ref=? AND hash=?", (ref, hashed))
        return Stored(*found) if found else None

    def versions(self, ref: str) -> list[Stored]:
        """All stored versions, newest first. A chat that grew has several."""
        rows = self.index.all(f"SELECT {_COLUMNS} FROM sources WHERE ref=? ORDER BY rowid DESC", (ref,))
        return [Stored(*r) for r in rows]

    def pending(self) -> list[tuple[str, str]]:
        return self.index.all(
            "SELECT ref, hash FROM sources WHERE state='pending' AND attempts < ? ORDER BY at, rowid",
            (MAX_ATTEMPTS,),
        )

    def failed(self, stored: Stored) -> None:
        self.index.run("UPDATE sources SET attempts=attempts+1 WHERE ref=? AND hash=?", stored.key)

    def retry(self, stored: Stored) -> None:
        self.index.run("UPDATE sources SET attempts=0 WHERE ref=? AND hash=?", stored.key)

    def finish(self, stored: Stored) -> None:
        """All claims are filed: the claims go, the file gets its last name."""
        done = stored.file.replace(".pending.md", ".md")
        if done != stored.file and self._path(stored.file).exists():
            self._path(stored.file).replace(self._path(done))
        with self.index.write():
            self.index.run("UPDATE sources SET state='done', file=? WHERE ref=? AND hash=?", (done, *stored.key))
            self.index.run("DELETE FROM claims WHERE ref=? AND hash=?", stored.key)

    def register_files(self) -> None:
        """Read the state back from the files, for an index that is new."""
        if self.index.one("SELECT 1 FROM sources LIMIT 1"):
            return
        found: list[tuple[float, Stored]] = []
        for path in self.root.glob("*/*.md"):
            if path.is_symlink() or path.name.startswith("."):
                continue
            file = path.relative_to(self.root).as_posix()
            try:
                data, _ = self._read(file)
                kind, source_id = str(data["kind"]), str(data["id"])
                state = "pending" if file.endswith(".pending.md") else "done"
                found.append((path.stat().st_mtime, Stored(
                    source_ref(kind, source_id), str(data["hash"]), kind, source_id,
                    str(data.get("title", "")), str(data["at"]), str(data["day"]), file, state,
                )))
            except (OSError, KeyError):
                logger.warning("a memory source file could not be read")
        with self.index.write():
            for _, stored in sorted(found, key=lambda f: f[0]):
                self._insert(stored)

    # -- what to read --------------------------------------------------------

    def unread(self, stored: Stored) -> list[tuple[str, str, bool]]:
        """``(role, sentence, new)`` of a source. A sentence that an earlier,
        finished version of the same source had is not new. So a chat that
        grew is not read twice, and what was forgotten stays forgotten."""
        old: Counter[str] = Counter()
        lead: list[str] = []
        for version in self.versions(stored.ref):
            if version.state == "done" and version.hash != stored.hash:
                units = self._units(version)
                old.update({norm(s) for _, s in units if len(norm(s).split()) >= 5})
                lead = max(lead, [norm(s) for _, s in units], key=len)
        out: list[tuple[str, str, bool]] = []
        same = True
        for i, (role, sentence) in enumerate(self._units(stored)):
            plain = norm(sentence)
            # A short answer ("No.") counts as read only in the same place.
            same = same and i < len(lead) and lead[i] == plain
            out.append((role, sentence, not (same or plain in old)))
        return out

    def _units(self, stored: Stored) -> list[tuple[str, str]]:
        return [(r, s) for r, part in speakers(stored.kind, self.text(stored)) for s in sentences(part)]

    def quote_for(self, ref: str, text: str) -> str:
        """The sentence that a fact most likely came from. For facts that
        were read back from the files, where no quote stands."""
        words = content_words(text)
        best, score = "", 0.0
        for version in self.versions(ref):
            for role, sentence in self._units(version):
                share = overlap(words, sentence) if role == "user" else 0.0
                if share > score:
                    best, score = sentence.strip(), share
        return best if score >= 0.5 else ""

    # -- forget --------------------------------------------------------------

    def tombstones(self, ref: str) -> list[str]:
        out: dict[str, None] = {}
        for version in self.versions(ref):
            try:
                out.update(dict.fromkeys(self._read(version.file)[0].get("forgotten") or []))
            except OSError:
                continue
        return list(out)

    def redact(self, ref: str, quotes: list[str]) -> None:
        """Cut ``quotes`` out of every version, and keep only their hashes so
        that a new import of this source does not bring them back."""
        quotes = [q for q in quotes if norm(q)]
        if not quotes:
            return
        marks = [tombstone(q) for q in quotes]
        for version in self.versions(ref):
            try:
                data, text = self._read(version.file)
            except OSError:
                continue
            spans = [span for q in quotes for span in find_spans(text, q)]
            data["forgotten"] = list(dict.fromkeys([*(data.get("forgotten") or []), *marks]))
            self._write(version.file, data, cut_spans(text, spans))
