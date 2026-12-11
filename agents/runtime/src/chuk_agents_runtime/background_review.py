"""Background review: how the agent learns (CHAT-279, Hermes model).

The design is the background review of Hermes Agent (Nous Research, MIT
licence, ``agent/background_review.py``, ``agent/turn_context.py``): after
the answer is out, a cheap model reads the session and saves what is worth
keeping. Our code and prompt text are our own; the reference with citations
is ``docs/agents/HERMES_MEMORY_REFERENCE.md``.

**When.** Two counters per session (:func:`learning_due`), like Hermes'
nudges:

- a memory review after :data:`MEMORY_NUDGE_TURNS` user turns (10) without
  a ``memory`` call of the agent's own;
- a skill review after :data:`SKILL_NUDGE_ITERATIONS` model rounds (10)
  without a ``skill_manage`` call.

A review that runs sets its counter back to 0. ``AGENTS_BACKGROUND_REVIEW=0``
turns the review off; the two ``AGENTS_*_NUDGE_*`` variables change the
intervals (0 = that half never runs).

**What.** One aux call. The answer is a small JSON object:

- ``memory``: new entries ``{"target": "memory" | "user", "content"}``.
  They are written at once through :class:`~.memory_files.MemoryFiles`, as
  ``add`` only: an unattended review never patches or removes an entry
  (Hermes stages those for approval). Every entry passes the injection and
  secret scan, and a USER.md entry may only name an address, a link or a
  number that the user typed (CHAT-180).
- ``skill``: one new skill, or a new version of a skill the task loaded.
  It goes to ``sink``: :class:`~.skill_manage.DirectSkillSink` writes it at
  once (scanned, scrubbed, pinned to the text the review saw), the old
  card sink (``AGENTS_SKILL_PROPOSALS=1``) asks the user first.

Without ``memory_root`` the memory facts come back as
``memory_candidates`` (the CHAT-179 behaviour, kept for that caller).

The model is anything with ``complete(messages) -> response`` where
``response.text`` is the answer (the runtime's ``ModelClient``), or a plain
callable ``messages -> str``.
"""

from __future__ import annotations

import json
import os
import re
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .skill_proposals import (
    KIND_PATCH,
    MAX_PROPOSALS_PER_RUN,
    PROPOSE_SKILL_TOOL,
    SkillProposalSink,
    existing_skill_names,
    normalize_draft,
    prepare_patch,
    read_skill_text,
    scrub_draft,
    validate_draft,
)
from .skills import text_sha256

#: The digest the review model reads. The tail of the task is what matters
#: (the corrections and the result); a long task is cut from the front.
MAX_DIGEST_CHARS = 24_000
MAX_TOOL_RESULT_CHARS = 300
MAX_MEMORY_ITEMS = 5
MAX_MEMORY_CHARS = 400
#: Tasks shorter than this (model rounds) are not worth a review. Only the
#: legacy caller reads it; the nudge counters decide since CHAT-279.
MIN_ITERATIONS = 3

#: Hermes ``memory.nudge_interval`` and ``skills.creation_nudge_interval``.
MEMORY_NUDGE_TURNS = 10
SKILL_NUDGE_ITERATIONS = 10
REVIEW_ENV = "AGENTS_BACKGROUND_REVIEW"
MEMORY_NUDGE_ENV = "AGENTS_MEMORY_NUDGE_TURNS"
SKILL_NUDGE_ENV = "AGENTS_SKILL_NUDGE_ITERATIONS"
#: The tools that reset a counter: the agent saved on its own.
MEMORY_TOOL = "memory"
SKILL_TOOL = "skill_manage"
MAX_TRACKED_SESSIONS = 200

_SKILL_MARK = re.compile(r"^## ACTIVE SKILL: ([a-z0-9][a-z0-9._-]{0,63})", re.M)

