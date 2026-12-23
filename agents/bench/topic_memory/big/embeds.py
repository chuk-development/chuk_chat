"""Embeddings through the account route, with a cache that every run shares.

The rules of ``route_guard.py`` hold: a dead token goes out once at most, few
calls are in flight, and a 403 ends the run at once. All starts together may
cost 1 EUR. Texts that several threads want at the same time share a call."""

from __future__ import annotations

import sqlite3
import threading
import time
from collections.abc import Callable
from concurrent.futures import Future
from pathlib import Path
from typing import Any

import httpx
import numpy as np

from ..llm import _UA, BASE_URL, EMBED_DIMS, EMBED_EUR_PER_TOKEN, EMBED_MODEL, QUERY_PREFIX, Cache, _up, account_expiry, account_token
from .melious import CallFailed, Ledger, Stop

PER_CALL = 128
MAX_EUR = 1.0
#: Seconds between two calls: 40 per minute. The account has 60.
PACE = 1.5
#: Wait this long for other threads that also need a vector.
GATHER = 0.25
TRIES = 5


class VectorCache:
    """Half precision, 2 KB per text. The key is the text itself, hashed."""

    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._db = sqlite3.connect(path, timeout=30, isolation_level=None, check_same_thread=False)
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.execute("PRAGMA synchronous=NORMAL")
        self._db.execute("CREATE TABLE IF NOT EXISTS vectors (key TEXT PRIMARY KEY, vec BLOB NOT NULL)")
        self._lock = threading.Lock()

    def get(self, text: str) -> np.ndarray | None:
        with self._lock:
            row = self._db.execute("SELECT vec FROM vectors WHERE key=?", (Cache.key(EMBED_MODEL, EMBED_DIMS, text),)).fetchone()
        return np.frombuffer(row[0], dtype=np.float16).astype(np.float32) if row else None

    def put(self, rows: list[tuple[str, np.ndarray]]) -> None:
        data = [(Cache.key(EMBED_MODEL, EMBED_DIMS, t), v.astype(np.float16).tobytes()) for t, v in rows]
        with self._lock:
            self._db.execute("BEGIN")
            self._db.executemany("INSERT OR REPLACE INTO vectors VALUES(?, ?)", data)
            self._db.execute("COMMIT")


class AccountSession:
    """The token of the host for ``RouteGuard``. This code never renews it:
    that would sign the owner out."""

    def __init__(self, token: Callable[[], str] = account_token, expiry: Callable[[], float] = account_expiry) -> None:
        self._token, self._expiry = token, expiry

    @property
    def access_token(self) -> str:
        return self._token()

    def is_expired(self) -> bool:
        return self._expiry() <= time.time() + 60

    def refresh(self, **_: Any) -> None:
        raise RuntimeError("only the host renews the token")


