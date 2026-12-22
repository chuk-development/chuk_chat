"""The host's topic memory service (docs/agents/TOPIC_MEMORY.md).

One :class:`TopicMemoryService` per host process. It keeps one
:class:`~.topic_memory.TopicMemory` per Sidekick workspace and runs all of
them on one event loop in a daemon thread, so no answer ever waits for a
write. Its files are in ``<state_home>/topic_memory/``, outside every
workspace: ``<bank>.db`` is the index of one Sidekick, ``<bank>.json`` its
record (workspace, last upkeep, last file run).

What it adds to the engine:

- **turns and notes**: :meth:`observe` stores the source at once and files it
  in the background;
- **retries**: what failed is tried again with a growing pause, and after a
  restart;
- **files**: :meth:`ingest_files` reads files and ZIPs, one run at a time per
  Sidekick, and goes on after a restart;
- **upkeep**: :meth:`tick` comes from the host's clock. A Sidekick gets one
  upkeep a day, never while files are read.

The switch is ``AGENTS_TOPIC_MEMORY=1``. Without it
:func:`shared_topic_memory` is ``None`` and nothing here runs.
"""

from __future__ import annotations

import asyncio
import contextvars
import json
import logging
import os
import threading
import time
import uuid
from collections.abc import Callable, Mapping
from concurrent.futures import CancelledError as FutureCancelled
from concurrent.futures import Future, ThreadPoolExecutor
from concurrent.futures import TimeoutError as FutureTimeout
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from . import memory as _memory
from .hindsight_service import HindsightSettings
from .memory_files import _write_atomic
from .memory_gateway import MemoryGateway
from .memory_hindsight import bank_id_for_workspace
from .memory_ingest import ReadLog, exists, read_path, workspace_path
from .topic_memory import Fact, Source, TopicMemory, build_topic_memory
from .topic_memory.adapters import GatewayEmbedder

logger = logging.getLogger(__name__)

SWITCH_ENV = "AGENTS_TOPIC_MEMORY"
DIRNAME = "topic_memory"
UPKEEP_SECONDS = 24 * 3600
RETRY_FIRST_SECONDS = 60.0
RETRY_MAX_SECONDS = 3600.0
#: The app reloads its screen on each push.
PUSH_SECONDS = 2.0
#: Skipped files that the record names; the rest is only counted.
MAX_SKIPPED_NAMES = 20
#: A finished file run stays on the screen of the app this long.
SHOW_FINISHED_SECONDS = 3600
#: How long a query waits for its vector before the words must do. The task
#: start does not wait that long itself, see ``topic_store.RECALL_WAIT_SECONDS``.
QUERY_SECONDS = 5.0
SYNC_SECONDS = 3.0

READING, FILING, DONE = "reading", "filing", "done"

_query_seconds: contextvars.ContextVar[float] = contextvars.ContextVar("query_seconds", default=QUERY_SECONDS)


def topic_memory_enabled(environ: Mapping[str, str] | None = None) -> bool:
    raw = (os.environ if environ is None else environ).get(SWITCH_ENV, "")
    return raw.strip().lower() in {"1", "true", "yes", "on"}


class _BoundedEmbedder:
    """An embedder whose queries end after a while. The engine then searches
    with the words alone."""

    def __init__(self, inner: Any) -> None:
        self._inner = inner
        self.name = getattr(inner, "name", "")

    async def embed(self, texts: list[str]) -> list[list[float]]:
        return await self._inner.embed(texts)

    async def embed_query(self, text: str) -> list[float]:
        return await asyncio.wait_for(self._inner.embed_query(text), _query_seconds.get())


class _DaemonThreads(ThreadPoolExecutor):
    """One daemon thread per call. A pool's own threads keep the process
    alive until the last model call has its answer, which can be minutes. The
    engine limits how many calls run at once."""

    def submit(self, fn: Callable, /, *args: Any, **kwargs: Any) -> Future:
        future: Future = Future()

        def run() -> None:
            if not future.set_running_or_notify_cancel():
                return
            try:
                future.set_result(fn(*args, **kwargs))
            except BaseException as exc:  # noqa: BLE001 — the waiter gets it
                future.set_exception(exc)

        threading.Thread(target=run, name="topic-memory-call", daemon=True).start()
        return future


# -- what the engine has no public method for yet ----------------------------------
# Each of these is a request to the engine; they are kept in one place.


