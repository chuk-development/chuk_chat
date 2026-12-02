"""Read and unread per thread, shared by every device (research #117).

The host keeps one record per thread in the state store (``thread_reads``):
the newest finished run a device rendered (``read_run_id`` / ``read_at``) and
a manual "mark unread". The latest finished turn and its failure flag come
from the ``runs`` table, so a run that finished while every device was
offline is unread when they come back.

Rules (docs/WIRE_CONTRACT.md, "Read and unread per thread"):

- The read position only moves forward (``read_at`` is the ``finished_at`` of
  the run it names, and a smaller one is ignored).
- ``auto`` reads come from a visible, focused thread view that rendered the
  run they name; an ``auto`` read without a run id is ignored.
- A manual "mark unread" survives ``auto`` reads; only an ``open`` (the user
  opened the thread) clears it.
- A thread with no record yet is unread when its latest run was never seen
  live (``runs.seen_at``, the app's ``run_ack``): after an upgrade the threads
  the user already watched do not all light up.

Pure store logic: the executor serves the frames.
"""

from __future__ import annotations

import time
from typing import Any

#: The ``source`` of a ``thread_read`` frame.
SOURCE_AUTO = "auto"
SOURCE_OPEN = "open"
SOURCES = frozenset({SOURCE_AUTO, SOURCE_OPEN})

#: Run states that end a turn.
_CLOSED = ("finished", "failed", "incomplete")

#: The most threads one full ``thread_read_state`` lists.
MAX_THREADS = 500


def _latest_closed(conn: Any, session_key: str) -> dict | None:
    row = conn.execute(
        "SELECT run_id, state, finished_at, seen_at FROM runs WHERE session_key=? "
        "AND state IN (?, ?, ?) AND finished_at IS NOT NULL "
        "ORDER BY finished_at DESC, rowid DESC LIMIT 1",
        (session_key, *_CLOSED),
    ).fetchone()
    return dict(row) if row else None


def _record(conn: Any, session_key: str) -> dict | None:
    row = conn.execute(
        "SELECT read_run_id, read_at, manual_unread FROM thread_reads WHERE session_key=?",
        (session_key,),
    ).fetchone()
    return dict(row) if row else None


def _entry(session_key: str, latest: dict | None, record: dict | None) -> dict | None:
    """One thread of a ``thread_read_state`` frame, or ``None`` when the
    thread has no finished run and no manual mark."""
    manual = bool(record and record.get("manual_unread"))
    if latest is None and not manual:
        return None
    entry: dict[str, Any] = {"session_key": session_key, "manual_unread": manual}
    unread = manual
    if latest is not None:
        entry["latest_run_id"] = latest["run_id"]
        entry["latest_finished_at"] = float(latest["finished_at"])
        entry["failed"] = latest["state"] == "failed"
        if record is not None and record.get("read_at") is not None:
            unread = unread or float(latest["finished_at"]) > float(record["read_at"])
        else:
            unread = unread or latest.get("seen_at") is None
    if record is not None and record.get("read_at") is not None:
        entry["read_run_id"] = record.get("read_run_id")
        entry["read_at"] = float(record["read_at"])
    entry["unread"] = bool(unread)
    return entry


def thread_state(store: Any, session_key: str) -> dict | None:
    """The record of one thread, as a ``thread_read_state`` entry."""
    conn = store._conn()  # noqa: SLF001 — reads the store has no helper for
    return _entry(session_key, _latest_closed(conn, session_key), _record(conn, session_key))


