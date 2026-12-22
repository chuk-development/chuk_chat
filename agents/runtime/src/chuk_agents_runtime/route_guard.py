"""One guard for all memory calls to the account API.

The server bans an address after a few refused calls in a row, and with it
everything else that runs there: the app, the mail check, the websites. It
happened on 2026-12-22, when several calls at once carried an expired token.
So the memory never repeats a refused call:

- **401**: one caller renews the token and tries it alone; all others wait
  for the result. When the new token is refused too, or can not be had,
  nothing is sent for a minute, then for longer.
- **403**: the whole memory pauses, 15 minutes at first and twice as long
  each time. After a pause one single call looks if the door is open again.
- few calls are in flight at any time, so a token that dies costs few 401.

All gateways of a process share one guard per API (:func:`shared_guard`).
The callers are threads. Nothing here logs content."""

from __future__ import annotations

import logging
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from typing import Any

import httpx

logger = logging.getLogger(__name__)

PAUSE_FIRST_SECONDS = 15 * 60.0
PAUSE_MAX_SECONDS = 8 * 3600.0
#: After a token that could not be renewed.
AUTH_FIRST_SECONDS = 60.0
AUTH_MAX_SECONDS = 30 * 60.0
#: Calls in flight. A recall must not wait behind long chat calls, so the
#: embeddings have places of their own. Together less than what gets a ban.
PLACES = {"chat": 2, "embeddings": 2}


class RouteClosed(RuntimeError):
    """Nothing was sent. ``code``: ``paused``, ``no_session`` or ``busy``."""

    def __init__(self, code: str, seconds: float) -> None:
        super().__init__(f"the memory route is closed ({code}) for {seconds:.0f} s")
        self.code, self.seconds = code, max(1.0, seconds)


class RouteGuard:
    def __init__(self, *, clock: Callable[[], float] = time.monotonic) -> None:
        self._clock = clock
        self._lock = threading.Lock()
        #: Held while one caller renews the token and tries it.
        self._auth = threading.Lock()
        self._places = {k: threading.BoundedSemaphore(n) for k, n in PLACES.items()}
        self._closed_until = 0.0
        self._pause = 0.0  # The length of the last pause; 0 = the route is fine.
        self._probe = False
        self._dead_token: str | None = None
        self._dead_until = 0.0
        self._dead_pause = 0.0

    # -- 403 -----------------------------------------------------------------

    def check(self) -> None:
        """Raise when the memory pauses. Costs nothing."""
        with self._lock:
            left = self._closed_until - self._clock()
            if left > 0:
                raise RouteClosed("paused", left)

    def refused(self) -> None:
        """A 403. Several of them at once are one."""
        with self._lock:
            if self._closed_until > self._clock():
                return
            self._pause = min(self._pause * 2 or PAUSE_FIRST_SECONDS, PAUSE_MAX_SECONDS)
            self._closed_until = self._clock() + self._pause
            seconds = self._pause
        logger.warning("the account API refuses the memory (403): it pauses for %d min", seconds // 60)

    def _fine(self) -> None:
        with self._lock:
            if self._closed_until <= self._clock():
                self._pause = 0.0

    @contextmanager
    def _enter(self) -> Iterator[None]:
        """After a pause only one call at a time goes out, until one is fine."""
        with self._lock:
            left = self._closed_until - self._clock()
            if left > 0:
                raise RouteClosed("paused", left)
            probe = self._pause > 0
            if probe and self._probe:
                raise RouteClosed("paused", 5.0)
            if probe:
                self._probe = True
        try:
            yield
        finally:
            if probe:
                with self._lock:
                    self._probe = False

    # -- 401 -----------------------------------------------------------------

    def _check_token(self, token: str) -> None:
        left = self._dead_until - self._clock()
        if token == self._dead_token and left > 0:
            raise RouteClosed("no_session", left)

    def _bury(self, token: str) -> None:
        self._dead_pause = min(self._dead_pause * 2 or AUTH_FIRST_SECONDS, AUTH_MAX_SECONDS)
        self._dead_token, self._dead_until = token, self._clock() + self._dead_pause
        logger.warning("the memory has no valid account token; next try in %d s", self._dead_pause)

    def _renew(self, session: Any, seen: str) -> None:
        """Holds ``_auth``."""
        self._check_token(session.access_token)
        if session.access_token != seen:
            return  # Somebody else has renewed it.
        try:
            try:
                session.refresh(seen_token=seen)
            except TypeError:
                session.refresh()
        except Exception as exc:  # noqa: BLE001 — any failure leaves the old token
            self._bury(seen)
            raise RouteClosed("no_session", self._dead_pause) from exc

    def _token(self, session: Any) -> str:
        expired = getattr(session, "is_expired", None)
        token = session.access_token
        if not (callable(expired) and expired()) and token != self._dead_token:
            return token
        with self._auth:
            self._check_token(session.access_token)
            if session.access_token == self._dead_token or (callable(expired) and expired()):
                self._renew_dead(session)
            return session.access_token

    def _renew_dead(self, session: Any) -> None:
        seen = session.access_token
        # Its pause is over: this one caller may try again.
        self._dead_token = None
        self._renew(session, seen)

    def _after_401(self, session: Any, token: str, post: Callable[[str], httpx.Response]) -> httpx.Response:
        with self._auth:
            self._renew(session, token)
            fresh = session.access_token
            response = post(fresh)  # Alone: the others wait for the lock.
            if response.status_code == 401:
                self._bury(fresh)
            else:
                self._dead_token, self._dead_pause = None, 0.0
            return response

    # -- sending ---------------------------------------------------------------

    def send(
        self, route: str, session: Any, post: Callable[[str], httpx.Response], *, wait: float,
        on_401: Callable[[], None] = lambda: None,
    ) -> httpx.Response:
        """``post(token)`` under the rules above."""
        place = self._places[route]
        if not place.acquire(timeout=max(0.0, wait)):
            raise RouteClosed("busy", 5.0)
        try:
            with self._enter():
                token = self._token(session)
                self.check()  # The token can have taken a while.
                response = post(token)
                if response.status_code == 401:
                    on_401()
                    response = self._after_401(session, token, post)
                if response.status_code == 403:
                    self.refused()
                elif response.status_code != 401:
                    self._fine()
                return response
        finally:
            place.release()


_SHARED: dict[str, RouteGuard] = {}
_SHARED_LOCK = threading.Lock()


def shared_guard(api_base_url: str) -> RouteGuard:
    with _SHARED_LOCK:
        return _SHARED.setdefault(api_base_url.rstrip("/"), RouteGuard())
