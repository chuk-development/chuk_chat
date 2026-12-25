"""Autonomous retry of a failed model call (Plane CHAT-31).

The host keeps running when the app is closed, so a provider hiccup must not
end a task and wait for a "Resend" tap. When the model call fails in a way
that can pass (a timeout, a 5xx, a 429, a network error, an empty stream), the
loop waits and asks the model again, by itself:

* quick retries first (``QUICK_DELAYS``: 2, 5, 15, 30 s),
* then once per ``SLOW_INTERVAL`` (60 s),
* until ``window`` seconds (30 min by default) have passed since the first
  failure of this call. Then the turn fails with a clear reason.

Only the model request is asked again. A tool that already ran keeps its
stored result: the loop rebuilds the request from the store, which holds every
finished turn and every tool result (``loop._process_history``).

A ``Retry-After`` header of a 429/503 is respected (bounded by the slow
interval, so the app never shows a wait of hours).

Environment: ``AGENTS_MODEL_RETRY_WINDOW_S`` sets the window; ``0`` turns
the autonomous retry off (the first failure ends the turn, as before).

**Upstream paused** (incident 2026-12-25: the OpenRouter account had no
credit). A failure that says the AI service itself is paused
(:func:`is_upstream_paused`) is not a hiccup and not a wrong request: the
same request works again once the operator paid. Such a run is parked, not
failed. It waits with its own ladder (:class:`PausePolicy`: the
``Retry-After`` of the answer, then 1, 2 and 5 min, then every 5 min) for up
to 24 h, also when a person waits for it. The app sees it as a ``retrying``
beat with ``paused: true`` (docs/WIRE_CONTRACT.md, ``heartbeat.retry``). The
run, its id and its stream stay the same; when the service is back, the same
run goes on and ends normally. ``AGENTS_UPSTREAM_PAUSE_WINDOW_S`` sets the
24 h; ``0`` turns parking off (a paused upstream then fails the turn).
"""

from __future__ import annotations

import os
import re
import time
from dataclasses import dataclass, field
from typing import Callable, Sequence

#: Waits before the first retries, in seconds.
QUICK_DELAYS: tuple[float, ...] = (2.0, 5.0, 15.0, 30.0)
#: The wait between retries after the quick ones.
SLOW_INTERVAL = 60.0
#: How long one model call is retried, from its first failure.
DEFAULT_WINDOW = 30 * 60.0

#: HTTP statuses that can pass: the request was fine, the service was not.
RETRYABLE_STATUSES = frozenset({408, 409, 425, 429, 500, 502, 503, 504})

#: The ``reason`` of a parked run (and the API's error code for it).
UPSTREAM_PAUSED = "upstream_paused"
#: The waits of a parked run after the first one (the first one is the
#: answer's ``Retry-After``, else the first step of this ladder).
PAUSE_LADDER: tuple[float, ...] = (60.0, 120.0, 300.0)
#: The wait after the ladder: once per 5 min.
PAUSE_INTERVAL = 300.0
#: How long a parked run waits before it gives up.
PAUSE_WINDOW = 24 * 3600.0
#: The longest ``Retry-After`` a parked run follows.
MAX_PAUSE_RETRY_AFTER = 3600.0


@dataclass(frozen=True)
class RetryPolicy:
    quick_delays: Sequence[float] = QUICK_DELAYS
    slow_interval: float = SLOW_INTERVAL
    window: float = DEFAULT_WINDOW

    @classmethod
    def from_env(cls) -> "RetryPolicy":
        raw = os.environ.get("AGENTS_MODEL_RETRY_WINDOW_S", "").strip()
        try:
            window = float(raw) if raw else DEFAULT_WINDOW
        except ValueError:
            window = DEFAULT_WINDOW
        return cls(window=max(0.0, window))

    @property
    def enabled(self) -> bool:
        return self.window > 0

    def delay(self, attempt: int, retry_after: float | None = None) -> float:
        """The wait before retry number ``attempt`` (1 = the first retry)."""
        if attempt <= len(self.quick_delays):
            base = float(self.quick_delays[attempt - 1])
        else:
            base = float(self.slow_interval)
        if retry_after is not None and retry_after > base:
            return min(retry_after, max(base, self.slow_interval))
        return base


#: How long a model call is retried when a person waits for the answer.
#: The 30 min window is for a run nobody watches (an automation, a mail).
#: On 2026-11-12 a typed message was retried for 23 and for 31 minutes; the
#: person saw nothing and could not pick another model in that time.
ATTENDED_WINDOW = 3 * 60.0


