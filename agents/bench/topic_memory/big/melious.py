"""The chat model of the large test, through a flat plan.

The plan pays with "energy". When the energy is gone, paid credits would take
over. So every answer must say that energy paid for it. The first answer that
does not say so ends the run (:class:`Stop`), and so do an empty plan, a
refused key and the limit of the run. The key is read inside this process. It
is never logged, stored or put into an error.
"""

from __future__ import annotations

import asyncio
import json
import math
import random
import re
import sqlite3
import threading
import time
from collections.abc import Callable
from pathlib import Path
from typing import Any

import httpx

from ..llm import _UA, Cache, parse_json

BASE_URL = "https://api.melious.ai/v1"
MODEL = "deepseek-v4.1-flash-1214"
#: The models of the plan (ngofiles.de/docs/MELIOUS.md). Nothing else is sent.
PLAN_MODELS = (
    "glm-5.3", "glm-5.3-flash", "deepseek-v4-flash-0731", "deepseek-v4.1-flash", "deepseek-v4.1-flash-1017",
    "deepseek-v4.1-flash-1214",
)
PLACES = 8
TRIES = 6
MAX_TOKENS = 8_000
#: Held back for each call in flight, so that calls at the same time do not
#: pass the limit together.
RESERVE_ENERGY = 60


class Stop(RuntimeError):
    """The run ends now. What is done stays done; the next start goes on."""


class CallFailed(RuntimeError):
    """One call got no usable answer after all tries. Not a fault of the memory."""


class Key:
    """The key of the plan. Its text form never shows it."""

    def __init__(self, value: str) -> None:
        self._value = value

    def __repr__(self) -> str:
        return "Key(***)"

    def header(self) -> dict[str, str]:
        return {"Authorization": f"Bearer {self._value}"}

    def clean(self, text: str) -> str:
        return text.replace(self._value, "***") if self._value else text

    @classmethod
    def load(cls, file: Path) -> "Key":
        """The file holds the key and nothing else. It is read once: it can
        be gone when the run goes on for hours."""
        try:
            value = file.read_text(encoding="utf-8").strip()
        except (OSError, UnicodeDecodeError) as error:
            raise SystemExit(f"the key file can not be read ({type(error).__name__})") from None
        if not value or any(c.isspace() or not c.isprintable() for c in value):
            raise SystemExit("the key file must hold one key and nothing else")
        return cls(value)


class Ledger:
    """What all starts of a run used, on the disk."""

    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._db = sqlite3.connect(path, timeout=30, isolation_level=None, check_same_thread=False)
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.execute("PRAGMA synchronous=NORMAL")
        self._db.execute(
            "CREATE TABLE IF NOT EXISTS used (run TEXT, kind TEXT, amount REAL, calls INTEGER, PRIMARY KEY (run, kind))")
        self._lock = threading.Lock()

    def add(self, run: str, kind: str, amount: float) -> None:
        with self._lock:
            self._db.execute(
                "INSERT INTO used VALUES(?, ?, ?, 1) "
                "ON CONFLICT(run, kind) DO UPDATE SET amount=amount+excluded.amount, calls=calls+1",
                (run, kind, amount),
            )

    def total(self, kind: str, run: str = "") -> float:
        """``run=""`` counts all runs."""
        with self._lock:
            row = self._db.execute(
                "SELECT coalesce(sum(amount), 0) FROM used WHERE kind=? AND (?='' OR run=?)", (kind, run, run)).fetchone()
        return float(row[0])


class SafeCache(Cache):
    """The answer cache of the small test, for many threads."""

    def __init__(self, path: Path) -> None:
        super().__init__(path)
        self._db.close()
        self._db = sqlite3.connect(path, timeout=30, isolation_level=None, check_same_thread=False)
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.execute("PRAGMA synchronous=NORMAL")
        self._lock = threading.Lock()

    def get(self, key: str) -> Any:
        with self._lock:
            return super().get(key)

    def put(self, key: str, value: Any) -> None:
        with self._lock:
            super().put(key, value)