def all_thread_states(store: Any, *, limit: int = MAX_THREADS) -> list[dict]:
    """Every thread with a finished run or a manual mark, newest first."""
    conn = store._conn()  # noqa: SLF001
    keys = [
        r["session_key"]
        for r in conn.execute(
            "SELECT session_key, MAX(at) AS m FROM ("
            "SELECT session_key, finished_at AS at FROM runs "
            "WHERE state IN (?, ?, ?) AND finished_at IS NOT NULL "
            "UNION ALL SELECT session_key, updated_at AS at FROM thread_reads "
            "WHERE manual_unread=1) GROUP BY session_key ORDER BY m DESC LIMIT ?",
            (*_CLOSED, int(limit)),
        ).fetchall()
    ]
    out: list[dict] = []
    for key in keys:
        entry = thread_state(store, key)
        if entry is not None:
            out.append(entry)
    return out


def mark_read(
    store: Any, session_key: str, *, run_id: str | None, source: str
) -> dict | None:
    """Move the read position of ``session_key`` to the run ``run_id``.

    Returns the thread's new entry, or ``None`` when the frame changes
    nothing that must be told (an unknown source, an ``auto`` read without a
    run, a run of another thread). Never moves the position back."""
    if source not in SOURCES:
        return None
    if source == SOURCE_AUTO and not run_id:
        return None

    def op(cur: Any) -> bool:
        if run_id:
            row = cur.execute(
                "SELECT run_id, finished_at FROM runs WHERE run_id=? AND session_key=? "
                "AND state IN (?, ?, ?) AND finished_at IS NOT NULL",
                (run_id, session_key, *_CLOSED),
            ).fetchone()
        else:
            row = cur.execute(
                "SELECT run_id, finished_at FROM runs WHERE session_key=? "
                "AND state IN (?, ?, ?) AND finished_at IS NOT NULL "
                "ORDER BY finished_at DESC, rowid DESC LIMIT 1",
                (session_key, *_CLOSED),
            ).fetchone()
        if row is None and source == SOURCE_AUTO:
            return False
        old = cur.execute(
            "SELECT read_run_id, read_at, manual_unread FROM thread_reads WHERE session_key=?",
            (session_key,),
        ).fetchone()
        read_run_id = old["read_run_id"] if old else None
        read_at = old["read_at"] if old else None
        if row is not None and (read_at is None or float(row["finished_at"]) > float(read_at)):
            read_run_id, read_at = row["run_id"], float(row["finished_at"])
        manual = int(old["manual_unread"]) if old else 0
        if source == SOURCE_OPEN:
            manual = 0
        if old is not None and (read_run_id, read_at, manual) == (
            old["read_run_id"], old["read_at"], int(old["manual_unread"])
        ):
            return False
        cur.execute(
            "INSERT INTO thread_reads(session_key, read_run_id, read_at, manual_unread, "
            "updated_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT(session_key) DO UPDATE SET "
            "read_run_id=excluded.read_run_id, read_at=excluded.read_at, "
            "manual_unread=excluded.manual_unread, updated_at=excluded.updated_at",
            (session_key, read_run_id, read_at, manual, time.time()),
        )
        return True

    if not store._write(op):  # noqa: SLF001
        return None
    return thread_state(store, session_key)


def mark_unread(store: Any, session_key: str) -> dict | None:
    """The user's "mark unread": kept until the user opens the thread."""

    def op(cur: Any) -> None:
        cur.execute(
            "INSERT INTO thread_reads(session_key, manual_unread, updated_at) "
            "VALUES (?, 1, ?) ON CONFLICT(session_key) DO UPDATE SET "
            "manual_unread=1, updated_at=excluded.updated_at",
            (session_key, time.time()),
        )

    store._write(op)  # noqa: SLF001
    return thread_state(store, session_key)


def read_state_payload(threads: list[dict], *, full: bool) -> dict:
    """The ``thread_read_state`` frame (host -> every app)."""
    return {"type": "thread_read_state", "full": bool(full), "threads": list(threads)}


__all__ = [
    "MAX_THREADS",
    "SOURCES",
    "SOURCE_AUTO",
    "SOURCE_OPEN",
    "all_thread_states",
    "mark_read",
    "mark_unread",
    "read_state_payload",
    "thread_state",
]