def attended_policy(policy: RetryPolicy, attended: bool) -> RetryPolicy:
    """``policy``, with the short window when a person waits for the run."""
    if not attended or policy.window <= ATTENDED_WINDOW:
        return policy
    return RetryPolicy(
        quick_delays=policy.quick_delays,
        slow_interval=policy.slow_interval,
        window=ATTENDED_WINDOW,
    )


@dataclass(frozen=True)
class PausePolicy:
    """How a run waits while the AI service is paused (:func:`is_upstream_paused`)."""

    ladder: Sequence[float] = PAUSE_LADDER
    interval: float = PAUSE_INTERVAL
    window: float = PAUSE_WINDOW
    max_retry_after: float = MAX_PAUSE_RETRY_AFTER

    @classmethod
    def from_env(cls) -> "PausePolicy":
        raw = os.environ.get("AGENTS_UPSTREAM_PAUSE_WINDOW_S", "").strip()
        try:
            window = float(raw) if raw else PAUSE_WINDOW
        except ValueError:
            window = PAUSE_WINDOW
        return cls(window=max(0.0, window))

    @property
    def enabled(self) -> bool:
        return self.window > 0

    def delay(self, attempt: int, retry_after: float | None = None) -> float:
        """The wait before retry number ``attempt`` (1 = the first retry).

        The first wait is the answer's ``Retry-After`` (the API knows when it
        looks again), else the first step of the ladder. Then the ladder (1,
        2, 5 min), then :attr:`interval`. A ``Retry-After`` is never cut
        short: it is the floor of every wait, at most :attr:`max_retry_after`.
        """
        floor = None
        if retry_after is not None:
            floor = min(max(0.0, float(retry_after)), float(self.max_retry_after))
        if attempt <= 1:
            if floor is not None and floor > 0:
                return floor
            return float(self.ladder[0]) if self.ladder else float(self.interval)
        index = attempt - 2
        base = float(self.ladder[index]) if index < len(self.ladder) else float(self.interval)
        return max(base, floor or 0.0)


class EmptyModelResponse(RuntimeError):
    """The stream closed without a single part and without a finish reason:
    the provider dropped the answer, the request itself was fine."""

    def __init__(self) -> None:
        super().__init__("the model sent an empty answer")


def _chain(exc: BaseException) -> list[BaseException]:
    seen: list[BaseException] = []
    current: BaseException | None = exc
    while current is not None and current not in seen and len(seen) < 8:
        seen.append(current)
        current = current.__cause__ or current.__context__
    return seen


def _status(exc: BaseException) -> int | None:
    for name in ("status_code", "status"):
        value = getattr(exc, name, None)
        if isinstance(value, int) and 100 <= value <= 599:
            return value
    response = getattr(exc, "response", None)
    value = getattr(response, "status_code", None)
    return value if isinstance(value, int) else None


def _is_network_error(exc: BaseException) -> bool:
    """A transport failure: no answer, a cut connection, a timeout."""
    if isinstance(exc, (TimeoutError, ConnectionError, EmptyModelResponse)):
        return True
    names = {cls.__name__ for cls in type(exc).__mro__}
    return bool(
        names
        & {
            # httpx / httpx2
            "TransportError",
            "TimeoutException",
            "NetworkError",
            "RemoteProtocolError",
            # openai SDK
            "APIConnectionError",
            "APITimeoutError",
            # the loop's own "nothing for 45 s"
            "FirstEventTimeout",
            # an error event inside a started stream (the route's
            # ``upstream_interrupted``): no status, the request was fine
            "APIError",
        }
    )


def classify(exc: BaseException) -> tuple[bool, str]:
    """``(retryable, reason)`` for a failed model call. ``reason`` is short
    text for the app and the log ("HTTP 503", "network error", ...)."""
    for item in _chain(exc):
        status = _status(item)
        if status is not None:
            if status in RETRYABLE_STATUSES or 520 <= status <= 599:
                return True, "rate limited" if status == 429 else f"HTTP {status}"
            # 4xx: the request itself is wrong (402 no credits, 400, 401, ...).
            return False, f"HTTP {status}"
        if isinstance(item, EmptyModelResponse):
            return True, "empty answer"
        if type(item).__name__ == "FirstEventTimeout":
            return True, "no answer"
        if _is_network_error(item):
            return True, "network error"
    # A pydantic-ai ``ModelAPIError`` without a status is a connection failure.
    if any(type(item).__name__ == "ModelAPIError" for item in _chain(exc)):
        return True, "network error"
    return False, type(exc).__name__


