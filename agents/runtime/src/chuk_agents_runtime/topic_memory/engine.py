"""``TopicMemory``: the public class (docs/agents/TOPIC_MEMORY.md)."""

from __future__ import annotations

import asyncio
import inspect
import json
import logging
from collections import deque
from collections.abc import Callable, Iterable
from pathlib import Path
from typing import Any

from ..memory import neutralize
from .extract import Extractor
from .filing import Embeddings, Filing, fuse, pack_claims
from .sources import Stored
from .store import INDEX_BUDGET, Edit, Store
from .sync import sync
from .text import asks_past, content_words, now, one_line, overlap, scrub, without_past
from .types import (
    USER, Change, Claim, Embedder, Fact, IngestResult, Llm, Progress, Row, Source, TopicDetail,
    TopicInfo, TopicMemoryError, UpkeepResult,
)

logger = logging.getLogger(__name__)
#: Sources in a row that fail before an import stops: the model is not there.
STOP_AFTER = 5


class TopicMemory:
    """Topic files, one index over all of them, and the rule that the code
    looks before it writes. Safe to use from several tasks and processes."""

    def __init__(
        self, workspace: str | Path, db_path: str | Path, *, llm: Llm, embedder: Embedder,
        parallel: int = 4, min_score: float = 0.45, index_budget: int = INDEX_BUDGET,
    ) -> None:
        self._store = Store(Path(workspace), Path(db_path))
        self._index = self._store.index
        self._embeddings = Embeddings(embedder, self._index)
        self._filing = Filing(self._store, llm, self._embeddings)
        self._extractor = Extractor(llm, parallel)
        self._llm = llm
        self._parallel = parallel
        self._min_score = min_score
        self._index_budget = index_budget

    def close(self) -> None:
        self._index.close()

    # -- ingest ----------------------------------------------------------------

    async def ingest(self, source: Source) -> IngestResult:
        """File one source. When the model or the embedder fails, the status
        is ``pending``: the source is stored and :meth:`ingest_many` or
        :meth:`upkeep` takes it again."""
        stored = self._store.sources.save(source)
        if stored.state == "done":
            return IngestResult(status="unchanged", skipped=1)
        self._store.sources.retry(stored)
        try:
            result = await self._file(stored, await self._claims(stored))
        except Exception as exc:  # noqa: BLE001 — the source is safe, the caller sees the status
            logger.warning("a memory source stays pending: %s", type(exc).__name__)
            self._store.sources.failed(stored)
            result = IngestResult(status="pending", failed=1, error=type(exc).__name__)
        await self._finish()
        return result

    async def ingest_many(
        self, sources: Iterable[Source], on_progress: Callable[[Progress], Any] | None = None
    ) -> IngestResult:
        """File many sources, oldest first, and what earlier runs left. A
        stopped call goes on with the next one, also with ``[]``."""
        total = IngestResult()
        for source in sources:
            stored = self._store.sources.save(source)
            if stored.state == "done":
                total.skipped += 1
            else:
                self._store.sources.retry(stored)
            await asyncio.sleep(0)
        waiting = deque(self._store.sources.pending())
        count = len(waiting)
        running: deque[tuple[Stored, asyncio.Task]] = deque()
        failed_in_row = 0
        try:
            while waiting or running:
                while waiting and len(running) < self._parallel:
                    stored = self._store.sources.get(*waiting.popleft())
                    if stored:
                        running.append((stored, asyncio.create_task(self._claims(stored))))
                if not running:
                    break
                stored, task = running.popleft()
                try:
                    dropped = await task
                    total.add(await self._file(stored, dropped))
                    failed_in_row = 0
                except Exception as exc:  # noqa: BLE001 — one bad source never stops an import
                    logger.warning("a memory source stays pending: %s", type(exc).__name__)
                    self._store.sources.failed(stored)
                    total.failed += 1
                    total.error = type(exc).__name__
                    failed_in_row += 1
                await _tell(on_progress, Progress(count, total.sources, total.failed))
                if failed_in_row >= STOP_AFTER:
                    break
        finally:
            for _, task in running:
                task.cancel()
            await asyncio.gather(*(t for _, t in running), return_exceptions=True)
        await self._finish()
        total.status = "pending" if self.pending_sources() else "done"
        return total

    def pending_sources(self) -> int:
        found = self._index.one("SELECT count(*) FROM sources WHERE state='pending'")
        return found[0] if found else 0

    async def _claims(self, stored: Stored) -> int:
        """Extract once and keep the claims, so a stopped run or a second one
        beside it files the same claims."""
        if self._index.one("SELECT 1 FROM claims WHERE ref=? AND hash=? LIMIT 1", stored.key):
            return 0
        claims, dropped = await self._extractor.run(self._store.sources, stored)
        with self._index.write():
            state = self._store.sources.get(*stored.key)
            known = self._index.one("SELECT 1 FROM claims WHERE ref=? AND hash=? LIMIT 1", stored.key)
            if not known and state and state.state == "pending":
                for n, data in enumerate(pack_claims(claims)):
                    self._index.run("INSERT INTO claims(ref, hash, n, data) VALUES(?, ?, ?, ?)", (*stored.key, n, data))
        return dropped

    async def _file(self, stored: Stored, dropped: int) -> IngestResult:
        rows = self._index.all(
            "SELECT n, data FROM claims WHERE ref=? AND hash=? AND done=0 ORDER BY n", stored.key
        )
        claims = [(n, Claim(**json.loads(data))) for n, data in rows]
        decisions = await self._filing.file(stored, claims)
        self._store.sources.finish(stored)
        paths = {r.path for d in decisions if d.action != "same" and (r := self._index.get(d.fact_id))}
        return IngestResult(
            sources=1, claims=len(claims), dropped=dropped, decisions=decisions, paths=sorted(paths)
        )

    async def _finish(self) -> None:
        async with self._store.lock.hold():
            self._store.write_index_file(self._index_budget)

    # -- recall ----------------------------------------------------------------

    async def recall(self, query: str, *, limit: int = 8, include_history: bool = False) -> list[Fact]:
        """The facts that answer ``query``, best first. Empty when nothing is
        near enough. Without the embedder the words still find something."""
        query = one_line(query)
        if not query or limit <= 0:
            return []
        async with self._store.lock.hold(wait=False) as held:
            if held:
                sync(self._store)
        history = include_history or asks_past(query)
        near: list[tuple[str, float]] = []
        try:
            near = self._index.nearest(await self._embeddings.query(query), limit * 4, history=history)
        except Exception as exc:  # noqa: BLE001 — recall goes on with words
            logger.warning("memory recall without vectors: %s", type(exc).__name__)
        scores = dict(near)
        words = content_words(without_past(query))
        out: list[Fact] = []
        for fact_id in fuse([i for i, _ in near], self._index.words(query, limit * 4, history=history)):
            row = self._index.get(fact_id)
            if row is None or (row.history and not history):
                continue
            score = scores.get(fact_id, 0.0)
            if score < self._min_score and overlap(words, f"{row.text} {row.entity}") < 0.6:
                continue
            out.append(self._fact(row, score, safe=True))
            if len(out) == limit:
                break
        return out

    def _fact(self, row: Row, score: float = 0.0, *, safe: bool = False) -> Fact:
        """``safe``: for a prompt, where a line must not act as an order."""
        quote = title = ""
        kind = row.source.partition("-")[0] if row.source != USER else USER
        if row.source != USER:
            found = self._index.one(
                "SELECT quote FROM evidence WHERE fact=? AND ref=? ORDER BY rowid LIMIT 1", (row.id, row.source)
            )
            quote = found[0] if found else ""
            origin = self._index.one("SELECT title FROM sources WHERE ref=? ORDER BY rowid DESC LIMIT 1", (row.source,))
            title = origin[0] if origin else ""
        clean = neutralize if safe else str
        return Fact(
            id=row.id, text=clean(row.text), path=row.path, date=row.date, source=row.source, source_kind=kind,
            source_title=clean(title), quote=clean(quote), until=row.until or None, replaced_by=row.by or None,
            conflict_with=row.conflict or None, score=round(score, 4),
        )

    # -- views -----------------------------------------------------------------

    def tree(self) -> list[TopicInfo]:
        return [
            TopicInfo(*row)
            for row in self._index.all(
                "SELECT t.path, t.title, t.summary, count(f.id), t.updated FROM topics t "
                "LEFT JOIN facts f ON f.path = t.path AND f.history = 0 GROUP BY t.path ORDER BY t.path"
            )
        ]

    def topic(self, path: str) -> TopicDetail:
        path = self._store.files.clean(path)
        head = self._index.one("SELECT title, summary FROM topics WHERE path=?", (path,))
        if head is None:
            raise TopicMemoryError(f"there is no topic {path}")
        rows = self._index.rows("path=? ORDER BY history, date DESC, n DESC", (path,))
        facts = [self._fact(r) for r in rows if not r.history]
        return TopicDetail(
            path=path, title=head[0], summary=head[1], facts=facts,
            history=[self._fact(r) for r in rows if r.history],
            conflicts=[f for f in facts if f.conflict_with],
        )

    def recent_changes(self, limit: int = 50) -> list[Change]:
        return self._store.changes(limit)

    # -- edits of the user -------------------------------------------------------

    async def sync_files(self) -> int:
        """Read what the user changed in the files. Returns the number of
        changed facts."""
        async with self._store.lock.hold():
            count = sync(self._store)
            self._store.write_index_file(self._index_budget)
        await self._embeddings.fill()
        return count

    async def edit_fact(self, fact_id: str, text: str) -> Fact:
        clean = scrub(one_line(text))
        if not clean:
            raise TopicMemoryError("the text is empty")

        def change(row: Row) -> list[Edit]:
            after = row.but(text=clean, source=USER, conflict="", date=row.date if row.history else now()[:10])
            return [Edit(row, after), *self._store.unlink(row.id)]

        return await self._edit("edit", fact_id, change)

    async def move_fact(self, fact_id: str, path: str) -> Fact:
        target = self._store.files.clean(path)
        self._store.files.absolute(target)
        return await self._edit("move", fact_id, lambda row: [Edit(row, row.but(path=target))])

    async def forget_fact(self, fact_id: str) -> None:
        async with self._store.lock.hold():
            sync(self._store)
            self._store.forget(fact_id)
            self._store.write_index_file(self._index_budget)

    async def undo(self, change_id: str) -> None:
        async with self._store.lock.hold():
            sync(self._store)
            self._store.undo(change_id)
            self._store.write_index_file(self._index_budget)
        await self._fill_quietly()

    async def _edit(self, op: str, fact_id: str, change: Callable[[Row], list[Edit]]) -> Fact:
        async with self._store.lock.hold():
            sync(self._store)
            row = self._index.get(fact_id)
            if row is None:
                raise TopicMemoryError("there is no such fact")
            edits = change(row)
            if any(e.before != e.after for e in edits):
                self._store.commit(op, USER, [e for e in edits if e.before != e.after])
                self._store.write_index_file(self._index_budget)
            row = self._index.get(fact_id) or row
        await self._fill_quietly()
        return self._fact(row)

    async def _fill_quietly(self) -> None:
        """An edit is saved also when the embedder is away; the next write or
        sync gives the line its vector."""
        try:
            await self._embeddings.fill()
        except Exception as exc:  # noqa: BLE001
            logger.warning("a memory line waits for its vector: %s", type(exc).__name__)

    # -- upkeep ------------------------------------------------------------------

    async def upkeep(self) -> UpkeepResult:
        from .upkeep import Upkeep

        await self.sync_files()
        if self._store.sources.pending():
            await self.ingest_many([])
        result = await Upkeep(self._store, self._llm, self._filing).run()
        await self._finish()
        await self._embeddings.fill()
        return result


async def _tell(on_progress: Callable[[Progress], Any] | None, progress: Progress) -> None:
    if on_progress is None:
        return
    answer = on_progress(progress)
    if inspect.isawaitable(answer):
        await answer
