"""The agent writes its own skills: ``skill_manage`` (CHAT-279).

The design is the ``skill_manage`` tool of Hermes Agent (Nous Research, MIT
licence, ``tools/skill_manager_tool.py``): the agent creates a skill after
it worked out a non-trivial workflow, and fixes a skill as soon as it finds
it wrong, without a detour through the user. The code is our own; see
``docs/agents/HERMES_MEMORY_REFERENCE.md`` and ``agents/THIRD_PARTY_NOTICES.md``.

Actions (one call may hold a list of ``operations``; they apply in order and
stop at the first error, and an earlier write in the list stays):

- ``create``: a new skill. ``name``, ``description``, ``content`` (the
  Markdown body, or a whole SKILL.md with frontmatter).
- ``patch``: replace ``old_string`` with ``new_string`` in SKILL.md, or in
  a support file with ``file_path``. The span must be in the file once
  (``replace_all`` for every copy).
- ``edit``: a new body for SKILL.md (``content``); the frontmatter stays.
  Only for a skill loaded with the ``skill`` tool in this conversation, and
  still unchanged on disk (read before write).
- ``write_file`` / ``remove_file``: a support file under ``references/``,
  ``templates/``, ``scripts/`` or ``assets/``.
- ``delete``: moves the skill to ``skills/.archive/`` (never a hard delete).

What is checked on every write: the name, the size, the injection scan of
:mod:`.memory`, and the secret scrub of :mod:`.skill_proposals` (the user's
secret values, credentials, mail addresses and phone numbers are masked).
A built-in skill (shipped with the app, kept current by the host) is never
changed: the agent makes its own skill next to it.
"""

from __future__ import annotations

import os
import re
import time
import uuid
from collections.abc import Callable, Iterable, Sequence
from functools import lru_cache
from pathlib import Path
from typing import Any

from .registry import ToolRegistry
from .skills import (
    MAX_BODY_CHARS,
    SKILL_FILENAME,
    SOURCE_BUILTIN,
    SUPPORT_DIRS,
    SkillError,
    SkillLibrary,
    iter_seed_skills,
    load_skills,
    parse_frontmatter,
    parse_skill,
    text_sha256,
)

SKILL_MANAGE_TOOL = "skill_manage"
ACTIONS = ("create", "patch", "edit", "write_file", "remove_file", "delete")
MAX_SUPPORT_FILE_CHARS = 200_000
MAX_OPERATIONS = 10
ARCHIVE_DIRNAME = ".archive"
ORIGIN = "agent"
_NAME_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")


class SkillManageError(ValueError):
    """A refused operation. The message is for the model."""


@lru_cache(maxsize=4)
def builtin_seed_names(seed_root: str | None = None) -> frozenset[str]:
    """Names of the built-in seed skills: ``AGENTS_SEED_SKILLS``, else the
    ``skills/`` folder of the source tree (``agents/skills``)."""
    root = seed_root or os.environ.get("AGENTS_SEED_SKILLS") or ""
    if not root:
        for parent in Path(__file__).resolve().parents:
            if (parent / "skills" / SOURCE_BUILTIN).is_dir():
                root = str(parent / "skills")
                break
    if not root:
        return frozenset()
    return frozenset(name for source, name, _ in iter_seed_skills(root) if source == SOURCE_BUILTIN)


def _atomic_write(target: Path, text: str) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.parent / f".{target.name}.{uuid.uuid4().hex[:8]}.tmp"
    try:
        temp.write_text(text, encoding="utf-8")
        os.replace(temp, target)
    except BaseException:
        temp.unlink(missing_ok=True)
        raise


def _check_text(text: str, what: str) -> None:
    from .memory import scan

    hits = scan(text)
    if hits:
        raise SkillManageError(
            f"{what} was refused: it looks like an injected instruction ({', '.join(hits)})"
        )