DO_NOT_CAPTURE = (
    "Do NOT capture (these turn into rules that hurt later, when the "
    "environment changes):\n"
    "- Environment-dependent failures: missing binaries, fresh-install "
    "errors, 'command not found', unconfigured credentials, uninstalled "
    "packages. The user can fix these; they are not lasting rules.\n"
    "- Negative claims about tools or features ('the browser does not work', "
    "'tool X is broken'). They harden into refusals long after the problem "
    "is fixed.\n"
    "- Transient errors that resolved during the task. If a retry worked, the "
    "lesson is the retry pattern, not the failure.\n"
    "- One-off task narratives. 'Summarize today's news' is not a class of "
    "work that needs a skill.\n"
    "- Unresolved failures: if the task ended WITHOUT a working method, do "
    "not write the attempts up as a procedure.\n"
    "If a tool failed because of setup, capture the FIX (the install command, "
    "the config step), never 'this does not work'.\n"
)

GROUNDING = (
    "Save only facts GROUNDED in this conversation: a user message or a tool "
    "result you can point to. Never infer the user's traits, skill level, "
    "role, mood or preferences from topic, tone or tools used. Never turn a "
    "one-off request into a standing preference unless the user marked it "
    "general ('always', 'from now on', 'remember'). If unsure, leave it out.\n"
)

ROUTING = (
    "Memory has two files. Put each fact into ONE of them:\n"
    "- target 'user' (USER.md): who the user is. Name, role, language, time "
    "zone, preferences, how they want answers, standing orders they gave.\n"
    "- target 'memory' (MEMORY.md): facts about the environment you work in. "
    "Tool quirks, project conventions, paths and services that matter, "
    "lessons that save time.\n"
    "Both files are in every future prompt and have a small size limit: "
    "write short entries, only what stays true in every session.\n"
)

SKILL_RULES = (
    "A skill is how to do one CLASS of task well for this user: the steps in "
    "order, the commands or tool calls that worked, the checks that prove "
    "the result, the user's wishes for the result, and the pitfalls (a rule "
    "plus one clause of why). No ids, dates, paths or names of this one case; "
    "use placeholders like <URL>. No secrets, no personal data.\n"
    "Signals for a skill change: the user corrected your approach, format or "
    "style for a kind of task; a non-trivial method or fix came out of the "
    "task; a skill the task loaded was wrong, missing a step or out of date.\n"
    "Prefer, in this order: (1) update a skill the task loaded (start from "
    "its CURRENT text below and give the full new body); (2) a new "
    "class-level skill when nothing covers the work. Name a new skill at the "
    "class level (lower-case words joined by hyphens), never after this one "
    "case. Never delete a skill.\n"
)

REVIEW_PROMPT = (
    "You review a session of an AI agent, after its answer went out. Save "
    "what a future session should know. 'Nothing to save' is a good answer "
    "when nothing happened; do not invent work.\n\n"
    + ROUTING
    + "\n"
    + GROUNDING
    + "\n"
    + SKILL_RULES
    + "\n"
    + DO_NOT_CAPTURE
    + "\nAnswer with ONE JSON object and nothing else:\n"
    '{"memory": [{"target": "user" | "memory", "content": "<entry>"}, ...], '
    '"skill": null | {"action": "create" | "update", "name": "...", '
    '"description": "<at most 300 characters>", "body": "<markdown>"}}\n'
)

#: The parts of the prompt one review does not do are left out.
MEMORY_ONLY = "This review is for MEMORY only: answer with \"skill\": null.\n"
SKILLS_ONLY = "This review is for SKILLS only: answer with \"memory\": [].\n"


# -- when to review (Hermes nudges) ----------------------------------------------


@dataclass(frozen=True)
class LearningDue:
    memory: bool = False
    skills: bool = False

    @property
    def any(self) -> bool:
        return self.memory or self.skills


def review_enabled(environ: dict | None = None) -> bool:
    """On unless ``AGENTS_BACKGROUND_REVIEW`` says ``0``/``off``."""
    raw = (os.environ if environ is None else environ).get(REVIEW_ENV, "")
    return raw.strip().lower() not in ("0", "false", "no", "off")


def _interval(name: str, default: int, environ: dict | None) -> int:
    raw = (os.environ if environ is None else environ).get(name, "")
    try:
        return max(0, int(str(raw).strip())) if str(raw).strip() else default
    except ValueError:
        return default


def nudge_intervals(environ: dict | None = None) -> tuple[int, int]:
    """``(user turns, model rounds)`` between two reviews; 0 = never."""
    return (
        _interval(MEMORY_NUDGE_ENV, MEMORY_NUDGE_TURNS, environ),
        _interval(SKILL_NUDGE_ENV, SKILL_NUDGE_ITERATIONS, environ),
    )


