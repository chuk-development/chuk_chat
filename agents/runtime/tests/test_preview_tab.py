"""A preview is only a request to the current desktop reader."""

import pytest

from chuk_agents_runtime.preview_tab import register_preview_tab
from chuk_agents_runtime.prompt import BASE_INSTRUCTIONS, _bullet, upgrade_research_instructions
from chuk_agents_runtime.registry import ToolRegistry
from chuk_agents_runtime.tool_search import apply_tool_search


@pytest.fixture
def registry():
    tools = ToolRegistry()
    register_preview_tab(tools, online=True)
    apply_tool_search(tools)
    return tools


@pytest.mark.parametrize(
    "fields",
    [
        {"action": "open", "kind": "pdf", "url": "https://example.test/a.pdf"},
        {"action": "open", "kind": "image", "url": "https://example.test/a.jpg"},
        {"action": "open", "kind": "url", "url": "http://example.test", "title": "Source"},
        {"action": "open", "kind": "html", "html": "<p>Example</p>"},
        {"action": "open", "kind": "browser"},
        {"action": "switch"},
        {"action": "close"},
    ],
)
def test_preview_is_deferred_and_requests_only(registry, fields):
    assert registry.is_deferred("preview_tab")
    assert not registry.is_concurrency_safe("preview_tab")
    result = registry.dispatch("preview_tab", {"tab_id": "source-1", **fields})
    assert result == {
        "requested": fields["action"],
        "tab_id": "source-1",
        "display_confirmed": False,
        "_ui": {"preview_tab": True},
    }


@pytest.mark.parametrize(
    "fields",
    [
        {"action": "rename"},
        {"kind": "unknown"},
        {"kind": "url", "url": "http://localhost:3000"},
        {"kind": "url", "url": "https://example.test:0"},
        {"kind": "url", "url": "file:///etc/hosts"},
        {"kind": "image", "url": "https://name:secret@example.test/a.jpg"},
        {"kind": "pdf", "url": "https://example.test\n/a.pdf"},
        {"kind": "pdf", "url": "https://[bad"},
        {"kind": "url", "url": "https://example.test", "html": "<script/>"},
        {"kind": "html", "html": " "},
        {"kind": "html", "html": "x" * (256 * 1024 + 1)},
        {"kind": "browser", "url": "https://example.test"},
        {"kind": "browser", "title": "\u202eSensitive"},
        {"kind": "browser", "tab_id": "../thread"},
        {"action": "switch", "tab_id": ""},
        {"action": "close", "kind": "pdf"},
        {"action": "close", "thread": "other"},
    ],
)
def test_invalid_command_has_no_live_marker(registry, fields):
    result = registry.dispatch("preview_tab", {"action": "open", "tab_id": "source", **fields})
    assert "error" in result and "_ui" not in result


def test_offline_policy_permits_local_html_but_no_link():
    registry = ToolRegistry()
    register_preview_tab(registry, online=False)
    args = {"action": "open", "tab_id": "a"}
    link = {"kind": "image", "url": "https://example.test/a.jpg"}
    assert "error" in registry.dispatch("preview_tab", {**args, **link})
    assert "_ui" in registry.dispatch("preview_tab", {**args, "kind": "html", "html": "<p>a</p>"})


def test_existing_prompt_gets_the_tab_hint_once():
    hint = _bullet("- To show an image,", "- If search or browser tools are unavailable")
    old = BASE_INSTRUCTIONS.replace(hint, "")
    assert upgrade_research_instructions(old) == BASE_INSTRUCTIONS
    assert upgrade_research_instructions(BASE_INSTRUCTIONS) == BASE_INSTRUCTIONS