class Embedder:
    """Blocking, for many threads; the ``Embedder`` of the engine too."""

    name = EMBED_MODEL

    def __init__(
        self, cache: VectorCache, ledger: Ledger, *, run: str = "embeddings", halt: Callable[[str], Stop] | None = None,
        session: Any = None, guard: Any = None, transport: Any = None, max_eur: float = MAX_EUR, pace: float = PACE,
        gather: float = GATHER, token_wait: float = 1800,
    ) -> None:
        self._cache, self._ledger, self._run, self._max = cache, ledger, run, max_eur
        self._halt = halt or (lambda why: Stop(why))
        self._session = session or AccountSession()
        self._guard = guard
        self._http = httpx.Client(timeout=httpx.Timeout(60, connect=15), transport=transport, headers={"User-Agent": _UA})
        self._pace, self._gather, self._token_wait = pace, gather, token_wait
        self._lock = threading.Lock()
        self._waiting: dict[str, Future] = {}
        self._worker: threading.Thread | None = None
        self._last = 0.0
        self.stopped = ""
        #: Failures. A search that ran during one is not a fair search.
        self.failures = 0
        self.calls = 0

    @property
    def spent(self) -> float:
        """What all runs together cost, at most."""
        return self._ledger.total("embed_eur")

    def close(self) -> None:
        self._http.close()

    def _stop(self, why: str) -> Stop:
        self.stopped = self.stopped or why
        return self._halt(why)

    # -- for the engine -----------------------------------------------------------

    async def embed(self, texts: list[str]) -> list[list[float]]:
        import asyncio

        return [v.tolist() for v in await asyncio.to_thread(self.vectors, texts)]

    async def embed_query(self, text: str) -> list[float]:
        return (await self.embed([QUERY_PREFIX + text]))[0]

    def query(self, text: str) -> np.ndarray:
        return self.vectors([QUERY_PREFIX + text])[0]

    # -- the texts ------------------------------------------------------------------

    def vectors(self, texts: list[str]) -> list[np.ndarray]:
        out: dict[str, np.ndarray] = {}
        waits: dict[str, Future] = {}
        for text in dict.fromkeys(texts):
            known = self._cache.get(text)
            if known is not None:
                out[text] = known
                continue
            with self._lock:
                waits[text] = self._waiting.setdefault(text, Future())
                if self._worker is None:
                    self._worker = threading.Thread(target=self._work, name="embed", daemon=True)
                    self._worker.start()
        for text, future in waits.items():
            out[text] = future.result()
        return [out[t] for t in texts]

    def _work(self) -> None:
        while True:
            time.sleep(self._gather)
            with self._lock:
                part = dict(list(self._waiting.items())[:PER_CALL])
                if not part:
                    self._worker = None
                    return
            try:
                found = self._call(list(part))
            except BaseException as error:  # noqa: BLE001 - goes to every caller
                self.failures += 1
                with self._lock:
                    for text in part:
                        self._waiting.pop(text, None)
                for future in part.values():
                    future.set_exception(error)
                continue
            self._cache.put(list(zip(part, found, strict=True)))
            with self._lock:
                for text in part:
                    self._waiting.pop(text, None)
            for future, vector in zip(part.values(), found, strict=True):
                future.set_result(vector)

    def _call(self, texts: list[str]) -> list[np.ndarray]:
        from chuk_agents_runtime.route_guard import RouteClosed, shared_guard

        guard = self._guard or shared_guard(f"{BASE_URL}/v1")
        worst = _up((sum(map(len, texts)) / 2 + 10) * EMBED_EUR_PER_TOKEN)
        body = {"model": EMBED_MODEL, "input": texts, "dimensions": EMBED_DIMS}
        last = "no answer"

        def post(token: str) -> httpx.Response:
            self.calls += 1
            return self._http.post(f"{BASE_URL}/v1/embeddings", json=body, headers={"Authorization": f"Bearer {token}"})

        for attempt in range(TRIES):
            if self.stopped:
                raise Stop(self.stopped)
            if attempt:
                time.sleep(min(60.0, 4.0 * 2**attempt) if self._pace else 0)
            if self._ledger.total("embed_eur") + worst > self._max:
                raise self._stop(f"the embeddings reached the limit of {self._max:.2f} EUR")
            self._wait_for_token()
            time.sleep(max(0.0, self._last + self._pace - time.monotonic()))
            self._last = time.monotonic()
            try:
                reply = guard.send("embeddings", self._session, post, wait=60)
            except RouteClosed as closed:
                if closed.code == "paused":
                    raise self._stop("the account route is paused after a 403") from None
                last = closed.code
                continue
            except httpx.HTTPError as error:
                self._ledger.add(self._run, "embed_eur", worst)  # A lost answer may be billed.
                last = type(error).__name__
                continue
            if reply.status_code == 403:
                raise self._stop("the account route answered 403: no more calls")
            if reply.status_code == 200:
                self._ledger.add(self._run, "embed_eur", worst)
                rows = sorted(reply.json().get("data") or [], key=lambda r: r.get("index", 0))
                if len(rows) == len(texts) and all(len(r["embedding"]) == EMBED_DIMS for r in rows):
                    return [np.asarray(r["embedding"], dtype=np.float32) for r in rows]
                last = "wrong number or size of vectors"
                continue
            last = f"HTTP {reply.status_code}"
            if reply.status_code < 500 and reply.status_code not in (401, 408, 409, 429):
                break
        raise CallFailed(f"embeddings: {last}")

    def _wait_for_token(self) -> None:
        end = time.monotonic() + self._token_wait
        while self._session.is_expired():
            if time.monotonic() > end:
                raise CallFailed("the host did not renew its token")
            time.sleep(10)
