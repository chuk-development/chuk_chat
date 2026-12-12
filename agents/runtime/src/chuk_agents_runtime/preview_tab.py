"""Request a tab in the reader's visible desktop thread.

The normal native tool frame already has the authenticated thread, run and
arguments. Only a successful invocation marks it as actionable in `_ui`.
That marker never reaches the model or the replay store. There is no local
browser here and no confirmation that a reader accepted the request.
"""

from __future__ import annotations

import re
from urllib.parse import urlsplit

from .registry import ToolRegistry

_TAB_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,63}")
_UNSAFE = re.compile(r"[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]")
_LINKS = ("url", "image", "pdf")
_MAX_HTML = 256 * 1024

PREVIEW_TAB_SCHEMA = {
    "type": "object",
    "description": (
        "Request a temporary tab in this chat's desktop side pane. Open one "
        "per source with your own short tab_id. Use switch or close with "
        "only a tab_id you opened in this thread. For image, pdf or url "
        "give a direct public HTTP(S) URL. The reader decides whether to "
        "load it. For html give self-contained HTML. For browser show the "
        "current Sidekick browser after browser_navigate, including private "
        "development servers. This does not control Playwright or confirm "
        "display. Include the source or deliverable in your answer too."
    ),
    "properties": {
        "action": {"type": "string", "enum": ["open", "switch", "close"]},
        "tab_id": {"type": "string", "pattern": f"^{_TAB_ID.pattern}$"},
        "kind": {"type": "string", "enum": [*_LINKS, "html", "browser"]},
        "title": {"type": "string", "maxLength": 120},
        "url": {"type": "string", "maxLength": 4096},
        "html": {"type": "string", "maxLength": _MAX_HTML},
    },
    "additionalProperties": False,
    "required": ["action", "tab_id"],
}


def _web_address(url: str | None) -> bool:
    # Syntax only. No DNS or network access before the reader's decision.
    if not isinstance(url, str) or len(url) > 4096 or _UNSAFE.search(url):
        return False
    if "\\" in url or any(c.isspace() for c in url):
        return False
    try:
        parts = urlsplit(url)
        host = (parts.hostname or "").rstrip(".")
        return (
            parts.scheme in ("https", "http")
            and bool(host)
            and "%" not in host
            and "@" not in parts.netloc
            and parts.port != 0
            and host not in ("localhost", "::1", "0.0.0.0")
            and not host.startswith("127.")
        )
    except ValueError:
        return False


def register_preview_tab(registry: ToolRegistry, *, online: bool) -> None:
    def request(
        action: str,
        tab_id: str,
        kind: str | None = None,
        title: str | None = None,
        url: str | None = None,
        html: str | None = None,
    ) -> dict:
        if not isinstance(tab_id, str) or not _TAB_ID.fullmatch(tab_id):
            return {"error": "Use a short alphanumeric tab_id with optional - or _."}
        if title is not None and (
            not isinstance(title, str) or len(title) > 120 or _UNSAFE.search(title)
        ):
            return {"error": "Use a one-line tab title up to 120 characters."}
        if action in ("switch", "close"):
            if any(field is not None for field in (kind, title, url, html)):
                return {"error": "Only action and tab_id are needed to switch or close."}
        elif action != "open":
            return {"error": "Use open, switch or close."}
        elif kind in _LINKS:
            if not online:
                return {"error": "Network access is off."}
            if html is not None or not _web_address(url):
                return {"error": "Use a direct HTTP(S) URL. Show local projects with kind browser."}
        elif kind == "html":
            if url is not None or not isinstance(html, str) or not html.strip() or len(html) > _MAX_HTML:
                return {"error": "Provide self-contained HTML up to 256 Ki characters."}
        elif kind != "browser" or url is not None or html is not None:
            return {"error": "Open image, pdf, url, html or the current browser (no payload)."}
        return {
            "requested": action,
            "tab_id": tab_id,
            "display_confirmed": False,
            "_ui": {"preview_tab": True},
        }

    registry.register("preview_tab", PREVIEW_TAB_SCHEMA, request, deferrable=True)