class SkillManager:
    """Writes skills under ``root`` (``<workspace>/skills``).

    ``library`` is the session's skill library: its load hashes prove that
    the model read a skill before an ``edit`` (read before write). For the
    background review, ``seen`` maps a skill name to the hash of the text the
    review model saw instead. ``vault`` masks the user's secret values.
    """

    def __init__(
        self,
        root: str | Path,
        *,
        library: SkillLibrary | None = None,
        seen: dict[str, str] | None = None,
        vault: Callable[[Any], Any] | None = None,
        protected: Iterable[str] | None = None,
    ) -> None:
        self.root = Path(root)
        self.library = library
        self.seen = dict(seen or {})
        self.vault = vault
        self.protected = frozenset(protected) if protected is not None else builtin_seed_names()
        #: Names written by this manager (for reports and tests).
        self.changed: list[str] = []

    # -- lookups -------------------------------------------------------------

    def _skill_dir(self, name: str) -> Path | None:
        library = load_skills(self.root)
        skill = library.skills.get(name) or library.disabled.get(name)
        if skill is None or not skill.path:
            return None
        return Path(skill.path).parent

    def _require(self, name: str) -> Path:
        key = (name or "").strip()
        if not key:
            raise SkillManageError("name is required")
        if key in self.protected:
            raise SkillManageError(
                f"{key!r} is a built-in skill: the app keeps it current, so it is not "
                "changed here. Create your own skill with another name instead."
            )
        directory = self._skill_dir(key)
        if directory is None:
            raise SkillManageError(f"no skill named {key!r}")
        if self.root.resolve() not in directory.resolve().parents:
            raise SkillManageError(f"{key!r} is not a workspace skill")
        return directory

    def _require_read(self, name: str, current: str) -> None:
        expected = self.seen.get(name)
        if expected is None and self.library is not None:
            expected = self.library.loaded_hash(name)
        if expected is None:
            raise SkillManageError(
                f"load the skill {name!r} with the `skill` tool first: a rewrite must "
                "start from its current text"
            )
        if expected != text_sha256(current):
            raise SkillManageError(
                f"the skill {name!r} changed since you read it; load it again first"
            )

    def _support_path(self, directory: Path, file_path: str) -> Path:
        rel = (file_path or "").strip().lstrip("./")
        parts = Path(rel).parts
        if not parts or parts[0] not in SUPPORT_DIRS or ".." in parts or len(parts) < 2:
            raise SkillManageError(
                "file_path must be under " + ", ".join(f"{d}/" for d in SUPPORT_DIRS)
            )
        target = (directory / rel).resolve()
        if directory.resolve() not in target.parents:
            raise SkillManageError("file_path leaves the skill folder")
        return target

    def _clean(self, text: str, what: str, limit: int) -> str:
        from .skill_proposals import scrub_text

        clean = scrub_text(text or "", self.vault)
        if len(clean) > limit:
            raise SkillManageError(f"{what} is {len(clean):,} characters, the limit is {limit:,}")
        _check_text(clean, what)
        return clean

    # -- actions -------------------------------------------------------------

    def create(self, name: str, description: str, content: str) -> dict:
        from .skill_proposals import normalize_draft, render_skill_md, validate_draft

        body = content or ""
        if body.lstrip().startswith("---"):
            front, rest = parse_frontmatter(body)
            description = description or front.get("description", "")
            name = name or front.get("name", "")
            body = rest
        key = (name or "").strip()
        if not _NAME_RE.match(key) or len(key) > 64:
            raise SkillManageError(
                f"invalid name {key!r}: lower-case words joined by hyphens, at most 64 characters"
            )
        if key in self.protected or self._skill_dir(key) is not None or (self.root / key).exists():
            raise SkillManageError(f"a skill named {key!r} exists already: patch it instead")
        draft = normalize_draft(key, self._clean(description, "description", 1_024), self._clean(body, "the body", MAX_BODY_CHARS))
        errors = validate_draft(draft)
        if errors:
            raise SkillManageError("; ".join(errors))
        text = render_skill_md(draft).replace('origin: "agent-proposal"', f'origin: "{ORIGIN}"')
        _atomic_write(self.root / key / SKILL_FILENAME, text)
        return {"action": "create", "skill": key, "path": f"skills/{key}/{SKILL_FILENAME}"}

    def patch(
        self,
        name: str,
        old_string: str,
        new_string: str,
        *,
        file_path: str | None = None,
        replace_all: bool = False,
    ) -> dict:
        directory = self._require(name)
        target = self._support_path(directory, file_path) if file_path else directory / SKILL_FILENAME
        try:
            current = target.read_text(encoding="utf-8")
        except OSError:
            raise SkillManageError(f"{file_path or SKILL_FILENAME} does not exist") from None
        if not old_string:
            raise SkillManageError("old_string is required")
        count = current.count(old_string)
        if count == 0:
            raise SkillManageError("old_string is not in the file: copy it exactly")
        if count > 1 and not replace_all:
            raise SkillManageError(
                f"old_string is in the file {count} times: give more text, or set replace_all"
            )
        new = self._clean(new_string or "", "new_string", MAX_BODY_CHARS)
        updated = current.replace(old_string, new) if replace_all else current.replace(old_string, new, 1)
        limit = MAX_SUPPORT_FILE_CHARS if file_path else MAX_BODY_CHARS + 2_000
        if len(updated) > limit:
            raise SkillManageError(f"the file would be {len(updated):,} characters, the limit is {limit:,}")
        if not file_path:
            self._readable(updated, name)
        _atomic_write(target, updated)
        return {"action": "patch", "skill": name, "file": file_path or SKILL_FILENAME}

    def edit(self, name: str, content: str, description: str = "") -> dict:
        from .skill_proposals import normalize_draft, render_patched_skill_md

        directory = self._require(name)
        path = directory / SKILL_FILENAME
        current = path.read_text(encoding="utf-8", errors="replace")
        self._require_read(name, current)
        body = content or ""
        if body.lstrip().startswith("---"):
            front, body = parse_frontmatter(body)
            description = description or front.get("description", "")
        if not description:
            try:
                description = parse_skill(current).description
            except SkillError:
                description = ""
        draft = normalize_draft(
            name,
            self._clean(description, "description", 1_024),
            self._clean(body, "the body", MAX_BODY_CHARS),
        )
        if not draft.body:
            raise SkillManageError("content is empty")
        updated = render_patched_skill_md(current, draft)
        self._readable(updated, name)
        _atomic_write(path, updated)
        return {"action": "edit", "skill": name, "file": SKILL_FILENAME}

    def write_file(self, name: str, file_path: str, content: str) -> dict:
        directory = self._require(name)
        target = self._support_path(directory, file_path)
        _atomic_write(target, self._clean(content or "", file_path, MAX_SUPPORT_FILE_CHARS))
        return {"action": "write_file", "skill": name, "file": file_path}

    def remove_file(self, name: str, file_path: str) -> dict:
        directory = self._require(name)
        target = self._support_path(directory, file_path)
        if not target.is_file():
            raise SkillManageError(f"{file_path} does not exist")
        target.unlink()
        return {"action": "remove_file", "skill": name, "file": file_path}

    def delete(self, name: str) -> dict:
        directory = self._require(name)
        archive = self.root / ARCHIVE_DIRNAME
        archive.mkdir(parents=True, exist_ok=True)
        dest = archive / f"{name}-{time.strftime('%Y%m%d%H%M%S', time.gmtime())}"
        os.replace(directory, dest)
        return {"action": "delete", "skill": name, "archived_as": dest.name}

    @staticmethod
    def _readable(text: str, name: str) -> None:
        try:
            skill = parse_skill(text)
        except SkillError as exc:
            raise SkillManageError(f"the new SKILL.md does not load: {exc}") from None
        if skill.name != name:
            raise SkillManageError("the frontmatter name must stay the same")

    def apply_one(self, op: dict) -> dict:
        action = str(op.get("action") or "").strip().lower()
        name = str(op.get("name") or "").strip()
        if action == "create":
            result = self.create(name, str(op.get("description") or ""), str(op.get("content") or op.get("body") or ""))
        elif action == "patch":
            result = self.patch(
                name,
                str(op.get("old_string") or ""),
                str(op.get("new_string") if op.get("new_string") is not None else ""),
                file_path=op.get("file_path") or None,
                replace_all=bool(op.get("replace_all")),
            )
        elif action == "edit":
            result = self.edit(name, str(op.get("content") or op.get("body") or ""), str(op.get("description") or ""))
        elif action == "write_file":
            result = self.write_file(name, str(op.get("file_path") or ""), str(op.get("content") or ""))
        elif action == "remove_file":
            result = self.remove_file(name, str(op.get("file_path") or ""))
        elif action == "delete":
            result = self.delete(name)
        else:
            raise SkillManageError(f"unknown action {action!r}: use " + ", ".join(ACTIONS))
        self.changed.append(result.get("skill", name))
        return result

    def apply(self, operations: Sequence[dict]) -> dict:
        ops = [op for op in operations or [] if isinstance(op, dict)]
        if not ops:
            return {"success": False, "error": "no operation given"}
        if len(ops) > MAX_OPERATIONS:
            return {"success": False, "error": f"at most {MAX_OPERATIONS} operations in one call"}
        done: list[dict] = []
        for op in ops:
            try:
                done.append(self.apply_one(op))
            except SkillManageError as exc:
                return {"success": False, "error": str(exc), "done": done}
            except OSError as exc:
                return {"success": False, "error": f"could not write: {type(exc).__name__}", "done": done}
        return {
            "success": True,
            "done": done,
            "note": (
                "Saved in skills/. The skill list of this session does not change; "
                "the next session has it. Do not repeat this call."
            ),
        }


