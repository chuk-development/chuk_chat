"""Spill of oversized tool results (research item 9, from deepseek-harness
``packages/spill``).

A tool result longer than :data:`SPILL_HEAD` + :data:`SPILL_TAIL` code points
is not stored whole in the conversation. The full text goes to a file in the
host's state folder (never inside a workspace: the agent can write there),
and the stored ``tool`` row keeps the first :data:`SPILL_HEAD` and the last
:data:`SPILL_TAIL` code points plus a notice::

    [full result: N chars, id=<id>; call read_tool_result(id, offset, limit) to read more]

The ``read_tool_result`` tool (read-only, concurrency-safe) returns a slice of
the full text. So the model sees the start and the end of a long result on
every later round, and reads the middle only when it needs it, instead of
carrying 100 KB of command output through the rest of the conversation.

Files live in ``<root>/<session id>/<id>.txt``. Each session (thread) has a
disk cap (:data:`DEFAULT_SESSION_CAP_BYTES`): the oldest files go first. The
host deletes a session's folder with the thread (``agent_admin``).

Root: ``$AGENTS_TOOL_SPILL_DIR``, else ``$XDG_STATE_HOME/chuk-agents/
tool-spill/<key of the state DB>`` (``~/.local/state/...``). The key keeps two
hosts (or two test stores) on one machine apart.
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import re
import secrets
import threading
import time
from pathlib import Path
from typing import Any

logger = logging.getLogger(__name__)

#: Code points of a long result that stay in the stored row: its start ...
SPILL_HEAD = 4096
#: ... and its end. A result of at most HEAD + TAIL code points is stored as
#: it is. The same numbers as the api_server's tool-result pruner.
SPILL_TAIL = 1024
#: The marker between head and tail in the stored row.
SPILL_GAP = "\n\n[... {omitted} chars omitted ...]\n\n"
#: The notice at the end of the stored row.
SPILL_NOTICE = (
    "[full result: {chars} chars, id={id}; call read_tool_result(id, offset, "
    "limit) to read more]"
)
#: Disk a session's spill files may use; older files are removed first.
DEFAULT_SESSION_CAP_BYTES = 64 * 1024 * 1024
#: One file is never larger than this (the rest of the result is lost).
MAX_FILE_BYTES = 32 * 1024 * 1024

READ_TOOL = "read_tool_result"
#: ``limit`` of one ``read_tool_result`` call: default and maximum.
READ_DEFAULT_LIMIT = 4096
READ_MAX_LIMIT = 16384
#: Results never spilled: the reader itself (a slice is bounded already).
NEVER_SPILL = frozenset({READ_TOOL})

SPILL_DIR_ENV = "AGENTS_TOOL_SPILL_DIR"

_ID_RE = re.compile(r"^[0-9a-f]{16}$")


def default_spill_root(db_path: str | os.PathLike | None, environ: Any = None) -> Path | None:
    """Where spill files go for the store at ``db_path``. ``None`` for an
    in-memory store (nothing outlives the process, and tests stay clean)."""
    env = os.environ if environ is None else environ
    raw = (env.get(SPILL_DIR_ENV) or "").strip()
    if not db_path or str(db_path) == ":memory:":
        return Path(raw).expanduser() if raw else None
    try:
        resolved = os.path.realpath(os.fspath(db_path))
    except (OSError, TypeError):
        resolved = str(db_path)
    key = hashlib.sha256(resolved.encode("utf-8", "surrogateescape")).hexdigest()[:24]
    if raw:
        return Path(raw).expanduser() / key
    xdg = (env.get("XDG_STATE_HOME") or "").strip()
    base = Path(xdg) if xdg and os.path.isabs(xdg) else Path.home() / ".local" / "state"
    return base / "chuk-agents" / "tool-spill" / key


def session_spill_dir(root: str | os.PathLike, session_id: int) -> Path:
    return Path(root) / str(int(session_id))


def purge_session(db_path: str | os.PathLike, session_id: int, environ: Any = None) -> int:
    """Delete every spill file of ``session_id`` of the store at ``db_path``
    (the thread was deleted). Returns how many files went."""
    root = default_spill_root(db_path, environ)
    if root is None:
        return 0
    return _remove_dir(session_spill_dir(root, session_id))


def _remove_dir(folder: Path) -> int:
    removed = 0
    if not folder.is_dir():
        return 0
    for item in folder.iterdir():
        try:
            item.unlink()
            removed += 1
        except OSError:
            pass
    try:
        folder.rmdir()
    except OSError:
        pass
    return removed


def result_text(result: Any) -> str:
    """The text a result is measured and spilled as: a string as it is,
    anything else as JSON."""
    if isinstance(result, str):
        return result
    try:
        return json.dumps(result, ensure_ascii=False, default=str)
    except (TypeError, ValueError):
        return str(result)


def head_tail(text: str, spill_id: str, total: int) -> str:
    """The stored form of a spilled text: head, gap marker, tail, notice."""
    omitted = max(0, len(text) - SPILL_HEAD - SPILL_TAIL)
    return (
        text[:SPILL_HEAD]
        + SPILL_GAP.format(omitted=omitted)
        + text[-SPILL_TAIL:]
        + "\n\n"
        + SPILL_NOTICE.format(chars=total, id=spill_id)
    )


class ToolSpill:
    """The spill store of one runtime. :meth:`bind` names the session the
    current run writes to and ``read_tool_result`` reads from."""

    def __init__(
        self,
        root: str | os.PathLike,
        *,
        session_cap_bytes: int = DEFAULT_SESSION_CAP_BYTES,
    ) -> None:
        self.root = Path(root)
        self.session_cap_bytes = max(1, int(session_cap_bytes))
        self._session_id: int | None = None
        self._lock = threading.Lock()
        self._last_stamp_ns = 0

    # -- binding ----------------------------------------------------------

    def bind(self, session_id: int | None) -> None:
        self._session_id = None if session_id is None else int(session_id)

    @property
    def session_id(self) -> int | None:
        return self._session_id

    def _dir(self, session_id: int) -> Path:
        return session_spill_dir(self.root, session_id)

    # -- writing ----------------------------------------------------------

    def needs_spill(self, text: str) -> bool:
        return len(text) > SPILL_HEAD + SPILL_TAIL

    def spill(self, tool: str, result: Any, session_id: int | None = None) -> Any:
        """The form of ``result`` to store in the conversation. A short
        result (or one of :data:`NEVER_SPILL`) comes back unchanged; a long
        one is written to a file and comes back as head + tail + notice.
        A dict keeps its shape when one string field holds the bulk: only
        that field is cut, and ``spilled`` names the file. A write that
        fails keeps the full result (losing context is worse than a big
        row)."""
        sid = self._session_id if session_id is None else session_id
        if sid is None or tool in NEVER_SPILL:
            return result
        text = result_text(result)
        if not self.needs_spill(text):
            return result
        field = self._bulk_field(result) if isinstance(result, dict) else None
        if field is not None:
            # The dict keeps its shape; only the bulk field is cut, and the
            # file holds that field's text (offsets match what is shown).
            value = result[field]
            spill_id = self._write(sid, value)
            if spill_id is None:
                return result
            shaped = dict(result)
            shaped[field] = head_tail(value, spill_id, len(value))
            shaped["spilled"] = {"id": spill_id, "chars": len(value), "field": field}
            return shaped
        spill_id = self._write(sid, text)
        if spill_id is None:
            return result
        return head_tail(text, spill_id, len(text))

    @staticmethod
    def _bulk_field(result: dict) -> str | None:
        """The string field that holds the bulk of ``result``: cutting it
        alone brings the row near the cap. ``None`` when there is none."""
        best_key = None
        best_len = 0
        for key, value in result.items():
            if isinstance(value, str) and len(value) > best_len:
                best_key, best_len = key, len(value)
        if best_key is None or best_len <= SPILL_HEAD + SPILL_TAIL:
            return None
        rest = len(result_text(result)) - best_len
        if rest > 2048:
            return None
        return best_key

    def _write(self, session_id: int, text: str) -> str | None:
        spill_id = secrets.token_hex(8)
        data = text.encode("utf-8", "surrogatepass")
        if len(data) > MAX_FILE_BYTES:
            data = data[:MAX_FILE_BYTES]
        folder = self._dir(session_id)
        try:
            with self._lock:
                folder.mkdir(parents=True, exist_ok=True, mode=0o700)
                path = folder / f"{spill_id}.txt"
                fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                with os.fdopen(fd, "wb") as handle:
                    handle.write(data)
                # Strictly increasing mtimes: a coarse file-system clock
                # gives equal stamps to quick writes, and the cap must still
                # drop the oldest file first.
                stamp = max(time.time_ns(), self._last_stamp_ns + 1)
                self._last_stamp_ns = stamp
                os.utime(path, ns=(stamp, stamp))
                self._enforce_cap(folder, keep=path)
        except OSError:
            logger.warning("tool spill: writing a result failed", exc_info=True)
            return None
        return spill_id

    def _enforce_cap(self, folder: Path, keep: Path) -> None:
        """Remove the oldest files until the folder is under the cap. The
        file just written stays, even when it alone is over."""
        files = []
        for item in folder.glob("*.txt"):
            try:
                stat = item.stat()
            except OSError:
                continue
            files.append((stat.st_mtime_ns, item.name, item, stat.st_size))
        total = sum(size for *_, size in files)
        for _, _, item, size in sorted(files):
            if total <= self.session_cap_bytes:
                break
            if item == keep:
                continue
            try:
                item.unlink()
                total -= size
            except OSError:
                pass

    # -- reading ----------------------------------------------------------

    def read(
        self,
        spill_id: str,
        offset: int = 0,
        limit: int = READ_DEFAULT_LIMIT,
        session_id: int | None = None,
    ) -> dict:
        """A slice of a spilled result, in code points."""
        sid = self._session_id if session_id is None else session_id
        spill_id = str(spill_id or "").strip()
        if not _ID_RE.match(spill_id):
            return {"ok": False, "error": f"no stored result with id {spill_id!r}"}
        if sid is None:
            return {"ok": False, "error": "no stored results in this conversation"}
        path = self._dir(sid) / f"{spill_id}.txt"
        try:
            text = path.read_bytes().decode("utf-8", "replace")
        except OSError:
            return {
                "ok": False,
                "error": (
                    f"no stored result with id {spill_id!r} (it may have been "
                    "removed to free disk space); run the tool again if you need it"
                ),
            }
        try:
            offset = max(0, int(offset))
        except (TypeError, ValueError):
            offset = 0
        try:
            limit = int(limit)
        except (TypeError, ValueError):
            limit = READ_DEFAULT_LIMIT
        limit = max(1, min(limit, READ_MAX_LIMIT))
        total = len(text)
        chunk = text[offset : offset + limit]
        end = offset + len(chunk)
        return {
            "ok": True,
            "id": spill_id,
            "offset": offset,
            "returned": len(chunk),
            "total_chars": total,
            "next_offset": end if end < total else None,
            "content": chunk,
        }

    def purge(self, session_id: int) -> int:
        return _remove_dir(self._dir(session_id))


READ_TOOL_SCHEMA = {
    "type": "object",
    "description": (
        "Read part of a long tool result that was cut in the conversation. "
        "A cut result ends with '[full result: N chars, id=...]'. Pass that id "
        "with an offset (in characters, from 0) and a limit (at most "
        f"{READ_MAX_LIMIT}). The answer has next_offset for the next part."
    ),
    "properties": {
        "id": {"type": "string", "description": "The id from the notice."},
        "offset": {
            "type": "integer",
            "description": "First character to return (0 = start).",
            "default": 0,
        },
        "limit": {
            "type": "integer",
            "description": f"How many characters to return (default {READ_DEFAULT_LIMIT}).",
            "default": READ_DEFAULT_LIMIT,
        },
    },
    "required": ["id"],
}


def register_read_tool_result(registry: Any, spill: ToolSpill) -> None:
    """Register ``read_tool_result`` (read-only, concurrency-safe)."""
    if registry.has(READ_TOOL):
        return

    def read_tool_result(id: str, offset: int = 0, limit: int = READ_DEFAULT_LIMIT) -> dict:  # noqa: A002
        return spill.read(id, offset, limit)

    # Deferrable: behind ``search_tools`` until needed, so the schema is not
    # paid on every round. A call by name still runs: the loop runs an
    # unsearched deferred call that needs no approval.
    registry.register(
        READ_TOOL, READ_TOOL_SCHEMA, read_tool_result, deferrable=True, concurrency_safe=True
    )


__all__ = [
    "DEFAULT_SESSION_CAP_BYTES",
    "READ_TOOL",
    "SPILL_HEAD",
    "SPILL_NOTICE",
    "SPILL_TAIL",
    "ToolSpill",
    "default_spill_root",
    "head_tail",
    "purge_session",
    "register_read_tool_result",
    "result_text",
]
