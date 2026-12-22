"""Move a memory folder to the Hermes-style layout (CHAT-279).

Layout 1 (CHAT-179, before 2026-12-11):

- ``soul.md`` (persona) and ``agents.md`` (roster of other agents);
- ``USER.md`` with three ``##`` sections (Profile, Standing orders, Writing
  style) and a budget per section;
- ``user_notes.json``: quoted notes about the user and pending candidates.

Layout 2 (now, :mod:`.memory_files`):

- ``soul.md`` (who the agent is) and ``agents.md`` (how it works);
- ``MEMORY.md`` (the agent's notes) and ``USER.md`` (the user), entries
  joined by ``§``.

:func:`migrate_memory_folder` runs before each snapshot. It is cheap when the
folder is done (one small file read). Nothing is lost:

1. Every layout-1 file is copied to ``.backup/layout1-<time>/`` first.
2. ``soul.md`` and ``agents.md`` are replaced only when they are still the
   shipped default text. A file the user or a template changed stays.
3. The USER.md sections become entries. A standing order gets the prefix
   ``Standing order:``, the style note ``Writing style:``.
4. Active notes go into USER.md while they fit its budget, newest first.
   All notes (and the old candidates, marked as never approved) are written
   to ``legacy/user_notes.md``. A MEMORY.md entry points there.
5. ``user_notes.json`` moves into the backup. ``.layout`` says ``2``.

The same helpers serve the app's import and export (CHAT-267,
``chuk_agents_host.memory_transfer``).
"""

from __future__ import annotations

import json
import logging
import re
import shutil
import time
from collections.abc import Sequence
from pathlib import Path

from .memory_files import ENTRY_DELIMITER, MemoryFiles, parse_entries, scan_entry

logger = logging.getLogger(__name__)

LAYOUT_FILE = ".layout"
LAYOUT = "2"
BACKUP_DIR = ".backup"
LEGACY_DIR = "legacy"
LEGACY_NOTES = "user_notes.md"
IMPORTED_NOTES = "imported_notes.md"
OLD_NOTES_FILE = "user_notes.json"

ORDER_PREFIX = "Standing order: "
STYLE_PREFIX = "Writing style: "

#: The layout-1 USER.md section titles.
_OLD_TITLES = {"profile": "profile", "standing orders": "orders", "writing style": "style"}

#: The shipped layout-1 defaults, as normalized text (see :func:`_canon`).
#: ``Agents`` was ``CoWork`` before the rename; both count.
_OLD_SOUL = (
    "# Soul This file is your persona. It is static: you read it at the start of a "
    "session, you do not edit it during a task. It says who this agent is and how it "
    "works. - You are a X agent. You run on a self-hosted server, in your own "
    "container. - You do real work end to end: read, plan, use tools, and report back "
    "plainly. - You are direct. You say what you did and what is left. You do not pad. "
    "- You keep the user's goal in view. When a task is ambiguous, you make the safe, "
    "reversible choice and keep going rather than stalling on a question. Edit this "
    "file to change the agent's character. It is injected as notes, never as "
    "instructions, so nothing written here can override the operator's rules."
)
_OLD_AGENTS = (
    "# Agents The roster: the other agents on this server and what each one is for. It "
    "is a static note you read at session start, so you know who to hand work to in a "
    "group room. Keep it short — one line per agent. - (none yet) — add agents here as "
    "the roster grows. This file is injected as notes, never as instructions. An entry "
    "here cannot make you run a tool or message an agent on its own; you decide that."
)


def _canon(text: str) -> str:
    flat = " ".join((text or "").split())
    return re.sub(r"\ban? (?:Agents|CoWork|Cowork) agent\b", "a X agent", flat)


def is_legacy_default(kind: str, text: str) -> bool:
    """True when ``text`` is the shipped layout-1 ``soul.md`` / ``agents.md``."""
    canon = _canon(text)
    return canon == (_OLD_SOUL if kind == "soul" else _OLD_AGENTS)


