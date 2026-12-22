"""The index: SQLite with full text, vectors, sources and the journal.

It holds nothing that the files need. When it is lost, ``sync`` builds it
again from ``topics/`` and ``sources/``; only the journal is gone then.
"""

from __future__ import annotations

import sqlite3
import threading
from collections.abc import Iterable, Iterator, Sequence
from contextlib import contextmanager
from dataclasses import asdict, fields
from pathlib import Path
from typing import Any

import numpy as np

from .text import content_words, norm
from .types import Row

SCHEMA_VERSION = 1
#: Dimensions that the first, fast pass compares. Qwen3 and nomic embeddings
#: are made so that a prefix is a good vector too; the full one ranks the hits.
HEAD_DIMS = 256

_SCHEMA = """
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS facts (
  n INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, path TEXT NOT NULL, text TEXT NOT NULL,
  date TEXT NOT NULL, source TEXT NOT NULL, history INTEGER NOT NULL, until TEXT NOT NULL,
  "by" TEXT NOT NULL, conflict TEXT NOT NULL, entity TEXT NOT NULL, attribute TEXT NOT NULL,
  at TEXT NOT NULL, entity_n TEXT NOT NULL, attribute_n TEXT NOT NULL, text_n TEXT NOT NULL,
  rev INTEGER NOT NULL, head BLOB);
-- The full vectors apart: the first pass then reads 25 MB, not 200.
CREATE TABLE IF NOT EXISTS vectors (n INTEGER PRIMARY KEY, vec BLOB NOT NULL);
CREATE INDEX IF NOT EXISTS facts_path ON facts(path);
CREATE INDEX IF NOT EXISTS facts_entity ON facts(entity_n, attribute_n);
CREATE INDEX IF NOT EXISTS facts_text ON facts(text_n);
CREATE INDEX IF NOT EXISTS facts_rev ON facts(rev);
CREATE INDEX IF NOT EXISTS facts_no_vec ON facts(n) WHERE head IS NULL;
CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(text, entity, tokenize='unicode61 remove_diacritics 2');
CREATE TABLE IF NOT EXISTS topics (
  path TEXT PRIMARY KEY, title TEXT NOT NULL, summary TEXT NOT NULL, hash TEXT NOT NULL,
  mtime INTEGER NOT NULL, size INTEGER NOT NULL, updated TEXT NOT NULL, vec BLOB);
CREATE TABLE IF NOT EXISTS sources (
  ref TEXT NOT NULL, hash TEXT NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL, title TEXT NOT NULL,
  at TEXT NOT NULL, day TEXT NOT NULL, file TEXT NOT NULL, state TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (ref, hash));
CREATE INDEX IF NOT EXISTS sources_state ON sources(state, at);
CREATE TABLE IF NOT EXISTS claims (
  ref TEXT NOT NULL, hash TEXT NOT NULL, n INTEGER NOT NULL, data TEXT NOT NULL,
  done INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (ref, hash, n));
CREATE TABLE IF NOT EXISTS evidence (
  fact TEXT NOT NULL, ref TEXT NOT NULL, quote TEXT NOT NULL, day TEXT NOT NULL,
  PRIMARY KEY (fact, ref, quote));
CREATE INDEX IF NOT EXISTS evidence_ref ON evidence(ref);
CREATE TABLE IF NOT EXISTS alias (old TEXT PRIMARY KEY, id TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS journal (
  n INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE, at TEXT NOT NULL, op TEXT NOT NULL,
  source TEXT NOT NULL, rows TEXT NOT NULL, extra TEXT NOT NULL, state TEXT NOT NULL,
  undone INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS journal_open ON journal(n) WHERE state = 'open';
"""

_COLUMNS = tuple(f.name for f in fields(Row))
_SELECT = "SELECT " + ", ".join(f'"{c}"' for c in _COLUMNS) + " FROM facts"


def _row(values: Sequence[Any]) -> Row:
    data = dict(zip(_COLUMNS, values, strict=True))
    data["history"] = bool(data["history"])
    return Row(**data)


def pack(vector: Sequence[float]) -> bytes:
    """A unit vector in half precision: 2 KB for 1024 dimensions."""
    array = np.asarray(vector, dtype=np.float32)
    size = float(np.linalg.norm(array))
    if array.ndim != 1 or not array.size or not np.isfinite(size) or size == 0:
        raise ValueError("the embedder returned an unusable vector")
    return (array / size).astype(np.float16).tobytes()


