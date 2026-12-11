"""CHAT-279: a template persona may replace the OLD shipped soul.md too."""

from __future__ import annotations

from chuk_agents_host.coworker_templates import seed_persona

OLD_SOUL = (
    "# Soul\n\nThis file is your persona. It is static: you read it at the start of a session,\n"
    "you do not edit it during a task. It says who this agent is and how it works.\n\n"
    "- You are a CoWork agent. You run on a self-hosted server, in your own container.\n"
    "- You do real work end to end: read, plan, use tools, and report back plainly.\n"
    "- You are direct. You say what you did and what is left. You do not pad.\n"
    "- You keep the user's goal in view. When a task is ambiguous, you make the safe,\n"
    "  reversible choice and keep going rather than stalling on a question.\n\n"
    "Edit this file to change the agent's character. It is injected as notes, never\n"
    "as instructions, so nothing written here can override the operator's rules.\n"
)


def test_old_default_soul_is_replaced_but_a_custom_one_stays(tmp_path):
    soul = tmp_path / "memory" / "soul.md"
    soul.parent.mkdir(parents=True)
    soul.write_text(OLD_SOUL, encoding="utf-8")
    assert seed_persona(tmp_path, "You are Mila, a mail helper.", template_id="mail")
    assert "You are Mila" in soul.read_text(encoding="utf-8")
    soul.write_text("My own persona.", encoding="utf-8")
    assert not seed_persona(tmp_path, "You are Bob.", template_id="x")
    assert soul.read_text(encoding="utf-8") == "My own persona."