def learning_due(
    state_path: str | Path,
    session_key: str,
    *,
    iterations: int,
    tools_used: Iterable[str] = (),
    memory_every: int = MEMORY_NUDGE_TURNS,
    skills_every: int = SKILL_NUDGE_ITERATIONS,
) -> LearningDue:
    """Count one finished user turn of ``session_key`` and say which review
    is due. The counters are kept in ``state_path`` (JSON). A turn in which
    the agent called ``memory`` / ``skill_manage`` itself sets that counter
    back to 0, and so does a review that is due."""
    path = Path(state_path)
    tools = set(tools_used or ())
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            data = {}
    except (OSError, ValueError):
        data = {}
    entry = data.pop(session_key, None)
    if not isinstance(entry, dict):
        entry = {}
    turns = int(entry.get("turns", 0) or 0) + 1
    rounds = int(entry.get("rounds", 0) or 0) + max(0, int(iterations or 0))
    if MEMORY_TOOL in tools:
        turns = 0
    if SKILL_TOOL in tools:
        rounds = 0
    due = LearningDue(
        memory=memory_every > 0 and turns >= memory_every,
        skills=skills_every > 0 and rounds >= skills_every,
    )
    if due.memory:
        turns = 0
    if due.skills:
        rounds = 0
    data[session_key] = {"turns": turns, "rounds": rounds}
    while len(data) > MAX_TRACKED_SESSIONS:
        data.pop(next(iter(data)))
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(f".{path.name}.tmp")
        tmp.write_text(json.dumps(data), encoding="utf-8")
        os.replace(tmp, path)
    except OSError:
        pass
    return due


def tools_in(rows: Iterable[dict]) -> list[str]:
    """Names of the tools the assistant called in ``rows``."""
    names: list[str] = []
    for row in rows:
        message = row.get("content") or {}
        for call in message.get("tool_calls") or []:
            function = call.get("function") if isinstance(call, dict) else None
            if isinstance(function, dict) and isinstance(function.get("name"), str):
                names.append(function["name"])
    return names


@dataclass
class ReviewReport:
    """What one review did. ``proposal`` is the sink's reply, if any."""

    ran: bool = False
    skipped: str | None = None
    memory_candidates: list[str] = field(default_factory=list)
    #: Entries written to MEMORY.md / USER.md (``memory_root`` given).
    memory_saved: list[dict] = field(default_factory=list)
    proposal: dict | None = None
    errors: list[str] = field(default_factory=list)

    def as_dict(self) -> dict:
        return {
            "ran": self.ran,
            "skipped": self.skipped,
            "memory_candidates": list(self.memory_candidates),
            "memory_saved": list(self.memory_saved),
            "proposal": self.proposal,
            "errors": list(self.errors),
        }


# -- the digest ----------------------------------------------------------------


def _text_of(content: Any) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):  # multimodal parts
        return " ".join(
            str(part.get("text", "")) for part in content if isinstance(part, dict)
        )
    return ""


def last_turns(rows: Iterable[dict], turns: int = 1) -> list[dict]:
    """The rows of the newest ``turns`` user turns (a ``user`` row by
    stored role starts a turn)."""
    items = list(rows)
    if turns <= 1:
        return last_task(items)
    starts = [i for i, row in enumerate(items) if row.get("role_tag") == "user"]
    if not starts:
        return items
    return items[starts[-min(turns, len(starts))]:]


def last_task(rows: Iterable[dict]) -> list[dict]:
    """The rows of the newest task: from the last ``user`` row (by stored
    role) to the end. ``rows`` are ``{"role_tag", "content"}`` dicts."""
    items = list(rows)
    start = 0
    for index in range(len(items) - 1, -1, -1):
        if items[index].get("role_tag") == "user":
            start = index
            break
    return items[start:]


def loaded_skills(rows: Iterable[dict]) -> list[str]:
    """Skills whose body entered the conversation in these rows."""
    names: list[str] = []
    for row in rows:
        if row.get("role_tag") != "skill":
            continue
        match = _SKILL_MARK.search(_text_of((row.get("content") or {}).get("content")))
        if match and match.group(1) not in names:
            names.append(match.group(1))
    return names


