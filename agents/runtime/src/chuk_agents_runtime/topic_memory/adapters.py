"""The model and the embedder of a real host.

Both use the routes that memory already has: :class:`MemoryGateway` (live
account token, one refresh, pinned models, rate limit) called in this process,
without its HTTP server, with the ``AGENTS_MEM_*`` settings. An agent's own
model client works too, for the text side."""

from __future__ import annotations

import asyncio
import json
import random
from collections.abc import Callable, Mapping
from pathlib import Path
from typing import Any

from .. import memory as _memory
from ..hindsight_service import HindsightSettings
from ..memory_gateway import DEFAULT_API_BASE_URL, GatewayError, MemoryGateway, RateLimiter
from ..route_guard import RouteClosed, RouteGuard, shared_guard
from ..subagents import parse_json_answer
from .engine import TopicMemory
from .types import BadAnswer, CallRefused, Embedder, Llm, RouteDown

RETRY_STATUS = frozenset({408, 429, 500, 502, 503, 504})
TRIES = 4
#: Characters of one embedding request.
EMBED_CHARS = 60_000
MAX_ANSWER_TOKENS = 8_192


#: The request itself is the fault: a content filter, too long.
REFUSED_STATUS = frozenset({400, 413, 422})
#: The gateway sent nothing and says when to come back.
CLOSED_CODES = frozenset({"paused", "no_session"})


class ModelCallError(RouteDown):
    """The route did not answer. The source stays pending."""


async def _call(work: Callable[[], tuple[int, bytes]], *, tries: int = TRIES) -> dict:
    status = 0
    for attempt in range(tries):
        if attempt:
            await asyncio.sleep(min(30.0, 2.0**attempt) * random.uniform(0.7, 1.3))
        try:
            status, body = await asyncio.to_thread(work)
        except GatewayError as error:
            if error.code in CLOSED_CODES:
                raise ModelCallError(str(error)) from None
            status, body = error.status, b""
        if status == 200:
            try:
                data = json.loads(body)
            except ValueError:
                status = 502
                continue
            if isinstance(data, dict):
                return data
        if status not in RETRY_STATUS:
            break
    kind = CallRefused if status in REFUSED_STATUS else ModelCallError
    raise kind(f"the memory route answered HTTP {status}")


def _shape(schema: dict) -> str:
    """An example of the answer. A JSON schema in the prompt is a trap: a
    small model copies it back as its answer."""
    if schema.get("enum"):
        return json.dumps(" | ".join(schema["enum"]))
    kind = schema.get("type")
    if kind == "object":
        return "{" + ", ".join(f"{json.dumps(k)}: {_shape(v)}" for k, v in schema.get("properties", {}).items()) + "}"
    if kind == "array":
        return f"[{_shape(schema.get('items', {}))}, ...]"
    return {"boolean": "true or false", "integer": "0", "number": "0"}.get(str(kind), '"..."')


def with_shape(system: str, schema: dict) -> str:
    return f"{system}\n\nAnswer with one JSON object in this form and nothing else:\n{_shape(schema)}"


def _object(text: str) -> dict:
    ok, value = parse_json_answer(text)
    if not ok or not isinstance(value, dict):
        raise BadAnswer("the answer is not a JSON object")
    return value


class GatewayLlm:
    def __init__(self, gateway: MemoryGateway) -> None:
        self._gateway = gateway

    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        body = {
            "messages": [{"role": "system", "content": with_shape(system, schema)}, {"role": "user", "content": user}],
            "response_format": {"type": "json_object"},
            "temperature": 0,
        }
        data = await _call(lambda: self._gateway.chat(body))
        try:
            choice = data["choices"][0]
            text = choice["message"]["content"] or ""
        except (KeyError, IndexError, TypeError):
            raise BadAnswer("the answer has no text") from None
        if choice.get("finish_reason") == "length":
            raise BadAnswer("the answer was cut off")
        return _object(text)


