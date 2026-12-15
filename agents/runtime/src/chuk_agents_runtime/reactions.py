"""Reactions with a meaning (CHAT-288, docs/REACTIONS.md).

Two directions, both small:

* The user reacts to an agent message. The app sends the reactions it has
  collected since the last turn on the next ``task`` frame (``reactions``).
  They reach the model ONCE, as one ``context`` row after the prompt
  (``reaction_context_rows``). A reaction never starts a run by itself.
* The agent reacts to the user's message with ``react(emoji)``. The executor
  streams a ``reaction`` frame and stores it as an event row, so a replay
  puts the emoji on the user's bubble again.

Nothing here reads the model's text to guess a reaction.
"""

from __future__ import annotations

from typing import Any, Protocol

from .registry import ToolRegistry
from .sources import SOURCE_REACTION

#: The emoji the app's picker offers (``kMessengerReactions`` in
#: ``lib/features/chat/messages/messenger_context_menu.dart``). The agent may only use these,
#: so every reaction it sends has a place in the picker and a meaning.
REACTION_EMOJI: tuple[str, ...] = (
    "👍", "👎", "❤️", "😂", "😮", "🙏", "🔥", "🎉", "✅", "💡", "🤔", "👀",
    "💯", "🙌", "😊", "😍", "🥳", "😢", "😅", "🤝", "🚀", "⭐", "🫶", "🤯",
)

#: At most this many reactions go into one turn (the newest win).
MAX_REACTIONS_PER_TURN = 5
#: The quoted start of the message a reaction is on.
MAX_EXCERPT_CHARS = 80
#: One emoji, with a skin tone or a variation selector at most.
_MAX_EMOJI_CHARS = 8

#: The one line that tells the model what the reactions mean. Kept short: it
#: is paid only on a turn that carries reactions.
REACTION_MEANING = (
    "Meaning: 👍 good, 👎 wrong or unwanted, other emoji show the user's mood. "
    "Do not mention or thank for them. After 👎, correct course now; save a "
    "lasting preference to memory."
)


def _clean_excerpt(text: Any) -> str:
    line = " ".join(str(text or "").split()).replace('"', "'")
    if len(line) <= MAX_EXCERPT_CHARS:
        return line
    return line[: MAX_EXCERPT_CHARS - 1].rstrip() + "…"


def normalize_reactions(raw: Any) -> list[dict]:
    """The ``reactions`` field of a ``task`` frame, checked: a list of
    ``{"emoji": str, "excerpt": str}``. Anything malformed is dropped, never
    raised: a bad reaction must not cost the user's message."""
    if not isinstance(raw, list):
        return []
    out: list[dict] = []
    for item in raw:
        if not isinstance(item, dict):
            continue
        emoji = item.get("emoji")
        if not isinstance(emoji, str):
            continue
        emoji = emoji.strip()
        if not emoji or len(emoji) > _MAX_EMOJI_CHARS or any(c.isalnum() for c in emoji):
            continue
        out.append({"emoji": emoji, "excerpt": _clean_excerpt(item.get("excerpt"))})
    return out[-MAX_REACTIONS_PER_TURN:]


def reaction_context_text(reactions: list[dict]) -> str | None:
    """The row's text, or ``None`` when there is nothing to say.

    Example::

        [reactions since your last reply]
        👎 on "Here is the draft for the tweet…"
        Meaning: 👍 good, 👎 wrong or unwanted, …
    """
    if not reactions:
        return None
    lines = ["[reactions since your last reply]"]
    for item in reactions:
        excerpt = item.get("excerpt") or ""
        lines.append(f'{item["emoji"]} on "{excerpt}"' if excerpt else str(item["emoji"]))
    lines.append(REACTION_MEANING)
    return "\n".join(lines)


def reaction_context_rows(reactions: list[dict]) -> list[dict]:
    """The once-per-task ``context`` row (``task_context_providers``)."""
    text = reaction_context_text(reactions)
    if text is None:
        return []
    return [
        {
            "role_tag": "context",
            "role": "user",
            "source": SOURCE_REACTION,
            "content": text,
        }
    ]


REACT_SCHEMA = {
    "type": "object",
    "description": (
        "React to the user's last message with one emoji, like in a "
        "messenger. Use it for a short acknowledgement instead of words "
        "(❤️ for thanks, 👍 for ok). One per task; a new call replaces it. "
        "It does not end the task."
    ),
    "properties": {
        "emoji": {"type": "string", "enum": list(REACTION_EMOJI)},
    },
    "required": ["emoji"],
}


class AgentReactionBackend(Protocol):
    """What the executor binds to one run: put ``emoji`` on the user's
    message of this run."""

    def react(self, emoji: str) -> dict:
        """``{"ok": True}`` when the frame went out, else ``{"ok": False,
        "error": ...}``."""


def make_react_handler(backend: AgentReactionBackend):
    def react(emoji: str) -> dict:
        value = str(emoji or "").strip()
        if value not in REACTION_EMOJI:
            return {"ok": False, "error": "use one emoji from the list"}
        result = backend.react(value)
        if not isinstance(result, dict) or not result.get("ok"):
            message = result.get("error") if isinstance(result, dict) else None
            return {"ok": False, "error": str(message or "the reaction could not be sent")}
        return {"ok": True}

    return react


def register_reaction_tools(
    registry: ToolRegistry, backend: AgentReactionBackend | None
) -> list[str]:
    """Register ``react`` when the run has a user message to react to."""
    if backend is None or registry.has("react"):
        return []
    registry.register("react", REACT_SCHEMA, make_react_handler(backend))
    return ["react"]
