"""Who typed what: the user's own words in a conversation.

CHAT-179 kept a USER.md with three sections, a ledger of quoted notes about
the user (``user_notes.json``) and pending candidates. CHAT-279 replaced all
of that with the Hermes model: ``MEMORY.md`` and ``USER.md`` as ``§``
entries (:mod:`.memory_files`), written by the agent's ``memory`` tool and by
the background review. An old folder is moved by :mod:`.memory_migrate`.

What stays here is the proof of who said something. The ``memory`` tool uses
it for one rule of CHAT-180: a USER.md entry may only name an address, a link
or a long number that the user typed. ``texts`` are the ``user`` rows without
``source`` (a schedule, a mail, a goal round or a skill is not the user).
"""

from __future__ import annotations

from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field
from typing import Any

#: A quote shorter than this proves nothing ("ok", "ja").
QUOTE_MIN_CHARS = 3


def _flat(text: str) -> str:
    return " ".join(str(text or "").split())


def _norm(text: str) -> str:
    """Whitespace-collapsed, case-folded, typographic quotes made plain."""
    table = str.maketrans({"‘": "'", "’": "'", "“": '"', "”": '"'})
    return _flat(text).translate(table).casefold()


def quote_in(quote: str, texts: Iterable[str]) -> bool:
    """True when ``quote`` is a verbatim part of one of ``texts`` (whitespace
    and case do not count)."""
    needle = _norm(quote)
    if len(needle) < QUOTE_MIN_CHARS:
        return False
    return any(needle in _norm(t) for t in texts if t)


@dataclass
class OwnerWords:
    """What the user typed in the current session.

    ``current_is_owner`` is True when the prompt of the running turn is one
    of ``texts``."""

    texts: list[str] = field(default_factory=list)
    current_is_owner: bool = False


def owner_words_from_rows(rows: Sequence[Any]) -> OwnerWords:
    """:class:`OwnerWords` from stored rows (``Message`` objects or
    ``{"role_tag", "content"}`` dicts)."""
    texts: list[str] = []
    last_user_is_owner = False
    for row in rows:
        if isinstance(row, dict):
            role = row.get("role_tag") or row.get("role")
            content = row.get("content")
        else:
            role = getattr(row, "role", None)
            content = getattr(row, "content", None)
        if role != "user" or not isinstance(content, dict):
            continue
        if content.get("role") not in (None, "user") or content.get("role_tag"):
            continue
        owner = not content.get("source")
        last_user_is_owner = owner
        text = content.get("content")
        if owner and isinstance(text, str) and text.strip():
            texts.append(text)
    return OwnerWords(texts=texts, current_is_owner=last_user_is_owner)


def owner_words_from_loop(loop: Any) -> OwnerWords:
    """:class:`OwnerWords` of the session ``loop`` runs now. Reads the loop's
    active run from outside, like ``subagents.loop_history``."""
    active = getattr(loop, "_active", None)
    store = getattr(loop, "store", None)
    if active is None or store is None:
        return OwnerWords()
    try:
        return owner_words_from_rows(store.get_conversation(active.session_id))
    except Exception:  # noqa: BLE001 — no rows means no proof, not a crash
        return OwnerWords()


__all__ = [
    "OwnerWords",
    "owner_words_from_loop",
    "owner_words_from_rows",
    "quote_in",
]