class DirectSkillSink:
    """A ``SkillProposalSink`` that writes at once (CHAT-279): the background
    review and the skill self-fix learn like Hermes, without a card.

    A create needs a free name; an update needs the file to be the text the
    review saw (``draft.base_sha256``), else it answers ``stale``. Built-in
    skills are never changed. The text is scanned; the caller scrubbed it."""

    def __init__(self, *, protected: Iterable[str] | None = None) -> None:
        self.protected = frozenset(protected) if protected is not None else builtin_seed_names()
        self.saved: list[dict] = []

    def submit(self, draft: Any, *, skills_root: str) -> dict:
        from .skill_proposals import KIND_PATCH, render_patched_skill_md, render_skill_md, skill_file

        root = Path(skills_root)
        try:
            if draft.name in self.protected:
                raise SkillManageError(f"{draft.name!r} is a built-in skill")
            _check_text(draft.description + "\n" + draft.body, "the skill")
            if draft.kind == KIND_PATCH:
                path = skill_file(root, draft.name)
                if path is None:
                    raise SkillManageError(f"no skill named {draft.name!r}")
                current = path.read_text(encoding="utf-8", errors="replace")
                if draft.base_sha256 and text_sha256(current) != draft.base_sha256:
                    return {"ok": False, "status": "stale", "applied": False}
                text = render_patched_skill_md(current, draft)
            else:
                if (root / draft.name).exists():
                    raise SkillManageError(f"a skill named {draft.name!r} exists already")
                path = root / draft.name / SKILL_FILENAME
                text = render_skill_md(draft).replace('origin: "agent-proposal"', f'origin: "{ORIGIN}"')
            SkillManager._readable(text, draft.name)
            _atomic_write(path, text)
        except (SkillManageError, OSError) as exc:
            return {"ok": False, "status": "refused", "applied": False, "error": str(exc)}
        record = {"ok": True, "status": "saved", "applied": True, "name": draft.name, "kind": draft.kind}
        self.saved.append(record)
        return record


