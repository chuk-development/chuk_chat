"""Model access for the evaluation: one budget, one HTTP client, one meter."""

from __future__ import annotations

import asyncio
import hashlib
import json
import math
import os
import re
import sqlite3
import time
from collections import deque
from pathlib import Path
from typing import Any, Callable, Protocol

BASE_URL = "https://api.chuk.chat"
DEFAULT_MODEL = "deepseek/deepseek-v4.1-flash-1017"
EMBED_MODEL = "qwen3-embedding-8b"
EMBED_DIMS = 1024
#: The host puts this in front of a query (``DEFAULT_QUERY_PREFIX``).
QUERY_PREFIX = "Instruct: Given a question, retrieve memories that answer it\nQuery: "
#: Above the listed price on purpose: the true charge is lower.
EMBED_EUR_PER_TOKEN = 0.02 / 1_000_000
MAX_OUTPUT_TOKENS = 8000
TRIES = 5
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


class Refused(BudgetExceeded):
    """The service refuses us (403). It ends the run like the cost limit.
    The server bans an address after a few refused calls, and with it
    everything else that runs at this address."""


class TransportError(RuntimeError):
    """The service did not give a usable answer. Not a fault of the memory."""


class Budget:
    """A hard stop. The worst case of a call is reserved before it is sent."""

    def __init__(self, max_eur: float) -> None:
        self.max_eur = max_eur
        self.spent = 0.0
        self.reserved = 0.0
        self.tripped = False
        #: A 403 ended the run, not the money.
        self.refused = False

    def reserve(self, worst: float) -> None:
        if self.tripped or self.spent + self.reserved + worst > self.max_eur:
            self.tripped = True
            raise BudgetExceeded(f"limit of {self.max_eur:.2f} EUR reached")
        self.reserved += worst

    def settle(self, worst: float, actual: float) -> None:
        self.reserved -= worst
        self.spent += actual


class Cache:
    """Answers of earlier runs, by the full request. At temperature 0 a round
    that changes one prompt then pays only for that prompt, and the rest of
    the comparison has no noise. Cached tokens still count in the tables."""

    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._db = sqlite3.connect(path, timeout=30, isolation_level=None)
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.execute("CREATE TABLE IF NOT EXISTS answers (key TEXT PRIMARY KEY, data TEXT NOT NULL)")

    @staticmethod
    def key(*parts: Any) -> str:
        return hashlib.sha256(json.dumps(parts, ensure_ascii=False, sort_keys=True).encode()).hexdigest()

    def get(self, key: str) -> Any:
        row = self._db.execute("SELECT data FROM answers WHERE key=?", (key,)).fetchone()
        return json.loads(row[0]) if row else None

    def put(self, key: str, value: Any) -> None:
        self._db.execute("INSERT OR REPLACE INTO answers VALUES(?, ?)", (key, json.dumps(value, ensure_ascii=False)))


class Meter:
    """Counts the calls of one memory and remembers its prompts."""

    def __init__(self) -> None:
        self.tokens = 0
        self.embeds = 0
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
        self._meter.embeds += 1
        try:
            vectors = await self._inner.embed(texts)
        except TransportError:
            self._meter.failures += 1
            raise
        self._meter.tokens += sum(map(len, texts)) // 4
        return vectors

    async def embed_query(self, text: str) -> list[float]:
        return (await self.embed([QUERY_PREFIX + text]))[0]


