"""The agent changes its own look (``set_appearance``, CHAT-303).

The user chats with a sidekick and says "be the round one" or "use this
picture as your face". The agent changes it at once, in the open chat:

- ``style``: ``round`` (the round figure) or ``square`` (the cube, the
  default). The app keeps it per agent (``AgentProfile.round``).
- ``picture_path``: an image file in the agent's workspace (one it was sent,
  downloaded or generated). It replaces the figure, like a picture the user
  set in the app.
- ``clear_picture``: back to the figure.

The executor binds a backend to the run's own agent id, so a model can only
ever change itself (like ``rename_self``). The backend reads and checks the
picture (:func:`load_picture`) and pushes one ``agent_appearance`` frame to
every attached app (docs/WIRE_CONTRACT.md, "Agent appearance").
"""

from __future__ import annotations

import io
from pathlib import Path
from typing import Any, Protocol

from .registry import ToolRegistry

STYLE_ROUND = "round"
STYLE_SQUARE = "square"
STYLES = (STYLE_ROUND, STYLE_SQUARE)

#: The largest file the tool reads at all.
MAX_SOURCE_BYTES = 20 * 1024 * 1024
#: The largest picture that goes on the wire. A bigger one is scaled down
#: (Pillow) or refused (no Pillow).
MAX_PICTURE_BYTES = 512 * 1024
#: The longest side of the picture on the wire. A face is drawn small.
MAX_PICTURE_SIDE = 512

SET_APPEARANCE_SCHEMA = {
    "type": "object",
    "description": (
        "Change how YOU look in the app, at once: your figure (round or "
        "square) and/or your profile picture. Call it when the user tells "
        "you to, e.g. 'be the round one', 'use this image as your picture'. "
        "The picture must be a PNG or JPEG file in your workspace: one the "
        "user sent, one you downloaded, or one you made."
    ),
    "properties": {
        "style": {
            "type": "string",
            "enum": list(STYLES),
            "description": "round = the round figure, square = the cube.",
        },
        "picture_path": {
            "type": "string",
            "description": "Path of a PNG or JPEG file in your workspace to use as your picture.",
        },
        "clear_picture": {
            "type": "boolean",
            "description": "true = remove your picture and show the figure again.",
        },
    },
}

PROMPT_SECTION = "\n".join(
    [
        "# Your look",
        "",
        "- When the user tells you to change how you look (round or square "
        "figure, a profile picture, no picture), do it at once with "
        "`set_appearance`. A direct order from the user is enough; do not "
        "ask back.",
    ]
)


class AppearanceBackend(Protocol):
    """What the executor binds to one agent."""

    def apply(self, *, round: bool | None, picture: Any, clear_picture: bool) -> dict:
        """Push the change; ``picture`` is ``(mime, bytes)`` or ``None``.
        ``{"ok": True, "pushed": bool}`` or ``{"ok": False, "error": ...}``."""

    def resolve(self, path: str) -> Path | None:
        """The host path of a workspace file, or ``None`` when it is outside
        the agent's workspace."""


class PictureError(ValueError):
    """A picture the tool cannot use, with the reason the model reads."""


def _sniff(data: bytes) -> str | None:
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    return None


def load_picture(path: Path) -> tuple[str, bytes]:
    """``(mime, bytes)`` of a picture fit for the wire, or
    :class:`PictureError`. Only PNG and JPEG, decided by the file's bytes,
    never its name. With Pillow a large picture is scaled to
    :data:`MAX_PICTURE_SIDE`; without it a picture over
    :data:`MAX_PICTURE_BYTES` is refused."""
    try:
        size = path.stat().st_size
    except OSError:
        raise PictureError("the file does not exist") from None
    if not path.is_file():
        raise PictureError("not a file")
    if size > MAX_SOURCE_BYTES:
        raise PictureError(f"the file is larger than {MAX_SOURCE_BYTES // (1024 * 1024)} MB")
    data = path.read_bytes()
    mime = _sniff(data)
    if mime is None:
        raise PictureError("the file is not a PNG or JPEG image")
    try:
        from PIL import Image  # type: ignore[import-not-found]
    except Exception:  # noqa: BLE001 — no Pillow: the bytes as they are
        if len(data) > MAX_PICTURE_BYTES:
            raise PictureError(
                f"the picture is larger than {MAX_PICTURE_BYTES // 1024} KB; make a smaller one"
            ) from None
        return mime, data
    try:
        with Image.open(io.BytesIO(data)) as image:
            image.load()
            if max(image.size) <= MAX_PICTURE_SIDE and len(data) <= MAX_PICTURE_BYTES:
                return mime, data
            image.thumbnail((MAX_PICTURE_SIDE, MAX_PICTURE_SIDE))
            out = io.BytesIO()
            if image.mode in ("RGBA", "LA", "P"):
                image.save(out, format="PNG", optimize=True)
                mime = "image/png"
            else:
                image.convert("RGB").save(out, format="JPEG", quality=88)
                mime = "image/jpeg"
    except Exception:  # noqa: BLE001 — a broken image is the model's to fix
        raise PictureError("the image could not be read") from None
    small = out.getvalue()
    if len(small) > MAX_PICTURE_BYTES:
        raise PictureError(f"the picture is larger than {MAX_PICTURE_BYTES // 1024} KB")
    return mime, small


def make_set_appearance_handler(backend: AppearanceBackend):
    def set_appearance(
        style: Any = None, picture_path: Any = None, clear_picture: Any = None
    ) -> dict:
        round_: bool | None = None
        if style is not None and style != "":
            if style not in STYLES:
                return {"ok": False, "error": "style must be 'round' or 'square'"}
            round_ = style == STYLE_ROUND
        clear = clear_picture is True
        picture = None
        if isinstance(picture_path, str) and picture_path.strip():
            if clear:
                return {"ok": False, "error": "give picture_path or clear_picture, not both"}
            path = backend.resolve(picture_path.strip())
            if path is None:
                return {"ok": False, "error": "the picture must be a file in your workspace"}
            try:
                picture = load_picture(path)
            except PictureError as exc:
                return {"ok": False, "error": str(exc)}
        if round_ is None and picture is None and not clear:
            return {"ok": False, "error": "nothing to change: give style, picture_path or clear_picture"}
        result = backend.apply(round=round_, picture=picture, clear_picture=clear)
        if not isinstance(result, dict) or not result.get("ok"):
            message = result.get("error") if isinstance(result, dict) else None
            return {"ok": False, "error": str(message or "the change could not be sent")}
        if not result.get("pushed"):
            return {
                "ok": False,
                "error": "the app is not connected right now; nothing changed. Try again when the user has the app open.",
            }
        return {"ok": True, "note": "The user sees your new look now."}

    return set_appearance


def register_appearance_tools(registry: ToolRegistry, backend: AppearanceBackend | None) -> list[str]:
    """Register ``set_appearance`` for one bound agent. ``None`` (no host, a
    room, a child run) registers nothing."""
    if backend is None or registry.has("set_appearance"):
        return []
    registry.register("set_appearance", SET_APPEARANCE_SCHEMA, make_set_appearance_handler(backend))
    return ["set_appearance"]
