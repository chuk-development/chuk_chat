"""The answer check (CHAT-302)."""

from __future__ import annotations

import json

from chuk_agents_runtime import prompt
from chuk_agents_runtime.answer_check import (
    AnswerCheck,
    CheckVerdict,
    _parse,
    build_messages,
    is_web_task,
    make_answer_check,
    nudge_text,
    run_log,
)


class _Client:
    def __init__(self, text):
        self.text = text
        self.seen = None

    def complete(self, messages):
        self.seen = messages
        return self.text


def _rows():
    return [
        {"role": "user", "content": "old task"},
        {"role": "assistant", "content": "old answer"},
        {"role": "user", "content": "wo gibt es gerde goser mercie packunge in kiel gunstig"},
        {"role": "user", "content": "[clock] Now ...", "source": "time"},
        {
            "role": "assistant",
            "tool_calls": [
                {"function": {"name": "web_search", "arguments": json.dumps({"query": "Merci Kiel"})}}
            ],
        },
        {
            "role": "tool",
            "name": "web_search",
            "content": {"ok": True, "query": "Merci Kiel", "results": [{"title": "Merci 250 g"}]},
        },
        {"role": "user", "content": "Merci, ist dir klar?", "steered": True},
        {"role": "user", "content": "[runtime] Only 10 steps are left for this task."},
    ]


def test_run_log_takes_the_newest_task_and_its_steers():
    request, later, log = run_log(_rows())
    assert request.startswith("wo gibt es gerde")
    assert later == ["Merci, ist dir klar?"]
    assert "call web_search" in log and "Merci Kiel" in log
    assert "result web_search: ok" in log


def test_parse_reads_list_reasons_and_intent():
    text = '{"verdict": "continue", "intent": "big Merci packs", "reason": ["check Citti", "no 250 g"]}'
    assert _parse(text) == ("continue", "check Citti; no 250 g", "big Merci packs")
    assert _parse("no json") is None


def test_check_refuses_and_counts():
    client = _Client('{"verdict": "continue", "intent": "x", "reason": "read the flyer"}')
    check = AnswerCheck(client)
    verdict = check.check(_rows(), "Netto 250 g 2,79", elapsed_s=40)
    assert verdict.refuses and verdict.reason == "read the flyer" and verdict.round == 1
    body = client.seen[1]["content"]
    assert "Draft answer:" in body and "Netto 250 g" in body and "Later messages" in body


def test_check_fails_open():
    class Broken:
        def complete(self, messages):
            raise RuntimeError("down")

    verdict = AnswerCheck(Broken()).check(_rows(), "draft", elapsed_s=1)
    assert verdict.verdict == "error" and not verdict.refuses
    assert AnswerCheck(_Client("garbage")).check(_rows(), "draft", elapsed_s=1).verdict == "error"


def test_limits():
    check = AnswerCheck(_Client(""))
    assert check.may_refuse(steps_left=10, elapsed_s=10)
    assert not check.may_refuse(steps_left=2, elapsed_s=10)
    assert not check.may_refuse(steps_left=10, elapsed_s=10_000)
    check.rounds = check.max_rounds
    assert not check.may_refuse(steps_left=10, elapsed_s=10)
    check.reset()
    assert check.rounds == 0


def test_web_task_and_switch(monkeypatch):
    assert is_web_task(["send_message", "web_fetch"])
    assert is_web_task(["mcp__playwright__browser_navigate"])
    assert not is_web_task(["read_file", "run_command"])
    monkeypatch.setenv("AGENTS_ANSWER_CHECK", "0")
    assert make_answer_check(_Client("")) is None
    monkeypatch.delenv("AGENTS_ANSWER_CHECK")
    assert make_answer_check(_Client("")) is not None


def test_nudge_and_message_size():
    text = nudge_text(CheckVerdict("continue", "read the flyer", "big packs"), 1, 2)
    assert text.startswith("<answer_check>") and "read the flyer" in text and "big packs" in text
    msgs = build_messages("q", [], "x" * 50_000, "draft", elapsed_s=5, limit=18_000)
    assert len(msgs[1]["content"]) < 20_000


def test_best_result_section_reaches_old_prompts():
    base = prompt.BASE_INSTRUCTIONS
    start = base.index("\n# The best result\n")
    end = base.index("\n# How you talk to the user\n")
    old = (base[:start] + base[end:]).replace(prompt.new_skill_tail, prompt.old_skill_tail)
    upgraded = prompt.upgrade_research_instructions(old)
    assert "\n# The best result\n" in upgraded
    assert "`shopping` skill" in upgraded
    assert upgraded == prompt.upgrade_research_instructions(base)