#: Error codes / types / classes that name a request over the model's
#: context window (research item 18). OpenAI and OpenRouter send ``code:
#: context_length_exceeded``; the OpenAI Responses API
#: ``context_window_exceeded`` / ``model_context_window_exceeded``; our
#: api.chuk.chat route adds ``class: context_window_exceeded`` to every
#: upstream error (api_server ``chat/upstream_errors.py``).
CONTEXT_OVERFLOW_CODES = frozenset(
    {
        "context_length_exceeded",
        "context_window_exceeded",
        "model_context_window_exceeded",
        "context_overflow",
        "request_too_large",
    }
)
#: The error fields read for :data:`CONTEXT_OVERFLOW_CODES`.
_CODE_FIELDS = ("code", "type", "class", "error_class", "error_code")
#: Only for a 400 whose body has none of the codes above (Anthropic,
#: DeepSeek and vLLM say it in the message only): the wording the providers
#: use, the same list the api_server classifier uses.
_OVERFLOW_WORDING = re.compile(
    r"context[ _-]length|context[ _-]window|maximum context|prompt is too long"
    r"|too many tokens|input is too long|exceeds? the model'?s? (?:maximum )?context",
    re.IGNORECASE,
)


def _error_bodies(item: BaseException) -> list[dict]:
    """The error dicts an exception carries: ``body`` (the parsed JSON of an
    SDK status error, either the whole ``{"error": {...}}`` or its inner
    dict), and the inner ``error`` of it."""
    out: list[dict] = []
    body = getattr(item, "body", None)
    if isinstance(body, dict):
        out.append(body)
        inner = body.get("error")
        if isinstance(inner, dict):
            out.append(inner)
    return out


def is_context_overflow(exc: BaseException) -> bool:
    """True when a failed model call was refused because the request is
    longer than the model's context window. Classified from the structured
    error first: an error ``code`` / ``type`` / ``class`` field
    (:data:`CONTEXT_OVERFLOW_CODES`), or HTTP 413. Only a 400 that carries no
    such field at all is read for the providers' wording."""
    chain = _chain(exc)
    coded = False
    for item in chain:
        for body in _error_bodies(item):
            for key in _CODE_FIELDS:
                value = body.get(key)
                if isinstance(value, str) and value.strip():
                    if value.strip().lower() in CONTEXT_OVERFLOW_CODES:
                        return True
                    if key != "type":
                        # A real code that names something else: trust it.
                        coded = True
        if _status(item) == 413:
            return True
    if coded:
        return False
    for item in chain:
        if _status(item) != 400:
            continue
        texts = [str(item)]
        for body in _error_bodies(item):
            message = body.get("message")
            if isinstance(message, str):
                texts.append(message)
        if any(_OVERFLOW_WORDING.search(text) for text in texts):
            return True
    return False


#: Error codes / types / classes that say the AI service is paused: the
#: API's own ``upstream_paused`` (503), today's ``provider_unavailable`` (424:
#: our OpenRouter account was refused and no other route serves the model),
#: ``insufficient_quota`` (402: no credit) and the ``quota`` class the
#: api_server classifier adds (``chat/upstream_errors.py``).
PAUSED_CODES = frozenset(
    {
        UPSTREAM_PAUSED,
        "provider_unavailable",
        "insufficient_quota",
        "insufficient_credits",
        "insufficient_balance",
        "quota",
    }
)
#: HTTP statuses that say the same: 402 no credit, 424 no route (CHAT-81).
PAUSED_STATUSES = frozenset({402, 424})
#: The wording of a paused service, for an error that carries no code (a
#: provider's text). Never read on a 429: "quota exceeded" there is a rate
#: limit, which passes by itself.
_PAUSED_WORDING = re.compile(
    r"upstream[ _-]paused|insufficient (?:credits?|balance|funds|quota)"
    r"|out of credits?|credits? (?:are |is )?(?:used up|exhausted|depleted)"
    r"|balance (?:is )?empty|unavailable right now because of an upstream problem",
    re.IGNORECASE,
)


def _codes(item: BaseException) -> list[str]:
    out: list[str] = []
    for body in _error_bodies(item):
        for key in _CODE_FIELDS:
            value = body.get(key)
            if isinstance(value, str) and value.strip():
                out.append(value.strip().lower())
    code = getattr(item, "code", None)
    if isinstance(code, str) and code.strip():
        out.append(code.strip().lower())
    return out