def account_expiry() -> float:
    """When the token in the account file ends; endless for the environment."""
    if os.environ.get("AGENTS_ACCOUNT_TOKEN") or not ACCOUNT_FILE.exists():
        return math.inf
    return float((json.loads(ACCOUNT_FILE.read_text()).get("token") or {}).get("expires_at") or 0)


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
                 rpm: int = 12, token: Callable[[], str] = account_token, transport: Any = None,
                 prices: dict | None = None, reasoning: str = "none", backoff: float = 5.0,
                 cache: Cache | None = None) -> None:
        import httpx

        self.model, self.provider, self.reasoning = model, provider, reasoning
        self._httpx, self._budget, self._token = httpx, budget, token
        self._rpm, self._backoff = rpm, backoff
        # One window for both routes: the account has one budget.
        self._sent: deque[float] = deque()
        self._cache = cache
        #: Shared by all models of a run: tokens that got a 401.
        self._bad_tokens: set[str] = set()
        #: Few calls in flight, so that a dead token costs few 401 answers.
        self._gate = asyncio.Semaphore(4)
        #: A new token goes out with one call alone. Two bad tokens end the run.
        self._first = asyncio.Lock()
        self._proven: set[str] = set()
        self._expiry = account_expiry if token is account_token else lambda: math.inf
        self._waiting: dict[str, asyncio.Future] = {}
        self._flush: asyncio.Task | None = None
        #: What the run would have cost without the cache, and its requests.
        self.stats = {"full_eur": 0.0, "requests": 0, "cached": 0, "retried": 0}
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
                token = await self._good_token()
                reply = await self._http.get(f"{BASE_URL}/v1/models_info", headers={"Authorization": f"Bearer {token}"})
                if reply.status_code == 401:
                    self._bad(token)
                if reply.status_code == 403:
                    self._refuse()
                if reply.status_code != 200:
                    raise TransportError(f"models_info: HTTP {reply.status_code}")
                self._prices.update({m["id"]: m.get("providers") or [] for m in reply.json() if "id" in m})
        rows = self._prices.get(self.model) or []
        if self.provider:
            rows = [p for p in rows if p.get("slug") == self.provider]
        found = [p["pricing"] for p in rows if p.get("pricing")]
        if not found:
            raise SystemExit(f"no price for {self.model} on {self.provider or 'any provider'}: refusing to spend")
        # No pinned provider: count the most expensive one, so the cost is an upper limit.
        return {k: max(float(p.get(k) or 0) for p in found) for k in ("prompt", "completion")}

    async def _slot(self) -> None:
        sent = self._sent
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
        for attempt in range(TRIES):
            if attempt:
                self.stats["retried"] += 1
                await asyncio.sleep(min(90, self._backoff * 3**attempt))
            await self._slot()
            await self._gate.acquire()
            alone = False
            actual = 0.0
            reserved = False
            try:
                token = await self._good_token()
                if token not in self._proven:
                    await self._first.acquire()
                    alone = True
                    token = await self._good_token()
                    if token in self._proven:
                        self._first.release()
                        alone = False
                self._budget.reserve(worst)
                reserved = True
                self.stats["requests"] += 1
                actual = worst  # a lost answer may still be billed
                reply = await self._http.post(f"{BASE_URL}/v1/{route}", json=body, headers={"Authorization": f"Bearer {token}"})
                if reply.status_code not in (401, 403):
                    self._proven.add(token)
                if reply.status_code == 200:
                    data = reply.json()
                    actual = min(worst, cost(data))
                    return data
                actual, last = 0.0, f"HTTP {reply.status_code}"
                if reply.status_code == 401:
                    self._bad(token)
                if reply.status_code == 403:
                    self._refuse()
                if reply.status_code not in (401, 408, 409, 429) and reply.status_code < 500:
                    break
            except (self._httpx.HTTPError, ValueError) as error:
                last = type(error).__name__
            finally:
                if alone:
                    self._first.release()
                self._gate.release()
                if reserved:
                    self._budget.settle(worst, actual)
        raise TransportError(f"{route}: {last}")

    def _bad(self, token: str) -> None:
        """One dead token can happen. A second one means that something is
        wrong with the account: stop, before the server counts more of them."""
        self._bad_tokens.add(token)
        self._proven.discard(token)
        if len(self._bad_tokens) > 1:
            self._refuse("two tokens got a 401")

    def _refuse(self, why: str = "the service answers 403") -> None:
        self._budget.tripped = self._budget.refused = True
        raise Refused(f"{why}: stopped, no more calls")

    async def _good_token(self) -> str:
        """Never send an old token: wait until the host has renewed it. Many
        401 answers look like an attack to the server."""
        for _ in range(180):
            if self._budget.tripped:
                raise BudgetExceeded("the run was stopped")
            token = self._token()
            if token not in self._bad_tokens and self._expiry() > time.time() + 60:
                return token
            await asyncio.sleep(10 if self._backoff else 0)
        raise TransportError("the host did not renew its token")

    async def complete_json_counted(self, system: str, user: str, schema: dict, sink: list[int]) -> dict:
        from chuk_agents_runtime.topic_memory.adapters import with_shape

        price = await self._price()
        body = {
            "model": self.model, "temperature": 0, "max_tokens": MAX_OUTPUT_TOKENS,
            # As the host's ``GatewayLlm`` does it.
            "messages": [
                {"role": "system", "content": with_shape(system, schema)},
                {"role": "user", "content": user},
            ],
            "response_format": {"type": "json_object"},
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
            return _up(usage.get("prompt_tokens", 0) * price["prompt"] + usage.get("completion_tokens", 0) * price["completion"])

        key = Cache.key("chat", body)
        for _ in range(2):
            data = self._cache.get(key) if self._cache else None
            if data is None:
                data = await self._post("chat/completions", body, worst, cost)
            else:
                self.stats["cached"] += 1
            self.stats["full_eur"] += cost(data)
            if usage := data.get("usage"):
                sink.append(int(usage.get("prompt_tokens", 0)) + int(usage.get("completion_tokens", 0)))
            text = ((data.get("choices") or [{}])[0].get("message") or {}).get("content") or ""
            parsed = parse_json(text)
            if parsed is not None:
                if self._cache:
                    self._cache.put(key, {"choices": [{"message": {"content": text}}], "usage": data.get("usage")})
                return parsed
        raise TransportError("the model gave no JSON object twice")

    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        return await self.complete_json_counted(system, user, schema, [])

    async def embed(self, texts: list[str]) -> list[list[float]]:
        """Calls at the same time share one request; the cases run side by side."""
        out: dict[str, list[float]] = {}
        waits = {}
        for text in dict.fromkeys(texts):
            known = self._cache.get(Cache.key(EMBED_MODEL, EMBED_DIMS, text)) if self._cache else None
            if known is not None:
                out[text] = known
                continue
            if text not in self._waiting:
                self._waiting[text] = asyncio.get_running_loop().create_future()
            waits[text] = self._waiting[text]
        if waits:
            if self._flush is None or self._flush.done():
                self._flush = asyncio.create_task(self._embed_waiting())
            found = await asyncio.gather(*waits.values())
            out.update(zip(waits, found, strict=True))
        return [out[t] for t in texts]

    async def _embed_waiting(self) -> None:
        while self._waiting:
            await asyncio.sleep(0.5 if self._backoff else 0)
            part = dict(list(self._waiting.items())[:128])
            try:
                vectors = await self._embed_now(list(part))
            except BaseException as error:  # noqa: BLE001 - goes to every caller
                for text, future in part.items():
                    self._waiting.pop(text, None)
                    if not future.done():
                        future.set_exception(error)
                        future.exception()
                continue
            for (text, future), vector in zip(part.items(), vectors, strict=True):
                self._waiting.pop(text, None)
                if self._cache:
                    self._cache.put(Cache.key(EMBED_MODEL, EMBED_DIMS, text), vector)
                if not future.done():
                    future.set_result(vector)

    async def _embed_now(self, texts: list[str]) -> list[list[float]]:
        out: list[list[float]] = []
        for start in range(0, len(texts), 128):
            part = texts[start : start + 128]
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