def _save(memory: TopicMemory, source: Source) -> bool:
    """Store a source without filing it. False = it is filed already."""
    stored = memory._store.sources.save(source)
    if stored.state == "done":
        return False
    memory._store.sources.retry(stored)
    return True


def _last_change(memory: TopicMemory) -> str:
    last = memory.recent_changes(1)
    return last[0].at if last else ""


def _waiting(memory: TopicMemory) -> int:
    """Pending sources that the next ``ingest_many`` would take."""
    return len(memory._store.sources.pending())


def _revive(memory: TopicMemory) -> None:
    """Give sources that used up their tries new ones."""
    memory._index.run("UPDATE sources SET attempts=0 WHERE state='pending'")


def _empty(memory: TopicMemory) -> bool:
    if memory._index.one("SELECT 1 FROM facts LIMIT 1"):
        return False
    return next(iter(memory._store.files.scan()), None) is None


def path_of(memory: TopicMemory, fact_id: str) -> str:
    row = memory._index.get(fact_id)
    return row.path if row else ""


async def synced(memory: TopicMemory, read: Callable[[], Any]) -> Any:
    """``read()`` after the edits that the user made in the files by hand.
    Their text is in the index at once; their vectors can come later."""
    try:
        await asyncio.wait_for(memory.sync_files(), SYNC_SECONDS)
    except Exception as exc:  # noqa: BLE001 — without the embedder the text is still right
        logger.info("topic files were read without vectors: %s", type(exc).__name__)
    return read()


def conflicts(memory: TopicMemory) -> list[tuple[Fact, Fact]]:
    """The pairs of current facts that disagree, each once."""
    index = memory._index
    out: dict[frozenset, tuple[Fact, Fact]] = {}
    for row in index.rows("conflict != '' AND history = 0"):
        other = index.get(row.conflict)
        if other is not None and not other.history:
            out.setdefault(frozenset((row.id, other.id)), (memory._fact(row), memory._fact(other)))
    return list(out.values())


async def resolve_conflict(memory: TopicMemory, fact_id: str, *, keep_both: bool) -> set[str]:
    """The user settled a conflict: ``fact_id`` is right, or both are. The
    wrong one goes to History; nothing is deleted. Returns the paths."""
    from .topic_memory import TopicMemoryError
    from .topic_memory.store import Edit

    row = memory._index.get(fact_id)
    other = memory._index.get(row.conflict) if row is not None and row.conflict else None
    if row is None or other is None:
        raise TopicMemoryError("there is no conflict any more")
    if not keep_both:
        today = datetime.now().date().isoformat()

        def retire(old: Any) -> list[Edit]:
            return [
                Edit(old, old.but(history=True, until=today, by=fact_id, conflict="")),
                *memory._store.unlink(old.id),
            ]

        await memory._edit("replace", other.id, retire)
    # The same text again: the line is the user's now and its conflict is over.
    await memory.edit_fact(fact_id, row.text)
    return {row.path, other.path}


# -- one Sidekick ------------------------------------------------------------------


class _Bank:
    """The memory of one Sidekick. Only the service's loop touches it, except
    ``record`` under ``lock``."""

    def __init__(self, workspace: Path, bank_id: str, folder: Path) -> None:
        self.workspace = workspace
        self.id = bank_id
        self.db = folder / f"{bank_id}.db"
        self._file = folder / f"{bank_id}.json"
        self.memory: TopicMemory | None = None
        self.live: set[asyncio.Task] = set()
        self.batch = asyncio.Lock()
        self.drain: asyncio.Task | None = None
        self.wake = asyncio.Event()
        #: A reader thread takes the paths of the record. Under ``lock``.
        self.reading = False
        #: The time of the last change that the app was told about.
        self.seen = ""
        self.upkeep = False
        self.paths: set[str] = set()
        self.push: asyncio.TimerHandle | None = None
        self.lock = threading.RLock()
        self.record: dict[str, Any] = {}
        try:
            data = json.loads(self._file.read_text(encoding="utf-8"))
            self.record = data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            pass
        self.record["workspace"] = str(workspace)
        self.record.setdefault("last_upkeep", time.time())
        self.save()

    def save(self) -> None:
        with self.lock:
            _write_atomic(self._file, json.dumps(self.record, ensure_ascii=False, indent=1))

    @property
    def job(self) -> dict[str, Any]:
        """The current or the last run over files; empty when there was none."""
        return self.record.get("job") or {}

    @property
    def importing(self) -> bool:
        return self.job.get("state") in (READING, FILING)

    def note(self, **fields: Any) -> None:
        with self.lock:
            self.record["job"] = {**self.job, **fields}
            self.save()

    def remove_files(self) -> None:
        for path in self._file.parent.glob(f"{self.id}.*"):
            path.unlink(missing_ok=True)


