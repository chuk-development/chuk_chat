"""One notice per AI-service pause (incident 2026-12-25).

When the AI service is paused (our OpenRouter account had no credit), every
run of every agent parks at the same time (``model_retry.is_upstream_paused``)
and goes on by itself when it is back. The user must not get one push per
run, and never a raw "402". The executor tells the host each time a run
parks (``paused``) and each time a parked run gets its first answer
(``resumed``). This module makes one incident of that:

* the first ``paused`` opens the incident and sends ONE notice;
* more ``paused`` while it is open are quiet;
* the first ``resumed`` closes it and sends ONE "running again" notice;
* the state is kept in a small file, so a host restart during the pause
  neither repeats the first notice nor loses the second one;
* an incident with no ``paused`` for :data:`INCIDENT_EXPIRES_S` is over
  (every run gave up); the next pause is a new incident.
"""

from __future__ import annotations

import json
import os
import threading
import time
from collections.abc import Callable
from pathlib import Path

from chuk_agents_runtime.model_retry import PAUSE_WINDOW

#: An open incident with no new ``paused`` for this long is over: every
#: parked run has given up by then (24 h), so a later pause is a new one.
INCIDENT_EXPIRES_S = PAUSE_WINDOW + 3600.0

STATE_FILE = "upstream-incident.json"


class UpstreamIncident:
    def __init__(
        self,
        path: str | Path,
        *,
        on_paused: Callable[[dict], None],
        on_resumed: Callable[[dict], None],
        clock: Callable[[], float] = time.time,
        logger: Callable[[str], None] | None = None,
    ) -> None:
        self._path = Path(path)
        self._on_paused = on_paused
        self._on_resumed = on_resumed
        self._clock = clock
        self._log = logger or (lambda _line: None)
        self._lock = threading.Lock()

    def note(self, payload: dict) -> str | None:
        """Take one executor notice. Returns ``"paused"`` / ``"resumed"`` when
        it sent the user a notice, else ``None``."""
        state = str(payload.get("state") or "") if isinstance(payload, dict) else ""
        now = self._clock()
        with self._lock:
            current = self._load()
            is_open = bool(current.get("open")) and now - float(current.get("last_seen") or 0) <= INCIDENT_EXPIRES_S
            if state == "paused":
                if is_open:
                    current["last_seen"] = now
                    current["runs"] = int(current.get("runs") or 0) + 1
                    self._save(current)
                    return None
                current = {
                    "open": True,
                    "id": f"{int(now)}",
                    "since": now,
                    "last_seen": now,
                    "runs": 1,
                    "session_key": str(payload.get("session_key") or "default"),
                }
                self._save(current)
                notice, send = dict(current), self._on_paused
                sent = "paused"
            elif state == "resumed":
                if not is_open:
                    return None
                current["open"] = False
                current["resumed_at"] = now
                self._save(current)
                notice, send = dict(current), self._on_resumed
                notice["session_key"] = str(payload.get("session_key") or current.get("session_key") or "default")
                sent = "resumed"
            else:
                return None
        self._log(f"AI service {'paused' if sent == 'paused' else 'back'}: incident {notice.get('id')}")
        try:
            send(notice)
        except Exception as exc:  # noqa: BLE001 — a notice must never take the host down
            self._log(f"upstream notice failed: {type(exc).__name__}")
        return sent

    @property
    def is_open(self) -> bool:
        with self._lock:
            current = self._load()
        return bool(current.get("open")) and (
            self._clock() - float(current.get("last_seen") or 0) <= INCIDENT_EXPIRES_S
        )

    def _load(self) -> dict:
        try:
            data = json.loads(self._path.read_text())
        except (OSError, ValueError):
            return {}
        return data if isinstance(data, dict) else {}

    def _save(self, data: dict) -> None:
        try:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self._path.with_suffix(".tmp")
            tmp.write_text(json.dumps(data))
            os.replace(tmp, self._path)
        except OSError as exc:
            self._log(f"could not store the upstream incident: {type(exc).__name__}")


__all__ = ["INCIDENT_EXPIRES_S", "STATE_FILE", "UpstreamIncident"]
