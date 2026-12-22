"""Model access for the evaluation: one budget, one HTTP client, one meter."""

from __future__ import annotations

import asyncio
import json
import math
import os
import re
import time
from collections import deque
from pathlib import Path
from typing import Any, Callable, Protocol

BASE_URL = "https://api.chuk.chat"
DEFAULT_MODEL = "deepseek/deepseek-v4.1-flash-1017"
EMBED_MODEL = "qwen3-embedding-8b"
EMBED_DIMS = 1024
#: Above the listed price on purpose: the true charge is lower.
EMBED_EUR_PER_TOKEN = 0.02 / 1_000_000
MAX_OUTPUT_TOKENS = 4000
ACCOUNT_FILE = Path.home() / ".local/share/chuk-agents/account.json"
_UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
)


class Llm(Protocol):
    async def complete_json(self, system: str, user: str, schema: dict) -> dict: ...


class Embedder(Protocol):
    async def embed(self, texts: list[str]) -> list[list[float]]: ...


class BudgetExceeded(RuntimeError):
    """The next call could pass the limit. It was not sent."""


class TransportError(RuntimeError):
    """The service did not give a usable answer. Not a fault of the memory."""


class Budget:
    """A hard stop. The worst case of a call is reserved before it is sent."""

    def __init__(self, max_eur: float) -> None:
        self.max_eur = max_eur
        self.spent = 0.0
        self.reserved = 0.0
        self.tripped = False

    def reserve(self, worst: float) -> None:
        if self.tripped or self.spent + self.reserved + worst > self.max_eur:
            self.tripped = True
            raise BudgetExceeded(f"limit of {self.max_eur:.2f} EUR reached")
        self.reserved += worst

    def settle(self, worst: float, actual: float) -> None:
        self.reserved -= worst
        self.spent += actual


class Meter:
    """Counts the calls of one memory and remembers its prompts."""

    def __init__(self) -> None:
        self.tokens = 0
        self.calls = 0
        self.failures = 0
        self.prompts: list[str] = []


