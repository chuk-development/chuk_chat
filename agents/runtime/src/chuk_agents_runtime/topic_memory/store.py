"""Files and index together: every change of a fact goes through here.

A change is written in three steps: the plan into the journal, the lines into
the files, the rows into the index. When the process stops between two steps,
:meth:`Store.recover` does the open steps again. Each step can run twice.

All methods with ``locked`` in the docstring need the workspace lock.
"""

from __future__ import annotations

import json
import logging
from dataclasses import asdict, dataclass, field
from pathlib import Path

from ..memory import neutralize
from ..memory_files import _write_atomic
from .files import INDEX_NAME, Document, TopicFiles, new_document
from .index import Index
from .lock import WorkspaceLock
from .sources import Sources
from .text import digest, find_spans, new_id, norm, now
from .types import USER, Change, Row, TopicMemoryError

logger = logging.getLogger(__name__)
INDEX_BUDGET = 4_000


@dataclass(frozen=True)
class Edit:
    """One fact before and after. ``None`` = it is not there."""

    before: Row | None
    after: Row | None
    #: Put a new line below this fact.
    below: str = ""

    def pack(self) -> dict:
        return {
            "before": asdict(self.before) if self.before else None,
            "after": asdict(self.after) if self.after else None,
            "below": self.below,
        }

    @classmethod
    def unpack(cls, data: dict) -> "Edit":
        before, after = data["before"], data["after"]
        return cls(Row(**before) if before else None, Row(**after) if after else None, data["below"])

    def turned(self) -> "Edit":
        return Edit(self.after, self.before)


@dataclass
class Extra:
    """What else belongs to a change. It is in the journal, so a stopped
    write does not lose it."""

    #: path -> (title, summary) of a topic that the change creates.
    topics: dict[str, tuple[str, str]] = field(default_factory=dict)
    #: (fact id, source ref, quote, day)
    evidence: list[tuple[str, str, str, str]] = field(default_factory=list)
    #: (ref, hash, n) of the claim that is filed with this change.
    claim: tuple[str, str, int] | None = None
    #: old fact id -> the fact that it was merged into.
    alias: dict[str, str] = field(default_factory=dict)
    #: the journal entry that this change takes back.
    undoes: str = ""
    #: ids that this change deletes for good, journal and quotes included.
    forgets: list[str] = field(default_factory=list)