def _head(vec: bytes) -> bytes:
    return vec[: np.dtype(np.float16).itemsize * HEAD_DIMS]


def unpack(blob: bytes) -> np.ndarray:
    return np.frombuffer(blob, dtype=np.float16).astype(np.float32)


def _unit(matrix: np.ndarray) -> np.ndarray:
    size = np.linalg.norm(matrix, axis=-1, keepdims=True)
    return matrix / np.where(size == 0, 1, size)


class Index:
    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self._db = sqlite3.connect(path, check_same_thread=False, isolation_level=None, timeout=30)
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.execute("PRAGMA synchronous=NORMAL")
        # A forgotten fact must not stay in a free page.
        self._db.execute("PRAGMA secure_delete=ON")
        self._db.executescript(_SCHEMA)
        self._db.execute("INSERT INTO fts(fts, rank) VALUES('secure-delete', 1)")
        self._db.execute(
            "INSERT OR IGNORE INTO meta VALUES('schema', ?), ('rev', '0')", (str(SCHEMA_VERSION),)
        )
        path.chmod(0o600)
        self._ids: list[str] = []
        self._place: dict[str, int] = {}
        self._matrix = np.zeros((0, 0), dtype=np.float32)
        self._alive = np.zeros(0, dtype=bool)
        self._past = np.zeros(0, dtype=bool)
        self._seen_rev = -1

    def close(self) -> None:
        with self._lock:
            self._db.close()

    @contextmanager
    def write(self) -> Iterator[None]:
        """One transaction. Nested use joins the outer one."""
        with self._lock:
            if self._db.in_transaction:
                yield
                return
            self._db.execute("BEGIN IMMEDIATE")
            try:
                yield
            except BaseException:
                self._db.execute("ROLLBACK")
                raise
            self._db.execute("COMMIT")

    def all(self, sql: str, args: Iterable[Any] = ()) -> list[tuple]:
        with self._lock:
            return self._db.execute(sql, tuple(args)).fetchall()

    def one(self, sql: str, args: Iterable[Any] = ()) -> tuple | None:
        with self._lock:
            return self._db.execute(sql, tuple(args)).fetchone()

    def run(self, sql: str, args: Iterable[Any] = ()) -> int:
        with self._lock:
            return self._db.execute(sql, tuple(args)).rowcount

    # -- meta ----------------------------------------------------------------

    def meta(self, key: str, default: str = "") -> str:
        found = self.one("SELECT value FROM meta WHERE key=?", (key,))
        return found[0] if found else default

    def set_meta(self, key: str, value: str) -> None:
        self.run("INSERT INTO meta VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", (key, value))

    @property
    def rev(self) -> int:
        """Grows with every changed fact, in every process."""
        return int(self.meta("rev", "0"))

    # -- facts ---------------------------------------------------------------

    def get(self, fact_id: str) -> Row | None:
        found = self.one(f"{_SELECT} WHERE id=?", (fact_id,))
        return _row(found) if found else None

    def rows(self, where: str = "1", args: Iterable[Any] = ()) -> list[Row]:
        return [_row(v) for v in self.all(f"{_SELECT} WHERE {where}", args)]

    def put(self, row: Row, vec: bytes | None = None) -> None:
        """Insert or change a fact. Without ``vec`` an unchanged text keeps
        its vector; a changed text waits for :meth:`without_vector`."""
        with self.write():
            rev = self.rev + 1
            self.set_meta("rev", str(rev))
            text_n = norm(row.text)
            old = self.one("SELECT n, text_n, head FROM facts WHERE id=?", (row.id,))
            head = _head(vec) if vec else old[2] if old and old[1] == text_n else None
            values = [int(v) if isinstance(v, bool) else v for v in asdict(row).values()]
            values += [norm(row.entity), norm(row.attribute), text_n, rev, head]
            if old:
                n = old[0]
                names = [f'"{c}"=?' for c in (*_COLUMNS, "entity_n", "attribute_n", "text_n", "rev", "head")]
                self.run(f"UPDATE facts SET {', '.join(names)} WHERE n=?", (*values, n))
                self.run("DELETE FROM fts WHERE rowid=?", (n,))
            else:
                marks = ", ".join("?" * (len(values) + 1))
                self.run(f"INSERT INTO facts VALUES({marks})", (None, *values))
                n = self.one("SELECT last_insert_rowid()")[0]  # type: ignore[index]
            if vec:
                self.run("INSERT OR REPLACE INTO vectors VALUES(?, ?)", (n, vec))
            elif head is None:
                self.run("DELETE FROM vectors WHERE n=?", (n,))
            self.run("INSERT INTO fts(rowid, text, entity) VALUES(?, ?, ?)", (n, row.text, row.entity))

    def remove(self, fact_id: str) -> None:
        with self.write():
            found = self.one("SELECT n FROM facts WHERE id=?", (fact_id,))
            if found:
                self.run("DELETE FROM fts WHERE rowid=?", found)
                self.run("DELETE FROM vectors WHERE n=?", found)
                self.run("DELETE FROM facts WHERE n=?", found)
                self.set_meta("rev", str(self.rev + 1))

    def without_vector(self, limit: int) -> list[tuple[str, str]]:
        return self.all("SELECT id, text FROM facts WHERE head IS NULL LIMIT ?", (limit,))

    def set_vector(self, fact_id: str, text: str, vec: bytes) -> None:
        with self.write():
            rev = self.rev + 1
            if self.run("UPDATE facts SET head=?, rev=? WHERE id=? AND text=?", (_head(vec), rev, fact_id, text)):
                self.run("INSERT OR REPLACE INTO vectors SELECT n, ? FROM facts WHERE id=?", (vec, fact_id))
                self.set_meta("rev", str(rev))

    def use_embedder(self, stamp: str) -> None:
        """Vectors of two models can not be compared: drop the old ones."""
        if self.meta("embedder") == stamp:
            return
        with self.write():
            self.run("UPDATE facts SET head=NULL")
            self.run("DELETE FROM vectors")
            self.run("UPDATE topics SET vec=NULL")
            self.set_meta("rev", str(self.rev + 1))
            self.set_meta("embedder", stamp)
        self._seen_rev = -1

    # -- the three searches --------------------------------------------------

    def _refresh(self) -> None:
        """Bring the matrix in memory up to the index; only changed rows are
        read. Other processes write the same index."""
        rev = self.rev
        if rev == self._seen_rev:
            return
        changed = self.all(
            "SELECT id, history, head FROM facts WHERE rev > ? AND head IS NOT NULL", (self._seen_rev,)
        )
        if self._seen_rev < 0:
            self._ids, self._place = [], {}
            self._matrix = np.zeros((0, 0), dtype=np.float32)
            self._alive = np.zeros(0, dtype=bool)
            self._past = np.zeros(0, dtype=bool)
        if changed:
            heads = np.frombuffer(b"".join(c[2] for c in changed), dtype=np.float16)
            heads = _unit(heads.reshape(len(changed), -1).astype(np.float32))
            if self._matrix.size and self._matrix.shape[1] != heads.shape[1]:
                # Another process changed the embedder.
                self._seen_rev = -1
                return self._refresh()
            fresh = [c[0] for c in changed if c[0] not in self._place]
            for fact_id in fresh:
                self._place[fact_id] = len(self._ids)
                self._ids.append(fact_id)
            self._grow(len(self._ids), heads.shape[1])
            at = np.fromiter((self._place[c[0]] for c in changed), dtype=np.int64, count=len(changed))
            self._matrix[at] = heads
            self._alive[at] = True
            self._past[at] = np.fromiter((bool(c[1]) for c in changed), dtype=bool, count=len(changed))
        count = self.one(
            "SELECT (SELECT count(*) FROM facts) - (SELECT count(*) FROM facts WHERE head IS NULL)"
        )[0]  # type: ignore[index]
        if count != int(self._alive.sum()):
            here = {r[0] for r in self.all("SELECT id FROM facts WHERE head IS NOT NULL")}
            for fact_id, at in self._place.items():
                if fact_id not in here:
                    self._alive[at] = False
        self._seen_rev = rev

    def _grow(self, size: int, dims: int) -> None:
        if size <= len(self._matrix):
            return
        room = max(size, 64, len(self._matrix) * 3 // 2)
        matrix = np.zeros((room, dims), dtype=np.float32)
        if len(self._matrix):
            matrix[: len(self._matrix)] = self._matrix
        self._matrix = matrix
        for name in ("_alive", "_past"):
            flags = np.zeros(room, dtype=bool)
            old = getattr(self, name)
            flags[: len(old)] = old
            setattr(self, name, flags)

    def nearest(self, vec: bytes, limit: int, *, history: bool) -> list[tuple[str, float]]:
        """``(fact id, cosine)``, best first."""
        with self._lock:
            self._refresh()
            size = len(self._ids)
            if not size:
                return []
            query = unpack(vec)
            # Not ``@``: BLAS starts a thread per core for this small product,
            # and on a busy machine they wait for each other (110 ms, not 5).
            scores = np.einsum("ij,j->i", self._matrix[:size], _unit(query[: self._matrix.shape[1]]))
            allowed = self._alive[:size] if history else self._alive[:size] & ~self._past[:size]
            scores[~allowed] = -2
            pool = min(size, max(limit * 4, 64))
            top = np.argpartition(-scores, pool - 1)[:pool]
            ids = [self._ids[i] for i in top if scores[i] > -2]
        return self.cosines(ids, vec)[:limit]

    def cosines(self, ids: Sequence[str], vec: bytes) -> list[tuple[str, float]]:
        if not ids:
            return []
        marks = ", ".join("?" * len(ids))
        found = self.all(f"SELECT f.id, v.vec FROM facts f JOIN vectors v ON v.n = f.n WHERE f.id IN ({marks})", ids)
        query = unpack(vec)
        scored = [(i, float(unpack(v) @ query)) for i, v in found if len(v) == len(vec)]
        return sorted(scored, key=lambda s: -s[1])

    def words(self, text: str, limit: int, *, history: bool) -> list[str]:
        """Full text search, best first. The 12 longest words are enough and
        keep a long claim fast."""
        words = sorted(content_words(text), key=len, reverse=True)[:12]
        if not words:
            return []
        match = " OR ".join('"' + w.replace('"', "") + '"' for w in words)
        # Rank first, then look at the rows: a join would read every match.
        ranked = self.all(
            "SELECT rowid FROM fts WHERE fts MATCH ? ORDER BY rank LIMIT ?", (match, limit if history else limit * 4)
        )
        places = {n: i for i, (n,) in enumerate(ranked)}
        marks = ", ".join("?" * len(places))
        found = self.all(f"SELECT n, id FROM facts WHERE n IN ({marks}) AND history <= ?", (*places, int(history)))
        return [i for _, i in sorted(found, key=lambda f: places[f[0]])][:limit]

    def about(self, entity: str, attribute: str, limit: int, *, history: bool) -> list[str]:
        """Facts on the same attribute of the same entity."""
        entity_n, attribute_n = norm(entity), norm(attribute)
        if not entity_n or not attribute_n:
            return []
        past = "" if history else "AND history = 0 "
        return [
            r[0]
            for r in self.all(
                f"SELECT id FROM facts WHERE entity_n=? AND attribute_n=? {past}"
                "ORDER BY history, date DESC LIMIT ?",
                (entity_n, attribute_n, limit),
            )
        ]

    def pairs(self, ids: set[str], least: float) -> set[tuple[str, str]]:
        """Pairs of current facts that are at least this near, for ``ids``
        against all. Runs in a thread; the lock is free between blocks."""
        out: set[tuple[str, str]] = set()
        with self._lock:
            self._refresh()
            here = self._alive[: len(self._ids)] & ~self._past[: len(self._ids)]
            matrix, names = self._matrix[: len(self._ids)].copy(), list(self._ids)
        wanted = np.array([i for i in np.flatnonzero(here) if names[i] in ids], dtype=np.int64)
        for start in range(0, len(wanted), 512):
            block = wanted[start : start + 512]
            scores = matrix[block] @ matrix.T
            scores[:, ~here] = -2
            for i, j in zip(*np.nonzero(scores >= least), strict=True):
                one, two = names[block[i]], names[j]
                if one != two:
                    out.add((min(one, two), max(one, two)))
        return out

    # -- real deletion ------------------------------------------------------

    def erase(self) -> None:
        """Take deleted text out of the full text index and the WAL file."""
        with self._lock:
            self._db.execute("INSERT INTO fts(fts) VALUES('optimize')")
            self._db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
