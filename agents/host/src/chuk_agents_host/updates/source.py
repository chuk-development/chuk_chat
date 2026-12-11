"""Where host releases come from: the GitHub Releases of the repository
(CHAT-263, docs/agents/HOST_UPDATES.md).

GitHub is only the shelf. Everything taken from it is checked against the
pinned keys before it is used, so a compromised GitHub account can at worst
withhold an update, never install one. The repository and the download
prefix are fixed here: the app, the relay and api_server never send a URL.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

from .release import (
    MANIFEST_NAME,
    SIGNATURE_NAME,
    TAG_PREFIX,
    ReleaseError,
    Version,
    tarball_name,
)

REPO = "chuk-development/chuk_chat"
RELEASES_API = f"https://api.github.com/repos/{REPO}/releases?per_page=50"
DOWNLOAD_PREFIX = f"https://github.com/{REPO}/releases/download/"
#: Every request and every redirect hop must go to one of these, over https.
ALLOWED_HOSTS = frozenset({
    "api.github.com",
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
})
MAX_LISTING_BYTES = 2 * 1024 * 1024
#: A plain browser header: no project, tool or account name goes out.
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
)


@dataclass(frozen=True)
class Candidate:
    """A published release that has all three assets, signature included.
    Nothing here is trusted yet."""

    version: Version
    tag: str
    manifest_url: str
    signature_url: str
    tarball_url: str


class ReleaseSource(Protocol):
    def candidates(self) -> list[Candidate]: ...

    def fetch_small(self, url: str, limit: int) -> bytes: ...

    def fetch_file(self, url: str, dest: Path, limit: int) -> None: ...


def candidates_from_listing(listing: object) -> list[Candidate]:
    """Every ``host-v*`` release with manifest, signature and tarball, newest
    first. Drafts are skipped; prereleases count (CI publishes host releases
    as prereleases so they never become the app's "latest")."""
    out: list[Candidate] = []
    if not isinstance(listing, list):
        return out
    for rel in listing:
        if not isinstance(rel, dict) or rel.get("draft"):
            continue
        tag = rel.get("tag_name")
        if not isinstance(tag, str) or not tag.startswith(TAG_PREFIX):
            continue
        try:
            version = Version.parse(tag[len(TAG_PREFIX):])
        except ReleaseError:
            continue
        urls: dict[str, str] = {}
        for asset in rel.get("assets") or []:
            if not isinstance(asset, dict):
                continue
            name, url = asset.get("name"), asset.get("browser_download_url")
            if isinstance(name, str) and isinstance(url, str) and url == f"{DOWNLOAD_PREFIX}{tag}/{name}":
                urls[name] = url
        wanted = (MANIFEST_NAME, SIGNATURE_NAME, tarball_name(version))
        if all(n in urls for n in wanted):
            out.append(Candidate(version, tag, *(urls[n] for n in wanted)))
    out.sort(key=lambda c: c.version, reverse=True)
    return out


class GitHubReleaseSource:
    """The real shelf, over httpx."""

    def __init__(self, *, timeout: float = 60.0, transport=None) -> None:
        self._timeout = timeout
        self._transport = transport  # tests only

    def _client(self):
        import httpx

        return httpx.Client(
            timeout=self._timeout,
            follow_redirects=True,
            max_redirects=5,
            headers={"User-Agent": USER_AGENT, "Accept": "application/vnd.github+json"},
            event_hooks={"request": [_check_request]},
            trust_env=False,
            transport=self._transport,
        )

    def candidates(self) -> list[Candidate]:
        import json

        with self._client() as client, client.stream("GET", RELEASES_API) as resp:
            resp.raise_for_status()
            data = bytearray()
            for chunk in resp.iter_bytes():
                data += chunk
                if len(data) > MAX_LISTING_BYTES:
                    raise ReleaseError("release list is larger than allowed")
        try:
            return candidates_from_listing(json.loads(bytes(data)))
        except ValueError:
            raise ReleaseError("release list is not JSON") from None

    def fetch_small(self, url: str, limit: int) -> bytes:
        _check_url(url)
        with self._client() as client, client.stream("GET", url) as resp:
            resp.raise_for_status()
            data = bytearray()
            for chunk in resp.iter_bytes():
                data += chunk
                if len(data) > limit:
                    raise ReleaseError("release asset is larger than allowed")
            return bytes(data)

    def fetch_file(self, url: str, dest: Path, limit: int) -> None:
        _check_url(url)
        tmp = dest.with_name(dest.name + ".part")
        written = 0
        with self._client() as client, client.stream("GET", url) as resp:
            resp.raise_for_status()
            with open(tmp, "wb") as out:
                for chunk in resp.iter_bytes():
                    written += len(chunk)
                    if written > limit:
                        raise ReleaseError("release asset is larger than allowed")
                    out.write(chunk)
        os.replace(tmp, dest)


def check_hop(url) -> None:
    """https and a GitHub host, for the first request and every redirect."""
    scheme = getattr(url, "scheme", None)
    host = getattr(url, "host", None)
    if scheme is None:
        from urllib.parse import urlsplit

        parts = urlsplit(str(url))
        scheme, host = parts.scheme, parts.hostname
    if scheme != "https" or host not in ALLOWED_HOSTS:
        raise ReleaseError(f"refusing to fetch from {scheme}://{host}")


def _check_request(request) -> None:
    check_hop(request.url)


def _check_url(url: str) -> None:
    if not url.startswith(DOWNLOAD_PREFIX):
        raise ReleaseError("release asset is not from the release shelf")
