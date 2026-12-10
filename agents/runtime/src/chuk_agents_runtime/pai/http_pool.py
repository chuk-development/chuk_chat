"""One long-lived, pooled HTTP connection set for every model call (CHAT-249).

Before this module each model call paid a new TCP + TLS handshake to the
account route: :meth:`BackendModelClient.complete` built a fresh event loop
and a fresh client per call (compaction, memory extraction, intent check,
goal judge, browser step), and the agent loop built one client per run.
Against api.chuk.chat that is about 30 ms per call (TCP ~13 ms + TLS
~17 ms, measured 2026-12-10 by ``tests/bench_model_connections.py --real``).

Now every production model client sends through :func:`shared_transport`.
The real connection pool (``httpx2.AsyncHTTPTransport``, HTTP/2 when the
server offers it in ALPN, keep-alive ``AGENTS_MODEL_KEEPALIVE_S``) lives on
ONE daemon thread with its own event loop for the life of the process. A
client on any other event loop reaches it through :class:`BridgeTransport`:
the request is handed over with ``run_coroutine_threadsafe`` and the response
body is read chunk by chunk on the pool's loop. A cancel on the caller's side
(Stop) cancels the request on the pool's loop too.

What does not change: each client keeps its own auth (``SupabaseJwtAuth``),
its own request hooks and timeouts; only the sockets are shared. A
``transport`` passed in by a test (a ``MockTransport``) is used as before.

Switches: ``AGENTS_MODEL_POOL=0`` = a private transport per client (the old
behaviour); ``AGENTS_MODEL_HTTP2=0`` = HTTP/1.1 only.
"""

from __future__ import annotations

import asyncio
import atexit
import logging
import os
import threading
from typing import Any, AsyncIterator

import httpx2

logger = logging.getLogger(__name__)

POOL_ENV = "AGENTS_MODEL_POOL"
HTTP2_ENV = "AGENTS_MODEL_HTTP2"
KEEPALIVE_ENV = "AGENTS_MODEL_KEEPALIVE_S"
#: Idle connections live this long. httpx's default (5 s) drops the socket
#: whenever a tool runs longer than five seconds between two model calls.
DEFAULT_KEEPALIVE_S = 120.0
MAX_KEEPALIVE_CONNECTIONS = 20
MAX_CONNECTIONS = 100
#: What a closed response may still read to keep its HTTP/1.1 connection.
DRAIN_MAX_BYTES = 64 * 1024
DRAIN_MAX_S = 0.05


class _TooMuch(Exception):
    """More body left than a drain may read: close the connection."""


def _flag(name: str, default: bool) -> bool:
    raw = os.environ.get(name)
    if raw is None or raw.strip() == "":
        return default
    return raw.strip().lower() not in ("0", "false", "no", "off")


def _keepalive() -> float:
    try:
        return max(1.0, float(os.environ.get(KEEPALIVE_ENV) or DEFAULT_KEEPALIVE_S))
    except ValueError:
        return DEFAULT_KEEPALIVE_S


def pool_enabled() -> bool:
    return _flag(POOL_ENV, True)


def _http2_available() -> bool:
    try:
        import h2  # noqa: F401
    except ImportError:
        return False
    return True


class _Pool:
    """The pool thread: one event loop, one ``AsyncHTTPTransport``."""

    def __init__(self) -> None:
        self.loop = asyncio.new_event_loop()
        self.http2 = _flag(HTTP2_ENV, True) and _http2_available()
        self.transport = httpx2.AsyncHTTPTransport(
            http2=self.http2,
            limits=httpx2.Limits(
                max_connections=MAX_CONNECTIONS,
                max_keepalive_connections=MAX_KEEPALIVE_CONNECTIONS,
                keepalive_expiry=_keepalive(),
            ),
        )
        ready = threading.Event()
        self.thread = threading.Thread(
            target=self._run, args=(ready,), name="agents-model-pool", daemon=True
        )
        self.thread.start()
        ready.wait(5.0)

    def _run(self, ready: threading.Event) -> None:
        asyncio.set_event_loop(self.loop)
        self.loop.call_soon(ready.set)
        self.loop.run_forever()

    def close(self, timeout: float) -> None:
        if self.loop.is_closed():
            return
        try:
            done = asyncio.run_coroutine_threadsafe(self.transport.aclose(), self.loop)
            done.result(timeout)
        except Exception:  # noqa: BLE001 — teardown is best-effort
            logger.debug("model pool close failed", exc_info=True)
        try:
            self.loop.call_soon_threadsafe(self.loop.stop)
        except RuntimeError:
            pass
        self.thread.join(timeout)
        if not self.thread.is_alive():
            self.loop.close()


