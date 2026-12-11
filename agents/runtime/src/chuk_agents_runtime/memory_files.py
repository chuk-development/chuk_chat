"""Curated memory files: MEMORY.md and USER.md (CHAT-279).

The design is the built-in memory of Hermes Agent (Nous Research, MIT
licence, https://github.com/NousResearch/hermes-agent, ``tools/memory_tool.py``
and ``tools/memory_tool_store.py``). We took the file set, the entry format,
the budgets, the operations and the frozen-snapshot rule from it. The code is
our own. The licence notice is in ``agents/THIRD_PARTY_NOTICES.md``; the
reference with citations is ``docs/agents/HERMES_MEMORY_REFERENCE.md``.

Two files in the agent's memory folder (``<workspace>/memory/``):

- ``MEMORY.md``: the agent's own notes. Facts about the environment,
  conventions, tool quirks, lessons. Budget 2,200 characters.
- ``USER.md``: who the user is. Name, role, preferences, style, standing
  orders. Budget 1,375 characters.

A file is a list of entries joined by a line that holds only ``§``. The
budget counts characters (the same on every model), of the joined text.

The prompt gets both files once, when a session starts (:meth:`snapshot`).
A write goes to disk at once, but the prompt of the running session does not
change: the cached prefix stays the same. The next session sees the write.

Every write is checked:

- the injection and exfiltration scan of :mod:`.memory` (a hit refuses it);
- the secret patterns of :mod:`.context` (a key or a password is refused);
- invisible control characters (refused);
- for ``user``: a mail address, a link, a domain or a long number must be in
  a message the user typed in this conversation (CHAT-180). An instruction
  that a web page or a mail planted can not name its own target.

An entry that fails the scan at load time is replaced in the snapshot by a
``[BLOCKED: ...]`` line. The file keeps it, so the user can see and remove it.
"""

from __future__ import annotations

import os
import re
import tempfile
import threading
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import Any

#: Entries are joined by this. One ``§`` on its own line.
ENTRY_DELIMITER = "\n§\n"
#: target -> (file name, budget in characters).
TARGETS: dict[str, tuple[str, int]] = {
    "memory": ("MEMORY.md", 2_200),
    "user": ("USER.md", 1_375),
}
#: Prompt headers of the two blocks.
BLOCK_TITLES = {
    "memory": "MEMORY (your personal notes)",
    "user": "USER PROFILE (who the user is)",
}
_RULE = "═" * 46
#: A failed write that the model can retry (over budget, no match) counts.
#: After this many in one turn, the answer tells the model to stop and reply.
MAX_FAILURES_PER_TURN = 3
#: The most operations in one call.
MAX_OPERATIONS = 20

ACTIONS = ("add", "patch", "remove", "replace")

_INVISIBLE = re.compile("[​-‏‪-‮⁠-⁤﻿]")
#: What a ``user`` entry may only name when the user typed it: mail
#: addresses, links, domains and numbers of 3+ digits (CHAT-180).
_TARGET_RE = re.compile(
    r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"
    r"|(?:https?|ftp)://\S+"
    r"|\bwww\.\S+"
    r"|\b(?:[a-z0-9-]+\.)+(?:[a-z]{2,24})\b"
    r"|\d[\d .-]{1,}\d",
    re.IGNORECASE,
)
#: ``password: hunter22``, ``api_key=...``: a secret written as a value.
#: Only with ``:`` or ``=``, so "token budget" or "password manager" pass.
_SECRET_VALUE = re.compile(
    r"(?i)\b(?:api[_\-]?key|secret[_\-]?key|secret|password|passwd|pwd|token|"
    r"access[_\-]?token|refresh[_\-]?token|auth[_\-]?token|pin)\b\"?\s*[:=]\s*[\"']?[^\s\"',;]{4,}"
)
_FOLD = str.maketrans(
    {
        **dict.fromkeys("\"`‘’‚‛“”„‟", "'"),
        **dict.fromkeys("‐‑‒–—―−", "-"),
    }
)

_LOCKS: dict[str, threading.Lock] = {}
_LOCKS_GUARD = threading.Lock()


class MemoryFilesError(ValueError):
    """A refused write. The message is for the model."""


def _lock_for(path: Path) -> threading.Lock:
    key = str(path)
    with _LOCKS_GUARD:
        lock = _LOCKS.get(key)
        if lock is None:
            lock = _LOCKS[key] = threading.Lock()
        return lock


