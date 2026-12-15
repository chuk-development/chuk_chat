"""The agent's own look (CHAT-303, ``set_appearance``): style and picture
are checked before the backend sees them, only PNG/JPEG from the workspace,
a large picture is scaled down, and nothing changes without a reader."""

from __future__ import annotations

import io
from pathlib import Path

from chuk_agents_runtime import MockModelClient, build_runtime, tool_call_response
from chuk_agents_runtime.agent_appearance import (
    MAX_PICTURE_SIDE,
    PictureError,
    load_picture,
    make_set_appearance_handler,
)
from chuk_agents_runtime.agent_naming import naming_prompt_section


class _Backend:
    def __init__(self, root: Path, pushed: bool = True) -> None:
        self.root = root
        self.pushed = pushed
        self.applied: list[dict] = []

    def resolve(self, path: str):
        candidate = (self.root / path).resolve()
        return candidate if self.root.resolve() in candidate.parents else None

    def apply(self, *, round, picture, clear_picture):
        self.applied.append({"round": round, "picture": picture, "clear": clear_picture})
        return {"ok": True, "pushed": self.pushed}


def _png(path: Path, side: int = 8) -> Path:
    from PIL import Image

    Image.new("RGBA", (side, side), (255, 0, 0, 255)).save(path, format="PNG")
    return path


def test_style_only(tmp_path):
    backend = _Backend(tmp_path)
    out = make_set_appearance_handler(backend)(style="round")
    assert out["ok"] is True
    assert backend.applied == [{"round": True, "picture": None, "clear": False}]
    make_set_appearance_handler(backend)(style="square", clear_picture=True)
    assert backend.applied[-1] == {"round": False, "picture": None, "clear": True}


def test_bad_calls_never_reach_the_backend(tmp_path):
    backend = _Backend(tmp_path)
    handler = make_set_appearance_handler(backend)
    assert handler()["ok"] is False
    assert handler(style="triangle")["ok"] is False
    assert handler(picture_path="../outside.png")["ok"] is False
    (tmp_path / "x.svg").write_text("<svg/>")
    assert "PNG or JPEG" in handler(picture_path="x.svg")["error"]
    _png(tmp_path / "a.png")
    assert handler(picture_path="a.png", clear_picture=True)["ok"] is False
    assert backend.applied == []


def test_a_picture_from_the_workspace(tmp_path):
    backend = _Backend(tmp_path)
    _png(tmp_path / "face.png")
    out = make_set_appearance_handler(backend)(picture_path="face.png")
    assert out["ok"] is True
    mime, data = backend.applied[0]["picture"]
    assert mime == "image/png" and data.startswith(b"\x89PNG")


def test_a_large_picture_is_scaled_down(tmp_path):
    from PIL import Image

    mime, data = load_picture(_png(tmp_path / "big.png", side=2000))
    with Image.open(io.BytesIO(data)) as image:
        assert max(image.size) == MAX_PICTURE_SIDE
    try:
        load_picture(tmp_path / "missing.png")
    except PictureError:
        pass
    else:
        raise AssertionError("a missing file was read")


def test_no_app_no_change(tmp_path):
    backend = _Backend(tmp_path, pushed=False)
    out = make_set_appearance_handler(backend)(style="round")
    assert out["ok"] is False and "not connected" in out["error"]


def test_a_direct_order_to_rename_is_agreement():
    section = naming_prompt_section("Mail")
    assert "nenn dich X" in section
    assert "do not ask back" in section


def test_runtime_registers_the_tool_and_the_prompt_section(tmp_path):
    backend = _Backend(tmp_path)
    model = MockModelClient([tool_call_response(("set_appearance", {"style": "round"})), "done"])
    loop = build_runtime(
        model,
        db_path=str(tmp_path / "state.db"),
        workspace=str(tmp_path / "ws"),
        agent_appearance=backend,
        enable_memory=False,
        enable_mcp=False,
        enable_browser=False,
    )
    loop.run("local:qa:1:1", "be the round one")
    assert backend.applied and backend.applied[0]["round"] is True
    assert "# Your look" in model.calls[0][0]["content"]
