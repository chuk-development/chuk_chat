"""Is the AI service back? (incident 2026-12-25, :mod:`.model_retry`).

A run parked on a paused upstream (no credit at OpenRouter) waits with a
ladder of up to 5 min. To go on soon after the operator paid, the wait asks
the API now and then:

``GET <base>/v1/upstream/status`` -> ``{"openrouter": {"ok": true, ...}, ...}``

* ``True``: the service is back (``openrouter.ok``, else every entry ok).
  The wait ends and the parked run tries at once.
* ``False``: still paused. The wait goes on.
* ``None``: no answer that says either (the route is not deployed yet, a
  404; a network error; an odd body). The wait goes on with its ladder.
  After a 404 the probe stays quiet for :data:`MISSING_BACKOFF_S`.

The request carries no credential and no identity: the status is public and
says nothing about the user.
"""

from __future__ import annotations

import json
import logging
import os
import threading
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from typing import Any

logger = logging.getLogger(__name__)

STATUS_PATH = "/v1/upstream/status"
#: The timeout of one status request.
PROBE_TIMEOUT_S = 5.0
#: After a 404 (route not deployed yet), ask again only after this long.
MISSING_BACKOFF_S = 600.0
#: How often a parked run asks.
PROBE_INTERVAL_S = 30.0
#: ``AGENTS_UPSTREAM_STATUS=0`` turns the probe off (the ladder alone).
PROBE_ENV = "AGENTS_UPSTREAM_STATUS"

#: The upstream the parked runs wait for, when the answer names it.
PRIMARY_UPSTREAM = "openrouter"


def probe_enabled(environ: dict[str, str] | None = None) -> bool:
    env = os.environ if environ is None else environ
    return (env.get(PROBE_ENV, "") or "").strip().lower() not in ("0", "false", "off", "no")


def read_status(data: Any) -> bool | None:
    """``True`` / ``False`` / ``None`` for a parsed status body."""
    if not isinstance(data, dict):
        return None
    primary = data.get(PRIMARY_UPSTREAM)
    if isinstance(primary, dict) and isinstance(primary.get("ok"), bool):
        return primary["ok"]
    entries = [v for v in data.values() if isinstance(v, dict) and isinstance(v.get("ok"), bool)]
    if not entries:
        return None
    return all(entry["ok"] for entry in entries)


class UpstreamStatusProbe:
    """One callable per API base URL. Thread-safe; cheap to call."""

    def __init__(
        self,
        base_url: str,
        *,
        timeout: float = PROBE_TIMEOUT_S,
        fetch: Callable[[str, float], tuple[int, bytes]] | None = None,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        base = (base_url or "").rstrip("/")
        if base.endswith("/v1"):
            base = base[: -len("/v1")]
        self.url = base + STATUS_PATH
        self._timeout = timeout
        self._fetch = fetch or _fetch
        self._clock = clock
        self._quiet_until = 0.0
        self._lock = threading.Lock()

    def __call__(self) -> bool | None:
        with self._lock:
            if self._clock() < self._quiet_until:
                return None
        try:
            status, body = self._fetch(self.url, self._timeout)
        except Exception as exc:  # noqa: BLE001 — a probe never breaks a wait
            logger.debug("upstream status probe failed: %s", type(exc).__name__)
            return None
        if status == 404:
            with self._lock:
                self._quiet_until = self._clock() + MISSING_BACKOFF_S
            return None
        if status != 200:
            return None
        try:
            return read_status(json.loads(body or b"null"))
        except ValueError:
            return None


def _fetch(url: str, timeout: float) -> tuple[int, bytes]:
    request = urllib.request.Request(url, headers={"Accept": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:  # noqa: S310 — https base of the account
            return int(response.status), response.read(64 * 1024)
    except urllib.error.HTTPError as exc:
        return int(exc.code), b""


__all__ = [
    "MISSING_BACKOFF_S",
    "PROBE_INTERVAL_S",
    "STATUS_PATH",
    "UpstreamStatusProbe",
    "probe_enabled",
    "read_status",
]
