"""Durable push state of the host (docs/agents/NOTIFICATIONS.md, "Delivery").

Two small tables in one SQLite file (``push-outbox.db`` in the state home):

``outbox``
    A push that could not be delivered yet (no network, Supabase down, a dead
    token, a half-failed send). One row per notification row id (``key`` =
    the ``run_id`` column of ``cowork_run_notifications``). The notifier's
    retry thread sends a due row again with backoff, also at host start, and
    with no app attached. A row older than :data:`MAX_AGE_SECONDS` is dropped.

``waits``
    A "push unless the user sees it" clock (``run_ack`` for a run, the card
    ack for an approval). The host writes the row when it arms the timer and
    deletes it on the ack or when it fires. At start, a row left by a stopped
    host fires at once (late, but not lost) or is armed again for the rest of
    its time.

Nothing here leaves the machine. A ``waits`` row may hold the answer preview
(the summary of a run): the host already stores the answer in its own state.
"""

from __future__ import annotations

import json
import sqlite3
import threading
import time
from typing import Any

#: Retry delays after the 1st, 2nd, ... failed attempt (seconds). The last
#: value repeats.
BACKOFF_SECONDS: tuple[float, ...] = (30.0, 120.0, 600.0, 1800.0, 3600.0)

#: A push older than this is not sent any more: the user has opened the app
#: since, or the news is stale.
MAX_AGE_SECONDS = 48 * 3600.0

#: Upper bound of parked pushes. The oldest goes first.
MAX_ROWS = 500

_SCHEMA = """
CREATE TABLE IF NOT EXISTS outbox (
    key         TEXT PRIMARY KEY,
    record      TEXT NOT NULL,
    attempts    INTEGER NOT NULL DEFAULT 0,
    next_at     REAL NOT NULL,
    created_at  REAL NOT NULL,
    last_error  TEXT
);
CREATE TABLE IF NOT EXISTS waits (
    key         TEXT PRIMARY KEY,
    kind        TEXT NOT NULL,
    data        TEXT NOT NULL,
    due_at      REAL NOT NULL
);
"""


def backoff_for(attempts: int) -> float:
    """The delay before the next try after ``attempts`` failed tries."""
    if attempts <= 0:
        return 0.0
    index = min(attempts, len(BACKOFF_SECONDS)) - 1
    return BACKOFF_SECONDS[index]


class PushOutbox:
    """Thread-safe store of parked pushes and armed ack clocks. ``path`` may be
    ``":memory:"`` (tests, and a host with no state file)."""

    def __init__(self, path: str = ":memory:", *, clock=time.time) -> None:
        self._clock = clock
        self._lock = threading.Lock()
        self._conn = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
        self._conn.row_factory = sqlite3.Row
        if path != ":memory:":
            try:
                self._conn.execute("PRAGMA journal_mode=WAL")
            except sqlite3.DatabaseError:
                pass
        self._conn.executescript(_SCHEMA)

    # -- outbox ----------------------------------------------------------------

    def park(self, key: str, record: dict, *, error: str | None = None) -> None:
        """Keep ``record`` for a later try. A known key counts one more failed
        attempt and moves its next try back; a new key is due after the first
        backoff step."""
        now = self._clock()
        with self._lock:
            row = self._conn.execute(
                "SELECT attempts FROM outbox WHERE key=?", (key,)
            ).fetchone()
            attempts = (int(row["attempts"]) if row else 0) + 1
            next_at = now + backoff_for(attempts)
            if row:
                self._conn.execute(
                    "UPDATE outbox SET record=?, attempts=?, next_at=?, last_error=? WHERE key=?",
                    (json.dumps(record), attempts, next_at, error, key),
                )
            else:
                self._conn.execute(
                    "INSERT INTO outbox(key, record, attempts, next_at, created_at, last_error) "
                    "VALUES (?, ?, ?, ?, ?, ?)",
                    (key, json.dumps(record), attempts, next_at, now, error),
                )
            self._trim_locked()

    def done(self, key: str) -> None:
        with self._lock:
            self._conn.execute("DELETE FROM outbox WHERE key=?", (key,))

    def due(self, *, now: float | None = None, force: bool = False) -> list[dict]:
        """The parked records whose next try is due (``force``: all). Drops
        rows past :data:`MAX_AGE_SECONDS` first."""
        now = self._clock() if now is None else now
        with self._lock:
            self._conn.execute(
                "DELETE FROM outbox WHERE created_at < ?", (now - MAX_AGE_SECONDS,)
            )
            if force:
                rows = self._conn.execute(
                    "SELECT record FROM outbox ORDER BY created_at"
                ).fetchall()
            else:
                rows = self._conn.execute(
                    "SELECT record FROM outbox WHERE next_at <= ? ORDER BY created_at",
                    (now,),
                ).fetchall()
        out = []
        for row in rows:
            try:
                record = json.loads(row["record"])
            except (TypeError, ValueError):
                continue
            if isinstance(record, dict):
                out.append(record)
        return out

    def size(self) -> int:
        with self._lock:
            return int(self._conn.execute("SELECT COUNT(*) FROM outbox").fetchone()[0])

    def attempts(self, key: str) -> int:
        with self._lock:
            row = self._conn.execute("SELECT attempts FROM outbox WHERE key=?", (key,)).fetchone()
        return int(row["attempts"]) if row else 0

    def _trim_locked(self) -> None:
        count = int(self._conn.execute("SELECT COUNT(*) FROM outbox").fetchone()[0])
        if count > MAX_ROWS:
            self._conn.execute(
                "DELETE FROM outbox WHERE key IN (SELECT key FROM outbox "
                "ORDER BY created_at LIMIT ?)",
                (count - MAX_ROWS,),
            )

    # -- ack clocks ------------------------------------------------------------

    def arm(self, key: str, kind: str, data: dict, due_at: float) -> None:
        with self._lock:
            self._conn.execute(
                "INSERT INTO waits(key, kind, data, due_at) VALUES (?, ?, ?, ?) "
                "ON CONFLICT(key) DO UPDATE SET kind=excluded.kind, data=excluded.data, "
                "due_at=excluded.due_at",
                (key, kind, json.dumps(data, default=str), float(due_at)),
            )

    def disarm(self, key: str) -> bool:
        """Remove the clock. True when it was still armed."""
        with self._lock:
            cur = self._conn.execute("DELETE FROM waits WHERE key=?", (key,))
            return cur.rowcount > 0

    def waits(self) -> list[tuple[str, str, dict, float]]:
        """Every armed clock: ``(key, kind, data, due_at)``."""
        with self._lock:
            rows = self._conn.execute(
                "SELECT key, kind, data, due_at FROM waits ORDER BY due_at"
            ).fetchall()
        out = []
        for row in rows:
            try:
                data = json.loads(row["data"])
            except (TypeError, ValueError):
                data = {}
            out.append((str(row["key"]), str(row["kind"]), data if isinstance(data, dict) else {}, float(row["due_at"])))
        return out

    def close(self) -> None:
        with self._lock:
            try:
                self._conn.close()
            except sqlite3.Error:
                pass


def outbox_key(record: dict[str, Any]) -> str:
    """The one id of a cloud push: the row's ``run_id`` column."""
    return str(record.get("run_id") or "") or json.dumps(record, sort_keys=True)[:200]
