"""PersonalMemory.import_reviewed (CHAT-267, Sidekick import)."""

from __future__ import annotations


def test_import_reviewed_needs_no_quote_and_marks_the_source(tmp_path):
    from chuk_agents_runtime.personal_memory import SOURCE_IMPORT, PersonalMemory

    memory = PersonalMemory(tmp_path)
    out = memory.import_reviewed(
        notes=["The user likes tea."],
        profile="The user lives in Kiel.",
        standing_orders="Answer in German.",
        origin="ChatGPT",
    )
    assert out["notes_added"] == 1
    assert memory.section("standing_orders") == "Answer in German."
    note = memory.notes()[0]
    assert note["source"] == SOURCE_IMPORT
    assert "ChatGPT" in note["quote"]


def test_imported_notes_outlive_automatic_ones_at_the_cap(tmp_path):
    from chuk_agents_runtime import personal_memory as pm

    memory = pm.PersonalMemory(tmp_path)
    memory.import_reviewed(notes=["The user likes tea."])
    for i in range(pm.MAX_ACTIVE_NOTES):
        memory._add_note(f"automatic fact {i}", "q", source=pm.SOURCE_TURN)
    texts = [n["text"] for n in memory.notes(limit=500)]
    assert "The user likes tea." in texts
