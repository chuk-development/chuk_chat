"""Markdown tables and answer blocks in fresh and stored Agents prompts."""

from __future__ import annotations

from chuk_agents_runtime.context import estimate_tokens
from chuk_agents_runtime.prompt import (
    BASE_INSTRUCTIONS,
    _base_section,
    build_system_prompt,
    upgrade_research_instructions,
)
from chuk_agents_runtime.registry import ToolRegistry


def _section() -> str:
    return "# Answer blocks\n" + _base_section("Answer blocks", "What you can do")


# -- the tests ------------------------------------------------------------


def test_the_built_prompt_carries_the_rule():
    prompt = build_system_prompt(ToolRegistry(), persona="Mail agent.")
    assert "\n# Answer blocks\n" in prompt
    assert "::: status" not in prompt
    assert "offers, price comparisons, payments, invoices" in prompt
    assert "| Shop | Offer | Until | Price |\n| --- | --- | --- | ---: |" in prompt
    assert "| [Shop](https://example.com/item) |" in prompt
    for name in ("::: steps", "::: timeline", "::: source"):
        assert name in prompt


def test_the_rule_sits_in_the_static_part_and_stays_small():
    # In BASE_INSTRUCTIONS, so it is part of the cached prefix of every round.
    assert _section() in BASE_INSTRUCTIONS
    assert estimate_tokens(_section()) < 300


def test_stored_status_rule_upgrades_without_touching_persona_or_other_blocks():
    start = BASE_INSTRUCTIONS.index("- For offers, price comparisons,")
    end = BASE_INSTRUCTIONS.index("- Steps the user must do:")
    old = (
        "- Payments, invoices, orders, deliveries, deadlines: always `::: status`,\n"
        "  never bullets.\n::: status 2 open\nVendor | Payment | 1 € | due\n:::\n"
    )
    persona = "\n# Persona\nKeep my examples.\n" + old
    stored = BASE_INSTRUCTIONS[:start] + old + BASE_INSTRUCTIONS[end:] + persona
    upgraded = upgrade_research_instructions(stored)
    assert upgraded == BASE_INSTRUCTIONS + persona
    assert upgrade_research_instructions(upgraded) == upgraded


def test_an_old_session_prompt_gets_the_section_once():
    old = BASE_INSTRUCTIONS.replace(_section(), "")
    assert "\n# Answer blocks\n" not in old
    upgraded = upgrade_research_instructions(old)
    assert upgraded.count("\n# Answer blocks\n") == 1
    assert _section() in upgraded
    assert upgrade_research_instructions(upgraded) == upgraded
    assert upgrade_research_instructions(BASE_INSTRUCTIONS) == BASE_INSTRUCTIONS