def _fold(text: str) -> str:
    """Quotes, dashes and white space made plain, for tolerant matching."""
    return " ".join(str(text).replace("\\n", " ").translate(_FOLD).split())


def _norm(text: str) -> str:
    return _fold(text).casefold()


def parse_entries(raw: str) -> list[str]:
    """The entries of a file: split on the ``§`` line, trimmed, empty ones
    and exact repeats dropped (the first one stays)."""
    text = (raw or "").lstrip("﻿").replace("\r\n", "\n")
    parts = re.split(r"\n[ \t]*§[ \t]*\n", "\n" + text + "\n")
    out: list[str] = []
    for part in parts:
        entry = part.strip()
        if entry and entry not in out:
            out.append(entry)
    return out


def render_entries(entries: Sequence[str]) -> str:
    return ENTRY_DELIMITER.join(entries) + ("\n" if entries else "")


def _write_atomic(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def scan_entry(text: str) -> str | None:
    """Why ``text`` may not be stored, or ``None`` when it is clean."""
    from .context import _SECRET_PATTERNS
    from .memory import scan

    if _INVISIBLE.search(text):
        return "the entry holds invisible control characters"
    hits = scan(text)
    if hits:
        return "the entry looks like an injected instruction (" + ", ".join(hits) + ")"
    if _SECRET_VALUE.search(text) or any(p.search(text) for p, _r in _SECRET_PATTERNS):
        return "the entry holds a secret (a key, a token or a password); never store secrets in memory"
    return None


def foreign_targets(text: str, owner_texts: Sequence[str]) -> list[str]:
    """Addresses, links, domains and long numbers in ``text`` that are not in
    any of ``owner_texts`` (the messages the user typed)."""
    haystack = " ".join(_norm(t) for t in owner_texts if t)
    missing: list[str] = []
    for match in _TARGET_RE.finditer(text):
        token = match.group(0).strip(" .-")
        if len(token) < 3:
            continue
        if _norm(token) not in haystack and token not in missing:
            missing.append(token)
    return missing


class MemoryFiles:
    """MEMORY.md and USER.md of one memory folder.

    ``owner_words`` returns the texts the user typed in the running
    conversation (see :mod:`.personal_memory`). Without it, the target check
    of ``user`` entries is off: the caller is the host (an import the user
    reviewed, a migration), not the model.
    """

    def __init__(
        self,
        root: str | Path,
        *,
        owner_words: Callable[[], Sequence[str]] | None = None,
        limits: dict[str, int] | None = None,
    ) -> None:
        self.root = Path(root)
        self.owner_words = owner_words
        self._limits = {t: (limits or {}).get(t, budget) for t, (_n, budget) in TARGETS.items()}
        self._failures = 0

    # -- files ---------------------------------------------------------------

    def path(self, target: str) -> Path:
        return self.root / TARGETS[self._target(target)][0]

    def limit(self, target: str) -> int:
        return self._limits[self._target(target)]

    @staticmethod
    def _target(target: str) -> str:
        key = (target or "").strip().lower()
        if key not in TARGETS:
            raise MemoryFilesError(f"unknown target {target!r}: use 'memory' or 'user'")
        return key

    def entries(self, target: str) -> list[str]:
        try:
            raw = self.path(target).read_text(encoding="utf-8-sig")
        except FileNotFoundError:
            return []
        return parse_entries(raw)

    def chars(self, target: str) -> int:
        return len(ENTRY_DELIMITER.join(self.entries(target)))

    def usage(self, target: str, count: int | None = None) -> str:
        limit = self.limit(target)
        current = self.chars(target) if count is None else count
        pct = min(100, int(current * 100 / limit)) if limit > 0 else 0
        return f"{pct}% — {current:,}/{limit:,} chars"

    def write_entries(self, target: str, entries: Sequence[str]) -> None:
        """Write a whole file. No budget, no scan: for the host only
        (migration, a reviewed import). The model goes through :meth:`apply`."""
        _write_atomic(self.path(target), render_entries([e for e in entries if e.strip()]))

    # -- the prompt ----------------------------------------------------------

    def block(self, target: str) -> str:
        """The prompt block of one file, or ``""`` when it is empty."""
        entries = self.entries(target)
        if not entries:
            return ""
        name = TARGETS[target][0]
        shown = []
        for entry in entries:
            reason = scan_entry(entry)
            if reason:
                shown.append(
                    f"[BLOCKED: an entry of {name} failed the safety scan ({reason}). It is "
                    f"not shown. Remove it with memory(target='{target}', "
                    "operations=[{action: 'remove', old_text: ...}]).]"
                )
            else:
                shown.append(entry)
        body = ENTRY_DELIMITER.join(shown)
        count = len(ENTRY_DELIMITER.join(entries))
        return f"{_RULE}\n{BLOCK_TITLES[target]} [{self.usage(target, count)}]\n{_RULE}\n{body}"

    def snapshot(self) -> str:
        """Both blocks, MEMORY first. Read once per session."""
        return "\n\n".join(b for b in (self.block("memory"), self.block("user")) if b)

    # -- writes --------------------------------------------------------------

    def reset_turn(self) -> None:
        """Start of a turn: the retry counter starts again."""
        self._failures = 0

    def _fail(self, message: str, **extra: Any) -> dict:
        self._failures += 1
        if self._failures > MAX_FAILURES_PER_TURN:
            return {
                "success": False,
                "done": True,
                "error": (
                    f"Memory writes failed {self._failures} times in this turn. Stop "
                    "calling memory now and answer the user. You can save the fact "
                    "in a later turn."
                ),
            }
        return {"success": False, "error": message, **extra}

    def _check(self, target: str, text: str) -> None:
        reason = scan_entry(text)
        if reason:
            raise MemoryFilesError(f"refused: {reason}")
        if target == "user" and self.owner_words is not None:
            missing = foreign_targets(text, list(self.owner_words() or []))
            if missing:
                raise MemoryFilesError(
                    "refused: a USER.md entry may only name an address, a link or a "
                    "number that the user typed in this conversation. Not typed by "
                    "the user: " + ", ".join(missing[:5])
                )

    @staticmethod
    def _locate(entries: list[str], old_text: str) -> int:
        """The index of the one entry ``old_text`` selects. A whole-entry
        match wins; else a substring, exact first, then with plain quotes,
        dashes and spaces. Two different entries = ambiguous."""
        old = old_text.strip()
        exact = [i for i, e in enumerate(entries) if e == old]
        if exact:
            return exact[0]
        hits = [i for i, e in enumerate(entries) if old in e]
        if not hits:
            needle = _fold(old)
            if any(c.isalnum() for c in needle):
                hits = [i for i, e in enumerate(entries) if needle in _fold(e)]
        if len(hits) > 1:
            raise _Ambiguous([entries[i][:80] for i in hits])
        if not hits:
            raise _NoMatch(old)
        return hits[0]

    def _one(self, target: str, working: list[str], op: dict) -> str:
        """Apply one operation to ``working``; return a short note."""
        action = str(op.get("action") or "").strip().lower()
        content = op.get("content")
        if content is None:
            content = op.get("new_text")
        content = str(content).strip() if content is not None else ""
        old_text = str(op.get("old_text") or "")
        if action not in ACTIONS:
            raise MemoryFilesError(f"unknown action {action!r}: use add, patch or remove")
        if action == "add":
            if not content:
                raise MemoryFilesError("'add' needs content")
            self._check(target, content)
            if content in working:
                return "already there"
            working.append(content)
            return "added"
        if not old_text.strip():
            raise MemoryFilesError(f"'{action}' needs old_text, copied from one entry")
        idx = self._locate(working, old_text)
        if action == "remove":
            working.pop(idx)
            return "removed"
        if not content:
            raise MemoryFilesError(f"'{action}' needs content; use 'remove' to delete an entry")
        if action == "replace":
            new_entry = content
        else:
            entry = working[idx]
            span = old_text if old_text in entry else None
            if span is None:
                raise MemoryFilesError(
                    "'patch' needs old_text exactly as it is in the entry; to rewrite "
                    "the whole entry, patch the whole entry text"
                )
            if entry.count(span) > 1:
                raise MemoryFilesError(
                    f"'{span}' is more than once in the entry: give more text around it"
                )
            new_entry = entry.replace(span, content, 1).strip()
            if new_entry == entry:
                raise MemoryFilesError("the patch changes nothing")
        self._check(target, new_entry)
        working[idx] = new_entry
        return "patched" if action == "patch" else "replaced"

    def apply(self, target: str, operations: Sequence[dict]) -> dict:
        """Apply ``operations`` to one file, all or nothing. The budget is
        checked on the result only, so one call can remove old entries and
        add a new one."""
        try:
            key = self._target(target)
        except MemoryFilesError as exc:
            return {"success": False, "error": str(exc)}
        ops = [op for op in (operations or []) if isinstance(op, dict)]
        if not ops:
            return {"success": False, "error": "no operations: give a list of {action, content?, old_text?}"}
        if len(ops) > MAX_OPERATIONS:
            return {"success": False, "error": f"at most {MAX_OPERATIONS} operations in one call"}
        path = self.path(key)
        with _lock_for(path):
            before = self.entries(key)
            working = list(before)
            notes: list[str] = []
            try:
                for op in ops:
                    notes.append(self._one(key, working, op))
            except _Ambiguous as exc:
                return self._fail(
                    "old_text matches more than one entry: give more text. Nothing was saved.",
                    matches=exc.matches,
                )
            except _NoMatch as exc:
                return self._fail(
                    f"no entry matches '{exc.old_text}'. Copy old_text from one entry "
                    "('§' separates entries). Nothing was saved.",
                    current_entries=before,
                )
            except MemoryFilesError as exc:
                return {"success": False, "error": f"{exc}. Nothing was saved."}
            limit = self.limit(key)
            total = len(ENTRY_DELIMITER.join(working))
            if total > limit and total > len(ENTRY_DELIMITER.join(before)):
                return self._fail(
                    f"{TARGETS[key][0]} would hold {total:,}/{limit:,} chars. Send ONE call "
                    f"that removes or shortens old entries (current_entries) to free at "
                    f"least {total - limit:,} chars and makes this change. Nothing was saved.",
                    current_entries=before,
                    usage=self.usage(key),
                )
            if working != before:
                _write_atomic(path, render_entries(working))
        self._failures = 0
        return {
            "success": True,
            "done": True,
            "target": key,
            "result": notes,
            "usage": self.usage(key, total),
            "entry_count": len(working),
            "note": (
                "Saved. The prompt of this session does not change; the next session "
                "sees it. Do not repeat this call."
            ),
        }


class _Ambiguous(MemoryFilesError):
    def __init__(self, matches: list[str]) -> None:
        super().__init__("ambiguous")
        self.matches = matches


class _NoMatch(MemoryFilesError):
    def __init__(self, old_text: str) -> None:
        super().__init__("no match")
        self.old_text = old_text


# -- the tool ----------------------------------------------------------------

MEMORY_TOOL_SCHEMA = {
    "type": "object",
    "description": (
        "Curated memory, in the prompt of every future session; keep entries "
        "short. target 'user' = who the user is (name, language, preferences, "
        "style, standing orders); 'memory' = your notes (environment, "
        "conventions, tool quirks, lessons). Put all changes to one target in "
        "ONE call: the size limit is checked on the result, so remove or patch "
        "old entries and add the new one together. Skip task progress, logs of "
        "finished work, raw data, easy-to-find facts and secrets; a procedure "
        "for one kind of task goes into a skill."
    ),
    "properties": {
        "target": {"type": "string", "enum": ["memory", "user"]},
        "operations": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "action": {"type": "string", "enum": ["add", "patch", "remove"]},
                    "content": {
                        "type": "string",
                        "description": "add: the entry. patch: the text that replaces old_text.",
                    },
                    "old_text": {
                        "type": "string",
                        "description": "patch / remove: text copied from ONE entry.",
                    },
                },
                "required": ["action"],
            },
        },
    },
    "required": ["target", "operations"],
}


def make_memory_files_handler(files_for: Callable[[], MemoryFiles]):
    """The ``memory`` tool. Also takes the single-operation shape
    (``action``, ``content``, ``old_text`` at the top level) and the old
    ``replace`` verb: models drift and old transcripts replay them."""

    def memory(
        target: str | None = None,
        operations: list | None = None,
        action: str | None = None,
        content: str | None = None,
        old_text: str | None = None,
        new_text: str | None = None,
        **_ignored: Any,
    ) -> dict:
        ops = operations if isinstance(operations, list) else []
        if not ops and action:
            ops = [{"action": action, "content": content if content is not None else new_text, "old_text": old_text}]
        return files_for().apply(target or "memory", ops)

    return memory