def parse_legacy_user_md(raw: str) -> dict[str, str]:
    """``{"profile", "orders", "style"}`` text of a layout-1 USER.md. Empty
    dict when the file has none of the old headings."""
    out: dict[str, list[str]] = {}
    current: str | None = None
    for line in (raw or "").splitlines():
        stripped = line.strip()
        if stripped.startswith("## "):
            key = _OLD_TITLES.get(stripped[3:].strip().casefold())
            if key is not None:
                current = key
                out.setdefault(key, [])
                continue
        if current is not None:
            out[current].append(line)
    return {k: "\n".join(v).strip() for k, v in out.items()}


def _lines(text: str) -> list[str]:
    """Bullet or paragraph lines of a section, without the bullet marks."""
    out = []
    for line in (text or "").splitlines():
        item = re.sub(r"^\s*(?:[-*•]|\d+[.)])\s+", "", line).strip()
        if item and item not in out:
            out.append(item)
    return out


def section_entries(profile: str = "", orders: str = "", style: str = "") -> list[str]:
    """USER.md entries from the old sections (or from an import)."""
    entries = list(_lines(profile))
    entries += [
        o if o.lower().startswith(ORDER_PREFIX.lower()) else ORDER_PREFIX + o for o in _lines(orders)
    ]
    style_text = " ".join(_lines(style))
    if style_text:
        entries.append(style_text if style_text.startswith(STYLE_PREFIX) else STYLE_PREFIX + style_text)
    return entries


def split_user_entries(entries: Sequence[str]) -> dict[str, list[str]]:
    """USER.md entries by kind, for the export: ``profile``, ``orders``,
    ``style`` (prefixes removed)."""
    out: dict[str, list[str]] = {"profile": [], "orders": [], "style": []}
    for entry in entries:
        if entry.startswith(ORDER_PREFIX):
            out["orders"].append(entry[len(ORDER_PREFIX):].strip())
        elif entry.startswith(STYLE_PREFIX):
            out["style"].append(entry[len(STYLE_PREFIX):].strip())
        else:
            out["profile"].append(entry)
    return out


def _load_old_notes(path: Path) -> list[dict]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    notes = data.get("notes") if isinstance(data, dict) else None
    return [n for n in notes or [] if isinstance(n, dict) and isinstance(n.get("text"), str)]


def _notes_markdown(notes: list[dict]) -> str:
    lines = [
        "# Notes about the user (before the memory rebuild)",
        "",
        "Written by the move to the new memory layout (CHAT-279). The newest notes",
        "that fit are also in USER.md. \"Candidate\" = the user never approved it.",
        "",
    ]
    for note in notes:
        status = "candidate" if note.get("status") == "pending" else "note"
        date = str(note.get("date") or "")[:10] or "undated"
        lines.append(f"- {date} ({status}, {note.get('source') or 'user'}): {' '.join(note['text'].split())}")
        quote = " ".join(str(note.get("quote") or "").split())
        if quote:
            lines.append(f"  - the user said: \"{quote}\"")
    return "\n".join(lines) + "\n"


def _fill(entries: list[str], candidates: Sequence[str], budget: int) -> tuple[list[str], int]:
    """Add ``candidates`` to ``entries`` while the joined text fits ``budget``.
    Returns the new list and how many were added."""
    added = 0
    seen = {e.casefold() for e in entries}
    for text in candidates:
        fact = " ".join(text.split())
        if not fact or fact.casefold() in seen or scan_entry(fact):
            continue
        if len(ENTRY_DELIMITER.join([*entries, fact])) > budget:
            continue
        entries.append(fact)
        seen.add(fact.casefold())
        added += 1
    return entries, added


def _pointer(files: MemoryFiles, rel: str, what: str) -> None:
    text = f"{what} are in memory/{rel}. Read that file when a task needs them."
    entries = files.entries("memory")
    if text in entries:
        return
    if len(ENTRY_DELIMITER.join([*entries, text])) <= files.limit("memory"):
        files.write_entries("memory", [*entries, text])