class MeteredLlm:
    """Wraps a client for one memory. Without real usage numbers it counts
    four characters as one token."""

    def __init__(self, inner: Any, meter: Meter) -> None:
        self._inner, self._meter = inner, meter

    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        self._meter.calls += 1
        self._meter.prompts.append(user)
        sink: list[int] = []
        try:
            if hasattr(self._inner, "complete_json_counted"):
                answer = await self._inner.complete_json_counted(system, user, schema, sink)
            else:
                answer = await self._inner.complete_json(system, user, schema)
                sink.append((len(system) + len(user) + len(json.dumps(answer))) // 4)
        except TransportError:
            self._meter.failures += 1
            raise
        finally:
            self._meter.tokens += sum(sink)
        return answer


class MeteredEmbedder:
    def __init__(self, inner: Any, meter: Meter) -> None:
        self._inner, self._meter = inner, meter

    async def embed(self, texts: list[str]) -> list[list[float]]:
        try:
            vectors = await self._inner.embed(texts)
        except TransportError:
            self._meter.failures += 1
            raise
        self._meter.tokens += sum(map(len, texts)) // 4
        return vectors


def account_token() -> str:
    """The access token from the environment or the host's account file. It is
    read again for each call, because the host replaces it every hour. This
    code never refreshes it: that would sign the owner out."""
    token = os.environ.get("AGENTS_ACCOUNT_TOKEN", "")
    if not token and ACCOUNT_FILE.exists():
        token = (json.loads(ACCOUNT_FILE.read_text()).get("token") or {}).get("access_token", "")
    if not token:
        raise SystemExit("no account token: set AGENTS_ACCOUNT_TOKEN or pair the host")
    return token


class ApiClient:
    """Chat and embeddings through api.chuk.chat."""

    def __init__(self, budget: Budget, *, model: str = DEFAULT_MODEL, provider: str | None = None,
                 rpm: int = 40, token: Callable[[], str] = account_token, transport: Any = None,
                 prices: dict | None = None, reasoning: str = "none", backoff: float = 2.0) -> None:
        import httpx

        self.model, self.provider, self.reasoning = model, provider, reasoning
        self._httpx, self._budget, self._token = httpx, budget, token
        self._rpm, self._backoff = rpm, backoff
        self._sent: dict[str, deque[float]] = {"chat/completions": deque(), "embeddings": deque()}
        self._prices: dict[str, Any] = prices or {}
        self._price_lock = asyncio.Lock()
        self._http = httpx.AsyncClient(timeout=180, transport=transport, headers={"User-Agent": _UA})

    def with_model(self, model: str) -> "ApiClient":
        """The same client, budget and rate limit with another model."""
        other = object.__new__(ApiClient)
        other.__dict__.update(self.__dict__)
        other.model, other.provider = model, None if model != self.model else self.provider
        return other

    async def close(self) -> None:
        await self._http.aclose()

    async def _price(self) -> dict[str, float]:
        async with self._price_lock:
            if not self._prices:
                reply = await self._http.get(f"{BASE_URL}/v1/models_info", headers=self._auth())
                reply.raise_for_status()
                self._prices.update({m["id"]: m.get("providers") or [] for m in reply.json() if "id" in m})
        rows = self._prices.get(self.model) or []
        if self.provider:
            rows = [p for p in rows if p.get("slug") == self.provider]
        found = [p["pricing"] for p in rows if p.get("pricing")]
        if not found:
            raise SystemExit(f"no price for {self.model} on {self.provider or 'any provider'}: refusing to spend")
        # No pinned provider: count the most expensive one, so the cost is an upper limit.
        return {k: max(float(p.get(k) or 0) for p in found) for k in ("prompt", "completion")}

    def _auth(self) -> dict[str, str]:
        return {"Authorization": f"Bearer {self._token()}"}

    async def _slot(self, route: str) -> None:
        sent = self._sent[route]
        while True:
            now = time.monotonic()
            while sent and now - sent[0] >= 60:
                sent.popleft()
            if len(sent) < self._rpm:
                sent.append(now)
                return
            await asyncio.sleep(60 - (now - sent[0]) + 0.05)

    async def _post(self, route: str, body: dict, worst: float, cost: Callable[[dict], float]) -> dict:
        last = "no answer"
        for attempt in range(3):
            if attempt:
                await asyncio.sleep(self._backoff * 4**attempt)
            await self._slot(route)
            self._budget.reserve(worst)
            actual = worst  # a lost answer may still be billed
            try:
                reply = await self._http.post(f"{BASE_URL}/v1/{route}", json=body, headers=self._auth())
                if reply.status_code == 200:
                    data = reply.json()
                    actual = min(worst, cost(data))
                    return data
                actual, last = 0.0, f"HTTP {reply.status_code}"
                if reply.status_code not in (401, 408, 409, 429) and reply.status_code < 500:
                    break
            except (self._httpx.HTTPError, ValueError) as error:
                last = type(error).__name__
            finally:
                self._budget.settle(worst, actual)
        raise TransportError(f"{route}: {last}")

    async def complete_json_counted(self, system: str, user: str, schema: dict, sink: list[int]) -> dict:
        price = await self._price()
        body = {
            "model": self.model, "temperature": 0, "max_tokens": MAX_OUTPUT_TOKENS,
            "messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
            "response_format": {"type": "json_schema", "json_schema": {"name": "answer", "schema": schema}},
        }
        if self.reasoning:
            body["reasoning_effort"] = self.reasoning
        if self.provider:
            body["provider"] = self.provider
        size = len(system) + len(user) + len(json.dumps(schema))
        worst = _up((size / 2 + 200) * price["prompt"] + MAX_OUTPUT_TOKENS * price["completion"])

        def cost(data: dict) -> float:
            usage = data.get("usage") or {}
            if not usage:
                return worst
            sink.append(int(usage.get("prompt_tokens", 0)) + int(usage.get("completion_tokens", 0)))
            return _up(usage.get("prompt_tokens", 0) * price["prompt"] + usage.get("completion_tokens", 0) * price["completion"])

        for _ in range(2):
            data = await self._post("chat/completions", body, worst, cost)
            text = ((data.get("choices") or [{}])[0].get("message") or {}).get("content") or ""
            parsed = parse_json(text)
            if parsed is not None:
                return parsed
        raise TransportError("the model gave no JSON object twice")

    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        return await self.complete_json_counted(system, user, schema, [])

    async def embed(self, texts: list[str]) -> list[list[float]]:
        out: list[list[float]] = []
        for start in range(0, len(texts), 64):
            part = texts[start : start + 64]
            worst = _up((sum(map(len, part)) / 2 + 10) * EMBED_EUR_PER_TOKEN)
            data = await self._post(
                "embeddings", {"model": EMBED_MODEL, "input": part, "dimensions": EMBED_DIMS}, worst, lambda _: worst
            )
            rows = sorted(data.get("data") or [], key=lambda r: r.get("index", 0))
            if len(rows) != len(part):
                raise TransportError("embeddings: wrong number of vectors")
            out += [r["embedding"] for r in rows]
        return out


def _up(eur: float) -> float:
    """The API rounds each call to 0.0001 EUR. Round up, to stay above it."""
    return math.ceil(eur * 10_000) / 10_000


def parse_json(text: str) -> dict | None:
    match = re.search(r"\{.*\}", text, re.S)
    try:
        value = json.loads(match.group(0)) if match else None
    except ValueError:
        return None
    return value if isinstance(value, dict) else None


PROMPTS = Path(__file__).parent / "prompts"


def prompt(name: str, **values: str) -> str:
    text = (PROMPTS / f"{name}.md").read_text(encoding="utf-8")
    for key, value in values.items():
        text = text.replace("{" + key + "}", value)
    return text
