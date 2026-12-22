"""One writer per workspace: over tasks, threads and processes.

The app edits a fact through the host while the executor files a turn, so a
lock in memory is not enough. ``flock`` on a new file handle also keeps two
tasks of one process apart."""

from __future__ import annotations

import asyncio
import os
import threading
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

try:
    import fcntl
except ImportError:  # pragma: no cover — Windows: one process only
    fcntl = None  # type: ignore[assignment]

_LOCAL: dict[str, threading.Lock] = {}
_GUARD = threading.Lock()


class WorkspaceLock:
    def __init__(self, path: Path) -> None:
        self._path = path

    def _try(self) -> object | None:
        if fcntl is None:  # pragma: no cover
            with _GUARD:
                lock = _LOCAL.setdefault(str(self._path), threading.Lock())
            return lock if lock.acquire(blocking=False) else None
        fd = os.open(self._path, os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(fd)
            return None
        return fd

    @asynccontextmanager
    async def hold(self, *, wait: bool = True) -> AsyncIterator[bool]:
        """Yields whether the lock is held; only ``wait=False`` gives False."""
        pause = 0.002
        while (held := self._try()) is None:
            if not wait:
                yield False
                return
            await asyncio.sleep(pause)
            pause = min(pause * 1.5, 0.03)
        try:
            yield True
        finally:
            if isinstance(held, int):
                os.close(held)
            else:  # pragma: no cover
                held.release()  # type: ignore[attr-defined]