_LOCK = threading.Lock()
_POOL: _Pool | None = None


def _pool() -> _Pool:
    global _POOL
    with _LOCK:
        if _POOL is None or not _POOL.thread.is_alive():
            _POOL = _Pool()
        return _POOL


def close_shared_pool(timeout: float = 2.0) -> None:
    """Close every pooled connection and stop the pool thread. Safe to call
    twice; the next request builds a new pool. Called at process exit."""
    global _POOL
    with _LOCK:
        pool, _POOL = _POOL, None
    if pool is not None:
        pool.close(timeout)


atexit.register(close_shared_pool)


def pool_info() -> dict[str, Any]:
    """For diagnostics and tests: is the pool up, and on which protocol."""
    with _LOCK:
        pool = _POOL
    return {
        "running": bool(pool is not None and pool.thread.is_alive()),
        "http2": bool(pool is not None and pool.http2),
    }


async def _on_pool(pool: _Pool, coro: Any) -> Any:
    """Run ``coro`` on the pool's loop and wait for it from the caller's
    loop. A cancel here cancels it there."""
    future = asyncio.run_coroutine_threadsafe(coro, pool.loop)
    return await asyncio.wrap_future(future)


class _BridgedStream(httpx2.AsyncByteStream):
    """A response body that lives on the pool's loop, read from another."""

    def __init__(self, pool: _Pool, response: httpx2.Response) -> None:
        self._pool = pool
        self._response = response
        self._iter: AsyncIterator[bytes] | None = None

    async def _next(self) -> bytes | None:
        if self._iter is None:
            self._iter = self._response.stream.__aiter__()
        try:
            return await self._iter.__anext__()
        except StopAsyncIteration:
            return None

    async def __aiter__(self) -> AsyncIterator[bytes]:
        while True:
            chunk = await _on_pool(self._pool, self._next())
            if chunk is None:
                return
            yield chunk

    async def _drain_and_close(self) -> None:
        # The SDK stops reading a stream at ``data: [DONE]``, one step before
        # the end of the HTTP message; closing then would throw the HTTP/1.1
        # connection away. Read the (empty) rest for a moment first, so the
        # connection goes back to the pool. A stream cut short (Stop) has
        # more than that left and is closed as before.
        try:
            if self._iter is None:
                self._iter = self._response.stream.__aiter__()
            iterator = self._iter
            budget = DRAIN_MAX_BYTES

            async def drain() -> None:
                nonlocal budget
                async for chunk in iterator:  # type: ignore[union-attr]
                    budget -= len(chunk)
                    if budget < 0:
                        raise _TooMuch

            await asyncio.wait_for(drain(), DRAIN_MAX_S)
        except (Exception, asyncio.CancelledError):  # noqa: BLE001 — close anyway
            pass
        finally:
            await self._response.aclose()

    async def aclose(self) -> None:
        await _on_pool(self._pool, self._drain_and_close())


class BridgeTransport(httpx2.AsyncBaseTransport):
    """The transport every production model client gets. Never closes the
    shared pool: a client's ``aclose`` only ends that client."""

    async def handle_async_request(self, request: httpx2.Request) -> httpx2.Response:
        pool = _pool()
        try:
            here = asyncio.get_running_loop()
        except RuntimeError:  # pragma: no cover — httpx always runs in a loop
            here = None
        if here is pool.loop:
            return await pool.transport.handle_async_request(request)
        # The body is read here (it may be a stream bound to this loop); the
        # model route's bodies are small JSON documents.
        body = await request.aread()
        copy = httpx2.Request(
            request.method,
            request.url,
            headers=request.headers,
            content=body,
            extensions=request.extensions,
        )
        response = await _on_pool(pool, pool.transport.handle_async_request(copy))
        return httpx2.Response(
            status_code=response.status_code,
            headers=response.headers,
            stream=_BridgedStream(pool, response),
            extensions=response.extensions,
        )

    async def aclose(self) -> None:
        return None


_BRIDGE = BridgeTransport()


def shared_transport() -> httpx2.AsyncBaseTransport | None:
    """The transport for a production model client: the shared pool, or
    ``None`` (a private transport per client) with ``AGENTS_MODEL_POOL=0``."""
    return _BRIDGE if pool_enabled() else None


__all__ = [
    "BridgeTransport",
    "close_shared_pool",
    "pool_enabled",
    "pool_info",
    "shared_transport",
]