def is_upstream_paused(exc: BaseException) -> bool:
    """True when a failed model call says the AI service itself is paused
    (no credit at the provider, our account refused): the request is fine and
    works again once the operator acts, so the run waits instead of failing.

    Classified from the structured error first: an error ``code`` / ``type``
    / ``class`` in :data:`PAUSED_CODES` (the API's ``upstream_paused`` 503 and
    today's ``provider_unavailable`` 424 / ``insufficient_quota`` 402), or
    HTTP 402 / 424. Only an error with none of those is read for the wording
    (:data:`_PAUSED_WORDING`), never a 429."""
    chain = _chain(exc)
    for item in chain:
        if any(code in PAUSED_CODES for code in _codes(item)):
            return True
        if _status(item) in PAUSED_STATUSES:
            return True
    for item in chain:
        status = _status(item)
        if status == 429:
            continue
        texts = [str(item)]
        for body in _error_bodies(item):
            message = body.get("message")
            if isinstance(message, str):
                texts.append(message)
        if any(_PAUSED_WORDING.search(text) for text in texts):
            return True
    return False


def retry_after_seconds(exc: BaseException) -> float | None:
    """The ``Retry-After`` header of the failure, in seconds, if any."""
    for item in _chain(exc):
        headers = getattr(item, "headers", None)
        if headers is None:
            response = getattr(item, "response", None)
            headers = getattr(response, "headers", None)
        if not headers:
            continue
        try:
            raw = headers.get("retry-after") or headers.get("Retry-After")
        except Exception:  # noqa: BLE001 — odd header object: no hint
            continue
        if raw is None:
            continue
        try:
            return max(0.0, float(raw))
        except (TypeError, ValueError):
            return None
    return None


@dataclass
class RetryTracker:
    """The retries of one model call. ``next_delay`` says how long to wait
    before the next retry, or ``None`` when the window is used up.

    A paused upstream (:func:`is_upstream_paused`) has its own count, clock
    and window (:class:`PausePolicy`); ``paused`` says the last failure was
    one. The normal retries are not used up by a pause."""

    policy: RetryPolicy
    clock: Callable[[], float] = time.monotonic
    pause_policy: PausePolicy = field(default_factory=PausePolicy)
    attempts: int = 0
    first_failure: float | None = None
    last_reason: str = ""
    #: The last failure could pass, but the window is used up.
    gave_up: bool = False
    history: list[str] = field(default_factory=list)
    #: The last failure said the AI service is paused; the run is parked.
    paused: bool = False
    pause_attempts: int = 0
    #: When the run was parked first (``clock``); ``None`` = never parked.
    pause_first: float | None = None

    def next_delay(self, exc: BaseException) -> float | None:
        self.gave_up = False
        if self.pause_policy.enabled and is_upstream_paused(exc):
            return self._pause_delay(exc)
        self.paused = False
        retryable, reason = classify(exc)
        self.last_reason = reason
        self.history.append(reason)
        if not retryable or not self.policy.enabled:
            return None
        now = self.clock()
        if self.first_failure is None:
            self.first_failure = now
        self.attempts += 1
        delay = self.policy.delay(self.attempts, retry_after_seconds(exc))
        if now + delay - self.first_failure > self.policy.window:
            self.attempts -= 1
            self.gave_up = True
            return None
        return delay

    def _pause_delay(self, exc: BaseException) -> float | None:
        self.last_reason = UPSTREAM_PAUSED
        self.history.append(UPSTREAM_PAUSED)
        now = self.clock()
        if self.pause_first is None:
            self.pause_first = now
        self.pause_attempts += 1
        delay = self.pause_policy.delay(self.pause_attempts, retry_after_seconds(exc))
        if now + delay - self.pause_first > self.pause_policy.window:
            self.pause_attempts -= 1
            self.paused = False
            self.gave_up = True
            return None
        self.paused = True
        return delay

    def pause_left(self) -> float:
        """Seconds until a parked run gives up."""
        if self.pause_first is None:
            return float(self.pause_policy.window)
        return max(0.0, float(self.pause_policy.window) - (self.clock() - self.pause_first))

    def reset(self) -> None:
        self.attempts = 0
        self.first_failure = None
        self.gave_up = False
        self.paused = False
        self.pause_attempts = 0
        self.pause_first = None

    def give_up_message(self) -> str:
        """What the app shows when the window is used up."""
        if self.last_reason == UPSTREAM_PAUSED:
            since = self.clock() if self.pause_first is None else self.pause_first
            hours = max(1, round((self.clock() - since) / 3600))
            return (
                f"The AI service was paused for {hours} h and is not back yet, so "
                "the task stopped. Send the message again later."
            )
        if self.first_failure is None:
            return f"The model service failed ({self.last_reason}). Send the message again."
        minutes = max(1, round((self.clock() - self.first_failure) / 60))
        return (
            f"The model service did not answer for {minutes} min "
            f"({self.attempts} tries, last error: {self.last_reason}), so the "
            "task stopped. Send the message again later, or pick another model."
        )