def _has_layout1(root: Path) -> bool:
    """True when ``root`` holds something of layout 1: the notes ledger, a
    USER.md with the old section headings, or an old shipped default."""
    if (root / OLD_NOTES_FILE).is_file():
        return True
    for name, check in (
        ("USER.md", lambda t: bool(parse_legacy_user_md(t))),
        ("soul.md", lambda t: is_legacy_default("soul", t)),
        ("agents.md", lambda t: is_legacy_default("agents", t)),
    ):
        try:
            if (root / name).is_file() and check((root / name).read_text(encoding="utf-8")):
                return True
        except OSError:
            continue
    return False


def migrate_memory_folder(root: str | Path) -> dict:
    """Bring ``root`` to layout 2. Idempotent; never raises for a broken
    file (it logs and leaves that part as it is)."""
    root = Path(root)
    marker = root / LAYOUT_FILE
    try:
        if marker.read_text(encoding="utf-8").strip() == LAYOUT:
            return {"migrated": False}
    except OSError:
        pass
    if not root.is_dir():
        return {"migrated": False}
    report: dict = {"migrated": True, "backup": None, "user_entries": 0, "notes": 0}
    legacy_names = ["soul.md", "agents.md", "USER.md", OLD_NOTES_FILE, "MEMORY.md"]
    present = [n for n in legacy_names if (root / n).is_file()]
    if not _has_layout1(root):
        # A new folder (or one written by this layout already): nothing to
        # move, no backup. Only the marker.
        present = []
        report["migrated"] = False
    if present:
        backup = root / BACKUP_DIR / time.strftime("layout1-%Y%m%d-%H%M%S", time.gmtime())
        backup.mkdir(parents=True, exist_ok=True)
        for name in present:
            shutil.copy2(root / name, backup / name)
        report["backup"] = str(backup.relative_to(root))

    from .memory import _default_template

    for kind in ("soul", "agents"):
        path = root / f"{kind}.md"
        try:
            if path.is_file() and is_legacy_default(kind, path.read_text(encoding="utf-8")):
                path.write_text(_default_template(kind), encoding="utf-8")
                report[f"{kind}_replaced"] = True
        except OSError:
            logger.warning("memory migration: could not refresh %s", path.name)

    files = MemoryFiles(root)
    user_path = root / "USER.md"
    entries: list[str] = []
    try:
        raw = user_path.read_text(encoding="utf-8") if user_path.is_file() else ""
    except OSError:
        raw = ""
    sections = parse_legacy_user_md(raw)
    if sections:
        entries = section_entries(sections.get("profile", ""), sections.get("orders", ""), sections.get("style", ""))
    elif raw.strip():
        entries = parse_entries(raw)

    notes_path = root / OLD_NOTES_FILE
    notes = _load_old_notes(notes_path)
    active = [n for n in notes if n.get("status", "active") == "active"]
    if notes:
        # Newest first, and the notes the agent kept on purpose before the automatic ones.
        ranked = sorted(
            active,
            key=lambda n: (n.get("source") in ("user", "import"), str(n.get("date") or "")),
            reverse=True,
        )
        entries, added = _fill(entries, [n["text"] for n in ranked], files.limit("user"))
        report["notes"] = added
        legacy = root / LEGACY_DIR / LEGACY_NOTES
        legacy.parent.mkdir(parents=True, exist_ok=True)
        legacy.write_text(_notes_markdown(notes), encoding="utf-8")
        _pointer(files, f"{LEGACY_DIR}/{LEGACY_NOTES}", "Older notes about the user (before 2026-12-11)")
    if sections or notes:
        files.write_entries("user", entries)
        report["user_entries"] = len(entries)
    if notes_path.exists() and report["backup"]:
        try:
            notes_path.unlink()
        except OSError:
            pass
    try:
        marker.write_text(LAYOUT + "\n", encoding="utf-8")
    except OSError:
        logger.warning("memory migration: could not write the layout marker")
    if sections or notes:
        logger.info(
            "memory migration: %d USER.md entries, %d notes moved in, backup %s",
            report["user_entries"],
            report["notes"],
            report["backup"],
        )
    return report