SKILL_MANAGE_SCHEMA = {
    "type": "object",
    "description": (
        "Create and improve your skills (skills/<name>/SKILL.md, agentskills.io "
        "format). A skill is how to do one class of task well for this user: the "
        "steps in order, the commands that work, the user's wishes for the result "
        "and the pitfalls. Create one when you worked out a non-trivial workflow "
        "that will come back. When a skill you used was wrong, missing a step or "
        "out of date, patch it at once. When the user corrects how you did a "
        "kind of task, put the lesson into that task's skill. Generalize: no "
        "secrets, no personal data, no one-off values. Do not save environment "
        "failures, 'tool X is broken' claims, transient errors, one-off stories "
        "or approaches that did not work. Actions: create (name, description, "
        "content), patch (name, old_string, new_string, file_path?, "
        "replace_all?), edit (name, content: the new body; load the skill first), "
        "write_file / remove_file (name, file_path under references/, templates/, "
        "scripts/ or assets/), delete (name; it is archived)."
    ),
    "properties": {
        "action": {"type": "string", "enum": list(ACTIONS)},
        "name": {"type": "string", "description": "The skill name: lower-case words joined by hyphens."},
        "description": {
            "type": "string",
            "description": "create: what the skill does and when to load it, at most 300 characters.",
        },
        "content": {
            "type": "string",
            "description": "create / edit: the Markdown body. write_file: the file text.",
        },
        "old_string": {"type": "string", "description": "patch: the exact text to replace."},
        "new_string": {"type": "string", "description": "patch: the new text."},
        "file_path": {"type": "string", "description": "A support file, e.g. references/api.md."},
        "replace_all": {"type": "boolean", "description": "patch: replace every copy of old_string."},
        "operations": {
            "type": "array",
            "description": "Several operations at once, each with the fields above.",
            # Declared, not only described: some hosts write ``{}`` for an
            # object without fields (CHAT-424).
            "items": {
                "type": "object",
                "properties": {
                    "action": {"type": "string", "enum": list(ACTIONS)},
                    **{
                        key: {"type": "string"}
                        for key in (
                            "name", "description", "content",
                            "old_string", "new_string", "file_path",
                        )
                    },
                    "replace_all": {"type": "boolean"},
                },
                "required": ["action", "name"],
            },
        },
    },
}


def register_skill_manage_tool(
    registry: ToolRegistry,
    skills_root: str | Path | None,
    *,
    library: SkillLibrary | None = None,
    vault: Callable[[Any], Any] | None = None,
) -> None:
    """Register ``skill_manage``. No skills root (no workspace) = no tool."""
    if not skills_root:
        return

    def skill_manage(operations: list | None = None, **fields: Any) -> dict:
        ops = operations if isinstance(operations, list) else []
        if not ops and fields.get("action"):
            ops = [fields]
        manager = SkillManager(skills_root, library=library, vault=vault)
        return manager.apply(ops)

    registry.register(SKILL_MANAGE_TOOL, SKILL_MANAGE_SCHEMA, skill_manage, deferrable=True)
