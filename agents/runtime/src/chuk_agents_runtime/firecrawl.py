"""Optional, host-only Firecrawl Local renderer for web_fetch.

The agent cannot supply a service address, credentials, headers, or paid
options. An operator can authorize a cloud call for individual public URLs
when the loopback connection cannot be established. Once the service gets a
request, no response, refusal or timeout can send it to another provider.
"""

from __future__ import annotations

import json
import os
import stat
import threading
import time
import tomllib
from dataclasses import dataclass, field
from email.utils import parsedate_to_datetime
from pathlib import Path
from urllib.parse import urlsplit

import httpx

# Limit simultaneous headless tabs across all agents on this host.
_SLOTS = threading.BoundedSemaphore(2)
_LIMIT_LOCK = threading.Lock()
_LIMITS: dict[str, float] = {}
_CLOUD = "https://api.firecrawl.dev/v2/scrape"
_TIMEOUT = 30.0


class RenderError(Exception):
    """Fixed, safe-to-display error. Never echo a service body or exception."""


def rate_limited(host: str) -> bool:
    """Share target throttling across Sidekicks in this host process."""
    with _LIMIT_LOCK:
        return _LIMITS.get(host, 0) > time.monotonic()


def back_off(host: str, retry_after: str = "") -> None:
    """Honor both HTTP Retry-After forms. A missing hint means one minute."""
    wait = 60.0
    try:
        if retry_after.isdecimal():
            wait = float(int(retry_after))
        elif retry_after:
            wait = parsedate_to_datetime(retry_after).timestamp() - time.time()
    except (ValueError, TypeError, OSError, OverflowError):
        pass
    with _LIMIT_LOCK:
        if len(_LIMITS) >= 512 and host not in _LIMITS:
            del _LIMITS[min(_LIMITS, key=_LIMITS.get)]
        _LIMITS[host] = max(_LIMITS.get(host, 0), time.monotonic() + max(1.0, wait))


def _private_file(path: Path) -> str:
    """Only read small, private, owner-controlled configuration files."""
    try:
        info = path.lstat()
        if (
            not stat.S_ISREG(info.st_mode)
            or info.st_mode & 0o077
            or info.st_size > 64_000
            or (hasattr(os, "getuid") and info.st_uid != os.getuid())
        ):
            return ""
        return path.read_text(encoding="utf-8").strip()
    except (OSError, UnicodeError):
        return ""


def _token(value: object) -> bool:
    return (
        isinstance(value, str)
        and 24 <= len(value) <= 512
        and value.isascii()
        and all(32 < ord(c) < 127 for c in value)
    )


@dataclass(frozen=True)
class RenderedPage:
    url: str
    status: int
    title: str
    markdown: str
    renderer: str