# -- the service --------------------------------------------------------------------


class TopicMemoryService:
    def __init__(
        self,
        state_home: str | Path,
        session_provider: Callable[[], Any],
        *,
        environ: Mapping[str, str] | None = None,
        factory: Callable[[Path, Path], TopicMemory] | None = None,
        logger_fn: Callable[[str], None] | None = None,
        on_change: Callable[[Path, list[str]], Any] | None = None,
        on_files_done: Callable[[str, dict], bool] | None = None,
        clock: Callable[[], float] = time.time,
        retry_seconds: float = RETRY_FIRST_SECONDS,
    ) -> None:
        self.folder = Path(state_home).expanduser() / DIRNAME
        self.folder.mkdir(parents=True, exist_ok=True)
        self._session_provider = session_provider
        self._environ = environ
        self._factory = factory or self._build
        self._gateway: MemoryGateway | None = None
        self._log = logger_fn or logger.info
        #: ``on_change(workspace, paths)`` and ``on_files_done(session_key,
        #: status) -> taken``. Called on threads of this service.
        self.on_change = on_change
        self.on_files_done = on_files_done
        self._now = clock
        self._retry_seconds = retry_seconds
        self._banks: dict[str, _Bank] = {}
        self._lock = threading.RLock()
        self._closed = False
        self._loop = asyncio.new_event_loop()
        self._loop.set_default_executor(_DaemonThreads())
        self._thread = threading.Thread(target=self._run, name="topic-memory", daemon=True)
        self._thread.start()

    def _run(self) -> None:
        asyncio.set_event_loop(self._loop)
        self._loop.run_forever()

    def _build(self, workspace: Path, db: Path) -> TopicMemory:
        # One gateway for all Sidekicks: the account has one rate limit.
        environ = os.environ if self._environ is None else self._environ
        settings = HindsightSettings.from_env(self.folder.parent, environ)
        if self._gateway is None:
            self._gateway = MemoryGateway(
                self._session_provider, model_id=settings.llm_model, api_base_url=settings.embed_base_url,
                embed_model=settings.embed_model, embed_dims=settings.embed_dims,
                max_tokens=settings.llm_max_tokens, query_prefix=settings.embed_query_prefix,
                rate_per_minute=settings.rate_per_minute,
            )
        local = environ.get("AGENTS_MEM_EMBED_PROVIDER", _memory._EMBED_PROVIDER) == "fastembed"
        embedder = None if local else _BoundedEmbedder(GatewayEmbedder(self._gateway, settings.embed_query_prefix))
        return build_topic_memory(workspace, db, gateway=self._gateway, embedder=embedder, environ=environ)

    # -- lifecycle -------------------------------------------------------------

    def start(self) -> None:
        """Go on with what an earlier process left. Does not block."""
        for file in sorted(self.folder.glob("*.json")):
            try:
                workspace = Path(json.loads(file.read_text(encoding="utf-8"))["workspace"])
            except (OSError, ValueError, KeyError, TypeError):
                continue
            bank = self._bank(workspace)
            if bank is None:
                continue
            if not workspace.is_dir() and workspace.parent.is_dir():
                # The Sidekick was deleted with its files: its index goes too.
                with self._lock:
                    self._banks.pop(bank.id, None)
                bank.remove_files()
                continue
            self._submit(self._resume(bank))

    async def _resume(self, bank: _Bank) -> None:
        memory = self._open(bank)
        if memory is None:
            return
        _revive(memory)
        if bank.job.get("state") == READING:
            self._start_reader(bank)
        elif _waiting(memory) or bank.job.get("state") == FILING:
            self._kick(bank)

    def stop(self, timeout: float = 5.0) -> None:
        """Stop now. Every source that was given is on the disk; what is not
        filed yet goes on at the next start."""
        with self._lock:
            if self._closed:
                return
            self._closed = True
        try:
            asyncio.run_coroutine_threadsafe(self._shut(), self._loop).result(timeout)
        except (FutureTimeout, FutureCancelled, RuntimeError):
            logger.warning("the topic memory did not stop in time")
        self._loop.call_soon_threadsafe(self._loop.stop)
        self._thread.join(timeout)
        if self._gateway is not None:
            self._gateway.stop()

    async def _shut(self) -> None:
        # Work that was handed over before this call has had its first step
        # then, and the first step stores the source.
        for _ in range(3):
            await asyncio.sleep(0)
        me = asyncio.current_task()
        tasks = [t for t in asyncio.all_tasks() if t is not me]
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        for bank in list(self._banks.values()):
            if bank.memory is not None:
                bank.memory.close()
                bank.memory = None

    # -- plumbing ----------------------------------------------------------------

    def _bank(self, workspace: str | Path) -> _Bank | None:
        path = Path(workspace).expanduser().resolve()
        bank_id = bank_id_for_workspace(path)
        if bank_id is None:
            return None
        with self._lock:
            bank = self._banks.get(bank_id)
            if bank is None:
                bank = self._banks[bank_id] = _Bank(path, bank_id, self.folder)
            return bank

    def register(self, workspace: str | Path) -> None:
        self._bank(workspace)

    def workspace_of(self, bank_id: str) -> Path | None:
        """A subagent works in its own folder and names its parent's bank."""
        with self._lock:
            bank = self._banks.get(bank_id)
        return bank.workspace if bank else None

    def _open(self, bank: _Bank) -> TopicMemory | None:
        if bank.memory is None and not self._closed:
            try:
                memory = self._factory(bank.workspace, bank.db)
                bank.seen = _last_change(memory)
                bank.memory = memory
            except Exception as exc:  # noqa: BLE001 — memory never breaks a task
                self._log(f"[topic-memory] could not open a memory: {type(exc).__name__}: {exc}")
        return bank.memory

    def _submit(self, work: Any) -> Future | None:
        with self._lock:
            if not self._closed:
                return asyncio.run_coroutine_threadsafe(work, self._loop)
        work.close()
        return None

    def call(self, workspace: str | Path, work: Callable[[TopicMemory], Any], *, timeout: float = 30.0) -> Any:
        """Run ``work(memory)`` on the loop and wait for its result. Raises
        ``TimeoutError``, ``RuntimeError`` when there is no memory, and what
        ``work`` raises."""
        bank = self._bank(workspace)

        async def run() -> Any:
            memory = self._open(bank) if bank else None
            if memory is None:
                raise RuntimeError("the memory could not be opened")
            result = work(memory)
            return await result if asyncio.iscoroutine(result) else result

        future = self._submit(run())
        if future is None:
            raise RuntimeError("the memory is closed")
        try:
            return future.result(timeout)
        except FutureTimeout:
            future.cancel()
            raise TimeoutError("the memory is busy") from None
        except FutureCancelled:
            raise RuntimeError("the memory is closed") from None

    # -- changes for the app ---------------------------------------------------------

    def changed(self, workspace: str | Path, paths: Any) -> None:
        """Tell the app, at most once in :data:`PUSH_SECONDS`."""
        bank = self._bank(workspace)
        if bank is not None and not self._closed:
            self._loop.call_soon_threadsafe(self._changed, bank, set(paths))

    def _changed(self, bank: _Bank, paths: set[str]) -> None:
        bank.paths |= paths
        if bank.push is None and self.on_change is not None:
            bank.push = self._loop.call_later(PUSH_SECONDS, self._push, bank)

    def _push(self, bank: _Bank) -> None:
        paths, bank.paths, bank.push = sorted(bank.paths), set(), None
        hook = self.on_change
        if hook is not None:
            self._thread_call(lambda: hook(bank.workspace, paths))

    @staticmethod
    def _thread_call(work: Callable[[], Any]) -> None:
        def run() -> None:
            try:
                work()
            except Exception as exc:  # noqa: BLE001 — a hook never stops the memory
                logger.warning("a topic memory hook failed: %s", type(exc).__name__)

        threading.Thread(target=run, name="topic-memory-hook", daemon=True).start()

    # -- turns and notes -----------------------------------------------------------------

    def observe(self, workspace: str | Path, source: Source) -> bool:
        """Take one source and return at once. It is on the disk after the
        first step of the loop, before any model call."""
        bank = self._bank(workspace)
        return bank is not None and self._submit(self._live(bank, source)) is not None

    async def _live(self, bank: _Bank, source: Source) -> None:
        # No ``await`` before ``ingest``: ``_shut`` counts on it.
        memory = self._open(bank)
        if memory is None:
            return
        task = asyncio.current_task()
        assert task is not None
        bank.live.add(task)
        try:
            result = await memory.ingest(source)
        except Exception as exc:  # noqa: BLE001 — the disk is full or the like
            self._log(f"[topic-memory] a source could not be stored: {type(exc).__name__}")
            return
        finally:
            bank.live.discard(task)
        if result.paths:
            self._changed(bank, set(result.paths))
        if result.status == "pending":
            self._kick(bank, later=True)

    # -- pending sources ---------------------------------------------------------------

    def _kick(self, bank: _Bank, *, later: bool = False) -> None:
        """Start the run over the pending sources, or wake it."""
        if bank.drain is None or bank.drain.done():
            bank.drain = self._loop.create_task(self._drain(bank, later))
        elif not later:
            bank.wake.set()

    async def _drain(self, bank: _Bank, later: bool) -> None:
        pause = self._retry_seconds
        bank.wake.clear()
        if later:
            await self._pause(bank, pause)
        while (memory := self._open(bank)) is not None:
            away = True
            if self._session_provider() is not None:
                away = await self._batch(bank, memory)
            if not _waiting(memory):
                if bank.job.get("state") == FILING:
                    self._finish_files(bank, memory)
                return
            pause = min(pause * 2, RETRY_MAX_SECONDS) if away else self._retry_seconds
            if not bank.wake.is_set():
                await self._pause(bank, pause)
            bank.wake.clear()

    @staticmethod
    async def _pause(bank: _Bank, seconds: float) -> None:
        try:
            await asyncio.wait_for(bank.wake.wait(), seconds)
        except asyncio.TimeoutError:
            pass

    async def _batch(self, bank: _Bank, memory: TopicMemory) -> bool:
        """One run over the pending sources. True when the route was away."""
        async with bank.batch:
            # ``ingest_many`` takes every pending source, also one that an
            # ``ingest`` is working on: that would pay for it twice.
            while bank.live:
                await asyncio.wait(set(bank.live))
            try:
                result = await memory.ingest_many([], lambda _progress: self._progress(bank, memory))
            except Exception as exc:  # noqa: BLE001 — the sources are safe, a later run takes them
                self._log(f"[topic-memory] filing failed: {type(exc).__name__}")
                return True
        self._progress(bank, memory)
        if bank.importing:
            bank.note(known=int(bank.job.get("known") or 0) + result.count("same"))
        if result.error and result.error not in ("BadAnswer", "ValueError", "JSONDecodeError"):
            # The route was away. That is no fault of the source.
            _revive(memory)
            return not result.sources
        return False

    # -- files -----------------------------------------------------------------------------

    def ingest_files(
        self, workspace: str | Path, paths: list[str], *, session_key: str = "", seen_as: str | None = None
    ) -> dict:
        """Read files, folders and ZIPs of the workspace. Returns at once."""
        bank = self._bank(workspace)
        if bank is None:
            return {"ok": False, "error": "there is no workspace"}
        good, bad = [], []
        for raw in paths:
            rel = workspace_path(raw, bank.workspace, seen_as)
            (good if rel is not None and exists(bank.workspace, rel) else bad).append(rel or str(raw))
        if not good:
            return {"ok": False, "error": "no such file in the workspace: " + ", ".join(bad)[:500]}

        async def begin() -> None:
            memory = self._open(bank)
            if memory is None:
                raise RuntimeError("the memory could not be opened")
            if bank.importing:
                bank.note(paths=[*bank.job["paths"], *good], state=READING, session_key=session_key)
            else:
                bank.record["job"] = {
                    "id": uuid.uuid4().hex[:12], "state": READING, "session_key": session_key, "paths": good,
                    "read": 0, "cursor": _last_change(memory), "started_at": self._now(),
                    "total": 0, "done": 0, "failed": 0, "files": 0, "unchanged": 0, "skipped": [], "skipped_count": 0,
                    "new": 0, "updated": 0, "conflicts": 0, "older": 0, "known": 0, "reported": False,
                }
                bank.save()
            self._start_reader(bank)

        future = self._submit(begin())
        if future is None:
            return {"ok": False, "error": "the memory is closed"}
        try:
            future.result(10)
        except (RuntimeError, OSError, FutureTimeout) as exc:
            return {"ok": False, "error": str(exc) or "the memory is busy"}
        answer: dict[str, Any] = {"ok": True, "status": "started", "paths": good}
        if bad:
            answer["not_found"] = bad
        return answer

    def _start_reader(self, bank: _Bank) -> None:
        with bank.lock:
            if bank.reading:
                return
            bank.reading = True
        threading.Thread(target=self._read, args=(bank,), name="topic-memory-files", daemon=True).start()

    def _read(self, bank: _Bank) -> None:
        """The reader thread: files to stored sources. All are stored before
        the first is filed, so the oldest one comes first."""
        try:
            while not self._closed:
                with bank.lock:
                    job = bank.job
                    if job["read"] >= len(job["paths"]):
                        bank.note(state=FILING)
                        bank.reading = False
                        break
                    rel = job["paths"][job["read"]]
                log = ReadLog()
                total = unchanged = 0
                for source in read_path(bank.workspace, rel, log):
                    if self.call(bank.workspace, lambda m, s=source: _save(m, s), timeout=120):
                        total += 1
                    else:
                        unchanged += 1
                with bank.lock:
                    job = bank.job
                    names = [{"file": n[:200], "reason": r} for n, r in log.skipped]
                    bank.note(
                        read=job["read"] + 1, total=job["total"] + total, unchanged=job["unchanged"] + unchanged,
                        files=job["files"] + log.files, skipped=[*job["skipped"], *names][:MAX_SKIPPED_NAMES],
                        skipped_count=job["skipped_count"] + len(names),
                    )
                self.changed(bank.workspace, ())
        except Exception as exc:  # noqa: BLE001 — the record says it; the next start reads again
            if self._closed:
                return
            self._log(f"[topic-memory] reading files failed: {type(exc).__name__}")
            with bank.lock:
                job = bank.job
                failed = {"file": job["paths"][job["read"]], "reason": f"reading failed ({type(exc).__name__})"}
                bank.note(
                    state=FILING, read=len(job["paths"]), skipped=[*job["skipped"], failed][:MAX_SKIPPED_NAMES],
                    skipped_count=job["skipped_count"] + 1,
                )
                bank.reading = False
        if not self._closed:
            self._loop.call_soon_threadsafe(self._kick, bank)

    def _progress(self, bank: _Bank, memory: TopicMemory) -> None:
        """Count what changed since the last look, out of the journal: it also
        has what a stopped process did."""
        cursor, limit = bank.job["cursor"] if bank.importing else bank.seen, 100
        while True:
            fresh = [c for c in memory.recent_changes(limit) if c.at > cursor]
            if len(fresh) < limit:
                break
            limit *= 10
        if not fresh and not bank.importing:
            return
        count = {"new": 0, "updated": 0, "conflicts": 0, "older": 0}
        kinds = {"new": "new", "detail": "new", "replace": "updated", "conflict": "conflicts", "late": "older"}
        paths: set[str] = set()
        for change in fresh:
            paths.update(change.paths)
            if change.op in kinds and change.source.startswith(("import-", "note-")):
                count[kinds[change.op]] += 1
        self._changed(bank, paths)
        if fresh:
            cursor = bank.seen = fresh[0].at
        if not bank.importing:
            return
        job = bank.job
        bank.note(
            cursor=cursor, done=max(0, job["total"] - memory.pending_sources()),
            **{k: job[k] + n for k, n in count.items()},
        )

    def _finish_files(self, bank: _Bank, memory: TopicMemory) -> None:
        failed = min(bank.job["total"], memory.pending_sources())
        bank.note(state=DONE, done=bank.job["total"] - failed, failed=failed, finished_at=self._now())
        # Files bring many near-equal facts: tidy up at the next tick.
        with bank.lock:
            bank.record["last_upkeep"] = 0
            bank.save()
        self._changed(bank, set())
        self._thread_call(lambda: self._report_files(bank))

    def _report_files(self, bank: _Bank) -> None:
        hook = self.on_files_done
        with bank.lock:
            job = bank.job
            if job.get("state") != DONE or job.get("reported") or not job.get("session_key") or hook is None:
                return
            bank.note(reported=True)
        taken = False
        try:
            taken = hook(job["session_key"], self._status(job))
        finally:
            if not taken:  # No agent is running yet; the next tick asks again.
                bank.note(reported=False)

    @staticmethod
    def _status(job: dict[str, Any]) -> dict:
        if not job:
            return {"state": "none"}
        out = {
            "state": job["state"], "files_read": job["files"],
            "documents": {k: job[k] for k in ("total", "done", "failed", "unchanged")},
            "facts": {k: job[k] for k in ("new", "updated", "conflicts", "older", "known")},
            "files_skipped": job["skipped_count"], "skipped": job["skipped"],
        }
        return out

    def files_status(self, workspace: str | Path) -> dict:
        """For the agent. A result that it has read is not sent again."""
        bank = self._bank(workspace)
        if bank is None:
            return {"state": "none"}
        if bank.job.get("state") == DONE and not bank.job.get("reported"):
            bank.note(reported=True)
        return self._status(bank.job)

    def import_progress(self, workspace: str | Path) -> dict | None:
        """``{total, done, failed}`` of a file run for the app, or ``None``."""
        bank = self._bank(workspace)
        job = bank.job if bank else {}
        if not job.get("total"):
            return None
        if job["state"] == DONE and self._now() - float(job.get("finished_at") or 0) > SHOW_FINISHED_SECONDS:
            return None
        return {k: job[k] for k in ("total", "done", "failed")}

    # -- the clock -----------------------------------------------------------------------------

    def tick(self) -> int:
        """Called by the host's scheduler. Returns how many upkeeps it started."""
        started = 0
        with self._lock:
            banks = list(self._banks.values())
        for bank in banks:
            if bank.job.get("state") == DONE and not bank.job.get("reported"):
                self._thread_call(lambda b=bank: self._report_files(b))
            due = self._now() - float(bank.record.get("last_upkeep") or 0) >= UPKEEP_SECONDS
            if due and not bank.importing and not bank.upkeep and self._session_provider() is not None:
                bank.upkeep = True
                if self._submit(self._upkeep(bank)) is not None:
                    started += 1
        return started

    async def _upkeep(self, bank: _Bank) -> None:
        try:
            async with bank.batch:
                while bank.live:
                    await asyncio.wait(set(bank.live))
                memory = self._open(bank)
                if memory is None or bank.importing:
                    return
                _revive(memory)
                result = await memory.upkeep()
            self._changed(bank, set(result.paths))
        except Exception as exc:  # noqa: BLE001 — tomorrow is another day
            self._log(f"[topic-memory] upkeep failed: {type(exc).__name__}")
        finally:
            bank.upkeep = False
        with bank.lock:
            bank.record["last_upkeep"] = self._now()
            bank.save()

    # -- recall ----------------------------------------------------------------------------------

    def recall(
        self, workspace: str | Path, query: str, *, limit: int = 8, history: bool = False,
        timeout: float = QUERY_SECONDS,
    ) -> list[Fact]:
        """The best facts for ``query``. After ``timeout`` the words alone
        must do. Raises ``TimeoutError`` only when the loop is blocked."""

        async def run(memory: TopicMemory) -> list[Fact]:
            if _empty(memory):
                return []  # Nothing to find: do not pay for an embedding.
            _query_seconds.set(timeout)
            return await memory.recall(query, limit=limit, include_history=history)

        return self.call(workspace, run, timeout=timeout + 2.0)


# -- one per process ----------------------------------------------------------------------------

_SHARED: TopicMemoryService | None = None
_SHARED_LOCK = threading.Lock()


def configure_topic_memory(
    *, state_home: str | Path, session_provider: Callable[[], Any], environ: Mapping[str, str] | None = None,
    logger: Callable[[str], None] | None = None, **options: Any,
) -> TopicMemoryService | None:
    """Create the host's service once. ``None`` while the switch is off."""
    global _SHARED
    if not topic_memory_enabled(environ):
        return None
    with _SHARED_LOCK:
        if _SHARED is None:
            _SHARED = TopicMemoryService(state_home, session_provider, environ=environ, logger_fn=logger, **options)
        return _SHARED


def shared_topic_memory() -> TopicMemoryService | None:
    return _SHARED


def shutdown_topic_memory(timeout: float = 5.0) -> None:
    global _SHARED
    with _SHARED_LOCK:
        service, _SHARED = _SHARED, None
    if service is not None:
        service.stop(timeout)


__all__ = [
    "TopicMemoryService", "configure_topic_memory", "conflicts", "path_of", "resolve_conflict",
    "shared_topic_memory", "shutdown_topic_memory", "synced", "topic_memory_enabled",
]