def proposed_in(rows: Iterable[dict]) -> bool:
    """Did the task already call ``propose_skill`` itself?"""
    for row in rows:
        message = row.get("content") or {}
        for call in message.get("tool_calls") or []:
            function = call.get("function") if isinstance(call, dict) else None
            if isinstance(function, dict) and function.get("name") == PROPOSE_SKILL_TOOL:
                return True
    return False


def transcript_digest(rows: Iterable[dict], *, limit: int = MAX_DIGEST_CHARS) -> str:
    """User and assistant text, tool calls by name, tool results cut short.
    System, clock, recall and skill rows are left out (the skills are shown
    separately, as they are on disk now)."""
    lines: list[str] = []
    for row in rows:
        tag = row.get("role_tag")
        message = row.get("content") or {}
        role = message.get("role")
        if tag in ("system", "clock", "skill", "skill_catalog", "event") or role == "system":
            continue
        text = _text_of(message.get("content")).strip()
        if role == "user" and tag == "user":
            lines.append(f"USER: {text}")
        elif role == "assistant":
            if text:
                lines.append(f"ASSISTANT: {text}")
            for call in message.get("tool_calls") or []:
                function = call.get("function") if isinstance(call, dict) else None
                if isinstance(function, dict):
                    args = str(function.get("arguments") or "")[:200]
                    lines.append(f"TOOL CALL {function.get('name')}: {args}")
        elif role == "tool":
            cut = text[:MAX_TOOL_RESULT_CHARS]
            more = "…" if len(text) > MAX_TOOL_RESULT_CHARS else ""
            lines.append(f"TOOL RESULT: {cut}{more}")
    digest = "\n".join(lines)
    if len(digest) > limit:
        digest = "[earlier part of the task cut]\n" + digest[-limit:]
    return digest


def build_review_messages(
    digest: str,
    *,
    catalog: str = "",
    current_skills: dict[str, str] | None = None,
    memory: bool = True,
    skills: bool = True,
    current_memory: str = "",
) -> list[dict]:
    parts = [REVIEW_PROMPT]
    if memory and not skills:
        parts.append(MEMORY_ONLY)
    elif skills and not memory:
        parts.append(SKILLS_ONLY)
    if current_memory:
        parts.append(
            "MEMORY.md and USER.md now (do not add what is there already):\n" + current_memory
        )
    if catalog:
        parts.append("Skills that exist now (do not create a duplicate):\n" + catalog)
    for name, text in (current_skills or {}).items():
        parts.append(f"CURRENT text of the loaded skill `{name}` (read now from disk):\n{text}")
    return [
        {"role": "system", "content": "\n\n".join(parts)},
        {"role": "user", "content": "The finished task:\n\n" + digest},
    ]


# -- the answer ----------------------------------------------------------------


def parse_review(text: str) -> dict:
    """The JSON object in the model's answer; ``{}`` when there is none.
    A fenced block or prose around the object is tolerated."""
    if not isinstance(text, str):
        return {}
    start = text.find("{")
    end = text.rfind("}")
    if start < 0 or end <= start:
        return {}
    try:
        value = json.loads(text[start : end + 1])
    except ValueError:
        return {}
    return value if isinstance(value, dict) else {}


def _complete(model: Any, messages: list[dict]) -> str:
    complete = getattr(model, "complete", None)
    reply = complete(messages) if callable(complete) else model(messages)
    text = getattr(reply, "text", reply)
    return text if isinstance(text, str) else ""


# -- the review ----------------------------------------------------------------


