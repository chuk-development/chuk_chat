"""Create new sidekicks on the user's word (``create_sidekicks``, CHAT-303).

The owner says "make me five bots" and wants exactly one short question
("Should I create all five?"), one tap on "Yes, create all five", and five
new agents in his roster. Sidekick, bot and agent are the same thing here:
an agent of the user's own, with its own thread, workspace and persona.

The tool takes the whole batch in one call. The executor binds a backend per
run that asks the user ONCE (an ``approval_request`` with
``action_class: create_agents``, docs/WIRE_CONTRACT.md, "Create sidekicks")
and, on yes, registers every agent with the host, writes each persona into
its soul.md, pushes the new ``agent_list`` to the app and starts the optional
first task in each new agent's own thread.

This module only validates and forwards. Whether the agent calls it is the
model's decision, steered by :data:`PROMPT_SECTION`.
"""

from __future__ import annotations

from typing import Any, Protocol

from .registry import ToolRegistry

#: One call creates at most this many agents.
MAX_SIDEKICKS = 10
#: Same bound as the host's agent names (``coworker_names.MAX_NAME_LEN``).
MAX_NAME_CHARS = 80
MAX_ROLE_CHARS = 160
#: Same bound as a template persona (``coworker_templates.MAX_PERSONA_LEN``).
MAX_PERSONA_CHARS = 4000
MAX_TASK_CHARS = 4000
MAX_REASON_CHARS = 300

CREATE_SIDEKICKS_SCHEMA = {
    "type": "object",
    "description": (
        "Create one or more new sidekicks (bots, agents: the same thing) for "
        "the user. Put ALL of them in ONE call: the user confirms the whole "
        "batch once. Each gets its own chat, its own workspace and the "
        "persona you write. Write names, roles, personas and tasks in the "
        "user's language."
    ),
    "properties": {
        "sidekicks": {
            "type": "array",
            "minItems": 1,
            "maxItems": MAX_SIDEKICKS,
            "items": {
                "type": "object",
                "properties": {
                    "name": {
                        "type": "string",
                        "description": f"Short display name, at most {MAX_NAME_CHARS} characters.",
                    },
                    "role": {
                        "type": "string",
                        "description": "One line: what this sidekick does.",
                    },
                    "persona": {
                        "type": "string",
                        "description": (
                            "Its system prompt: who it is, what it is for, how it "
                            "works and talks. Second person ('You are ...')."
                        ),
                    },
                    "first_task": {
                        "type": "string",
                        "description": (
                            "Optional. A first task it starts at once in its own "
                            "chat after it is created."
                        ),
                    },
                },
                "required": ["name", "role", "persona"],
            },
        },
        "reason": {
            "type": "string",
            "description": "One sentence for the confirmation card: why these sidekicks.",
        },
    },
    "required": ["sidekicks"],
}

PROMPT_SECTION = "\n".join(
    [
        "# Creating sidekicks",
        "",
        "- Sidekick, bot and agent mean the same thing here: an agent of the "
        "user's own, with its own chat.",
        "- When the user asks to create, hire or make one or more "
        "sidekicks/bots/agents (or a teammate passes such a request along), "
        "call `create_sidekicks` ONCE with all of them. The user confirms the "
        "whole batch once.",
        "- Do not do their work yourself instead, and do not ask about each "
        "one separately. Write names, personas and tasks in the user's language.",
    ]
)


class SidekickBackend(Protocol):
    """What the executor binds to one run."""

    def create(self, sidekicks: list[dict[str, str]], reason: str) -> dict:
        """Ask the user once, then create. ``{"ok": True, "created": [...]}``,
        or ``{"ok": False, "denied": True, ...}`` when the user said no, or
        ``{"ok": False, "error": ...}``."""


def _text(value: Any, field: str, limit: int, *, required: bool) -> str:
    if value is None and not required:
        return ""
    if not isinstance(value, str):
        raise ValueError(f"{field} must be text")
    text = value.strip()
    if required and not text:
        raise ValueError(f"{field} is empty")
    if len(text) > limit:
        raise ValueError(f"{field} is longer than {limit} characters")
    return text


def clean_sidekicks(raw: Any) -> list[dict[str, str]]:
    """The batch as the backend takes it, or :class:`ValueError` with what
    is wrong. Names are one line; a name used twice in one batch is refused,
    so the card never shows two bots the user cannot tell apart."""
    if not isinstance(raw, list) or not raw:
        raise ValueError("sidekicks must be a list with at least one entry")
    if len(raw) > MAX_SIDEKICKS:
        raise ValueError(f"at most {MAX_SIDEKICKS} sidekicks per call")
    out: list[dict[str, str]] = []
    seen: set[str] = set()
    for index, item in enumerate(raw, start=1):
        if not isinstance(item, dict):
            raise ValueError(f"sidekick {index} must be an object")
        name = " ".join(_text(item.get("name"), f"sidekick {index} name", MAX_NAME_CHARS, required=True).split())
        role = " ".join(_text(item.get("role"), f"sidekick {index} role", MAX_ROLE_CHARS, required=True).split())
        persona = _text(item.get("persona"), f"sidekick {index} persona", MAX_PERSONA_CHARS, required=True)
        task = _text(item.get("first_task"), f"sidekick {index} first_task", MAX_TASK_CHARS, required=False)
        if name.casefold() in seen:
            raise ValueError(f"the name {name!r} is used twice")
        seen.add(name.casefold())
        entry = {"name": name, "role": role, "persona": persona}
        if task:
            entry["first_task"] = task
        out.append(entry)
    return out


def make_create_sidekicks_handler(backend: SidekickBackend):
    def create_sidekicks(sidekicks: Any = None, reason: Any = None) -> dict:
        try:
            batch = clean_sidekicks(sidekicks)
            why = " ".join(_text(reason, "reason", MAX_REASON_CHARS, required=False).split())
        except ValueError as exc:
            return {"ok": False, "error": str(exc)}
        result = backend.create(batch, why)
        if not isinstance(result, dict):
            return {"ok": False, "error": "the sidekicks could not be created"}
        if result.get("denied"):
            return {
                "ok": False,
                "denied": True,
                "note": "The user said no. Nothing was created. Ask what to change only if it is unclear.",
            }
        return result

    return create_sidekicks


def register_sidekick_tools(registry: ToolRegistry, backend: SidekickBackend | None) -> list[str]:
    """Register ``create_sidekicks`` when the run can create agents."""
    if backend is None or registry.has("create_sidekicks"):
        return []
    registry.register(
        "create_sidekicks",
        CREATE_SIDEKICKS_SCHEMA,
        make_create_sidekicks_handler(backend),
        # It waits for the user's answer on the card, like ``ask_user``.
        timeout_s=None,
    )
    return ["create_sidekicks"]
