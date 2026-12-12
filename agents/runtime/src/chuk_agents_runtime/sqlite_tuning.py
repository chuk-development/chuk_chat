"""One place that sets up a connection to the host's shared SQLite state file.

The host opens connections for task frames, document reads and skill
toggles. Two SQLite defaults can block the serve thread on a busy disk
before a task becomes a run:

* ``synchronous=FULL`` fsyncs the WAL on every commit. In WAL mode ``NORMAL``
  is the documented choice: a commit is durable against a crash of the
  process, and only a power cut can drop the last commits; the file is never
  corrupted. The fsync moves to the checkpoint.
* Closing the last connection checkpoints the WAL into the file and fsyncs it.
  With one connection per operation almost every close is the last one. The
  WAL is checkpointed by the automatic checkpoint (about every 1000 pages)
  instead.
"""

from __future__ import annotations

import contextlib
import sqlite3
import threading
from pathlib import Path

__all__ = ["ThreadLocalStore", "tune_connection"]


def tune_connection(conn: sqlite3.Connection) -> sqlite3.Connection:
    """Apply the settings above to ``conn`` and return it.

    Call it right after :func:`sqlite3.connect`, before any statement. Safe on
    a file that is not in WAL mode: ``synchronous=NORMAL`` then only means
    fewer fsyncs of the rollback journal, which is still crash-safe.
    """
    with contextlib.suppress(AttributeError, sqlite3.Error):
        conn.setconfig(sqlite3.SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE, True)
    conn.execute("PRAGMA synchronous=NORMAL;")
    return conn


class ThreadLocalStore:
    """Reuse a connection per thread, without retaining exited workers' handles.

    Only the owning thread may close a SQLite connection. As in StateStore,
    a subsequent call on that thread opens a new connection.
    """

    def __init__(self, path: str | Path) -> None:
        self._path = str(path)
        self._local = threading.local()

    def _open_connection(self) -> sqlite3.Connection:
        return tune_connection(sqlite3.connect(self._path, timeout=5.0))

    def _connect(self) -> sqlite3.Connection:
        conn = getattr(self._local, "conn", None)
        if conn is None:
            conn = self._open_connection()
            conn.row_factory = sqlite3.Row
            self._local.conn = conn
        return conn

    def close(self) -> None:
        conn = getattr(self._local, "conn", None)
        if conn is not None:
            del self._local.conn
            conn.close()
