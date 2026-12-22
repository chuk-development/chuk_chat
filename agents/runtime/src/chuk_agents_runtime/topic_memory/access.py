"""What a host needs around the engine: the queue of sources, conflicts, the
search by vector, and the deletion of whole sources. A part of
:class:`~.engine.TopicMemory`; no host reads the store or the index itself."""

from __future__ import annotations

import json
from collections.abc import Callable, Iterable, Sequence
from typing import Any

from .filing import Embeddings, Filing, Waiting
from .index import Index
from .sources import MAX_ATTEMPTS, Stored
from .store import Edit, Store
from .sync import sync
from .text import now
from .types import USER, ClaimFilter, Fact, Row, Source, StoredSource, TopicMemoryError


class Access:
    _store: Store
    _index: Index
    _embeddings: Embeddings
    _filing: Filing
    _index_budget: int
    claim_filter: ClaimFilter | None
    _fact: Callable[..., Fact]
    _fill_quietly: Callable[[], Any]
    forget_fact: Callable[[str], Any]

    # -- the queue --------------------------------------------------------------

    def store_source(self, source: Source) -> bool:
        """Put a source on the disk and do not file it: ``ingest_many([])``
        does that. False = this content is filed already."""
        stored = self._store.sources.save(source)
        if stored.state == "done":
            return False
        self._store.sources.retry(stored)
        return True

    def pending_sources(self, *, id: str = "", prefix: str = "", upto: int = 0, ready: bool = False) -> int:  # noqa: A002
        """How many sources are not filed. ``id`` and ``prefix`` look at the
        id of the source, ``upto`` at its :attr:`StoredSource.number`.
        ``ready``: without those that have used up their tries."""
        where, args = ["state='pending'"], []
        if id:
            where.append("id=?")
            args.append(id)
        if prefix:
            where.append("substr(id, 1, ?)=?")
            args += [len(prefix), prefix]
        if upto:
            where.append("rowid <= ?")
            args.append(upto)
        if ready:
            where.append("attempts < ?")
            args.append(MAX_ATTEMPTS)
        found = self._index.one(f"SELECT count(*) FROM sources WHERE {' AND '.join(where)}", args)
        return found[0] if found else 0

    def retry_pending(self) -> int:
        """Give every pending source new tries."""
        return self._index.run("UPDATE sources SET attempts=0 WHERE state='pending' AND attempts > 0")

    def last_source(self) -> int:
        """The :attr:`StoredSource.number` of the newest source, or 0."""
        return self._index.one("SELECT coalesce(max(rowid), 0) FROM sources")[0]  # type: ignore[index]

    def sources(self, prefix: str = "") -> list[StoredSource]:
        """All stored sources whose id starts with ``prefix``, oldest first."""
        return [
            StoredSource(ref, kind, ident, title, at, number, state == "done")
            for ref, kind, ident, title, at, number, state in self._index.all(
                "SELECT ref, kind, id, title, at, rowid, state FROM sources WHERE substr(id, 1, ?)=? ORDER BY rowid",
                (len(prefix), prefix),
            )
        ]

    # -- what may be filed --------------------------------------------------------

    async def _allowed(self, waiting: list[Waiting]) -> list[Waiting]:
        if self.claim_filter is None:
            return waiting
        by_source: dict[tuple[str, str], list[Waiting]] = {}
        for item in waiting:
            by_source.setdefault(item.stored.key, []).append(item)
        out: list[Waiting] = []
        for items in by_source.values():
            kept = await self.claim_filter(self._describe(items[0].stored), [i.claim for i in items])
            for item in items:
                if any(item.claim is c for c in kept):
                    out.append(item)
                else:
                    self._drop_claim(*item.stored.key, item.n, item.claim.quote)
        if len(out) < len(waiting):
            self._index.erase()
        return out

    def _describe(self, stored: Stored) -> StoredSource:
        found = self._index.one("SELECT rowid FROM sources WHERE ref=? AND hash=?", stored.key)
        return StoredSource(
            stored.ref, stored.kind, stored.id, stored.title, stored.at, found[0] if found else 0, stored.state == "done"
        )

    def _drop_claim(self, ref: str, hashed: str, n: int, quote: str) -> None:
        self._store.sources.redact(ref, [quote])
        self._index.run("UPDATE claims SET done=1, data='{}' WHERE ref=? AND hash=? AND n=?", (ref, hashed, n))

    async def drop_waiting(self, gone: Callable[[str, bytes | None], bool]) -> int:
        """Drop each extracted claim that is not filed yet and for which
        ``gone(text, vector)`` holds. Without the embedder the vector is
        ``None``."""
        rows = self._index.all("SELECT ref, hash, n, data FROM claims WHERE done=0")
        claims = [json.loads(r[3]) for r in rows]
        texts = [c.get("text", "") for c in claims]
        try:
            vectors: Sequence[bytes | None] = await self.vectors(texts) if texts else []
        except Exception:  # noqa: BLE001 — the words must do
            vectors = [None] * len(texts)
        count = 0
        for (ref, hashed, n, _), claim, text, vec in zip(rows, claims, texts, vectors, strict=True):
            if gone(text, vec):
                self._drop_claim(ref, hashed, n, claim.get("quote", ""))
                count += 1
        if count:
            self._index.erase()
        return count

    async def forget_sources(self, refs: Iterable[str]) -> list[str]:
        """Delete the text of these sources (:attr:`StoredSource.ref`) and each
        fact that nothing else proves. Returns the changed topics."""
        gone = set(refs)
        proof: dict[str, set[str]] = {}
        for fact, ref in self._index.all("SELECT fact, ref FROM evidence"):
            proof.setdefault(fact, set()).add(ref)
        for ref in sorted(gone):
            for version in self._store.sources.versions(ref):
                self._store.sources.redact(ref, [self._store.sources.text(version)])
        paths = set()
        for fact_id, by in proof.items():
            row = self._index.get(fact_id) if by <= gone else None
            if row is not None:
                await self.forget_fact(fact_id)
                paths.add(row.path)
        return sorted(paths)

    # -- facts --------------------------------------------------------------------

    def is_empty(self) -> bool:
        """No fact is known and no topic file is there."""
        if self._index.one("SELECT 1 FROM facts LIMIT 1"):
            return False
        return next(iter(self._store.files.scan()), None) is None

    def fact(self, fact_id: str) -> Fact | None:
        """One fact, also from History."""
        row = self._index.get(fact_id)
        return self._fact(row) if row else None

    async def vectors(self, texts: Sequence[str]) -> list[bytes]:
        """Unit vectors as this memory stores them. Raises without the embedder."""
        return await self._embeddings.texts(list(texts))

    async def query_vector(self, text: str) -> bytes:
        return await self._embeddings.query(text)

    def vector_of(self, fact_id: str) -> bytes | None:
        """``None`` while the line waits for its vector."""
        found = self._index.one("SELECT v.vec FROM vectors v JOIN facts f ON f.n = v.n WHERE f.id=?", (fact_id,))
        return found[0] if found else None

    def nearest(self, vector: bytes, limit: int = 1, *, history: bool = True) -> list[tuple[str, float]]:
        """``(fact id, cosine)``, best first."""
        return self._index.nearest(vector, limit, history=history)

    async def assign_lines(self, paths: Iterable[str], since: str, source: str) -> list[str]:
        """Lines in ``paths`` that a sync after ``since`` (:attr:`Change.at`)
        read as the user's are from ``source``. So an automatic write can
        replace them. Returns the changed topics."""
        wanted, out = set(paths), set()
        async with self._store.lock.hold():
            sync(self._store)
            rows: dict[str, Row] = {}
            for change in self._store.changes(1_000):
                if change.at <= since:
                    break
                if change.op in ("new", "edit") and change.source == USER and wanted & set(change.paths):
                    rows |= {i: r for i in change.fact_ids if (r := self._index.get(i)) and r.source == USER}
            for row in rows.values():
                self._store.commit("edit", source, [Edit(row, row.but(source=source))])
                out.add(row.path)
        return sorted(out)

    # -- conflicts ------------------------------------------------------------------

    def conflicts(self) -> list[tuple[Fact, Fact]]:
        """The pairs of current facts that disagree, each once."""
        out: dict[frozenset, tuple[Fact, Fact]] = {}
        for row in self._index.rows("conflict != '' AND history = 0"):
            other = self._index.get(row.conflict)
            if other is not None and not other.history:
                out.setdefault(frozenset((row.id, other.id)), (self._fact(row), self._fact(other)))
        return list(out.values())

    async def resolve(self, fact_id: str) -> list[str]:
        """The user says that ``fact_id`` is right. What disagrees with it goes
        to History, nothing is deleted. Returns the changed topics."""
        return await self._settle_conflict(fact_id, retire=True)

    async def keep_both(self, fact_id: str) -> list[str]:
        """The user says that ``fact_id`` and what disagrees with it are both
        right. Returns the changed topics."""
        return await self._settle_conflict(fact_id, retire=False)

    async def _settle_conflict(self, fact_id: str, *, retire: bool) -> list[str]:
        async with self._store.lock.hold():
            sync(self._store)
            row = self._index.get(fact_id)
            others = [] if row is None or row.history else [
                r for r in self._index.rows("history=0 AND id != ? AND (conflict=? OR id=?)", (fact_id, fact_id, row.conflict))
            ]
            if row is None or not others:
                raise TopicMemoryError("there is no conflict any more")
            today = now()[:10]
            # The line is the user's word now: no automatic write replaces it.
            edits = []
            for other in others:  # First what is wrong: the journal shows it as "before".
                edits.append(Edit(other, other.but(history=True, until=today, by=row.id, conflict="") if retire
                                  else other.but(source=USER, conflict="")))
            edits.append(Edit(row, row.but(source=USER, conflict="", date=today)))
            settled = {e.after.id for e in edits if e.after}
            for other in others if retire else []:
                edits += [e for e in self._store.unlink(other.id) if e.after and e.after.id not in settled]
            self._store.commit("replace" if retire else "edit", USER, edits)
            self._store.write_index_file(self._index_budget)
        await self._fill_quietly()
        return sorted({r.path for r in [row, *others]})