class Store:
    def __init__(self, workspace: Path, db_path: Path) -> None:
        memory = Path(workspace) / "memory"
        db_path = Path(db_path)
        db_path.parent.mkdir(parents=True, exist_ok=True)
        self.files = TopicFiles(memory / "topics")
        self.index = Index(db_path)
        self.sources = Sources(memory / "sources", self.index)
        self.lock = WorkspaceLock(db_path.with_name(db_path.name + ".lock"))

    # -- one change ----------------------------------------------------------

    def commit(
        self, op: str, source: str, edits: list[Edit], extra: Extra | None = None,
        vectors: dict[str, bytes] | None = None,
    ) -> str:
        """Do one change, locked. Returns its journal id."""
        extra = extra or Extra()
        for path in {r.path for e in edits for r in (e.before, e.after) if r}:
            self.files.absolute(path)
        change_id = new_id()
        self.index.run(
            "INSERT INTO journal(id, at, op, source, rows, extra, state) VALUES(?, ?, ?, ?, ?, ?, 'open')",
            (change_id, now(), op, source, _json([e.pack() for e in edits]), _json(asdict(extra))),
        )
        self._write_files(edits, extra)
        self._write_index(change_id, edits, extra, vectors or {})
        return change_id

    def recover(self) -> int:
        """Finish the changes that a stopped process left open, locked."""
        rows = self.index.all("SELECT id, rows, extra FROM journal WHERE state='open' ORDER BY n")
        for change_id, packed, more in rows:
            edits = [Edit.unpack(e) for e in json.loads(packed)]
            data = json.loads(more)
            extra = Extra(
                topics={k: (v[0], v[1]) for k, v in data["topics"].items()},
                evidence=[tuple(e) for e in data["evidence"]],
                claim=tuple(data["claim"]) if data["claim"] else None,
                alias=data["alias"], undoes=data["undoes"], forgets=data["forgets"],
            )
            try:
                self._write_files(edits, extra)
            except TopicMemoryError:
                logger.warning("an open memory change points out of the folder; dropped")
                self.index.run("UPDATE journal SET state='dropped' WHERE id=?", (change_id,))
                continue
            self._write_index(change_id, edits, extra, {})
        return len(rows)

    def _write_files(self, edits: list[Edit], extra: Extra) -> None:
        arriving = {e.after.path for e in edits if e.after}
        leaving = {e.before.path for e in edits if e.before} - arriving
        # First where lines arrive: a stop in between leaves a line twice, not
        # never.
        for path in [*sorted(arriving), *sorted(leaving)]:
            self._write_file(path, edits, extra)

    def _write_file(self, path: str, edits: list[Edit], extra: Extra) -> None:
        for _ in range(5):
            raw = self.files.read(path)
            if raw is None:
                if not any(e.after and e.after.path == path for e in edits):
                    return
                title, summary = extra.topics.get(path) or self._topic_head(path)
                doc = new_document(title, summary)
            else:
                doc = Document(raw)
            removed = False
            for edit in edits:
                removed |= self._edit_line(doc, path, edit)
            text = doc.render()
            if text == raw:
                return
            if self.files.read(path) != raw:
                continue  # The user saved the file just now: read it again.
            if removed and doc.only_skeleton():
                self.files.delete(path)
                self.index.run("DELETE FROM topics WHERE path=?", (path,))
                return
            self.files.write(path, text)
            known = self.index.one("SELECT hash FROM topics WHERE path=?", (path,))
            in_step = raw is None or (known is not None and known[0] == digest(raw))
            self.note_file(path, text, doc, in_step=in_step)
            return
        raise TopicMemoryError(f"the topic file changes all the time: {path}")

    @staticmethod
    def _edit_line(doc: Document, path: str, edit: Edit) -> bool:
        before = edit.before if edit.before and edit.before.path == path else None
        after = edit.after if edit.after and edit.after.path == path else None
        row = before or after
        if row is None:
            return False
        line = doc.find(row.id)
        if line and line.text not in {r.text for r in (edit.before, edit.after) if r}:
            return False  # The user changed the line since: the line wins.
        if after:
            doc.put(after, after=edit.below)
            return False
        doc.remove(row.id)
        return line is not None

    def _topic_head(self, path: str) -> tuple[str, str]:
        found = self.index.one("SELECT title, summary FROM topics WHERE path=?", (path,))
        if found:
            return found
        name = path.rsplit("/", 1)[-1].removesuffix(".md").replace("-", " ")
        return name[:1].upper() + name[1:], ""

    def note_file(self, path: str, text: str, doc: Document, *, in_step: bool = True) -> None:
        """Remember what the file looks like. ``in_step=False``: it also has
        an edit of the user that the index does not know; the next sync
        reads it."""
        stat = self.files.absolute(path).stat()
        title = doc.title or self._topic_head(path)[0]
        self.index.run(
            "INSERT INTO topics(path, title, summary, hash, mtime, size, updated) VALUES(?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(path) DO UPDATE SET hash=excluded.hash, mtime=excluded.mtime, size=excluded.size, "
            "updated=excluded.updated, "
            "vec=CASE WHEN title=excluded.title AND summary=excluded.summary THEN vec END, "
            "title=excluded.title, summary=excluded.summary",
            (path, *(s.encode("utf-8", "replace").decode() for s in (title, doc.summary)),
             digest(text) if in_step else "", stat.st_mtime_ns if in_step else 0, stat.st_size, now()),
        )

    def _write_index(self, change_id: str, edits: list[Edit], extra: Extra, vectors: dict[str, bytes]) -> None:
        with self.index.write():
            for edit in edits:
                if edit.after:
                    self.index.put(edit.after, vectors.get(edit.after.id))
                elif edit.before:
                    self.index.remove(edit.before.id)
            for item in extra.evidence:
                self.add_evidence(*item)
            for old, target in extra.alias.items():
                self.index.run("INSERT OR REPLACE INTO alias VALUES(?, ?)", (old, target))
            if extra.claim:
                self.claim_done(extra.claim)
            if extra.undoes:
                self.index.run("UPDATE journal SET undone=1 WHERE id=?", (extra.undoes,))
                for edit in edits:
                    if edit.after:
                        self.index.run("DELETE FROM alias WHERE old=?", (edit.after.id,))
            self.index.run("UPDATE journal SET state='done' WHERE id=?", (change_id,))
            if extra.forgets:
                self._erase(extra.forgets)
                self.index.run("DELETE FROM journal WHERE id=?", (change_id,))
        if extra.forgets:
            self.index.erase()

    def add_evidence(self, fact_id: str, ref: str, quote: str, day: str) -> None:
        self.index.run("INSERT OR IGNORE INTO evidence VALUES(?, ?, ?, ?)", (fact_id, ref, quote, day))

    def claim_done(self, claim: tuple[str, str, int]) -> None:
        self.index.run("UPDATE claims SET done=1 WHERE ref=? AND hash=? AND n=?", claim)

    # -- links between facts ---------------------------------------------------

    def unlink(self, fact_id: str, *, gone: bool = False) -> list[Edit]:
        """The edits that take ``fact_id`` out of the ``conflict`` of all
        other facts, locked; with ``gone`` also out of their ``by``."""
        out: list[Edit] = []
        for row in self.index.rows('id != ? AND (conflict=? OR "by"=?)', (fact_id,) * 3):
            after = row.but(
                by="" if gone and row.by == fact_id else row.by,
                conflict="" if row.conflict == fact_id else row.conflict,
            )
            if after != row:
                out.append(Edit(row, after))
        return out

    # -- undo ------------------------------------------------------------------

    def undo(self, change_id: str) -> None:
        """Take one change back, locked."""
        found = self.index.one("SELECT rows, undone, state FROM journal WHERE id=?", (change_id,))
        if found is None or found[2] != "done":
            raise TopicMemoryError("there is no such change")
        if found[1]:
            raise TopicMemoryError("the change is already undone")
        edits = [Edit.unpack(e).turned() for e in json.loads(found[0])]
        if not edits:
            raise TopicMemoryError("the change can not be undone: a part of it was forgotten")
        for edit in edits:
            row = edit.before or edit.after
            here = self.index.get(row.id)  # type: ignore[union-attr]
            if _shape(here) != _shape(edit.before):
                raise TopicMemoryError("a fact of this change has changed since; undo the newer change first")
        self.commit("undo", USER, edits, Extra(undoes=change_id))

    def changes(self, limit: int) -> list[Change]:
        out: list[Change] = []
        for change_id, at, op, source, packed, undone in self.index.all(
            "SELECT id, at, op, source, rows, undone FROM journal WHERE state='done' ORDER BY n DESC LIMIT ?",
            (max(0, limit),),
        ):
            edits = [Edit.unpack(e) for e in json.loads(packed)]
            rows = [r for e in edits for r in (e.before, e.after) if r]
            # The line that the user reads as "was" and "is now".
            gone = [e.before for e in edits if e.before and (not e.after or _shape(e.after) != _shape(e.before))]
            here = [e.after for e in edits if e.after and (not e.before or _shape(e.after) != _shape(e.before))]
            fresh = [r for r in here if not r.history] or here
            out.append(Change(
                id=change_id, at=at, op=op,
                fact_ids=list(dict.fromkeys(r.id for r in rows)),
                paths=sorted({r.path for r in rows}),
                before=gone[0].text if gone else None, after=fresh[0].text if fresh else None,
                source=source, undone=bool(undone),
            ))
        return out

    # -- real deletion ---------------------------------------------------------

    def forget(self, fact_id: str) -> list[str]:
        """Delete a fact everywhere, locked: its line, the index, the journal
        and its quotes in the sources. Returns the changed paths."""
        row = self.index.get(fact_id)
        if row is None:
            raise TopicMemoryError("there is no such fact")
        ids = [r[0] for r in self.index.all(
            "WITH RECURSIVE x(id) AS (VALUES(?) UNION SELECT a.old FROM alias a JOIN x ON a.id = x.id) "
            "SELECT id FROM x", (fact_id,),
        )]
        marks = ", ".join("?" * len(ids))
        quotes: dict[str, list[str]] = {}
        for ref, quote in self.index.all(f"SELECT ref, quote FROM evidence WHERE fact IN ({marks})", ids):
            quotes.setdefault(ref, []).append(quote)
        # The sources first: after a stop the fact is still there, and the
        # user can forget it again.
        for ref, found in quotes.items():
            self.sources.redact(ref, found)
            self._clean_siblings(ref, found)
        edits = [Edit(row, None), *self.unlink(fact_id, gone=True)]
        self.commit("forget", USER, edits, Extra(forgets=ids))
        return sorted({e.before.path for e in edits if e.before})

    def _erase(self, ids: list[str]) -> None:
        marks = ", ".join("?" * len(ids))
        self.index.run(f"DELETE FROM evidence WHERE fact IN ({marks})", ids)
        self.index.run(f"DELETE FROM alias WHERE id IN ({marks}) OR old IN ({marks})", [*ids, *ids])
        self._clean_journal(set(ids))

    def _clean_siblings(self, ref: str, quotes: list[str]) -> None:
        """Other facts can quote the same sentence, and claims can wait."""
        gone = {norm(q) for q in quotes}
        for fact, quote in self.index.all("SELECT fact, quote FROM evidence WHERE ref=?", (ref,)):
            if quote and any(find_spans(quote, q) or find_spans(q, quote) for q in quotes):
                self.index.run("UPDATE OR REPLACE evidence SET quote='' WHERE fact=? AND ref=? AND quote=?", (fact, ref, quote))
        for hashed, n, data in self.index.all("SELECT hash, n, data FROM claims WHERE ref=?", (ref,)):
            if norm(json.loads(data).get("quote", "")) in gone:
                self.index.run("UPDATE claims SET done=1, data='{}' WHERE ref=? AND hash=? AND n=?", (ref, hashed, n))

    def _clean_journal(self, ids: set[str]) -> None:
        for n, packed in self.index.all("SELECT n, rows FROM journal"):
            if not any(i in packed for i in ids):
                continue
            edits = json.loads(packed)
            left = [e for e in edits if (e["before"] or e["after"])["id"] not in ids]
            if any((r or {}).get("id") not in ids and r for e in left for r in (e["before"], e["after"])):
                # What is left of a bigger change has no undo: half of it
                # would come back.
                self.index.run("UPDATE journal SET rows='[]', undone=1 WHERE n=?", (n,))
            else:
                self.index.run("DELETE FROM journal WHERE n=?", (n,))

    # -- INDEX.md ----------------------------------------------------------------

    def write_index_file(self, budget: int = INDEX_BUDGET) -> None:
        """One line per topic, locked. Over ``budget`` the topics that changed
        last keep their line; the others are counted per folder."""
        text = self.index_text(budget)
        path = self.files.root / INDEX_NAME
        try:
            if path.read_text(encoding="utf-8") == text:
                return
        except (OSError, UnicodeDecodeError):
            pass
        _write_atomic(path, text)

    def index_text(self, budget: int = INDEX_BUDGET) -> str:
        topics = self.index.all(
            "SELECT t.path, t.title, t.summary, count(f.id), max(coalesce(f.date, '')) FROM topics t "
            "LEFT JOIN facts f ON f.path = t.path AND f.history = 0 GROUP BY t.path ORDER BY t.updated DESC, t.path"
        )
        head = "# Topics\n\nGenerated. Edits here are lost. Paths are below `memory/topics/`.\n\n"
        lines: dict[str, str] = {}
        folders: dict[str, int] = {}
        for path, title, summary, count, day in topics:
            folders[path.rpartition("/")[0]] = folders.get(path.rpartition("/")[0], 0) + 1
            text = f"- {path}: {title}" + (f". {summary[:160]}" if summary else "")
            lines[path] = neutralize(f"{text} ({count}{', ' + day if day else ''})") + "\n"
        whole = head + "".join(lines[p] for p in sorted(lines))
        if len(whole) <= budget:
            return whole
        kept: list[str] = []
        note = "\nMore topics, not listed. Search the memory for them:\n"
        for path in lines:
            left = dict(folders)
            for p in [*kept, path]:
                left[p.rpartition("/")[0]] -= 1
            tail = note + _folder_lines(left)
            if len(head) + sum(len(lines[p]) for p in [*kept, path]) + len(tail) > budget:
                break
            kept.append(path)
        left = dict(folders)
        for p in kept:
            left[p.rpartition("/")[0]] -= 1
        text = head + "".join(lines[p] for p in sorted(kept)) + note + _folder_lines(left)
        if len(text) > budget:
            text = head + f"{len(lines)} topics in {len(folders)} folders. Search the memory for them.\n"
        return text[:budget]


def _folder_lines(left: dict[str, int]) -> str:
    return "".join(f"- {folder or '.'}/: {n}\n" for folder, n in sorted(left.items()) if n)


def _shape(row: Row | None) -> tuple | None:
    return (row.path, row.text, row.history, row.until, row.by, row.conflict, row.source) if row else None


def _json(value: object) -> str:
    return json.dumps(value, ensure_ascii=False)
