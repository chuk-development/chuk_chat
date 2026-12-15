"""New sidekicks on the user's word (CHAT-303, ``create_sidekicks``): the
batch is checked before the backend sees it, a "no" comes back as a clear
refusal, and the prompt says sidekick = bot = agent."""

from __future__ import annotations

from chuk_agents_runtime import MockModelClient, build_runtime, tool_call_response
from chuk_agents_runtime.registry import ToolRegistry
from chuk_agents_runtime.sidekick_create import (
    MAX_SIDEKICKS,
    PROMPT_SECTION,
    clean_sidekicks,
    make_create_sidekicks_handler,
    register_sidekick_tools,
)


class _Backend:
    def __init__(self, answer: dict | None = None) -> None:
        self.calls: list[tuple[list[dict], str]] = []
        self.answer = answer or {"ok": True, "created": [{"agent_id": "local:QA:0:1", "name": "QA"}]}

    def create(self, sidekicks, reason):
        self.calls.append((sidekicks, reason))
        return self.answer


def _bot(name: str = "QA", **extra) -> dict:
    return {"name": name, "role": "Finds bugs", "persona": "You are a QA tester.", **extra}


def test_clean_sidekicks_folds_names_and_keeps_the_task():
    out = clean_sidekicks([_bot("  Concept \n Art ", first_task="  Sketch the hero  ")])
    assert out == [
        {
            "name": "Concept Art",
            "role": "Finds bugs",
            "persona": "You are a QA tester.",
            "first_task": "Sketch the hero",
        }
    ]
    assert "first_task" not in clean_sidekicks([_bot(first_task="  ")])[0]


def test_clean_sidekicks_refuses_bad_batches():
    for raw in (None, [], "QA", [_bot()] * (MAX_SIDEKICKS + 1), [42]):
        try:
            clean_sidekicks(raw)
        except ValueError:
            continue
        raise AssertionError(f"accepted {raw!r}")
    for bad in (
        _bot(name=""),
        {"name": "QA", "role": "x"},
        _bot(persona="x" * 4001),
        _bot(name="x" * 81),
    ):
        try:
            clean_sidekicks([bad])
        except ValueError:
            continue
        raise AssertionError(f"accepted {bad!r}")


def test_a_name_twice_is_refused():
    try:
        clean_sidekicks([_bot("QA"), _bot("qa")])
    except ValueError as exc:
        assert "twice" in str(exc)
    else:
        raise AssertionError("two bots with one name")


def test_handler_forwards_the_whole_batch_once():
    backend = _Backend()
    handler = make_create_sidekicks_handler(backend)
    out = handler(sidekicks=[_bot("QA"), _bot("Sound")], reason=" five hires ")
    assert out["ok"] is True
    assert len(backend.calls) == 1
    batch, reason = backend.calls[0]
    assert [b["name"] for b in batch] == ["QA", "Sound"]
    assert reason == "five hires"


def test_a_bad_batch_never_reaches_the_backend():
    backend = _Backend()
    out = make_create_sidekicks_handler(backend)(sidekicks=[])
    assert out["ok"] is False and backend.calls == []


def test_a_no_is_a_clear_refusal():
    backend = _Backend({"ok": False, "denied": True})
    out = make_create_sidekicks_handler(backend)(sidekicks=[_bot()])
    assert out["ok"] is False and out["denied"] is True
    assert "said no" in out["note"]


def test_register_only_with_a_backend_and_without_the_general_timeout():
    registry = ToolRegistry()
    assert register_sidekick_tools(registry, None) == []
    assert not registry.has("create_sidekicks")
    assert register_sidekick_tools(registry, _Backend()) == ["create_sidekicks"]
    # It waits for the user's answer, like ask_user.
    assert registry.timeout_for("create_sidekicks") is None


def test_prompt_section_says_the_words_mean_the_same():
    assert "Sidekick, bot and agent mean the same thing" in PROMPT_SECTION
    assert "ONCE" in PROMPT_SECTION


def test_runtime_registers_the_tool_and_the_prompt_section(tmp_path):
    backend = _Backend()
    model = MockModelClient(
        [tool_call_response(("create_sidekicks", {"sidekicks": [_bot()], "reason": "r"})), "done"]
    )
    loop = build_runtime(
        model,
        db_path=str(tmp_path / "state.db"),
        workspace=str(tmp_path / "ws"),
        sidekicks=backend,
        enable_memory=False,
        enable_mcp=False,
        enable_browser=False,
    )
    loop.run("local:lead:1:1", "make me a QA bot")
    assert len(backend.calls) == 1
    system = model.calls[0][0]
    assert "# Creating sidekicks" in system["content"]


def test_runtime_without_a_backend_has_no_tool_and_no_section(tmp_path):
    model = MockModelClient(["done"])
    loop = build_runtime(
        model,
        db_path=str(tmp_path / "state.db"),
        workspace=str(tmp_path / "ws"),
        enable_memory=False,
        enable_mcp=False,
        enable_browser=False,
    )
    loop.run("default", "hi")
    assert "create_sidekicks" not in loop.registry.names()
    assert "# Creating sidekicks" not in model.calls[0][0]["content"]
