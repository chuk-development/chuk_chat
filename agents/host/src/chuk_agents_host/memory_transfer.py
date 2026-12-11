"""Import and export of a Sidekick's memory (CHAT-267).

The app reads the official export of another assistant (ChatGPT, Claude,
Grok, Gemini, DeepSeek) or the answer to a copy-paste prompt, shows every
line to the user for review, and sends only what the user kept. The host
owns memory (docs/agents/PERSONAL_MEMORY.md), so the write happens here.

Two frames, both only from the paired app (sealed), both answered with one
terminal ``memory_transfer``::

    {"type": "memory_import", "agent_id": "<id>", "transfer_id": "<hex>",
     "source": "chatgpt", "profile": "...", "instructions": "...",
     "notes": ["..."],
     "archive": [{"id": "...", "title": "...", "created": "<iso>",
                  "markdown": "..."}],
     "archive_part": 1, "archive_parts": 3}

    {"type": "memory_export", "agent_id": "<id>", "transfer_id": "<hex>"}

- ``profile`` and ``instructions`` are added to USER.md's profile and
  standing orders (``PersonalMemory.import_reviewed``). Over a budget or on
  an injection-scan hit nothing is saved and ``error`` says why.
- ``notes`` become notes with source ``import`` (at most 150 per frame).
- ``archive`` is the opt-in archive of the old chats: one Markdown file per
  chat under ``<workspace>/imported/<source>/``. The agent finds them with
  its file tools. A big archive comes in several frames (each under the
  relay's 1 MiB limit).
- ``memory_export`` answers with the persona (``soul.md``), the three USER.md
  sections and the active notes.

Nothing here logs content: only counts and error kinds.
"""

from __future__ import annotations

import re
from collections.abc import Callable
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

IMPORT_FRAME = "memory_import"
EXPORT_FRAME = "memory_export"
FRAMES = (IMPORT_FRAME, EXPORT_FRAME)
ANSWER = "memory_transfer"
#: Named in ``host_route.capabilities``; the app sends the frames only then.
CAPABILITY = "memory_transfer"

ARCHIVE_DIR = "imported"
MAX_ARCHIVE_FILE_CHARS = 1_100_000
MAX_ARCHIVE_PER_FRAME = 500
MAX_TEXT_CHARS = 4_000
_SOURCES = {"chatgpt", "claude", "grok", "gemini", "deepseek", "sidekick", "other"}
_SAFE_RE = re.compile(r"[^a-z0-9]+")


def _slug(text: str, limit: int = 48) -> str:
    slug = _SAFE_RE.sub("-", (text or "").lower()).strip("-")
    return slug[:limit].strip("-") or "chat"


def _source(payload: dict) -> str:
    raw = payload.get("source")
    return raw if isinstance(raw, str) and raw in _SOURCES else "other"


def _label(source: str) -> str:
    return {
        "chatgpt": "ChatGPT",
        "claude": "Claude",
        "grok": "Grok",
        "gemini": "Gemini",
        "deepseek": "DeepSeek",
        "sidekick": "a Sidekick export",
    }.get(source, "another assistant")