def run_background_review(
    model: Any,
    rows: Iterable[dict],
    *,
    skills_root: str | Path | None,
    sink: SkillProposalSink | None,
    catalog: str = "",
    vault: Callable[[Any], Any] | None = None,
    memory_root: str | Path | None = None,
    review_memory: bool = True,
    review_skills: bool = True,
    window_turns: int = 1,
) -> ReviewReport:
    """Review the newest ``window_turns`` user turns in ``rows``; save
    memory entries (``memory_root``) and at most one skill (``sink``).

    ``rows`` are the session's ``{"role_tag", "content"}`` rows. Never
    raises: a broken review costs the review, not the agent.
    """
    report = ReviewReport()
    rows = list(rows)
    task = last_turns(rows, window_turns)
    if not task:
        report.skipped = "no task"
        return report
    if proposed_in(task):
        report.skipped = "the task already proposed a skill"
        return report
    current: dict[str, str] = {}
    for name in loaded_skills(task):
        text = read_skill_text(skills_root, name)
        if text is not None:
            current[name] = text  # re-read now: the update starts from this
    files = None
    current_memory = ""
    if memory_root is not None and review_memory:
        from .memory_files import MemoryFiles
        from .personal_memory import owner_words_from_rows

        owner = owner_words_from_rows(rows).texts
        files = MemoryFiles(memory_root, owner_words=lambda: owner)
        current_memory = files.snapshot()
    messages = build_review_messages(
        transcript_digest(task),
        catalog=catalog,
        current_skills=current if review_skills else None,
        memory=review_memory,
        skills=review_skills,
        current_memory=current_memory,
    )
    try:
        answer = parse_review(_complete(model, messages))
    except Exception as exc:  # noqa: BLE001 — the review is optional
        report.errors.append(f"review model failed: {type(exc).__name__}")
        return report
    report.ran = True

    memory = answer.get("memory") if review_memory else None
    if isinstance(memory, list):
        for item in memory[:MAX_MEMORY_ITEMS]:
            target = "memory"
            fact = item
            if isinstance(item, dict):
                fact = item.get("content") or item.get("fact")
                target = "user" if str(item.get("target") or "").strip().lower() == "user" else "memory"
            if not isinstance(fact, str) or not fact.strip():
                continue
            fact = " ".join(fact.split())[:MAX_MEMORY_CHARS]
            if files is None:
                report.memory_candidates.append(fact)
                continue
            # Unattended: add only (Hermes stages patch / remove for approval).
            result = files.apply(target, [{"action": "add", "content": fact}])
            if result.get("success"):
                report.memory_saved.append({"target": target, "content": fact})
            else:
                report.errors.append(f"memory {target}: {str(result.get('error'))[:160]}")

    skill = answer.get("skill") if review_skills else None
    if not isinstance(skill, dict) or sink is None or skills_root is None:
        return report
    if MAX_PROPOSALS_PER_RUN < 1:
        return report
    action = str(skill.get("action") or "create").lower()
    name, description, body = skill.get("name"), skill.get("description"), skill.get("body")
    if action in ("update", "patch"):
        key = name.strip() if isinstance(name, str) else ""
        if key not in current:
            report.errors.append(
                f"update of {key!r} refused: only a skill the task loaded can be updated"
            )
            return report
        prepared = prepare_patch(
            skills_root, key, description, body, loaded_sha256=text_sha256(current[key])
        )
        if isinstance(prepared, str):
            report.errors.append(prepared)
            return report
        draft = prepared
    else:
        draft = normalize_draft(name, description, body)
    draft, _ = scrub_draft(draft, vault)
    errors = validate_draft(draft)
    if not errors and draft.kind != KIND_PATCH and draft.name in existing_skill_names(skills_root):
        errors.append(f"a skill named {draft.name!r} already exists")
    if errors:
        report.errors.extend(errors)
        return report
    try:
        reply = sink.submit(draft, skills_root=str(skills_root))
    except Exception as exc:  # noqa: BLE001
        report.errors.append(f"the proposal could not be stored: {type(exc).__name__}")
        return report
    report.proposal = {**reply, "name": draft.name, "kind": draft.kind}
    return report


__all__ = [
    "DO_NOT_CAPTURE",
    "GROUNDING",
    "LearningDue",
    "MEMORY_NUDGE_TURNS",
    "MIN_ITERATIONS",
    "ROUTING",
    "SKILL_NUDGE_ITERATIONS",
    "last_turns",
    "learning_due",
    "nudge_intervals",
    "review_enabled",
    "tools_in",
    "REVIEW_PROMPT",
    "ReviewReport",
    "build_review_messages",
    "last_task",
    "loaded_skills",
    "parse_review",
    "proposed_in",
    "run_background_review",
    "transcript_digest",
]
