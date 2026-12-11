"""CHAT-288: reactions with a meaning (docs/REACTIONS.md)."""

from __future__ import annotations

from chuk_agents_runtime.reactions import (
    MAX_REACTIONS_PER_TURN,
    REACTION_MEANING,
    make_react_handler,
    normalize_reactions,
    reaction_context_rows,
    reaction_context_text,
)
from chuk_agents_runtime.sources import (
    REPLAYED_CONTEXT_SOURCES,
    SOURCE_REACTION,
    valid_source,
)


def test_context_line_format_is_exact():
    text = reaction_context_text(
        [
            {"emoji": "👎", "excerpt": "Here is the draft"},
            {"emoji": "👍", "excerpt": ""},
        ]
    )
    assert text == "\n".join(
        [
            "[reactions since your last reply]",
            '👎 on "Here is the draft"',
            "👍",
            REACTION_MEANING,
        ]
    )


def test_no_reactions_no_row():
    assert reaction_context_text([]) is None
    assert reaction_context_rows([]) == []


def test_row_is_a_typed_context_row_that_is_not_replayed():
    rows = reaction_context_rows([{"emoji": "❤️", "excerpt": "ok"}])
    assert len(rows) == 1
    row = rows[0]
    assert row["role_tag"] == "context"
    assert row["role"] == "user"
    assert row["source"] == SOURCE_REACTION
    assert valid_source(SOURCE_REACTION) == SOURCE_REACTION
    # The app already shows the badge: no "reaction" chip in a replay.
    assert SOURCE_REACTION not in REPLAYED_CONTEXT_SOURCES


def test_normalize_drops_bad_items_and_clips():
    long_text = "word " * 60
    raw = [
        "nope",
        {"emoji": 5},
        {"emoji": "thumbs"},  # letters: not an emoji
        {"emoji": "🔥", "excerpt": long_text},
        {"emoji": "  👍 ", "excerpt": 'a "quoted"\nline'},
    ]
    out = normalize_reactions(raw)
    assert [item["emoji"] for item in out] == ["🔥", "👍"]
    assert len(out[0]["excerpt"]) <= 80
    assert out[0]["excerpt"].endswith("…")
    assert out[1]["excerpt"] == "a 'quoted' line"
    assert normalize_reactions(None) == []
    assert normalize_reactions({"emoji": "👍"}) == []


def test_normalize_keeps_the_newest_few():
    raw = [{"emoji": "👍", "excerpt": str(i)} for i in range(9)]
    out = normalize_reactions(raw)
    assert len(out) == MAX_REACTIONS_PER_TURN
    assert out[-1]["excerpt"] == "8"


class _Backend:
    def __init__(self) -> None:
        self.sent: list[str] = []

    def react(self, emoji: str) -> dict:
        self.sent.append(emoji)
        return {"ok": True}


def test_react_tool_sends_only_known_emoji():
    backend = _Backend()
    react = make_react_handler(backend)
    assert react("❤️") == {"ok": True}
    assert react("🦄")["ok"] is False
    assert react("")["ok"] is False
    assert backend.sent == ["❤️"]