class MemoryTransfer:
    """Handles ``memory_import`` and ``memory_export`` for one host.

    ``workspace_for(agent_id)`` returns the agent's workspace directory, or
    ``None`` when this host does not keep that agent (then nothing is
    written anywhere).
    """

    def __init__(
        self,
        workspace_for: Callable[[str], str | None],
        *,
        log: Callable[[str], None] | None = None,
    ) -> None:
        self._workspace_for = workspace_for
        self._log = log or (lambda _line: None)

    def handle_frame(self, payload: Any) -> dict[str, Any]:
        """One answer frame. Never raises."""
        if not isinstance(payload, dict):
            return {"type": ANSWER, "ok": False, "error": "bad frame"}
        kind = payload.get("type")
        agent_id = payload.get("agent_id")
        transfer_id = payload.get("transfer_id")
        answer: dict[str, Any] = {
            "type": ANSWER,
            "action": "export" if kind == EXPORT_FRAME else "import",
            "agent_id": agent_id if isinstance(agent_id, str) else "",
            "transfer_id": transfer_id if isinstance(transfer_id, str) else "",
        }
        if not isinstance(agent_id, str) or not agent_id:
            return {**answer, "ok": False, "error": "agent_id is required"}
        try:
            workspace = self._workspace_for(agent_id)
        except Exception:  # noqa: BLE001 — an unknown agent, not a dead hook
            workspace = None
        if not workspace:
            return {**answer, "ok": False, "error": "this host does not keep that agent"}
        root = Path(workspace)
        try:
            if kind == EXPORT_FRAME:
                return {**answer, **self._export(root)}
            if kind == IMPORT_FRAME:
                return {**answer, **self._import(root, payload)}
        except ValueError as exc:  # PersonalMemoryError: the message is for the user
            self._log(f"[memory-transfer] {answer['action']} refused for {agent_id!r}")
            return {**answer, "ok": False, "error": str(exc)}
        except OSError as exc:
            self._log(f"[memory-transfer] {answer['action']} failed: {type(exc).__name__}")
            return {**answer, "ok": False, "error": f"could not write: {type(exc).__name__}"}
        return {**answer, "ok": False, "error": f"unknown frame {kind!r}"}

    # -- import --------------------------------------------------------------

    def _import(self, root: Path, payload: dict) -> dict[str, Any]:
        from chuk_agents_runtime.personal_memory import PersonalMemory
        from chuk_agents_runtime.runtime import MEMORY_DIRNAME

        source = _source(payload)
        profile = payload.get("profile")
        instructions = payload.get("instructions")
        raw_notes = payload.get("notes")
        notes = [n for n in raw_notes if isinstance(n, str)] if isinstance(raw_notes, list) else []
        result: dict[str, Any] = {"ok": True, "source": source}
        profile = profile[:MAX_TEXT_CHARS] if isinstance(profile, str) else ""
        instructions = instructions[:MAX_TEXT_CHARS] if isinstance(instructions, str) else ""
        if profile.strip() or instructions.strip() or notes:
            memory = PersonalMemory(root / MEMORY_DIRNAME)
            saved = memory.import_reviewed(
                notes=notes,
                profile=profile,
                standing_orders=instructions,
                origin=_label(source),
            )
            result.update({k: v for k, v in saved.items() if k != "ok"})
        archive = payload.get("archive")
        if isinstance(archive, list) and archive:
            result["archive_files"] = self._write_archive(root, source, archive)
            for key in ("archive_part", "archive_parts"):
                if isinstance(payload.get(key), int):
                    result[key] = payload[key]
        self._log(
            f"[memory-transfer] import from {source}: notes={result.get('notes_added', 0)} "
            f"sections={len(result.get('sections', []))} files={result.get('archive_files', 0)}"
        )
        return result

    def _write_archive(self, root: Path, source: str, archive: list) -> int:
        folder = root / ARCHIVE_DIR / source
        folder.mkdir(parents=True, exist_ok=True)
        written = 0
        for item in archive[:MAX_ARCHIVE_PER_FRAME]:
            if not isinstance(item, dict):
                continue
            markdown = item.get("markdown")
            if not isinstance(markdown, str) or not markdown.strip():
                continue
            title = item.get("title") if isinstance(item.get("title"), str) else ""
            chat_id = item.get("id") if isinstance(item.get("id"), str) else ""
            created = item.get("created") if isinstance(item.get("created"), str) else ""
            day = created[:10] if re.match(r"^\d{4}-\d{2}-\d{2}", created or "") else "undated"
            name = f"{day}-{_slug(title)}-{_slug(chat_id, 12)}.md"
            path = folder / name
            # Always inside the folder: the name is built from a slug only.
            if path.resolve().parent != folder.resolve():
                continue
            path.write_text(markdown[:MAX_ARCHIVE_FILE_CHARS], encoding="utf-8")
            written += 1
        return written

    # -- export --------------------------------------------------------------

    def _export(self, root: Path) -> dict[str, Any]:
        from chuk_agents_runtime.personal_memory import PersonalMemory
        from chuk_agents_runtime.runtime import MEMORY_DIRNAME

        memory_dir = root / MEMORY_DIRNAME
        memory = PersonalMemory(memory_dir)
        sections = memory.sections()
        try:
            persona = (memory_dir / "soul.md").read_text(encoding="utf-8", errors="replace")
        except OSError:
            persona = ""
        notes = [
            {
                "text": n.get("text", ""),
                **({"date": n["date"]} if isinstance(n.get("date"), str) else {}),
                **({"source": n["source"]} if isinstance(n.get("source"), str) else {}),
            }
            for n in memory.notes(limit=500)
            if isinstance(n.get("text"), str) and n.get("text")
        ]
        return {
            "ok": True,
            "persona": persona[:20_000],
            "profile": sections.get("profile", ""),
            "instructions": sections.get("standing_orders", ""),
            "writing_style": sections.get("writing_style", ""),
            "notes": notes,
            "exported_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        }