@dataclass(frozen=True)
class Firecrawl:
    directory: Path
    port: int
    token: str = field(repr=False)

    @classmethod
    def from_env(cls) -> Firecrawl | None:
        directory = os.environ.get("AGENTS_FIRECRAWL_DIR", "").strip()
        if not directory:
            return None
        try:
            path = Path(directory).expanduser()
            port = int(os.environ.get("AGENTS_FIRECRAWL_PORT", "13002"))
        except (RuntimeError, ValueError):
            return None
        if not path.is_absolute() or not 1024 <= port <= 65535:
            return None
        token = _private_file(path / "token")
        return cls(path, port, token) if _token(token) else None

    def _cloud_key(self, url: str) -> str | None:
        # Positive authorization of the exact URL, never an entire domain.
        # Fragments, signed query strings and credentials do not belong here.
        parts = urlsplit(url)
        if (
            parts.scheme != "https"
            or parts.username is not None
            or parts.port not in (443, None)
            or "?" in url
            or "#" in url
        ):
            return None
        try:
            config = tomllib.loads(_private_file(self.directory / "cloud.toml"))
        except ValueError:
            return None
        key = config.get("api_key")
        allowed = config.get("allow_urls")
        if _token(key) and isinstance(allowed, list) and url in allowed:
            return key
        return None

    def scrape(
        self, url: str, *, max_bytes: int, transport: httpx.BaseTransport | None = None
    ) -> RenderedPage:
        """Only for a public HTML page already accepted by web_fetch."""
        parts = urlsplit(url)
        if (
            parts.scheme not in ("http", "https")
            or not parts.hostname
            or parts.username is not None
            or "\\" in url
            or len(url) > 8192
            or any(ord(char) < 32 for char in url)
        ):
            raise RenderError("Invalid rendering URL.")
        if rate_limited(parts.hostname):
            raise RenderError("The site is rate limited. Please wait.")
        if not _SLOTS.acquire(blocking=False):
            raise RenderError("The host renderer is busy.")
        try:
            with httpx.Client(
                transport=transport, follow_redirects=False, trust_env=False, timeout=_TIMEOUT + 3
            ) as client:
                try:
                    return _scrape(client, self.port, self.token, url, max_bytes)
                except (httpx.ConnectError, httpx.ConnectTimeout):
                    key = self._cloud_key(url)
                    if key is None:
                        raise RenderError("The host renderer is unavailable.") from None
                    return _scrape(client, None, key, url, max_bytes)
        except (httpx.HTTPError, ValueError, RecursionError):
            raise RenderError("The page could not be rendered.") from None
        finally:
            _SLOTS.release()


def _scrape(
    client: httpx.Client, port: int | None, token: str, url: str, max_bytes: int
) -> RenderedPage:
    body = {
        "url": url.partition("#")[0],
        "formats": ["markdown"],
        "onlyMainContent": True,
        "timeout": int(_TIMEOUT * 1000),
    }
    if port is None:
        # Explicit fallback only. No indexing or automatic proxy escalation.
        body.update(storeInCache=False, proxy="basic")
    endpoint = _CLOUD if port is None else f"http://127.0.0.1:{port}/v2/scrape"
    with client.stream(
        "POST",
        endpoint,
        json=body,
        headers={"Authorization": f"Bearer {token}", "Accept-Encoding": "identity"},
    ) as response:
        if response.status_code == 429:
            back_off(urlsplit(url).hostname or "", response.headers.get("retry-after", ""))
        if response.status_code != 200:
            raise RenderError(f"Renderer returned HTTP {response.status_code}. Do not retry.")
        raw = bytearray()
        for chunk in response.iter_bytes():
            if len(raw) + len(chunk) > max_bytes:
                raise RenderError("The rendered page exceeds the byte limit.")
            raw.extend(chunk)
    result = json.loads(raw)
    if not isinstance(result, dict) or result.get("success") is not True:
        raise RenderError("The renderer did not return a page.")
    data = result.get("data")
    if not isinstance(data, dict) or data.get("blocked") or result.get("blocked"):
        raise RenderError("The page could not be read. Do not retry.")
    meta = data.get("metadata")
    if not isinstance(meta, dict):
        raise RenderError("Missing renderer metadata.")
    status = meta.get("statusCode")
    if status == 429:
        back_off(urlsplit(url).hostname or "")
    text = data.get("markdown")
    final_url = meta.get("url") or url
    mime = str(meta.get("contentType") or "text/html").split(";", 1)[0].strip().lower()
    if not isinstance(status, int) or not 200 <= status < 300 or meta.get("blocked"):
        raise RenderError("The site refused or failed the request. Do not retry.")
    if (
        mime not in ("text/html", "application/xhtml+xml")
        or not isinstance(final_url, str)
        or len(final_url) > 8192
    ):
        raise RenderError("The rendered response is not an HTML page.")
    if not isinstance(text, str) or not text.strip():
        raise RenderError("The rendered page has no readable text.")
    title = meta.get("title")
    return RenderedPage(
        final_url,
        status,
        title[:200] if isinstance(title, str) else "",
        text,
        "firecrawl-local" if port is not None else "firecrawl-cloud",
    )