class Melious:
    """Blocking and safe for threads. ``ask`` is one step of the AI, with
    tools; ``json`` gives one object."""

    def __init__(
        self, key: Key, ledger: Ledger, cache: SafeCache | None, *, run: str, model: str = MODEL,
        max_energy: float = 200_000, places: int = PLACES, transport: Any = None, backoff: float = 4.0,
        log: Callable[[str], None] = print,
    ) -> None:
        if model not in PLAN_MODELS:
            raise SystemExit(f"{model} is not in the plan: refusing to send")
        self.model, self.run, self.max_energy = model, run, max_energy
        self._key, self._ledger, self._cache, self._backoff, self._log = key, ledger, cache, backoff, log
        self._http = httpx.Client(
            timeout=httpx.Timeout(240, connect=20), transport=transport, headers={"User-Agent": _UA},
            limits=httpx.Limits(max_connections=places + 2))
        self._lock = threading.Condition()
        self._places = self._room = places
        self._inflight = 0
        self._wide_after = 0.0
        self._proven = False
        self.stopped = ""
        #: Of all starts of this run, and of this start alone.
        self.spent, self.used = ledger.total("energy", run), 0.0
        self.stats = {"calls": 0, "cached": 0, "retried": 0, "rate_limited": 0, "failed": 0, "tokens_in": 0, "tokens_out": 0}
        #: The billing fields of the first answers, to look at.
        self.billing: list[Any] = []

    def close(self) -> None:
        self._http.close()

    # -- the gate ------------------------------------------------------------------

    def halt(self, why: str) -> Stop:
        with self._lock:
            if not self.stopped:
                self.stopped = why
                self._log(f"STOP: {why}")
            self._lock.notify_all()
        return Stop(self.stopped)

    def _enter(self) -> None:
        """Wait for a place. Until one answer has shown who pays, one call
        goes out alone."""
        with self._lock:
            while True:
                if self.stopped:
                    raise Stop(self.stopped)
                if time.monotonic() > self._wide_after and self._room < self._places:
                    self._room += 1
                    self._wide_after = time.monotonic() + 60
                if self._inflight < (self._room if self._proven else 1):
                    break
                self._lock.wait(1.0)
            full = self.spent + (self._inflight + 1) * RESERVE_ENERGY > self.max_energy
            if not full:
                self._inflight += 1
        if full:
            raise self.halt(f"the limit of {self.max_energy:.0f} energy is reached")

    def _leave(self) -> None:
        with self._lock:
            self._inflight -= 1
            self._lock.notify_all()

    def _slower(self) -> None:
        with self._lock:
            self.stats["rate_limited"] += 1
            self._room = max(2, self._room // 2)
            self._wide_after = time.monotonic() + 120

    # -- one call -------------------------------------------------------------------

    def _post(self, body: dict) -> tuple[dict, float]:
        last = "no answer"
        for attempt in range(TRIES):
            if attempt:
                self.stats["retried"] += 1
                time.sleep(min(60.0, self._backoff * 2**attempt) * random.uniform(0.7, 1.3))
            self._enter()
            try:
                start = time.monotonic()
                try:
                    reply = self._http.post(f"{BASE_URL}/chat/completions", json=body, headers=self._key.header())
                except httpx.HTTPError as error:
                    last = type(error).__name__
                    continue
                seconds = time.monotonic() - start
                if reply.status_code == 200:
                    try:
                        data = reply.json()
                    except ValueError:
                        last = "no JSON"
                        continue
                    # Inside the place: the next call waits for this result.
                    self._pay(data)
                    return data, seconds
            finally:
                self._leave()
            text = self._key.clean(reply.text[:400])
            last = f"HTTP {reply.status_code}: {text}"
            if re.search(r"billing_|insufficient", text, re.I):
                raise self.halt(f"the plan does not pay: {last}")
            if reply.status_code in (401, 402, 403, 404):
                raise self.halt(f"the service refuses the key or the call: {last}")
            if reply.status_code == 429:
                self._slower()
            elif reply.status_code < 500 and reply.status_code not in (408, 409):
                break
        self.stats["failed"] += 1
        raise CallFailed(last)

    def _pay(self, data: dict) -> None:
        usage = data.get("usage") or {}
        cost = data.get("billing_cost") or usage.get("billing_cost") or {}
        paid = str(cost.get("paid_with") or "") if isinstance(cost, dict) else ""
        energy = energy_of(cost, usage)
        with self._lock:
            if len(self.billing) < 3:
                self.billing.append(cost)
            self.spent += energy
            self.used += energy
            self._proven = paid == "energy"
            self.stats["calls"] += 1
            self.stats["tokens_in"] += int(usage.get("prompt_tokens") or 0)
            self.stats["tokens_out"] += int(usage.get("completion_tokens") or 0)
        self._ledger.add(self.run, "energy", energy)
        if paid != "energy":
            raise self.halt(f"an answer was not paid with energy (paid_with: {paid or 'missing'})")

    def ask(self, body: dict, salt: str = "") -> dict:
        """The answer, from the cache or the service. ``salt`` keeps repeats
        of one question apart. ``seconds`` is the time of the real call."""
        body = {"model": self.model, "max_tokens": MAX_TOKENS, "temperature": 0, "reasoning_effort": "none", **body}
        body = {k: v for k, v in body.items() if v is not None}
        key = Cache.key("melious", body, salt)
        found = self._cache.get(key) if self._cache else None
        if found is not None:
            with self._lock:
                self.stats["cached"] += 1
            return {**found, "cached": True}
        data, seconds = self._post(body)
        choice = (data.get("choices") or [{}])[0]
        usage = data.get("usage") or {}
        out = {
            "message": choice.get("message") or {}, "finish": choice.get("finish_reason") or "",
            "seconds": round(seconds, 3), "in": int(usage.get("prompt_tokens") or 0),
            "out": int(usage.get("completion_tokens") or 0), "model": str(data.get("model") or ""),
        }
        # An empty answer is no answer: the next try must ask again.
        if self._cache and (out["message"].get("content") or out["message"].get("tool_calls")):
            self._cache.put(key, out)
        return {**out, "cached": False}

    def json(self, system: str, user: str, salt: str = "") -> tuple[dict | None, dict]:
        """One JSON object, or ``None``. The second value has the counts."""
        out = self.ask({
            "messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
            "response_format": {"type": "json_object"},
        }, salt)
        return parse_json(out["message"].get("content") or ""), out


def energy_of(cost: Any, usage: dict | None = None) -> float:
    """The energy of one answer, for example ``{"energy": "1.509", "credits":
    "0.0001509", "paid_with": "energy"}``: the numbers are text. In case the
    form changes: first a number whose name says energy, then a price in EUR (10,000
    energy are 1 EUR), then the tokens at a high price."""
    numbers = {k.lower(): n for k, v in _leaves(cost) if (n := _number(v)) is not None}
    named = [v for k, v in numbers.items() if "energy" in k]
    if named:
        return max(named)
    priced = [v for k, v in numbers.items() if any(w in k for w in ("total", "amount", "cost", "eur", "price"))]
    if priced:
        return max(priced) * (10_000 if max(priced) < 0.5 else 1)
    usage = usage or {}
    return float(usage.get("prompt_tokens") or 0) / 1_000 + float(usage.get("completion_tokens") or 0) / 250


def _number(value: Any) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float, str)):
        return None
    try:
        found = float(value)
    except ValueError:
        return None
    return found if math.isfinite(found) and found >= 0 else None


