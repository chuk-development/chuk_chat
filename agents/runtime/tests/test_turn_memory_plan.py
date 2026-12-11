"""CHAT-249 (audit item 21): the two background memory calls after a turn
are skipped when the turn's STRUCTURE shows nothing new (a tiny prompt and
no tool, a resend of the same prompt, a turn where the model stored its
facts itself). Never by what the text says."""

from __future__ import annotations

from types import SimpleNamespace

import pytest

from chuk_agents_runtime import runtime as rt
from chuk_agents_runtime.loop import StopReason, TurnRecord
from chuk_agents_runtime.runtime import _is_resend, turn_memory_plan


def test_a_tiny_prompt_without_tools_gets_no_memory_call():
    plan = turn_memory_plan("ok", ())
    assert (plan.retain, plan.notes, plan.reason) == (False, False, "no_new_content")


def test_the_same_tiny_prompt_with_tools_keeps_the_turn_extraction():
    plan = turn_memory_plan("ok", ("web_search",))
    assert plan.retain and plan.notes


def test_size_decides_not_words():
    # Any eight characters are "tiny"; a longer prompt is not, whatever it says.
    assert not turn_memory_plan("12345678", ()).retain
    assert turn_memory_plan("thanks, thanks, thanks", ()).retain


def test_a_turn_where_the_model_stored_facts_skips_the_turn_extraction():
    plan = turn_memory_plan("my birthday is on the 3rd of May", ("memory_add",))
    assert (plan.retain, plan.notes, plan.reason) == (False, True, "model_saved")


def test_a_resend_skips_notes_and_without_tools_the_turn_extraction():
    plan = turn_memory_plan("summarise the report again", (), resend=True)
    assert (plan.retain, plan.notes, plan.reason) == (False, False, "resend")
    plan = turn_memory_plan("summarise the report again", ("web_fetch",), resend=True)
    assert (plan.retain, plan.notes) == (True, False)


def _row(text, source=None):
    content = {"role": "user", "content": text}
    if source:
        content["source"] = source
    return {"role": "user", "content": content}


def test_resend_is_the_same_owner_text_twice():
    assert _is_resend([_row("Do X now"), _row("do  x now")], "Do X now")
    assert not _is_resend([_row("Do X"), _row("Do Y")], "Do Y")
    assert not _is_resend([_row("Do X")], "Do X")
    # A prompt that came from an automation is not the owner's resend.
    assert not _is_resend([_row("Do X"), _row("Do X", source="automation")], "Do X")


class FakeStore:
    def __init__(self, rows):
        self.rows = rows
        self.reads = 0

    def get_conversation(self, session_id):
        self.reads += 1
        return self.rows


@pytest.fixture
def hook(monkeypatch):
    calls = {"retain": 0, "notes": 0}

    class Memory:
        personal = SimpleNamespace(model=object())

        def observe_turn(self, *a, **k):
            calls["retain"] += 1

    def fake_notes(personal, model, rows_provider, user_message, *, session=None):
        rows_provider()
        calls["notes"] += 1

    # CHAT-279 removed the quoted-note call; the fake stays to prove it is
    # never made again.
    monkeypatch.setattr(rt, "observe_user_turn", fake_notes, raising=False)

    def run(prompt, tools=(), rows=()):
        store = FakeStore(list(rows))
        loop = SimpleNamespace(store=store)
        record = TurnRecord(
            session_key="s",
            session_id=1,
            user_message=prompt,
            final_answer="answer",
            reason=StopReason.FINISHED,
            tool_names=tuple(tools),
        )
        rt._observe_memory_turn(Memory(), loop, record)
        return dict(calls), store.reads

    return run


def test_hook_skips_both_calls_and_the_row_read_for_ok(hook):
    calls, reads = hook("ok")
    assert calls == {"retain": 0, "notes": 0} and reads == 0


def test_hook_runs_both_calls_for_a_new_prompt_and_reads_rows_once(hook):
    calls, reads = hook("I moved to Kiel last week", rows=[_row("I moved to Kiel last week")])
    # CHAT-279: only the backend retain; USER.md learns through the review.
    assert calls == {"retain": 1, "notes": 0} and reads == 1


def test_hook_skips_a_resend(hook):
    rows = [_row("rerun the import"), _row("rerun the import")]
    calls, _ = hook("rerun the import", rows=rows)
    assert calls == {"retain": 0, "notes": 0}