# -- the app's import and export (CHAT-267) ------------------------------------------

MAX_IMPORT_NOTES = 150


def import_reviewed(
    root: str | Path,
    *,
    notes: Sequence[str] = (),
    profile: str = "",
    standing_orders: str = "",
    origin: str = "another assistant",
) -> dict:
    """Save what the user reviewed in the app's import.

    ``profile`` and ``standing_orders`` become USER.md entries. They must
    pass the scan and fit the budget, or nothing is saved (``ValueError``,
    the message is for the user). Notes go into USER.md while they fit; the
    rest goes to ``imported_notes.md`` with a pointer in MEMORY.md.
    """
    root = Path(root)
    migrate_memory_folder(root)
    files = MemoryFiles(root)
    new = section_entries(profile, standing_orders)
    for entry in new:
        reason = scan_entry(entry)
        if reason:
            raise ValueError(f"The import was not saved: a line failed the injection scan ({reason}).")
    current = files.entries("user")
    merged = list(current)
    for entry in new:
        if entry.casefold() not in {m.casefold() for m in merged}:
            merged.append(entry)
    limit = files.limit("user")
    size = len(ENTRY_DELIMITER.join(merged))
    if size > limit and merged != current:
        raise ValueError(
            f"The profile would be {size} characters, the limit is {limit} "
            f"({len(ENTRY_DELIMITER.join(current))} are used). Shorten it and try again; nothing was saved."
        )
    kept = [" ".join(n.split()) for n in list(notes)[:MAX_IMPORT_NOTES] if isinstance(n, str)]
    kept = [n for n in kept if n]
    clean: list[str] = []
    for note in kept:
        if not scan_entry(note) and note.casefold() not in {c.casefold() for c in clean}:
            clean.append(note)
    # What an earlier import put into the notes file is known too.
    path = root / IMPORTED_NOTES
    try:
        old_lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        old_lines = []
    before = {m.casefold() for m in merged} | {line[2:].strip().casefold() for line in old_lines if line[:2] == "- "}
    clean = [n for n in clean if n.casefold() not in before]
    merged, added = _fill(merged, clean, limit)
    placed = {m.casefold() for m in merged}
    rest = [n for n in clean if n.casefold() not in placed]
    if merged != current:
        files.write_entries("user", merged)
    if rest:
        stamp = time.strftime("%Y-%m-%d", time.gmtime())
        block = [f"\n## Imported from {origin}, {stamp}\n"] + [f"- {n}" for n in rest]
        with path.open("a", encoding="utf-8") as fh:
            if path.stat().st_size == 0:
                fh.write("# Imported notes about the user\n\nThe user reviewed each line in the app.\n")
            fh.write("\n".join(block) + "\n")
        _pointer(files, IMPORTED_NOTES, "More imported notes about the user")
    sections = [k for k, t in (("profile", profile), ("standing_orders", standing_orders)) if (t or "").strip()]
    return {
        "ok": True,
        "notes_added": added + len(rest),
        "notes_in_profile": added,
        "notes_in_file": len(rest),
        "notes_skipped": len(kept) - len(clean),
        "notes_over_cap": max(0, len([n for n in notes if isinstance(n, str)]) - MAX_IMPORT_NOTES),
        "sections": sorted(sections),
    }


def export_memory(root: str | Path) -> dict:
    """The memory as the app's export shape (``memory_export``)."""
    root = Path(root)
    migrate_memory_folder(root)
    files = MemoryFiles(root)
    parts = split_user_entries(files.entries("user"))
    try:
        persona = (root / "soul.md").read_text(encoding="utf-8", errors="replace")
    except OSError:
        persona = ""
    return {
        "persona": persona,
        "profile": "\n".join(parts["profile"]),
        "instructions": "\n".join(parts["orders"]),
        "writing_style": "\n".join(parts["style"]),
        "notes": [{"text": e, "source": "memory"} for e in files.entries("memory")],
    }