class ClientLlm:
    """A blocking :class:`~chuk_agents_runtime.model.ModelClient`, on a cheap
    clone per call: the executor closes a task's own client early. The client
    renews its token itself; a 403 pauses it with the rest of the memory."""

    def __init__(self, client: Any, guard: RouteGuard | None = None) -> None:
        self._client = client
        self._guard = guard or shared_guard(DEFAULT_API_BASE_URL)

    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        messages = [{"role": "system", "content": with_shape(system, schema)}, {"role": "user", "content": user}]
        return _object(await asyncio.to_thread(self._complete, messages))

    def _complete(self, messages: list[dict]) -> str:
        try:
            self._guard.check()
        except RouteClosed as exc:
            raise ModelCallError(str(exc)) from None
        clone = getattr(self._client, "cheap_clone", None)
        client = clone(max_tokens=MAX_ANSWER_TOKENS) if callable(clone) else self._client
        try:
            return client.complete(messages).text or ""
        except ValueError as exc:
            # Only a bad answer may look like a ValueError to the engine.
            raise ModelCallError(type(exc).__name__) from exc
        except Exception as exc:
            if any(getattr(e, "status_code", None) == 403 for e in (exc, exc.__cause__)):
                self._guard.refused()
            raise
        finally:
            close = getattr(client, "close", None)
            if client is not self._client and callable(close):
                close()


class GatewayEmbedder:
    def __init__(self, gateway: MemoryGateway, query_prefix: str = "") -> None:
        self._gateway = gateway
        self._prefix = query_prefix
        self.name = gateway.embed_model

    async def embed(self, texts: list[str]) -> list[list[float]]:
        out: list[list[float]] = []
        part: list[str] = []
        for text in [*texts, None]:
            if part and (text is None or sum(map(len, part)) + len(text) > EMBED_CHARS):
                out += await self._embed(part)
                part = []
            if text is not None:
                part.append(text)
        return out

    async def embed_query(self, text: str) -> list[float]:
        # The ticket puts a recall before background work; one try, since a
        # task waits for it.
        ticket = self._gateway.issue_ticket() if self._prefix else ""
        return (await self._embed([f"{self._prefix}{ticket}{text}"], tries=1))[0]

    async def _embed(self, texts: list[str], *, tries: int = TRIES) -> list[list[float]]:
        data = await _call(lambda: self._gateway.embeddings({"input": texts}), tries=tries)
        items = sorted(data.get("data") or [], key=lambda i: i.get("index", 0))
        return [i["embedding"] for i in items]


class LocalEmbedder:
    """fastembed on this machine (``AGENTS_MEM_EMBED_PROVIDER=fastembed``)."""

    def __init__(self, model: str) -> None:
        self.name = model
        self._model: Any = None

    def _run(self, texts: list[str], query: bool) -> list[list[float]]:
        if self._model is None:
            from fastembed import TextEmbedding

            self._model = TextEmbedding(self.name)
        vectors = self._model.query_embed(texts) if query else self._model.embed(texts)
        return [v.tolist() for v in vectors]

    async def embed(self, texts: list[str]) -> list[list[float]]:
        return await asyncio.to_thread(self._run, texts, False)

    async def embed_query(self, text: str) -> list[float]:
        return (await asyncio.to_thread(self._run, [text], True))[0]


def build_topic_memory(
    workspace: str | Path,
    db_path: str | Path,
    *,
    session_provider: Callable[[], Any] | None = None,
    llm_client: Any = None,
    gateway: MemoryGateway | None = None,
    llm: Llm | None = None,
    embedder: Embedder | None = None,
    limiter: RateLimiter | None = None,
    environ: Mapping[str, str] | None = None,
    **options: Any,
) -> TopicMemory:
    """The topic memory of one agent, on the account routes.

    ``session_provider`` gives the live account session, as for
    ``configure_memory_service``. ``llm_client`` (an agent's own model client)
    replaces the memory model. Give all agents of a host one ``limiter``: the
    account has one budget. ``options`` go to :class:`TopicMemory`."""
    settings = HindsightSettings.from_env(Path(db_path).parent, environ)
    provider = (environ or {}).get("AGENTS_MEM_EMBED_PROVIDER", _memory._EMBED_PROVIDER)
    if gateway is None and session_provider is not None:
        gateway = MemoryGateway(
            session_provider, model_id=settings.llm_model, api_base_url=settings.embed_base_url,
            embed_model=settings.embed_model, embed_dims=settings.embed_dims, max_tokens=settings.llm_max_tokens,
            query_prefix=settings.embed_query_prefix, rate_per_minute=settings.rate_per_minute, limiter=limiter,
        )
    if llm is None:
        if llm_client is not None:
            llm = ClientLlm(llm_client)
        elif gateway is not None:
            llm = GatewayLlm(gateway)
        else:
            raise ValueError("topic memory needs a session_provider, a gateway, an llm_client or an llm")
    if embedder is None:
        if provider == "fastembed" or gateway is None:
            embedder = LocalEmbedder(_memory._FASTEMBED_MODEL)
        else:
            embedder = GatewayEmbedder(gateway, settings.embed_query_prefix)
    return TopicMemory(workspace, db_path, llm=llm, embedder=embedder, **options)