def _leaves(value: Any, name: str = "") -> list[tuple[str, Any]]:
    if isinstance(value, dict):
        return [x for k, v in value.items() for x in _leaves(v, f"{name}.{k}" if name else str(k))]
    return [(name, value)]


class PlanLlm:
    """``Melious`` as the ``Llm`` of the engine. It keeps the claims that the
    extraction found: the add-only baseline files the same ones."""

    def __init__(self, client: Any, claims: Path | None = None) -> None:
        self._client, self._claims = client, claims
        self._lock = threading.Lock()
        self.meter = {"calls": 0, "tokens": 0, "seconds": 0.0}

    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        from chuk_agents_runtime.topic_memory import BadAnswer
        from chuk_agents_runtime.topic_memory.adapters import with_shape

        for salt in ("", "again"):
            found, out = await asyncio.to_thread(self._client.json, with_shape(system, schema), user, salt)
            with self._lock:
                self.meter["calls"] += 1
                self.meter["tokens"] += out["in"] + out["out"]
                self.meter["seconds"] += out["seconds"]
            if out["finish"] == "length":
                raise BadAnswer("the answer was cut off")
            if found is not None:
                self._keep(found)
                return found
        raise BadAnswer("no JSON object")

    def _keep(self, answer: dict) -> None:
        rows = answer.get("claims")
        if self._claims is None or not isinstance(rows, list):
            return
        kept = [
            {k: str(r.get(k) or "") for k in ("text", "event_date", "quote")}
            for r in rows if isinstance(r, dict) and r.get("text") and r.get("quote")
        ]
        if kept:
            with self._lock, self._claims.open("a", encoding="utf-8") as file:
                file.write("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in kept))
